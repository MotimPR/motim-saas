import { describe, expect, it, vi } from "vitest";

// A fonte real do Cockpit (MOT-455) leva o código do PostgREST até a tela. Sem ele, o app publicado antes da migração
// mostraria "tente de novo" para sempre. Os códigos foram medidos em produção em 17/12/2026: PGRST106 com o esquema
// cockpit fora dos "Exposed schemas" e PGRST202 com função que não existe.

const resposta = vi.hoisted(() => ({ atual: { data: null as unknown, error: null as unknown } }));

vi.mock("./supabase", () => ({
  supabase: () => ({
    schema: () => ({ rpc: async () => resposta.atual }),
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
