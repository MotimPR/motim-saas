// Edge Function copia-central: recebe as abas da planilha Central de Controle (enviadas pelo
// Apps Script da própria planilha), monta o payload com o parser.ts e grava no banco central
// pela função banco_central.carga_central_diaria, numa transação.
//
// Autenticação: cabeçalho x-rotina-token (64 hex). O sha256 dele tem de bater com uma linha ativa
// de banco_central.chaves_rotina com nome 'copia_central' ou começando com 'teste_copia'.
// verify_jwt fica desligado (supabase/config.toml, decisão de 25/11/2026): a chave anon é pública
// e não protegia nada, e o Apps Script não precisa dela. Quem chama sem o código recebe 401 daqui.
//
// Não registra conteúdo das abas em log: só o tamanho do corpo e o código do erro.

import postgres from "https://deno.land/x/postgresjs@v3.4.4/mod.js";
import { montarPayload, type Grids } from "./parser.ts";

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

// Confere o formato { grids: { aba: string[][] }, lida_em?: string } e normaliza células para texto.
function validarCorpo(bruto: unknown): { grids: Grids; lidaEm?: string } {
  if (!bruto || typeof bruto !== "object" || Array.isArray(bruto)) throw new ErroHttp(400, "corpo precisa ser um objeto JSON");
  const { grids, lida_em } = bruto as { grids?: unknown; lida_em?: unknown };
  if (!grids || typeof grids !== "object" || Array.isArray(grids)) throw new ErroHttp(400, "campo grids ausente ou inválido");
  const saida: Grids = {};
  for (const [aba, matriz] of Object.entries(grids as Record<string, unknown>)) {
    if (!Array.isArray(matriz)) throw new ErroHttp(400, `aba "${aba}": esperava uma matriz`);
    saida[aba] = matriz.map((linha, i) => {
      if (!Array.isArray(linha)) throw new ErroHttp(400, `aba "${aba}", linha ${i + 1}: esperava uma lista`);
      return linha.map((cel) => (cel === null || cel === undefined ? "" : String(cel)));
    });
  }
  if (Object.keys(saida).length === 0) throw new ErroHttp(400, "grids sem nenhuma aba");
  if (lida_em !== undefined && lida_em !== null && typeof lida_em !== "string") throw new ErroHttp(400, "lida_em precisa ser texto");
  return { grids: saida, lidaEm: (lida_em as string | undefined) || undefined };
}

// Linha de log por etapa, com o tempo desde o começo do pedido (sem conteúdo das abas).
function etapa(t0: number, texto: string): void {
  console.log(`copia-central: ${texto} (${Date.now() - t0} ms)`);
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

    // 2. Payload.
    let bruto: unknown;
    try {
      bruto = JSON.parse(texto);
    } catch {
      throw new ErroHttp(400, "corpo não é JSON válido");
    }
    const { grids, lidaEm } = validarCorpo(bruto);
    const payload = montarPayload(grids, lidaEm);
    const payloadTexto = JSON.stringify(payload);
    etapa(t0, `payload montado, ${payloadTexto.length} caracteres; gravando`);
    const observacao = `Cópia diária da Central (chave ${rotina})` + (lidaEm ? `, leitura de ${lidaEm}` : "") +
      `. Abas: ${payload.abas_lidas.length}.`;

    // 3. Gravação numa transação. O JSON vai como texto e vira jsonb no SQL
    // (passar o objeto direto como jsonb faz o driver codificar duas vezes).
    const resumo = await sql.begin(async (tx) => {
      const [linha] = await tx`
        select banco_central.carga_central_diaria((${payloadTexto}::text)::jsonb, ${observacao}::text) as r`;
      return linha.r;
    });
    etapa(t0, "gravado");
    return responder(200, { ok: true, chave: rotina, resumo });
  } catch (err) {
    const e = err as { status?: number; code?: string; name?: string; message?: string };
    const status = err instanceof ErroHttp ? err.status : 400;
    console.error(`copia-central: erro ${e.code ?? e.name ?? "desconhecido"} (HTTP ${status}, ${Date.now() - t0} ms)`);
    return responder(status, { erro: e.message ?? String(err) });
  } finally {
    await sql.end({ timeout: 5 });
  }
});
