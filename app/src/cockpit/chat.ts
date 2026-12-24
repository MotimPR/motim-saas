// O chat do Cockpit (MOT-552), sem tela: o contrato da Edge Function cockpit-chat (supabase/functions/cockpit-chat/
// atender.ts) e o formato das tabelas do histórico (migração saas_chat_1). A pergunta e a resposta são texto e só texto:
// nada daqui vai para o console, para o endereço da página nem para o armazenamento do navegador.
//
// A função segue com a pergunta mesmo se a tela sair. Por isso, conexão que cai no meio não é "a pergunta falhou": a
// resposta pode aparecer no histórico.

export type Evento =
  | { tipo: "inicio"; conversa: number; pergunta: number }
  | { tipo: "texto"; texto: string }
  | { tipo: "ferramenta"; nome: string }
  | { tipo: "fim" }
  | { tipo: "erro"; erro: string | null };

// O que a chamada devolveu: o fluxo aberto, a recusa com o corpo em JSON, ou nada (rede, ou função não publicada, que
// responde sem os cabeçalhos de CORS e o navegador esconde).
export type Volta =
  | { tipo: "fluxo"; corpo: ReadableStream<Uint8Array> }
  | { tipo: "recusa"; status: number; corpo: unknown }
  | { tipo: "sem_conexao" };

export type Desfecho =
  | { tipo: "fim" }
  | { tipo: "erro"; erro: string | null } // a função avisou que não respondeu
  | { tipo: "queda" } // o fluxo abriu e parou sem fim nem erro
  | { tipo: "recusa"; status: number; erro: string | null }
  | { tipo: "sem_conexao" }
  | { tipo: "largada" }; // quem pergunta saiu da conversa

export interface FonteDoChat {
  perguntar(texto: string, conversa: number | null, sinal: AbortSignal): Promise<Volta>;
  // As conversas do time, da mais nova para a mais antiga, antes do id dado. O formato se confere em lerConversas.
  listarConversas(antesDe: number | null): Promise<unknown>;
  // As mensagens de uma conversa, na ordem. O formato se confere em lerMensagens.
  listarMensagens(conversa: number): Promise<unknown>;
  // O id da conta logada, para saber que conversa ela pode continuar. Quem decide é a função (403).
  minhaConta(): Promise<string | null>;
}

export class FormatoInvalido extends Error {}

export const TETO_PERGUNTA = 4000; // caracteres, como o banco conta (saas.chat_abrir_pergunta)
export const CONVERSAS_POR_VEZ = 30;
// A função manda um pulso a cada 15 s. Três pulsos perdidos: a conexão morreu sem avisar.
export const SILENCIO_MS = 45_000;
// A função fecha toda pergunta em até 144 s (atender.ts). Aberta há mais que isto, ninguém mais vai responder.
export const PRAZO_DA_RESPOSTA_MS = 150_000;

const eObjeto = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const eId = (v: unknown): v is number => typeof v === "number" && Number.isSafeInteger(v) && v > 0;
const eTexto = (v: unknown): v is string => typeof v === "string";
const eInstante = (v: unknown): v is string => eTexto(v) && !Number.isNaN(Date.parse(v));

function exigir(ok: boolean, onde: string): void {
  if (!ok) throw new FormatoInvalido(`${onde} fora do formato`);
}

// Tamanho como o Postgres conta: por caractere, não por unidade do JavaScript (um emoji é 1, não 2).
export const tamanho = (texto: string): number => [...texto.trim()].length;

const avisoDaFuncao = (v: unknown): string | null => (eTexto(v) && v.trim() ? v.trim().slice(0, 500) : null);

