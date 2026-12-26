// O pedido da tela, do login ao fim da gravação (MOT-542). Tudo que fala com fora entra por parâmetro.
//
// A ordem importa:
//   1. membro (403) e corpo (400);
//   2. saas.chat_abrir_pergunta, com o login de quem pergunta: confere o limite do dia (429), grava a pergunta e reserva;
//   3. dali em diante a pergunta está aberta, e TODO caminho termina em uma gravação: resposta ou falha;
//   4. pergunta mascarada (cita quem pediu exclusão) não vai ao modelo;
//   5. o histórico só é lido depois de abrir;
//   6. a resposta sai em SSE e o trabalho segue em segundo plano: fechar a aba não para a pergunta, que termina, é gravada
//      e aparece no histórico com o custo certo.
//
// Eventos: inicio {conversa, pergunta}, texto {texto}, ferramenta {nome}, fim {resposta}, erro {erro, motivo}.
// Log: ids, contagens, custo e motivo. Nem a chave, nem a pergunta, nem a resposta, nem dado do banco.

import { corpoComTeto } from "../ler-pagina-materia/corpo.ts";
import { ErroRpc, type Rpc } from "./banco.ts";
import { USO_ZERO } from "./custo.ts";
import { idsDePessoas } from "./ferramentas.ts";
import type { Hubspot } from "./hubspot.ts";
import { type Conta, type Fim, type Modelo, responder } from "./laco.ts";
import type { Aberta, Registro } from "./registro.ts";

const ORIGENS = new Set(["https://saas.motim.cc", "http://localhost:5173"]);
const TETO_CORPO = 32 * 1024; // 4.000 caracteres, com folga para acento e escape
// Contado da chegada do pedido. Somadas a gravação da resposta e a da falha, com o banco mudo (17 s cada), a pergunta acaba
// em 144 s, abaixo dos 150 s do plano mais curto do Supabase. O limite de lá é do worker, que atende mais de uma pergunta:
// a que chega num worker velho pode ser cortada antes, e aí quem a fecha é o aviso de desligamento (index.ts).
export const PRAZO_MS = 110_000;
const PULSO_MS = 15_000;

export type Deps = {
  rpc: (autorizacao: string) => Rpc;
  modelo: Modelo;
  registro: Registro;
  hubspot?: Hubspot | null; // nulo ou ausente = sem a chave: as ferramentas do HubSpot dizem que não leram (MOT-563)
  segundoPlano: (p: Promise<unknown>) => void;
  vivas: Set<AbortController>; // as perguntas em andamento, para o desligamento da function fechar cada uma
  agora: () => number;
  prazoMs?: number;
  pulsoMs?: number;
};

const AVISOS: Record<string, string> = {
  mascarada: "Essa pergunta cita alguém que pediu para sair do nosso banco. Ela não foi enviada ao modelo.",
  teto_de_custo: "Essa pergunta ficou grande demais para o limite de custo. Tente uma pergunta mais curta ou uma conversa nova.",
  limite_de_rodadas: "A consulta precisou de passos demais. Tente dividir a pergunta.",
  refusal: "O modelo recusou essa pergunta. Tente escrever de outro jeito.",
  modelo_ocupado: "O modelo está ocupado agora. Tente de novo em um minuto.",
  prazo: "A resposta demorou demais e foi interrompida. Tente de novo.",
};
const AVISO_GERAL = "Não deu para responder agora. Tente de novo.";

function cors(req: Request): Record<string, string> {
  const origem = req.headers.get("origin") ?? "";
  const h: Record<string, string> = {
    "access-control-allow-methods": "POST, OPTIONS",
    "access-control-allow-headers": "authorization, apikey, content-type, x-client-info",
    "access-control-max-age": "600",
    vary: "Origin",
  };
  if (ORIGENS.has(origem)) h["access-control-allow-origin"] = origem;
  return h;
}

function json(req: Request, status: number, corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", ...cors(req) },
  });
}

const contaZero = (parada: string): Conta => ({ uso: USO_ZERO, custo: 0, modelo: null, parada, ferramentas: [], pessoas: [], rodadas: 0 });
const dolar = (v: unknown): string => `US$ ${Number(v).toFixed(2).replace(".", ",")}`;

