// O laço da pergunta (MOT-542): modelo, ferramentas, modelo, até a resposta. No máximo 6 chamadas ao modelo, e nenhuma
// começa se o custo dela puder passar da reserva da pergunta. A última chamada possível vai sem ferramenta, para sempre
// haver uma resposta. O modelo entra por parâmetro: os testes usam um simulado.

import type { Rpc } from "./banco.ts";
import { custo, custoDaEntrada, MODELO, PRECO, somar, tokensDe, type Uso, USO_ZERO } from "./custo.ts";
import { executar, type Extra, FERRAMENTAS, nomeParaRegistro, TETO_RESULTADO } from "./ferramentas.ts";
import { comCota, type Hubspot } from "./hubspot.ts";
import { INSTRUCOES } from "./instrucoes.ts";

export const TETO_RODADAS = 6;
export const TETO_SAIDA = 8000; // por chamada, com o raciocínio
const MINIMO_SAIDA = 1024; // com menos que isto a resposta sairia cortada
const PARA_FECHAR_USD = 0.07; // o que uma rodada com ferramenta deixa guardado: o resultado dela (até 0,05) e a resposta
export const TETO_FERRAMENTAS_POR_RODADA = 8; // 6 x 8 cabe nas 100 que o banco aceita
export const TETO_RESPOSTA = 200_000;
export const TETO_PESSOAS = 5000;
export const AVISO_CORTE = "\n\n[A resposta parou no limite de tamanho. Peça para continuar.]";

// deno-lint-ignore no-explicit-any
export type Bloco = { type: string; [k: string]: any };
export type Mensagem = { role: "user" | "assistant"; content: string | Bloco[] };
export type Pedido = { mensagens: Mensagem[]; comFerramentas: boolean; maxTokens: number };
export type Volta = { conteudo: Bloco[]; parada: string; uso: Uso; modelo: string };
export type Modelo = (p: Pedido, aoTexto: (t: string) => void, sinal: AbortSignal) => Promise<Volta>;

// A chamada que não terminou. cobrada: falso só quando a API recusou o pedido antes de começar. uso: o que ela chegou a
// informar; a saída de um fluxo cortado não é conhecida, então entra pelo teto da chamada.
export class FalhaModelo extends Error {
  constructor(readonly motivo: string, readonly cobrada: boolean, readonly uso: Uso | null = null) {
    super(motivo);
  }
}

export type Ferramenta = { nome: string; duracao_ms: number; ok: boolean };
export type Conta = { uso: Uso; custo: number; modelo: string | null; parada: string; ferramentas: Ferramenta[]; pessoas: number[]; rodadas: number };
export type Fim = ({ tipo: "resposta"; texto: string } | { tipo: "falha" }) & Conta;

export type Entrada = {
  pergunta: string;
  contexto: string;
  historico: { pergunta: string; resposta: string }[];
  pessoasDoHistorico: number[];
  reservaUsd: number;
  perguntaId?: number; // a pergunta aberta: a conferência dos contatos do HubSpot no banco exige (MOT-563)
};

