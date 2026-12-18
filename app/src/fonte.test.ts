import { describe, expect, it, vi } from "vitest";

// A fonte real do Cockpit (MOT-455) leva o código do PostgREST até a tela. Sem ele, o app publicado antes da migração
// mostraria "tente de novo" para sempre. Os códigos foram medidos em produção em 17/12/2026: PGRST106 com o esquema
// cockpit fora dos "Exposed schemas" e PGRST202 com função que não existe.

const resposta = vi.hoisted(() => ({
  atual: { data: null as unknown, error: null as unknown },
  chamadas: [] as unknown[][],
  // Para os Links de PR (MOT-468): o servidor falso, com as linhas e o teto de linhas por resposta (o max_rows).
  linhas: [] as unknown[],
  maxRows: 1000,
  pedidos: [] as Array<[number, number]>,
}));

vi.mock("./supabase", () => ({
  supabase: () => ({
    schema: (esquema: string) => ({
      rpc: (funcao: string, args: unknown) => {
        resposta.chamadas.push([esquema, funcao, args]);
        return Object.assign(Promise.resolve(resposta.atual), {
          range: async (de: number, ate: number) => {
            resposta.pedidos.push([de, ate]);
            const fim = Math.min(ate + 1, de + resposta.maxRows);
            return { data: resposta.linhas.slice(de, fim), error: null };
          },
        });
      },
    }),
  }),
}));

const { ErroDeLeitura, fonteSupabase, lerEmPaginas, TETO_DE_PAGINAS } = await import("./fonte");

const materias = (n: number) => Array.from({ length: n }, (_, i) => ({ id: i + 1 }));

describe("Links de PR: a leitura não para no teto de linhas da API (MOT-468)", () => {
  it("com 2500 matérias e teto de 1000, chegam as 2500, na ordem, sem repetir", async () => {
    resposta.linhas = materias(2500);
    resposta.maxRows = 1000;
    resposta.pedidos = [];
    const lidas = await fonteSupabase.listarMaterias("motim");
    expect(lidas.map((m) => m.id)).toEqual(materias(2500).map((m) => m.id));
    expect(resposta.pedidos).toEqual([
      [0, 999],
      [1000, 1999],
      [2000, 2999],
      [2500, 3499],
    ]);
  });

  it("com teto do projeto menor que a página (300), nenhuma linha se perde", async () => {
    resposta.linhas = materias(1001);
    resposta.maxRows = 300;
    resposta.pedidos = [];
    const lidas = await fonteSupabase.listarMaterias("motim");
    expect(lidas.map((m) => m.id)).toEqual(materias(1001).map((m) => m.id));
    expect(resposta.pedidos[1]).toEqual([300, 1299]);
  });

  it("exatamente no teto (1000) e cadastro vazio", async () => {
    resposta.maxRows = 1000;
    resposta.linhas = materias(1000);
    expect(await fonteSupabase.listarMaterias("motim")).toHaveLength(1000);
    resposta.linhas = [];
    expect(await fonteSupabase.listarMaterias("motim")).toEqual([]);
  });

  it("erro numa página do meio vira erro de leitura, não lista pela metade", async () => {
    let n = 0;
    const erro = await lerEmPaginas("teste", async () =>
      ++n === 2 ? { data: null, error: { message: "caiu" } } : { data: materias(1000), error: null },
    ).catch((e: unknown) => e);
    expect(erro).toBeInstanceOf(ErroDeLeitura);
  });

  it("resposta que não é lista vira erro de leitura", async () => {
    const erro = await lerEmPaginas("teste", async () => ({ data: { x: 1 }, error: null })).catch((e: unknown) => e);
    expect(erro).toBeInstanceOf(ErroDeLeitura);
  });

  it("servidor que ignora o intervalo não gira para sempre: estoura o teto de páginas com erro", async () => {
    let n = 0;
    const erro = await lerEmPaginas("teste", async () => {
      n++;
      return { data: materias(5), error: null };
    }).catch((e: unknown) => e);
    expect(erro).toBeInstanceOf(ErroDeLeitura);
    expect(n).toBe(TETO_DE_PAGINAS);
  });
});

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

// Relacionamentos (MOT-496) seguem o mesmo caminho: o código do PostgREST chega à tela, que mostra "não liberado".
describe("fonteSupabase.lerRelacionamentos", () => {
  it.each(["PGRST106", "PGRST202"])("o erro %s chega com o código", async (codigo) => {
    resposta.atual = { data: null, error: { message: "ausente", code: codigo } };
    const erro = await fonteSupabase.lerRelacionamentos(null).catch((e: unknown) => e);
    expect(erro).toBeInstanceOf(ErroDeLeitura);
    expect((erro as InstanceType<typeof ErroDeLeitura>).codigo).toBe(codigo);
  });

  it("chama cockpit.ler_relacionamentos com o dia; a linha vem como o JSON; sem linha, null", async () => {
    resposta.chamadas.length = 0;
    resposta.atual = { data: [{ relacionamentos: { versao: "cockpit_3" } }], error: null };
    expect(await fonteSupabase.lerRelacionamentos("2026-12-15")).toEqual({ versao: "cockpit_3" });
    expect(resposta.chamadas).toEqual([["cockpit", "ler_relacionamentos", { p_dia: "2026-12-15" }]]);
    resposta.atual = { data: [], error: null };
    expect(await fonteSupabase.lerRelacionamentos(null)).toBeNull();
  });

  it("resposta que não é lista vira erro de leitura", async () => {
    resposta.atual = { data: { relacionamentos: {} }, error: null };
    expect(await fonteSupabase.lerRelacionamentos(null).catch((e: unknown) => e)).toBeInstanceOf(ErroDeLeitura);
  });
});
