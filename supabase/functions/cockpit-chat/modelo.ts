// A chamada à API da Anthropic, com o SDK oficial (MOT-542). Regras de retenção do MOT-497: só a Messages API, sem Files,
// Batches, threads, MCP, Skills, code execution nem busca na web, e cache de 5 minutos. Sem modelo reserva
// (server-side fallback): a decisão do Felipe é um modelo só, e a recusa vira falha com aviso na tela.

import Anthropic from "@anthropic-ai/sdk";
import { MODELO, type Uso } from "./custo.ts";
import { FERRAMENTAS } from "./ferramentas.ts";
import { INSTRUCOES } from "./instrucoes.ts";
import { type Bloco, FalhaModelo, type Modelo } from "./laco.ts";

type UsoDaApi = {
  input_tokens?: number | null;
  output_tokens?: number | null;
  cache_read_input_tokens?: number | null;
  cache_creation_input_tokens?: number | null;
};

const usoDe = (u: UsoDaApi): Uso => ({
  entrada: u.input_tokens ?? 0,
  cacheLeitura: u.cache_read_input_tokens ?? 0,
  cacheEscrita: u.cache_creation_input_tokens ?? 0,
  saida: u.output_tokens ?? 0,
});

export function modeloAnthropic(chaveDaApi: string, baseURL?: string): Modelo {
  // o SDK tenta de novo sozinho (2 vezes) o 429, o 5xx e a conexão que nem abriu; nunca o fluxo que já começou
  const cliente = new Anthropic({ apiKey: chaveDaApi, ...(baseURL ? { baseURL } : {}), maxRetries: 2, logLevel: "off" });
  return async (p, aoTexto, sinal) => {
    let comecou: Uso | null = null;
    try {
      const fluxo = cliente.messages.stream({
        model: MODELO,
        max_tokens: p.maxTokens,
        thinking: { type: "adaptive" },
        output_config: { effort: "low" },
        cache_control: { type: "ephemeral" },
        system: [{ type: "text", text: INSTRUCOES, cache_control: { type: "ephemeral" } }],
        // as ferramentas vão sempre, iguais: tirá-las mudaria o começo do pedido. Na última chamada elas ficam proibidas
        tools: FERRAMENTAS as unknown as Anthropic.Tool[],
        tool_choice: { type: p.comFerramentas ? "auto" : "none" },
        messages: p.mensagens as Anthropic.MessageParam[],
      }, { signal: sinal });
      for await (const ev of fluxo) {
        if (ev.type === "message_start") comecou = usoDe(ev.message.usage);
        else if (ev.type === "content_block_delta" && ev.delta.type === "text_delta") aoTexto(ev.delta.text);
      }
      const m = await fluxo.finalMessage();
      return { conteudo: m.content as unknown as Bloco[], parada: String(m.stop_reason), uso: usoDe(m.usage), modelo: m.model };
    } catch (e) {
      // com status HTTP e sem começo, a API recusou o pedido e não cobra. Sem status (rede, prazo), não dá para saber
      const status = e instanceof Anthropic.APIError ? (e as { status?: unknown }).status : undefined;
      console.error(JSON.stringify({ modelo: "falhou", status: status ?? null, comecou: comecou !== null }));
      if (!comecou && typeof status === "number") {
        throw new FalhaModelo(status === 429 || status === 529 ? "modelo_ocupado" : "erro_do_modelo", false);
      }
      throw new FalhaModelo("erro_do_modelo", true, comecou);
    }
  };
}