function evento(bloco: string): Evento | null {
  let nome = "";
  const dados: string[] = [];
  for (const linha of bloco.split(/\r?\n/)) {
    if (linha.startsWith("event:")) nome = linha.slice(6).trim();
    else if (linha.startsWith("data:")) dados.push(linha.slice(5).replace(/^ /, ""));
  }
  if (!["inicio", "texto", "ferramenta", "fim", "erro"].includes(nome)) return null; // pulso, ou evento que a tela não conhece
  let d: unknown;
  try {
    d = JSON.parse(dados.join("\n"));
  } catch {
    d = null;
  }
  exigir(eObjeto(d), nome);
  const x = d as Record<string, unknown>;
  if (nome === "inicio") {
    exigir(eId(x.conversa) && eId(x.pergunta), nome);
    return { tipo: "inicio", conversa: x.conversa as number, pergunta: x.pergunta as number };
  }
  if (nome === "texto") {
    exigir(eTexto(x.texto), nome);
    return { tipo: "texto", texto: x.texto as string };
  }
  if (nome === "ferramenta") {
    exigir(eTexto(x.nome), nome);
    return { tipo: "ferramenta", nome: x.nome as string };
  }
  return nome === "fim" ? { tipo: "fim" } : { tipo: "erro", erro: avisoDaFuncao(x.erro) };
}

// Junta os pedaços da rede e entrega só os eventos completos. O corte pode cair em qualquer byte, até no meio de um "ã".
// Um por vez: se um vier fora do formato, os que chegaram antes dele, no mesmo pedaço, já foram entregues.
export function leitorDeEventos(): (pedaco: Uint8Array) => Generator<Evento, void> {
  const decodificador = new TextDecoder();
  let resto = "";
  return function* (pedaco) {
    resto += decodificador.decode(pedaco, { stream: true });
    const blocos = resto.split(/\r?\n\r?\n/);
    resto = blocos.pop()!;
    for (const bloco of blocos) {
      const e = evento(bloco);
      if (e) yield e;
    }
  };
}

// Uma pergunta, do envio ao desfecho. Nunca lança. aoEvento recebe inicio, texto e ferramenta, na ordem.
export async function perguntar(
  fonte: FonteDoChat,
  texto: string,
  conversa: number | null,
  aoEvento: (e: Evento) => void,
  sinal: AbortSignal,
  silencioMs = SILENCIO_MS,
): Promise<Desfecho> {
  const controle = new AbortController();
  let desistir!: () => void;
  const desistencia = new Promise<never>((_, nao) => (desistir = () => nao(new Error("parou"))));
  desistencia.catch(() => {});
  const parar = () => {
    controle.abort();
    desistir();
  };
  let relogio: ReturnType<typeof setTimeout> | undefined;
  const esperar = <T,>(p: Promise<T>): Promise<T> => {
    clearTimeout(relogio);
    relogio = setTimeout(parar, silencioMs);
    return Promise.race([p, desistencia]);
  };
  sinal.addEventListener("abort", parar);
  let leitor: ReadableStreamDefaultReader<Uint8Array> | undefined;
  try {
    if (sinal.aborted) return { tipo: "largada" };
    const volta = await esperar(fonte.perguntar(texto, conversa, controle.signal));
    if (volta.tipo === "recusa") {
      return { tipo: "recusa", status: volta.status, erro: eObjeto(volta.corpo) ? avisoDaFuncao(volta.corpo.erro) : null };
    }
    if (volta.tipo === "sem_conexao") return { tipo: sinal.aborted ? "largada" : "sem_conexao" };
    leitor = volta.corpo.getReader();
    const ler = leitorDeEventos();
    for (;;) {
      const { done, value } = await esperar(leitor.read());
      if (done) return { tipo: "queda" };
      for (const e of ler(value)) {
        if (sinal.aborted) return { tipo: "largada" };
        if (e.tipo === "fim") return { tipo: "fim" };
        if (e.tipo === "erro") return { tipo: "erro", erro: e.erro };
        aoEvento(e);
      }
    }
  } catch {
    if (sinal.aborted) return { tipo: "largada" };
    return { tipo: leitor ? "queda" : "sem_conexao" };
  } finally {
    clearTimeout(relogio);
    sinal.removeEventListener("abort", parar);
    leitor?.cancel().catch(() => {});
  }
}

// ---- histórico ------------------------------------------------------------------------------------------------------

export interface Conversa {
  id: number;
  criada_por: string;
  criada_em: string;
  titulo: string;
  autor: string | null; // o e-mail de trabalho de quem começou
}

