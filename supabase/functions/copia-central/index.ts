// Edge Function copia-central: recebe as abas da planilha Central de Controle (enviadas pelo
// Apps Script da própria planilha), monta o payload com o parser.ts e grava no banco central
// pela função banco_central.carga_central_diaria, numa transação.
//
// Autenticação: cabeçalho x-rotina-token (64 hex). O sha256 dele tem de bater com uma linha ativa
// de banco_central.chaves_rotina com nome 'copia_central' ou começando com 'teste_copia'.
// verify_jwt fica desligado (supabase/config.toml, decisão de 25/11/2026): a chave anon é pública
// e não protegia nada, e o Apps Script não precisa dela. Quem chama sem o código recebe 401 daqui.
//
// Modos (campo "modo" do corpo):
//   - "copiar" (padrão): grava as abas de cadência (grids) com carga_central_diaria e, se vierem, as colunas
//     do time das abas [Fila] (filas) com fila_grava_time, na mesma transação; devolve as linhas das abas
//     [Fila] (filas_saida) para o Apps Script regravar as colunas (rotina);
//   - "conferir_filas": compara as colunas do time das abas [Fila] com o banco, sem gravar nada;
//   - "linhas": só devolve as linhas das abas [Fila] pedidas (abas_fila), sem gravar nada.
//
// Abas de cadência (MOT-560, migração repositorio_20): a aba [Fila] cadastrada com tipo "cadencia" (a "Fila | Sinais CMO")
// é gravada pela fila_grava_cadencia, na mesma transação, e devolve em ids_filas só os IDs que faltavam na aba, para o
// Apps Script preencher. Ela não entra em filas_saida: a versão antiga do script acrescentaria linhas no fim da aba.
// Quando ela fica fora (coluna renomeada, repetida ou que falta), o script manda só o motivo, em filas_fora, e o motivo vai
// para cargas.resumo, em filas: o registro do Apps Script ninguém lê todo dia.
//
// Abas [Fila] (desde 04/12/2026, migração repositorio_12): o nome começa com "[Fila] " ou com "Fila | ".
// Só abas cadastradas em banco_central.abas_fila voltam para o banco; as outras viram aviso e não
// derrubam a cópia. As linhas saem com os cabeçalhos da visão ({ cabecalhos, linhas }), e o Apps Script
// grava cada coluna (rotina) pelo nome do cabeçalho. Aba sem cabeçalhos cadastrados, ou com linhas de
// tamanho diferente dos cabeçalhos, não recebe nada de volta (aviso).
//
// Uma célula errada não derruba o dia (MOT-580): ela vai para os avisos da carga, que passa a "com_aviso", e o resto entra.
//   - data que não existe no calendário, ou escrita em outro formato: entra como vazia. O toque que já tinha data de envio no
//     banco, feita ou prevista, continua com ela: para saber de que toque é a célula, a carga roda antes uma vez de ensaio,
//     desfeito em seguida, só nos dias em que há uma data de envio errada;
//   - situação fora da lista na aba Estratégias: a estratégia fica com a que tem no banco. A nova fica fora do dia, com a aba
//     dela, até alguém corrigir a célula: a cadência nasce com a situação da estratégia, e a carga não a muda depois;
//   - caractere nulo ou meio emoji: sai do texto, sem aviso, em todas as abas.
// Uma cópia por vez: a segunda espera a primeira, até o prazo de cada instrução (120 s). Passou dele, responde erro e não grava nada.
//
// Não registra conteúdo das abas em log: só tamanhos, contagens e o código do erro.

import postgres from "https://deno.land/x/postgresjs@v3.4.4/mod.js";
import { type Celulas, montarPayload, type Grids, type Payload, semCelulas } from "./parser.ts";
import {
  type AbaCadastrada, type Aviso, camposDaCadencia, ehAbaFila, filtrarCampos, lerAba, type Linha, saidaDaAba, separarCadastradas, separarPorTipo,
} from "./filas.ts";

const LIMITE_BYTES = 20 * 1024 * 1024;

function responder(status: number, corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}

async function sha256Hex(texto: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(texto));
  return Array.from(new Uint8Array(d), (b) => b.toString(16).padStart(2, "0")).join("");
}

class ErroHttp extends Error {
  constructor(public status: number, mensagem: string) {
    super(mensagem);
  }
}