export async function responder(
  e: Entrada,
  d: { modelo: Modelo; rpc: Rpc; aoTexto: (t: string) => void; aoFerramenta: (nome: string) => void; agora: () => number; hubspot?: Hubspot | null },
  sinal: AbortSignal,
): Promise<Fim> {
  const mensagens: Mensagem[] = e.historico.flatMap((h): Mensagem[] => [
    { role: "user", content: h.pergunta },
    { role: "assistant", content: h.resposta },
  ]);
  mensagens.push({ role: "user", content: [{ type: "text", text: e.contexto }, { type: "text", text: e.pergunta }] });

  // o teto de chamadas ao HubSpot e os contatos já lidos lá são da pergunta inteira, não de cada ferramenta
  const extra: Extra = { hubspot: d.hubspot && e.perguntaId !== undefined ? comCota(d.hubspot) : null, pergunta: e.perguntaId ?? 0, agora: d.agora, lidos: new Map() };
  const pessoas = new Set(e.pessoasDoHistorico);
  const ferramentas: Ferramenta[] = [];
  let uso = USO_ZERO;
  let modelo: string | null = null;
  let texto = "";
  let rodadas = 0;
  let entrada = tokensDe(INSTRUCOES.length + JSON.stringify(FERRAMENTAS).length + JSON.stringify(mensagens).length);

  const conta = (parada: string): Conta => ({
    uso, custo: custo(uso), modelo, parada: /^[a-z_]{1,40}$/.test(parada) ? parada : "outra", ferramentas, pessoas: [...pessoas], rodadas,
  });
  const falha = (parada: string): Fim => ({ tipo: "falha", ...conta(parada) });

  if (pessoas.size > TETO_PESSOAS) return falha("pessoas_demais");

  while (rodadas < TETO_RODADAS) {
    if (sinal.aborted) return falha(motivoDe(sinal));
    const folga = e.reservaUsd - custo(uso) - custoDaEntrada(entrada);
    const ultima = rodadas === TETO_RODADAS - 1 || folga < PARA_FECHAR_USD + (2 * MINIMO_SAIDA * PRECO.saida) / 1e6;
    const maxTokens = Math.min(TETO_SAIDA, Math.floor(((ultima ? folga : folga - PARA_FECHAR_USD) * 1e6) / PRECO.saida));
    if (!(maxTokens >= MINIMO_SAIDA)) return falha("teto_de_custo");

    rodadas++;
    let daRodada = "";
    const emitir = (t: string) => {
      if (!t) return;
      if (!daRodada && texto) t = "\n\n" + t;
      daRodada += t;
      d.aoTexto(t);
    };
    let v: Volta;
    try {
      v = await d.modelo({ mensagens, comFerramentas: !ultima, maxTokens }, emitir, sinal);
    } catch (erro) {
      const f = erro instanceof FalhaModelo ? erro : new FalhaModelo("erro_do_modelo", true);
      if (f.cobrada) {
        modelo ??= MODELO;
        uso = somar(uso, { ...(f.uso ?? { ...USO_ZERO, cacheEscrita: entrada }), saida: maxTokens });
      }
      return falha(sinal.aborted ? motivoDe(sinal) : f.motivo);
    }
    uso = somar(uso, v.uso);
    modelo = v.modelo;
    texto += daRodada;
    if (texto.length > TETO_RESPOSTA - AVISO_CORTE.length) return falha("resposta_longa_demais");

    if (v.parada === "end_turn" || v.parada === "stop_sequence" || v.parada === "max_tokens") {
      if (!daRodada.trim()) return falha(v.parada === "max_tokens" ? "max_tokens" : "resposta_vazia");
      if (v.parada === "max_tokens") {
        d.aoTexto(AVISO_CORTE);
        texto += AVISO_CORTE;
      }
      return { tipo: "resposta", texto, ...conta(v.parada) };
    }
    // recusa, contexto cheio ou parada nova: nada do que veio é executado nem gravado como resposta
    if (v.parada !== "tool_use") return falha(v.parada);
    const pedidos = v.conteudo.filter((b) => b.type === "tool_use");
    if (ultima || pedidos.length === 0) return falha("limite_de_rodadas");

    const resultados: Bloco[] = [];
    let resta = TETO_RESULTADO;
    for (const [i, p] of pedidos.entries()) {
      let r;
      if (i >= TETO_FERRAMENTAS_POR_RODADA) {
        r = { texto: '{"erro":"consultas demais de uma vez"}', ok: false, pessoas: [] };
      } else {
        const nome = nomeParaRegistro(String(p.name));
        d.aoFerramenta(nome);
        const inicio = d.agora();
        try {
          r = await executar(String(p.name), p.input, d.rpc, resta, sinal, extra);
        } catch {
          return falha(motivoDe(sinal));
        }
        ferramentas.push({ nome, duracao_ms: Math.max(0, Math.round(d.agora() - inicio)), ok: r.ok });
        resta = Math.max(0, resta - r.texto.length);
        // antes de o resultado entrar na conversa: o que o modelo recebeu tem de estar na lista, mesmo que ele não cite
        for (const id of r.pessoas) pessoas.add(id);
        if (pessoas.size > TETO_PESSOAS) return falha("pessoas_demais");
      }
      resultados.push({ type: "tool_result", tool_use_id: p.id, content: r.texto, is_error: !r.ok });
    }
    // só acrescenta: a API confere que nada antes dos blocos de raciocínio mudou
    mensagens.push({ role: "assistant", content: v.conteudo }, { role: "user", content: resultados });
    entrada = v.uso.entrada + v.uso.cacheLeitura + v.uso.cacheEscrita + v.uso.saida + tokensDe(JSON.stringify(resultados).length);
  }
  return falha("limite_de_rodadas");
}

const motivoDe = (s: AbortSignal): string => (typeof s.reason === "string" ? s.reason : "cancelada");