function recusaAoAbrir(req: Request, e: unknown): Response {
  if (e instanceof ErroRpc) {
    if (e.status === 429 || e.codigo === "PT429") {
      let d: { limite_usd?: unknown; gasto_hoje_usd?: unknown } = {};
      try {
        d = JSON.parse(e.detalhe ?? "{}");
      } catch { /* sem os valores, a mensagem sai sem o número */ }
      const limite = typeof d.limite_usd === "number" ? ` (${dolar(d.limite_usd)})` : "";
      return json(req, 429, {
        erro: `Você chegou ao limite de hoje do chat${limite}. Ele volta à meia-noite. O painel e a Fila continuam funcionando.`,
        limite_usd: d.limite_usd ?? null,
        gasto_hoje_usd: d.gasto_hoje_usd ?? null,
      });
    }
    if (e.codigo === "42501") return json(req, 403, { erro: "essa conversa não é sua ou não existe" });
    if (e.codigo === "22023") return json(req, 400, { erro: "a pergunta tem de ter de 1 a 4000 caracteres" });
  }
  return json(req, 503, { erro: AVISO_GERAL });
}

// O dia de São Paulo, na mensagem da pergunta e não nas instruções, que são fixas por causa do cache.
export function contexto(agora: number, omitidas: number): string {
  const f = new Intl.DateTimeFormat("pt-BR", { timeZone: "America/Sao_Paulo", weekday: "long", day: "2-digit", month: "2-digit", year: "numeric" });
  const corte = omitidas > 0 ? ` ${omitidas} pergunta(s) anterior(es) desta conversa não estão aqui.` : "";
  return `<contexto>Hoje é ${f.format(agora)}, no horário de São Paulo.${corte}</contexto>`;
}