// Lê o corpo com teto de tamanho, sem confiar só no content-length.
async function lerCorpo(req: Request): Promise<string> {
  const declarado = Number(req.headers.get("content-length") ?? "0");
  if (declarado > LIMITE_BYTES) throw new ErroHttp(413, "corpo acima de 20 MB");
  if (!req.body) throw new ErroHttp(400, "corpo vazio");
  const leitor = req.body.getReader();
  const partes: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await leitor.read();
    if (done) break;
    total += value.byteLength;
    if (total > LIMITE_BYTES) {
      await leitor.cancel();
      throw new ErroHttp(413, "corpo acima de 20 MB");
    }
    partes.push(value);
  }
  const tudo = new Uint8Array(total);
  let pos = 0;
  for (const p of partes) {
    tudo.set(p, pos);
    pos += p.byteLength;
  }
  return new TextDecoder().decode(tudo);
}

// O banco recusa o caractere nulo e o meio emoji (metade de um par, que sobra de um texto cortado), e o pedido inteiro cairia
// por causa de uma célula. Os dois saem de todos os textos do corpo, inclusive dos nomes das abas e das colunas.
function limpar(v: unknown): unknown {
  if (typeof v === "string") return v.replace(/[\0\p{Cs}]/gu, "");
  if (Array.isArray(v)) return v.map(limpar);
  if (v && typeof v === "object") return Object.fromEntries(Object.entries(v).map(([k, x]) => [limpar(k), limpar(x)]));
  return v;
}

type Filas = Record<string, Linha[]>;
type Corpo = {
  modo: "copiar" | "conferir_filas" | "linhas";
  grids: Grids | null;
  lidaEm?: string;
  filas: Filas;
  filasFora: Record<string, string>;
  abasFila: string[];
};

// Confere o formato do corpo e normaliza células para texto.
// { modo?, grids?: { aba: string[][] }, lida_em?: string, filas?: { aba: [{ id, campos }] },
//   filas_fora?: { aba: motivo }, abas_fila?: string[] }
function validarCorpo(bruto: unknown): Corpo {
  if (!bruto || typeof bruto !== "object" || Array.isArray(bruto)) throw new ErroHttp(400, "corpo precisa ser um objeto JSON");
  const b = bruto as { modo?: unknown; grids?: unknown; lida_em?: unknown; filas?: unknown; filas_fora?: unknown; abas_fila?: unknown };
  const modo = b.modo === undefined || b.modo === null ? "copiar" : b.modo;
  if (modo !== "copiar" && modo !== "conferir_filas" && modo !== "linhas") throw new ErroHttp(400, "modo inválido");

  let grids: Grids | null = null;
  if (b.grids !== undefined && b.grids !== null) {
    if (typeof b.grids !== "object" || Array.isArray(b.grids)) throw new ErroHttp(400, "campo grids inválido");
    grids = {};
    for (const [aba, matriz] of Object.entries(b.grids as Record<string, unknown>)) {
      if (!Array.isArray(matriz)) throw new ErroHttp(400, `aba "${aba}": esperava uma matriz`);
      grids[aba] = matriz.map((linha, i) => {
        if (!Array.isArray(linha)) throw new ErroHttp(400, `aba "${aba}", linha ${i + 1}: esperava uma lista`);
        return linha.map((cel) => (cel === null || cel === undefined ? "" : String(cel)));
      });
    }
    if (Object.keys(grids).length === 0) grids = null;
  }

  const filas: Filas = {};
  if (b.filas !== undefined && b.filas !== null) {
    if (typeof b.filas !== "object" || Array.isArray(b.filas)) throw new ErroHttp(400, "campo filas inválido");
    for (const [aba, linhas] of Object.entries(b.filas as Record<string, unknown>)) {
      if (!ehAbaFila(aba)) throw new ErroHttp(400, `aba "${aba}": só abas [Fila] ("[Fila] " ou "Fila | ") voltam para o banco`);
      if (!Array.isArray(linhas)) throw new ErroHttp(400, `aba "${aba}": esperava uma lista de linhas`);
      filas[aba] = linhas.map((l, i) => {
        const o = l as { id?: unknown; campos?: unknown };
        if (!o || typeof o !== "object" || !o.campos || typeof o.campos !== "object" || Array.isArray(o.campos)) {
          throw new ErroHttp(400, `aba "${aba}", linha ${i + 1}: esperava { id, campos }`);
        }
        const campos: Record<string, string> = {};
        for (const [k, v] of Object.entries(o.campos as Record<string, unknown>)) {
          campos[k] = v === null || v === undefined ? "" : String(v);
        }
        return { id: o.id === null || o.id === undefined ? "" : String(o.id), campos };
      });
    }
  }

  const filasFora: Record<string, string> = {};
  if (b.filas_fora !== undefined && b.filas_fora !== null) {
    if (typeof b.filas_fora !== "object" || Array.isArray(b.filas_fora)) throw new ErroHttp(400, "campo filas_fora inválido");
    for (const [aba, motivo] of Object.entries(b.filas_fora as Record<string, unknown>)) {
      if (!ehAbaFila(aba) || typeof motivo !== "string") throw new ErroHttp(400, `aba "${aba}": filas_fora espera uma aba [Fila] e o motivo`);
      filasFora[aba] = motivo.slice(0, 200);
    }
  }

  let abasFila: string[] = Object.keys(filas);
  if (b.abas_fila !== undefined && b.abas_fila !== null) {
    if (!Array.isArray(b.abas_fila) || b.abas_fila.some((a) => typeof a !== "string")) {
      throw new ErroHttp(400, "abas_fila precisa ser uma lista de nomes");
    }
    abasFila = Array.from(new Set([...abasFila, ...(b.abas_fila as string[])]));
  }

  if (modo === "copiar" && !grids && abasFila.length === 0) throw new ErroHttp(400, "nada para copiar: sem grids e sem abas [Fila]");
  if (modo === "conferir_filas" && Object.keys(filas).length === 0) throw new ErroHttp(400, "conferir_filas precisa de filas");
  if (modo === "linhas" && abasFila.length === 0) throw new ErroHttp(400, "linhas precisa de abas_fila");
  if (b.lida_em !== undefined && b.lida_em !== null && typeof b.lida_em !== "string") throw new ErroHttp(400, "lida_em precisa ser texto");
  return { modo, grids, lidaEm: (b.lida_em as string | undefined) || undefined, filas, filasFora, abasFila };
}

