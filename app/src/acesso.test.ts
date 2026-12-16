import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { Estado } from "./acesso";

// acessoSupabase com o cliente do Supabase simulado: o que entra é o evento do Auth e a resposta de saas.e_membro().

type Resposta = { data: unknown; error: unknown };
const simulado = vi.hoisted(() => ({
  aoMudar: undefined as undefined | ((evento: string, sessao: unknown) => void),
  respostas: [] as { data: unknown; error: unknown }[],
  chamadasEMembro: 0,
  saidas: [] as unknown[],
}));

vi.mock("./supabase", () => ({
  supabase: () => ({
    auth: {
      onAuthStateChange(cb: (evento: string, sessao: unknown) => void) {
        simulado.aoMudar = cb;
        return { data: { subscription: { unsubscribe() {} } } };
      },
      async signOut(opcoes: unknown) {
        simulado.saidas.push(opcoes);
        return { error: null };
      },
      async signInWithOAuth() {
        return { error: null };
      },
    },
    schema: () => ({
      async rpc() {
        simulado.chamadasEMembro++;
        return simulado.respostas.shift() ?? { data: true, error: null };
      },
    }),
  }),
}));

const { acessoSupabase } = await import("./acesso");

function sessao(token: string) {
  return { access_token: token, user: { email: "pessoa@motim.cc", user_metadata: { full_name: "Pessoa do time" } } };
}

beforeEach(() => {
  vi.useFakeTimers();
  simulado.respostas = [];
  simulado.chamadasEMembro = 0;
  simulado.saidas = [];
  window.history.replaceState(null, "", "/");
});
afterEach(() => vi.useRealTimers());

async function rodar(ms = 0) {
  await vi.advanceTimersByTimeAsync(ms);
}

describe("acessoSupabase", () => {
  it("Sair apaga a sessão desta aba sem depender da rede (scope local)", async () => {
    await acessoSupabase.sair();
    expect(simulado.saidas).toEqual([{ scope: "local" }]);
  });

  it("membro segue membro num erro de rede na renovação do token, e o app tenta de novo em silêncio", async () => {
    const estados: Estado[] = [];
    const parar = acessoSupabase.observar((e) => estados.push(e));
    simulado.aoMudar!("SIGNED_IN", sessao("t1"));
    await rodar();
    expect(estados.map((e) => e.tipo)).toEqual(["membro"]);

    const falha: Resposta = { data: null, error: { message: "rede" } };
    simulado.respostas = [falha, falha];
    simulado.aoMudar!("TOKEN_REFRESHED", sessao("t2"));
    await rodar();
    await rodar(15000);
    expect(estados.map((e) => e.tipo)).toEqual(["membro"]);
    await rodar(30000);
    expect(simulado.chamadasEMembro).toBe(4);
    expect(estados.map((e) => e.tipo)).toEqual(["membro", "membro"]);
    parar();
  });

  it("acesso tirado (o banco diz que não é membro) troca a tela na hora", async () => {
    const estados: Estado[] = [];
    const parar = acessoSupabase.observar((e) => estados.push(e));
    simulado.aoMudar!("SIGNED_IN", sessao("t1"));
    await rodar();
    simulado.respostas = [{ data: false, error: null }];
    simulado.aoMudar!("TOKEN_REFRESHED", sessao("t2"));
    await rodar();
    expect(estados.map((e) => e.tipo)).toEqual(["membro", "sem-acesso"]);
    parar();
  });

  it("erro na primeira conferência (sem estado anterior de membro) vai para a tela de erro", async () => {
    const estados: Estado[] = [];
    const parar = acessoSupabase.observar((e) => estados.push(e));
    simulado.respostas = [{ data: null, error: { message: "rede" } }];
    simulado.aoMudar!("SIGNED_IN", sessao("t1"));
    await rodar();
    expect(estados.map((e) => e.tipo)).toEqual(["erro"]);
    parar();
  });

  it("login que não terminou: a tela Entrar traz o motivo do retorno, como texto", async () => {
    window.history.replaceState(null, "", "/?error=access_denied&error_description=Conta+n%C3%A3o+permitida");
    const estados: Estado[] = [];
    const parar = acessoSupabase.observar((e) => estados.push(e));
    simulado.aoMudar!("INITIAL_SESSION", null);
    await rodar();
    expect(estados).toEqual([{ tipo: "entrar", erro: "O login não terminou: Conta não permitida" }]);
    parar();
  });
});
