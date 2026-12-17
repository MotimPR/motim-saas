import { describe, expect, it, vi } from "vitest";

// A fonte real do Cockpit (MOT-455) leva o código do PostgREST até a tela. Sem ele, o app publicado antes da migração
// mostraria "tente de novo" para sempre. Os códigos foram medidos em produção em 17/12/2026: PGRST106 com o esquema
// cockpit fora dos "Exposed schemas" e PGRST202 com função que não existe.

const resposta = vi.hoisted(() => ({ atual: { data: null as unknown, error: null as unknown }, chamadas: [] as unknown[][] }));

vi.mock("./supabase", () => ({
  supabase: () => ({
    schema: (esquema: string) => ({
      rpc: async (funcao: string, args: unknown) => {
        resposta.chamadas.push([esquema, funcao, args]);
        return resposta.atual;
      },
    }),
  }),
}));

const { ErroDeLeitura, fonteSupabase } = await import("./fonte");

describe("fonteSupabase.lerCockpit", () => {
  it.each(["PGRST106", "PGRST202"])("o erro %s chega com o código", async (codigo) => {
    resposta.atual = { data: null, error: { message: "ausente", code: codigo } };
    const erro = await fonteSupabase.lerCockpit(null).catch((e: unknown) => e);
    expect(erro).toBeInstanceOf(ErroDeLeitura);
    expect((erro as InstanceType<typeof ErroDeLeitura>).codigo).toBe(codigo);
  });

  it("a linha vem como o JSON do painel; sem linha, null", async () => {
    resposta.atual = { data: [{ painel: { versao: "cockpit_1" } }], error: null };
    expect(await fonteSupabase.lerCockpit("2026-12-15")).toEqual({ versao: "cockpit_1" });
    resposta.atual = { data: [], error: null };
    expect(await fonteSupabase.lerCockpit(null)).toBeNull();
  });
});

// A Fila de hoje (MOT-477) segue o mesmo caminho: o código do PostgREST chega à tela, que mostra "não liberado".
describe("fonteSupabase.lerFila", () => {
  it.each(["PGRST106", "PGRST202"])("o erro %s chega com o código", async (codigo) => {
    resposta.atual = { data: null, error: { message: "ausente", code: codigo } };
    const erro = await fonteSupabase.lerFila(null).catch((e: unknown) => e);
    expect(erro).toBeInstanceOf(ErroDeLeitura);
    expect((erro as InstanceType<typeof ErroDeLeitura>).codigo).toBe(codigo);
  });

  it("chama cockpit.ler_fila_do_dia com o dia; a linha vem como o JSON da fila; sem linha, null", async () => {
    resposta.chamadas.length = 0;
    resposta.atual = { data: [{ fila: { versao: "cockpit_2" } }], error: null };
    expect(await fonteSupabase.lerFila("2026-12-15")).toEqual({ versao: "cockpit_2" });
    expect(resposta.chamadas).toEqual([["cockpit", "ler_fila_do_dia", { p_dia: "2026-12-15" }]]);
    resposta.atual = { data: [], error: null };
    expect(await fonteSupabase.lerFila(null)).toBeNull();
  });

  it("resposta que não é lista vira erro de leitura", async () => {
    resposta.atual = { data: { fila: {} }, error: null };
    expect(await fonteSupabase.lerFila(null).catch((e: unknown) => e)).toBeInstanceOf(ErroDeLeitura);
  });
});