// Linha de log por etapa, com o tempo desde o começo do pedido (sem conteúdo das abas).
function etapa(t0: number, texto: string): void {
  console.log(`copia-central: ${texto} (${Date.now() - t0} ms)`);
}

// A situação que não está na lista não muda nada: vale a do banco. A estratégia nova fica com a de outra linha dela na aba, se
// houver, e sem nenhuma fica fora do dia: entrar com uma situação inventada deixaria a cadência com ela para sempre.
async function manterSituacoes(tx: ReturnType<typeof postgres>, payload: Payload, { semSituacao }: Celulas): Promise<void> {
  for (const linha of semSituacao) {
    const naAba = payload.estrategias.find((e) => e.codigo === linha.codigo && e.situacao);
    const [noBanco] = await tx`
      select situacao from banco_central.estrategias where codigo = ${String(linha.codigo)}::text and excluido_em is null`;
    linha.situacao = noBanco?.situacao ?? naAba?.situacao ?? null;
  }
  payload.estrategias = payload.estrategias.filter((e) => e.situacao !== null);
}

// A carga grava a data como vem: vazia, apagaria a do envio, e a pessoa voltaria a contar como nunca abordada. Quem sabe de
// que toque é cada célula é só a carga (o perfil entra ou sai da linha, e a chave do contato muda). Por isso ela roda aqui
// uma vez, desfeita em seguida, e a de verdade já leva a data que o banco tinha.
async function devolverDatasDeEnvio(tx: ReturnType<typeof postgres>, payload: Payload, { envios }: Celulas): Promise<void> {
  // no ensaio, o nome do toque leva a célula: a carga grava a linha mesmo sem mais nada mudar, e dá para achá-la.
  // As fotos das abas ficam fora, porque só pesam
  const marcados = new Set<unknown>(envios.map((e) => e.toque));
  const texto = JSON.stringify({ ...payload, fotos: [] }, (_, v) => (marcados.has(v) ? { ...v, nome: `ensaio ${v.ref}` } : v));
  await tx`savepoint ensaio`;
  await tx`select banco_central.carga_central_diaria((${texto}::text)::jsonb, 'ensaio'::text)`;
  // a auditoria tem uma linha por gravação. No toque, só daria para ver a última: a mesma pessoa em duas colunas regrava o
  // mesmo toque. "apagou" é o que esta célula fez com a data; "dia" é a data com que o toque terminou o ensaio
  const achados: Array<{ ref: string; id: string; envio: string; apagou: boolean; dia: string | null }> = await tx`
    select a.depois ->> 'fonte_ref' as ref, t.id, t.envio, a.depois ->> 'enviado_em' is null as apagou,
           (t.enviado_em at time zone 'America/Sao_Paulo')::date::text as dia
      from banco_central.auditoria a join banco_central.toques t on t.id = (a.depois ->> 'id')::bigint
     where a.feito_em >= now() and a.tabela = 'toques' and a.depois ->> 'nome' = 'ensaio ' || (a.depois ->> 'fonte_ref')
     order by a.id`;
  await tx`rollback to savepoint ensaio`;
  for (const { aviso, toque } of envios) {
    // a carga não usou esta célula (cadência fechada), ou o envio dela não vale (outra coluna ou o Cockpit diz outra coisa):
    // basta o aviso da data
    const achado = achados.find((a) => a.ref === toque.ref && a.envio === toque.envio);
    if (!achado) continue;
    // só vale a data de quando o toque já tinha este envio: a prevista não é a do envio feito, nem o contrário
    const [antes] = await tx`
      select (enviado_em at time zone 'America/Sao_Paulo')::date::text as dia
        from banco_central.toques where id = ${achado.id}::bigint and envio = ${toque.envio}::text and enviado_em is not null`;
    const ficou = achado.dia ?? antes?.dia;
    if (ficou) aviso.enviado_em = ficou;
    else if (toque.envio === "enviado") aviso.tipo = "enviado_sem_data";
    // a data que o próprio banco guardou (repositorio_21) não vai: chegaria como confirmação da Central
    if (antes && achado.apagou) toque.enviado_em = antes.dia;
  }
}