export async function atender(req: Request, d: Deps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors(req) });
  if (req.method !== "POST") return json(req, 405, { erro: "só POST" });
  const autorizacao = req.headers.get("authorization") ?? "";
  if (!/^Bearer \S+$/.test(autorizacao)) return json(req, 401, { erro: "sem login" });
  const chegada = d.agora();
  const rpc = d.rpc(autorizacao);
  try {
    if ((await rpc("saas", "e_membro", {})) !== true) return json(req, 403, { erro: "sem acesso" });
  } catch {
    return json(req, 503, { erro: "não deu para conferir o acesso" });
  }

  let texto: unknown, conversa: unknown;
  try {
    const corpo = await corpoComTeto(req, TETO_CORPO);
    if (corpo === null) return json(req, 413, { erro: "corpo grande demais" });
    ({ texto, conversa = null } = JSON.parse(corpo) as { texto?: unknown; conversa?: unknown });
  } catch {
    return json(req, 400, { erro: "corpo inválido" });
  }
  if (typeof texto !== "string" || !texto.trim()) return json(req, 400, { erro: "falta a pergunta" });
  if (conversa !== null && !(Number.isSafeInteger(conversa) && (conversa as number) > 0)) return json(req, 400, { erro: "conversa inválida" });
  const pergunta = texto.replaceAll("\u0000", "").toWellFormed();

  let aberta: Aberta & { conversa: number; reserva: number; mascarada: boolean };
  try {
    const a = (await rpc("saas", "chat_abrir_pergunta", { p_conversa: conversa, p_texto: pergunta })) as Record<string, unknown>;
    aberta = {
      pergunta: Number(a.pergunta), chave: String(a.chave), conversa: Number(a.conversa), reserva: Number(a.reserva_usd),
      mascarada: a.mascarada !== false, // na dúvida, não manda
    };
    if (!Number.isSafeInteger(aberta.pergunta) || typeof a.chave !== "string") throw new Error("abertura fora do formato");
  } catch (e) {
    return recusaAoAbrir(req, e);
  }

  // Daqui em diante a pergunta está aberta. fechar() nunca lança: a perda da gravação vai para o log, sem a chave.
  const inicio = d.agora();
  async function fechar(fim: Fim): Promise<number | null> {
    let gravada = "sim";
    let resposta: number | null = null;
    try {
      if (fim.tipo === "resposta") {
        try {
          resposta = await d.registro.resposta(aberta, fim.texto.replaceAll("\u0000", "").toWellFormed(), fim);
        } catch {
          gravada = "como falha";
          await d.registro.falha(aberta, { ...fim, parada: "erro_ao_gravar" });
        }
      } else await d.registro.falha(aberta, fim);
    } catch (e) {
      gravada = `perdida ${(e as { codigo?: string }).codigo ?? ""}`.trim();
    }
    console.log(JSON.stringify({
      pergunta: aberta.pergunta, fim: fim.tipo, parada: fim.parada, rodadas: fim.rodadas, ferramentas: fim.ferramentas.length,
      custo_usd: Number(fim.custo.toFixed(6)), ms: Math.round(d.agora() - inicio), gravada,
    }));
    return resposta;
  }
  const ids = { conversa: aberta.conversa, pergunta: aberta.pergunta };

  if (aberta.mascarada) {
    await fechar({ tipo: "falha", ...contaZero("mascarada") });
    return json(req, 422, { erro: AVISOS.mascarada, motivo: "mascarada", ...ids });
  }

  const controle = new AbortController();
  d.vivas.add(controle);
  const prazo = setTimeout(() => controle.abort("prazo"), Math.max(0, (d.prazoMs ?? PRAZO_MS) - (d.agora() - chegada)));

  let saida: ReadableStreamDefaultController<Uint8Array> | null = null;
  const bytes = new TextEncoder();
  const mandar = (s: string) => {
    try {
      saida?.enqueue(bytes.encode(s));
    } catch {
      saida = null; // a tela saiu: o trabalho segue sem ela
    }
  };
  const evento = (nome: string, dado: unknown) => mandar(`event: ${nome}\ndata: ${JSON.stringify(dado)}\n\n`);
  const pulso = setInterval(() => mandar(": pulso\n\n"), d.pulsoMs ?? PULSO_MS);

  async function trabalhar(): Promise<void> {
    evento("inicio", ids);
    let fim: Fim;
    try {
      const h = (await rpc("cockpit", "ler_historico_do_chat", { p_pergunta: aberta.pergunta }, controle.signal)) as
        { historico: { mensagens: { pergunta: string; resposta: string }[]; omitidas: number }; pessoas: unknown }[];
      if (h.length !== 1) throw new Error("histórico não veio");
      fim = await responder(
        {
          pergunta, contexto: contexto(d.agora(), h[0].historico.omitidas), historico: h[0].historico.mensagens,
          pessoasDoHistorico: idsDePessoas(h[0].pessoas), reservaUsd: aberta.reserva, perguntaId: aberta.pergunta,
        },
        {
          modelo: d.modelo, rpc, agora: d.agora, hubspot: d.hubspot ?? null,
          aoTexto: (t) => evento("texto", { texto: t }),
          aoFerramenta: (nome) => evento("ferramenta", { nome }),
        },
        controle.signal,
      );
    } catch {
      // só o histórico chega aqui: o laço não lança, então nada foi cobrado
      fim = { tipo: "falha", ...contaZero("sem_historico") };
    }
    const resposta = await fechar(fim);
    if (fim.tipo === "falha") evento("erro", { erro: AVISOS[fim.parada] ?? AVISO_GERAL, motivo: fim.parada });
    else if (resposta === null) evento("erro", { erro: "A resposta saiu, mas não foi salva no histórico.", motivo: "erro_ao_gravar" });
    else evento("fim", { resposta });
  }

  const fluxo = new ReadableStream<Uint8Array>({
    start(c) {
      saida = c;
      d.segundoPlano(
        trabalhar().finally(() => {
          clearTimeout(prazo);
          clearInterval(pulso);
          d.vivas.delete(controle);
          try {
            saida?.close();
          } catch { /* a tela já tinha saído */ }
        }),
      );
    },
    cancel() {
      saida = null; // a tela fechou: o trabalho segue
    },
  });
  return new Response(fluxo, {
    status: 200,
    headers: { "content-type": "text/event-stream; charset=utf-8", "cache-control": "no-store", "x-accel-buffering": "no", ...cors(req) },
  });
}