export interface Mensagem {
  id: number;
  papel: "pergunta" | "resposta";
  pergunta_id: number | null;
  autor: string | null;
  texto: string;
  criada_em: string;
  mascarada: boolean;
  situacao: string | null; // de saas.chat_uso, só na pergunta: aberta, respondida ou falhou
}

export function lerConversas(bruto: unknown): Conversa[] {
  exigir(Array.isArray(bruto), "conversas");
  return (bruto as unknown[]).map((v, i) => {
    exigir(eObjeto(v), `conversas[${i}]`);
    const x = v as Record<string, unknown>;
    exigir(eId(x.id) && eTexto(x.criada_por) && eInstante(x.criada_em) && eTexto(x.titulo) && Array.isArray(x.chat_mensagens), `conversas[${i}]`);
    const primeira = (x.chat_mensagens as unknown[])[0];
    return {
      id: x.id as number,
      criada_por: x.criada_por as string,
      criada_em: x.criada_em as string,
      titulo: x.titulo as string,
      autor: eObjeto(primeira) && eTexto(primeira.autor_email) ? primeira.autor_email : null,
    };
  });
}

export function lerMensagens(bruto: unknown): Mensagem[] {
  exigir(Array.isArray(bruto), "mensagens");
  return (bruto as unknown[]).map((v, i) => {
    const onde = `mensagens[${i}]`;
    exigir(eObjeto(v), onde);
    const x = v as Record<string, unknown>;
    exigir(eId(x.id) && eTexto(x.texto) && eInstante(x.criada_em), onde);
    exigir(x.papel === "pergunta" ? x.pergunta_id === null : x.papel === "resposta" && eId(x.pergunta_id), `${onde}: papel`);
    exigir(x.mascarada_em === null || eInstante(x.mascarada_em), `${onde}: mascarada_em`);
    return {
      id: x.id as number,
      papel: x.papel as Mensagem["papel"],
      pergunta_id: x.pergunta_id as number | null,
      autor: eTexto(x.autor_email) ? x.autor_email : null,
      texto: x.texto as string,
      criada_em: x.criada_em as string,
      mascarada: x.mascarada_em !== null,
      situacao: eObjeto(x.chat_uso) && eTexto(x.chat_uso.situacao) ? x.chat_uso.situacao : null,
    };
  });
}

export interface Troca {
  chave: string;
  autor: string | null;
  quando: string | null;
  pergunta: { texto: string; mascarada: boolean };
  resposta: { texto: string; mascarada: boolean } | null;
  // escrevendo: chegando nesta tela; andando: a função ainda trabalha, sem esta tela; parada: não vai haver resposta.
  situacao: "escrevendo" | "pronta" | "andando" | "parada";
}

export function trocasDe(mensagens: Mensagem[], agora: number): Troca[] {
  const respostas = new Map(mensagens.filter((m) => m.papel === "resposta").map((m) => [m.pergunta_id, m]));
  return mensagens
    .filter((m) => m.papel === "pergunta")
    .map((p) => {
      const r = respostas.get(p.id);
      const andando = p.situacao === "aberta" && agora - Date.parse(p.criada_em) < PRAZO_DA_RESPOSTA_MS;
      return {
        chave: String(p.id),
        autor: p.autor,
        quando: p.criada_em,
        pergunta: { texto: p.texto, mascarada: p.mascarada },
        resposta: r ? { texto: r.texto, mascarada: r.mascarada } : null,
        situacao: r ? "pronta" : andando ? "andando" : "parada",
      };
    });
}

// ---- datas, sempre no horário de São Paulo --------------------------------------------------------------------------

const FUSO = "America/Sao_Paulo";
const DIA = new Intl.DateTimeFormat("en-CA", { timeZone: FUSO, year: "numeric", month: "2-digit", day: "2-digit" });
const QUANDO = new Intl.DateTimeFormat("pt-BR", { timeZone: FUSO, day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit" });

// O dia do limite: ele volta à meia-noite de São Paulo.
export const diaDeHoje = (agora: number): string => DIA.format(agora);
export const quandoFoi = (instante: string): string => QUANDO.format(Date.parse(instante)).replace(",", "");