async function lerCadastro(sql: ReturnType<typeof postgres>): Promise<Map<string, AbaCadastrada>> {
  // to_jsonb(a)->'cabecalhos': sem a coluna (função publicada antes da migração), vem nulo e vira aviso. O mesmo com o tipo
  const linhas = await sql`select a.aba, to_jsonb(a) ->> 'tipo' as tipo, to_jsonb(a) -> 'cabecalhos' as cabecalhos from banco_central.abas_fila a`;
  return new Map(linhas.map((l) => [String(l.aba), lerAba(l)]));
}

Deno.serve(async (req: Request) => {
  const t0 = Date.now();
  etapa(t0, `pedido ${req.method}, content-length ${req.headers.get("content-length") ?? "?"}`);
  if (req.method !== "POST") return responder(405, { erro: "use POST" });

  const token = (req.headers.get("x-rotina-token") ?? "").trim().toLowerCase();
  if (!/^[0-9a-f]{64}$/.test(token)) return responder(401, { erro: "x-rotina-token ausente ou fora do formato (64 hex)" });
  if (Number(req.headers.get("content-length") ?? "0") > LIMITE_BYTES) return responder(413, { erro: "corpo acima de 20 MB" });

  // O corpo é lido inteiro antes de qualquer acesso ao banco. Com verify_jwt desligado, o corpo
  // chega em fluxo, e consultar o banco com o corpo ainda por ler deixava o pedido pendurado até
  // o 504 (medido em 25/11/2026 com 1 MB, inclusive com código falso).
  let texto: string;
  try {
    texto = await lerCorpo(req);
  } catch (err) {
    const status = err instanceof ErroHttp ? err.status : 400;
    console.error(`copia-central: erro ao ler o corpo (HTTP ${status}, ${Date.now() - t0} ms)`);
    return responder(status, { erro: (err as Error).message ?? String(err) });
  }
  etapa(t0, `corpo lido, ${texto.length} caracteres`);

  const url = Deno.env.get("SUPABASE_DB_URL");
  if (!url) {
    console.error("copia-central: SUPABASE_DB_URL ausente");
    return responder(500, { erro: "configuração do banco ausente" });
  }

  // Prazo para conectar e para cada instrução: o pedido falha com erro em vez de ficar pendurado.
  const sql = postgres(url, {
    max: 1,
    prepare: false,
    connect_timeout: 15,
    connection: { statement_timeout: 120000, application_name: "copia-central" },
  });
  try {
    // 1. Chave da rotina: confere o hash e marca o uso numa instrução só.
    const hash = await sha256Hex(token);
    etapa(t0, "conferindo a chave da rotina");
    const chave = await sql`
      update banco_central.chaves_rotina
         set ultimo_uso = now()
       where (nome = 'copia_central' or starts_with(nome, 'teste_copia'))
         and ativa
         and token_sha256 = ${hash}
      returning nome`;
    if (chave.length === 0) return responder(401, { erro: "x-rotina-token não reconhecido ou inativo" });
    const rotina = String(chave[0].nome);
    etapa(t0, `chave ${rotina} conferida`);

    // 2. Corpo.
    let bruto: unknown;
    try {
      bruto = limpar(JSON.parse(texto));
    } catch {
      throw new ErroHttp(400, "corpo não é JSON válido");
    }
    const corpo = validarCorpo(bruto);
    etapa(t0, `modo ${corpo.modo}, ${corpo.grids ? Object.keys(corpo.grids).length : 0} abas de cadência, ${corpo.abasFila.length} abas [Fila]`);

    // 3a. Só leitura: as linhas das abas [Fila] ou a conferência das colunas do time.
    const avisos: Aviso[] = [];
    // só lê o cadastro quando há aba [Fila] no pedido: a cópia das abas de cadência não depende dele
    const cadastro = corpo.abasFila.length || Object.keys(corpo.filasFora).length ? await lerCadastro(sql) : new Map<string, AbaCadastrada>();
    const porTipo = separarPorTipo(separarCadastradas(Object.keys(corpo.filas), cadastro, avisos), cadastro, avisos);
    const abasTime = porTipo.selecao;
    // corpo.abasFila já junta as abas com colunas do time e as pedidas só para leitura
    const pedidasSoLeitura = corpo.abasFila.filter((a) => !(a in corpo.filas));
    // a aba de cadência não tem linhas do banco para devolver: quem manda no conteúdo dela é a planilha
    const abasSaida = [...abasTime, ...separarPorTipo(separarCadastradas(pedidasSoLeitura, cadastro, avisos), cadastro, avisos).selecao];
    const cadencias: Array<[string, Linha[]]> = [];
    const fora: Aviso[] = [];
    for (const aba of porTipo.cadencia) {
      const linhas = camposDaCadencia(aba, corpo.filas[aba], fora);
      if (linhas) cadencias.push([aba, linhas]);
    }
    for (const aba of separarCadastradas(Object.keys(corpo.filasFora), cadastro, avisos)) {
      fora.push({ tipo: "aba_fila_fora", aba, detalhe: corpo.filasFora[aba] });
    }
    avisos.push(...fora);

    if (corpo.modo === "linhas") {
      const saida: Record<string, unknown> = {};
      for (const aba of abasSaida) {
        const [linha] = await sql`select banco_central.fila_linhas(${aba}::text) as r`;
        const s = saidaDaAba(aba, cadastro.get(aba)?.cabecalhos, linha.r, avisos);
        if (s) saida[aba] = s;
      }
      etapa(t0, "linhas prontas");
      return responder(200, { ok: true, chave: rotina, filas_saida: saida, avisos });
    }
    if (corpo.modo === "conferir_filas") {
      const saida: Record<string, unknown> = {};
      for (const aba of abasTime) {
        const [linha] = await sql`
          select banco_central.fila_grava_time(${aba}::text, (${JSON.stringify(filtrarCampos(corpo.filas[aba], cadastro.get(aba)?.cabecalhos))}::text)::jsonb, null, true) as r`;
        saida[aba] = linha.r;
      }
      for (const [aba, linhas] of cadencias) {
        const [linha] = await sql`
          select banco_central.fila_grava_cadencia(${aba}::text, (${JSON.stringify(linhas)}::text)::jsonb, null, true) as r`;
        saida[aba] = linha.r;
      }
      etapa(t0, "conferência pronta");
      return responder(200, { ok: true, chave: rotina, conferencia: saida, avisos });
    }

    // 3b. Cópia: abas de cadência e colunas do time das abas [Fila], numa transação.
    // O JSON vai como texto e vira jsonb no SQL (passar o objeto direto como jsonb faz o driver codificar duas vezes).
    const resultado = await sql.begin(async (tx) => {
      // uma cópia por vez: desfazer o ensaio solta as travas das linhas, e a que chegasse no meio seria coberta pela primeira
      await tx`select pg_advisory_xact_lock(hashtext('copia-central'))`;
      let resumo: { carga_id?: number; avisos?: number } | null = null;
      const celulas = semCelulas();
      if (corpo.grids) {
        const payload = montarPayload(corpo.grids, corpo.lidaEm, celulas);
        await manterSituacoes(tx, payload, celulas);
        if (celulas.envios.length) {
          await devolverDatasDeEnvio(tx, payload, celulas);
          etapa(t0, `ensaio desfeito: ${celulas.envios.length} envios com data errada`);
        }
        const payloadTexto = JSON.stringify(payload);
        etapa(t0, `payload montado, ${payloadTexto.length} caracteres; gravando`);
        const observacao = `Cópia diária da Central (chave ${rotina})` + (corpo.lidaEm ? `, leitura de ${corpo.lidaEm}` : "") +
          `. Abas: ${payload.abas_lidas.length}.`;
        const [linha] = await tx`
          select banco_central.carga_central_diaria((${payloadTexto}::text)::jsonb, ${observacao}::text) as r`;
        resumo = linha.r;
      }
      if (resumo?.carga_id && celulas.avisos.length) {
        await tx`
          update banco_central.cargas
             set resumo = jsonb_set(resumo, '{avisos}', coalesce(resumo -> 'avisos', '[]'::jsonb) || (${JSON.stringify(celulas.avisos)}::text)::jsonb),
                 situacao = case when situacao = 'ok' then 'com_aviso' else situacao end
           where id = ${resumo.carga_id}::bigint`;
        resumo.avisos = (resumo.avisos ?? 0) + celulas.avisos.length;
        etapa(t0, `${celulas.avisos.length} células com aviso`);
      }
      const filas: Record<string, unknown> = {};
      for (const aba of abasTime) {
        const [linha] = await tx`
          select banco_central.fila_grava_time(${aba}::text, (${JSON.stringify(filtrarCampos(corpo.filas[aba], cadastro.get(aba)?.cabecalhos))}::text)::jsonb,
                                               ${resumo?.carga_id ?? null}::bigint, false) as r`;
        filas[aba] = linha.r;
      }
      // depois da carga: quem a cópia das abas de cadência já trouxe fica com ela
      const idsFilas: Record<string, unknown> = {};
      for (const [aba, linhas] of cadencias) {
        const [linha] = await tx`
          select banco_central.fila_grava_cadencia(${aba}::text, (${JSON.stringify(linhas)}::text)::jsonb,
                                                   ${resumo?.carga_id ?? null}::bigint, false) as r`;
        const { ids, ...resto } = linha.r as { ids: unknown[] };
        filas[aba] = resto;
        if (ids.length) idsFilas[aba] = ids;
      }
      // a aba que ficou fora também aparece na carga do dia, com o motivo
      if (resumo?.carga_id) {
        for (const a of fora) {
          await tx`
            update banco_central.cargas
               set resumo = jsonb_set(coalesce(resumo, '{}'::jsonb), '{filas}', coalesce(resumo -> 'filas', '{}'::jsonb)
                     || jsonb_build_object(${a.aba}::text, jsonb_build_object('gravou', false, 'aviso', ${a.tipo}::text, 'detalhe', ${a.detalhe ?? null}::text)))
             where id = ${resumo.carga_id}::bigint`;
        }
      }
      const filasSaida: Record<string, unknown> = {};
      for (const aba of abasSaida) {
        const [linha] = await tx`select banco_central.fila_linhas(${aba}::text) as r`;
        const s = saidaDaAba(aba, cadastro.get(aba)?.cabecalhos, linha.r, avisos);
        if (s) filasSaida[aba] = s;
      }
      return { resumo, filas, filasSaida, idsFilas };
    });
    etapa(t0, "gravado");
    return responder(200, {
      ok: true, chave: rotina, resumo: resultado.resumo, filas: resultado.filas, filas_saida: resultado.filasSaida, ids_filas: resultado.idsFilas, avisos,
    });
  } catch (err) {
    const e = err as { status?: number; code?: string; name?: string; message?: string };
    const status = err instanceof ErroHttp ? err.status : 400;
    console.error(`copia-central: erro ${e.code ?? e.name ?? "desconhecido"} (HTTP ${status}, ${Date.now() - t0} ms)`);
    return responder(status, { erro: e.message ?? String(err) });
  } finally {
    await sql.end({ timeout: 5 });
  }
});
