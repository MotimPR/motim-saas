import { createClient } from "@supabase/supabase-js";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { FormatoInvalido, lerConversas, lerMensagens, perguntar } from "./cockpit/chat";
import { CONVERSAS_DEMO, MENSAGENS_DEMO } from "./demo/cockpit";

// A fonte real do chat (MOT-552) com o supabase-js de verdade: só a rede é falsa. É aqui que se vê o que sai do navegador
// e que o text/event-stream chega sem ser lido inteiro antes.

const rede = vi.hoisted(() => ({ pedidos: [] as Request[], responder: (() => new Response()) as (r: Request) => Response | Promise<Response> }));

vi.mock("./supabase", () => {
  const sessao = {
    access_token: "login-do-membro",
    refresh_token: "r",
    token_type: "bearer",
    expires_in: 3600,
    expires_at: Math.floor(Date.now() / 1000) + 3600,
    user: { id: "00000000-0000-4000-8000-000000000001" },
  };
  const cliente = createClient("https://exemplo.invalid", "chave-publica", {
    auth: { persistSession: true, autoRefreshToken: false, storage: { getItem: () => JSON.stringify(sessao), setItem() {}, removeItem() {} } },
    global: {
      fetch: async (url, op) => {
        const r = new Request(url, op);
        rede.pedidos.push(r);
        return rede.responder(r);
      },
    },
  });
  return { supabase: () => cliente };
});

const { ErroDeLeitura, fonteSupabase } = await import("./fonte");
const chat = fonteSupabase.chat!;
const json = (corpo: unknown, status = 200) => new Response(JSON.stringify(corpo), { status, headers: { "content-type": "application/json; charset=utf-8" } });
const sinal = () => new AbortController().signal;

beforeEach(() => void (rede.pedidos = []));

describe("a pergunta", () => {
  it("vai com o login do membro, só com o texto na primeira e com a conversa nas seguintes, e nada no endereço", async () => {
    rede.responder = () => json({ erro: "x" }, 503);
    await chat.perguntar("quem está atrasado?", null, sinal());
    await chat.perguntar("e hoje?", 7, sinal());
    const [a, b] = rede.pedidos;
    expect([a!.method, a!.url]).toEqual(["POST", "https://exemplo.invalid/functions/v1/cockpit-chat"]);
    expect(a!.headers.get("authorization")).toBe("Bearer login-do-membro");
    expect(await a!.json()).toEqual({ texto: "quem está atrasado?" });
    expect(await b!.json()).toEqual({ texto: "e hoje?", conversa: 7 });
  });

  it("o fluxo chega aos poucos, antes de a função terminar", async () => {
    let c!: ReadableStreamDefaultController<Uint8Array>;
    rede.responder = () => new Response(new ReadableStream({ start: (x) => void (c = x) }), { headers: { "content-type": "text/event-stream; charset=utf-8" } });
    const vistos: string[] = [];
    const d = perguntar(chat, "oi", null, (e) => vistos.push(e.tipo), sinal());
    await vi.waitFor(() => expect(c).toBeTruthy());
    c.enqueue(new TextEncoder().encode('event: inicio\ndata: {"conversa":1,"pergunta":2}\n\n'));
    await vi.waitFor(() => expect(vistos).toEqual(["inicio"]));
    c.enqueue(new TextEncoder().encode('event: fim\ndata: {"resposta":3}\n\n'));
    expect(await d).toEqual({ tipo: "fim" });
  });

  it("a recusa traz o status e o corpo; a rede que falha (ou a função sem CORS) é sem conexão", async () => {
    rede.responder = () => json({ erro: "limite", limite_usd: 2 }, 429);
    expect(await chat.perguntar("oi", null, sinal())).toEqual({ tipo: "recusa", status: 429, corpo: { erro: "limite", limite_usd: 2 } });
    rede.responder = () => new Response("<html>", { status: 502 });
    expect(await chat.perguntar("oi", null, sinal())).toEqual({ tipo: "recusa", status: 502, corpo: null });
    rede.responder = () => Promise.reject(new TypeError("Failed to fetch"));
    expect(await chat.perguntar("oi", null, sinal())).toEqual({ tipo: "sem_conexao" });
  });
});

describe("o histórico", () => {
  it("pede só as colunas que a tela mostra, 30 por vez, da mais nova para a mais antiga", async () => {
    rede.responder = () => json(CONVERSAS_DEMO);
    expect(lerConversas(await chat.listarConversas(null))).toHaveLength(3);
    await chat.listarConversas(71);
    const [a, b] = rede.pedidos.map((r) => new URL(r.url));
    expect(rede.pedidos[0]!.method).toBe("GET");
    expect(rede.pedidos[0]!.headers.get("accept-profile")).toBe("saas");
    expect(a!.pathname).toBe("/rest/v1/chat_conversas");
    expect(Object.fromEntries(a!.searchParams)).toEqual({
      select: "id,criada_por,criada_em,titulo,chat_mensagens(autor_email)",
      order: "id.desc",
      limit: "30",
      "chat_mensagens.order": "id.asc",
      "chat_mensagens.limit": "1",
    });
    expect(b!.searchParams.get("id")).toBe("lt.71");
  });

  it("a conversa vem inteira e na ordem, com a situação de cada pergunta", async () => {
    rede.responder = (r) => json(new URL(r.url).searchParams.get("offset") === "0" ? MENSAGENS_DEMO[3] : []);
    expect(lerMensagens(await chat.listarMensagens(3)).map((m) => m.situacao)).toEqual(["respondida", null, "falhou"]);
    const u = new URL(rede.pedidos[0]!.url);
    expect(u.pathname).toBe("/rest/v1/chat_mensagens");
    expect([u.searchParams.get("conversa_id"), u.searchParams.get("order")]).toEqual(["eq.3", "id.asc"]);
  });

  it("o erro do banco leva o código até a tela, e resposta que não é lista é recusada", async () => {
    rede.responder = () => json({ code: "PGRST205", message: "ausente" }, 404);
    await expect(chat.listarConversas(null)).rejects.toMatchObject({ codigo: "PGRST205" });
    await expect(chat.listarMensagens(1)).rejects.toBeInstanceOf(ErroDeLeitura);
    rede.responder = () => json({});
    expect(() => lerConversas({})).toThrow(FormatoInvalido);
  });

  it("minhaConta é o id do login", async () => {
    expect(await chat.minhaConta()).toBe("00000000-0000-4000-8000-000000000001");
  });
});
