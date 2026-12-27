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
  erroDaPagina: null as unknown,
  soNaFuncao: null as string | null, // o erro da página só nesta função; nulo, em todas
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
            if (resposta.erroDaPagina && (resposta.soNaFuncao ?? funcao) === funcao) return { data: null, error: resposta.erroDaPagina };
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

describe("audiências dos veículos (MOT-514)", () => {
  it("lê em páginas a função do cliente", async () => {
    resposta.linhas = materias(1001);
    resposta.chamadas = [];
    expect(await fonteSupabase.listarAudiencias("motim")).toHaveLength(1001);
    expect(resposta.chamadas[0]).toEqual(["clipping", "listar_audiencias", { p_marca: "motim" }]);
  });

  it("função que ainda não existe (PGRST202, app publicado antes da migração): lista vazia; outro erro sobe", async () => {
    try {
      resposta.erroDaPagina = { message: "ausente", code: "PGRST202" };
      expect(await fonteSupabase.listarAudiencias("motim")).toEqual([]);
      for (const code of ["42501", "PGRST106"]) {
        resposta.erroDaPagina = { message: "outro erro", code };
        expect(await fonteSupabase.listarAudiencias("motim").catch((e: unknown) => e), code).toBeInstanceOf(ErroDeLeitura);
      }
    } finally {
      resposta.erroDaPagina = null;
    }
  });
});

describe("Links de PR: as metas (MOT-515)", () => {
  it("lê as metas e o histórico do cliente; se um falhar, falha tudo", async () => {
    resposta.linhas = materias(2);
    resposta.chamadas = [];
    expect(await fonteSupabase.lerMetas("motim")).toEqual({ linhas: materias(2), historico: materias(2) });
    const pedidas = resposta.chamadas.map((c) => JSON.stringify(c));
    for (const f of ["listar_metas", "listar_historico_de_metas"]) expect(pedidas).toContain(JSON.stringify(["clipping", f, { p_marca: "motim" }]));
    try {
      resposta.erroDaPagina = { message: "x", code: "42501" };
      resposta.soNaFuncao = "listar_historico_de_metas";
      expect(await fonteSupabase.lerMetas("motim").catch((e: unknown) => e)).toBeInstanceOf(ErroDeLeitura);
    } finally {
      resposta.erroDaPagina = null;
      resposta.soNaFuncao = null;
    }
  });

  it("grava pelas rotas, e só retirar manda o valor nulo", async () => {
    resposta.chamadas = [];
    resposta.atual = { data: 7, error: null };
    expect(await fonteSupabase.definirCiclo("motim", "2026-07-01", "2026-12-31")).toBe(7);
    expect(await fonteSupabase.corrigirCiclo(7, "2026-08-01", "2026-12-31", "m")).toBe(7);
    resposta.atual = { data: null, error: null };
    await fonteSupabase.definirMeta(7, "total", 12, null);
    await fonteSupabase.retirarMeta(7, "total", "m");
    expect(resposta.chamadas).toEqual([
      ["clipping", "definir_ciclo", { p_marca: "motim", p_inicio: "2026-07-01", p_fim: "2026-12-31" }],
      ["clipping", "corrigir_ciclo", { p_id: 7, p_inicio: "2026-08-01", p_fim: "2026-12-31", p_motivo: "m" }],
      ["clipping", "definir_meta", { p_ciclo_id: 7, p_indicador: "total", p_valor: 12, p_motivo: null }],
      ["clipping", "definir_meta", { p_ciclo_id: 7, p_indicador: "total", p_valor: null, p_motivo: "m" }],
    ]);
    resposta.atual = { data: null, error: { message: "x", code: "23505", details: "ciclo 7" } };
    expect(await fonteSupabase.definirMeta(7, "total", 1, null).catch((e: unknown) => e)).toMatchObject({ codigo: "23505", detalhe: "ciclo 7" });
    resposta.atual = { data: null, error: null };
  });
});

describe("Links de PR: o tier efetivo das matérias (MOT-519)", () => {
  it("lê clipping.listar_tiers do cliente, em páginas", async () => {
    resposta.linhas = materias(1001);
    resposta.chamadas = [];
    expect(await fonteSupabase.listarTiers("motim")).toHaveLength(1001);
    expect(resposta.chamadas[0]).toEqual(["clipping", "listar_tiers", { p_marca: "motim" }]);
  });

  it("função que ainda não existe também é erro: a tela diz que não leu, em vez de mostrar sem dado", async () => {
    try {
      for (const code of ["PGRST202", "42501"]) {
        resposta.erroDaPagina = { message: "ausente", code };
        expect(await fonteSupabase.listarTiers("motim").catch((e: unknown) => e), code).toBeInstanceOf(ErroDeLeitura);
      }
    } finally {
      resposta.erroDaPagina = null;
    }
  });
});

describe("Links de PR: participações, porta-vozes e pautas (MOT-519)", () => {
  it("basta uma das três funções falhar para a leitura inteira falhar", async () => {
    resposta.linhas = materias(1);
    try {
      resposta.erroDaPagina = { message: "ausente", code: "42501" };
      for (const f of ["listar_participacoes", "listar_porta_vozes", "listar_pautas"]) {
        resposta.soNaFuncao = f;
        expect(await fonteSupabase.lerCadastro("motim").catch((e: unknown) => e), f).toBeInstanceOf(ErroDeLeitura);
      }
    } finally {
      resposta.erroDaPagina = null;
      resposta.soNaFuncao = null;
    }
  });

  it("lê as três funções do cliente, em páginas, e uma falha derruba a leitura", async () => {
    resposta.linhas = materias(1001);
    resposta.chamadas = [];
    const c = await fonteSupabase.lerCadastro("motim");
    expect([c.participacoes.length, c.portaVozes.length, c.pautas.length]).toEqual([1001, 1001, 1001]);
    const funcoes = new Set((resposta.chamadas as unknown[][]).map((x) => JSON.stringify(x)));
    expect([...funcoes].sort()).toEqual(["listar_participacoes", "listar_pautas", "listar_porta_vozes"].map((f) => JSON.stringify(["clipping", f, { p_marca: "motim" }])));
    try {
      resposta.erroDaPagina = { message: "ausente", code: "PGRST202" };
      expect(await fonteSupabase.lerCadastro("motim").catch((e: unknown) => e)).toBeInstanceOf(ErroDeLeitura);
    } finally {
      resposta.erroDaPagina = null;
    }
  });
});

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

// A escrita (MOT-510): cada argumento com o nome da função do banco, e nada além deles.
describe("fonteSupabase, escrita nos Relacionamentos", () => {
  const dados = { situacao: "retomar", proximo_passo: "Passo", prometido: null, responsavel: "Dono", retomar_em: null, retomar_mes: "2027-01-01" };
  const conversa = { dia: "2026-12-15", canal: "email", resumo: "Resumo" };

  it("chama as duas funções do esquema cockpit e devolve o número", async () => {
    resposta.chamadas.length = 0;
    resposta.atual = { data: 4, error: null };
    expect(await fonteSupabase.gravarRelacionamento(12, 3, dados)).toBe(4);
    expect(await fonteSupabase.registrarInteracao(12, conversa)).toBe(4);
    expect(resposta.chamadas).toEqual([
      ["cockpit", "gravar_relacionamento", { p_id: 12, p_versao: 3, p_situacao: "retomar", p_proximo_passo: "Passo", p_prometido: null, p_responsavel: "Dono", p_retomar_em: null, p_retomar_mes: "2027-01-01" }],
      ["cockpit", "registrar_interacao", { p_id: 12, p_dia: "2026-12-15", p_canal: "email", p_resumo: "Resumo" }],
    ]);
  });

  it("a recusa do banco vira ErroDeGravacao com o código; resposta sem número também é erro", async () => {
    const { ErroDeGravacao } = await import("./fonte");
    for (const gravar of [() => fonteSupabase.gravarRelacionamento(12, 3, dados), () => fonteSupabase.registrarInteracao(12, conversa)]) {
      resposta.atual = { data: null, error: { message: "recusado", code: "PT409" } };
      const e = await gravar().catch((x: unknown) => x);
      expect(e).toBeInstanceOf(ErroDeGravacao);
      expect((e as InstanceType<typeof ErroDeGravacao>).codigo).toBe("PT409");
      resposta.atual = { data: null, error: null };
      await expect(gravar()).rejects.toBeInstanceOf(ErroDeGravacao);
    }
  });
});

// A reunião que não aconteceu (MOT-569): os sete argumentos da função do banco, e a resposta é verdadeiro ou falso.
describe("fonteSupabase.marcarReuniaoNaoRealizada", () => {
  const dados = { reuniao: 6001, situacao_lida: "marcada", motivo: "nao_compareceu", proximo_passo: "Ligar", retomar_em: "2027-01-04" };

  it.each([true, false])("chama a função e devolve %s", async (gravou) => {
    resposta.chamadas.length = 0;
    resposta.atual = { data: gravou, error: null };
    expect(await fonteSupabase.marcarReuniaoNaoRealizada(12, 3, dados)).toBe(gravou);
    expect(resposta.chamadas).toEqual([
      ["cockpit", "marcar_reuniao_nao_realizada", { p_reuniao: 6001, p_situacao_lida: "marcada", p_motivo: "nao_compareceu", p_relacionamento: 12, p_versao: 3, p_proximo_passo: "Ligar", p_retomar_em: "2027-01-04" }],
    ]);
  });

  it("a recusa do banco vira ErroDeGravacao com o código; resposta que não é verdadeiro nem falso também é erro", async () => {
    const { ErroDeGravacao } = await import("./fonte");
    resposta.atual = { data: null, error: { message: "recusado", code: "PT409" } };
    const e = await fonteSupabase.marcarReuniaoNaoRealizada(12, 3, dados).catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ErroDeGravacao);
    expect((e as InstanceType<typeof ErroDeGravacao>).codigo).toBe("PT409");
    for (const data of [null, 1, "true"]) {
      resposta.atual = { data, error: null };
      await expect(fonteSupabase.marcarReuniaoNaoRealizada(12, 3, dados)).rejects.toBeInstanceOf(ErroDeGravacao);
    }
  });
});

// As aberturas (MOT-561): a leitura segue o caminho das outras, e a criação devolve se criou ou se já existia.
describe("fonteSupabase, aberturas", () => {
  it.each(["PGRST106", "PGRST202"])("o erro %s chega com o código", async (codigo) => {
    resposta.atual = { data: null, error: { message: "ausente", code: codigo } };
    const erro = await fonteSupabase.lerAberturas().catch((e: unknown) => e);
    expect(erro).toBeInstanceOf(ErroDeLeitura);
    expect((erro as InstanceType<typeof ErroDeLeitura>).codigo).toBe(codigo);
  });

  it("lê de cockpit.ler_aberturas: a linha vem como o JSON, sem linha é null, e o que não é lista é erro", async () => {
    resposta.chamadas.length = 0;
    resposta.atual = { data: [{ aberturas: { versao: "aberturas_1" } }], error: null };
    expect(await fonteSupabase.lerAberturas()).toEqual({ versao: "aberturas_1" });
    expect(resposta.chamadas.map((c) => c.slice(0, 2))).toEqual([["cockpit", "ler_aberturas"]]);
    resposta.atual = { data: [], error: null };
    expect(await fonteSupabase.lerAberturas()).toBeNull();
    resposta.atual = { data: { aberturas: {} }, error: null };
    await expect(fonteSupabase.lerAberturas()).rejects.toBeInstanceOf(ErroDeLeitura);
  });

  it("cria por cockpit.criar_relacionamento, com os três argumentos; recusa e resposta estranha são ErroDeGravacao", async () => {
    const { ErroDeGravacao } = await import("./fonte");
    const criar = () => fonteSupabase.criarRelacionamento(7001, { situacao: "historico", motivo: null });
    resposta.chamadas.length = 0;
    resposta.atual = { data: { relacionamento: 12, situacao: "retomar", criado: false }, error: null };
    expect(await criar()).toEqual({ relacionamento: 12, situacao: "retomar", criado: false });
    expect(resposta.chamadas).toEqual([["cockpit", "criar_relacionamento", { p_inscricao: 7001, p_situacao: "historico", p_motivo: null }]]);
    resposta.atual = { data: null, error: { message: "recusado", code: "P0002" } };
    const e = await criar().catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ErroDeGravacao);
    expect((e as InstanceType<typeof ErroDeGravacao>).codigo).toBe("P0002");
    resposta.atual = { data: null, error: null };
    await expect(criar()).rejects.toBeInstanceOf(ErroDeGravacao);
  });
});

// As taxas (MOT-522) seguem o mesmo caminho: o código do PostgREST chega à tela, que mostra "não liberado".
describe("fonteSupabase.lerTaxas", () => {
  it.each(["PGRST106", "PGRST202"])("o erro %s chega com o código", async (codigo) => {
    resposta.atual = { data: null, error: { message: "ausente", code: codigo } };
    const erro = await fonteSupabase.lerTaxas(null).catch((e: unknown) => e);
    expect(erro).toBeInstanceOf(ErroDeLeitura);
    expect((erro as InstanceType<typeof ErroDeLeitura>).codigo).toBe(codigo);
  });

  it("chama cockpit.ler_taxas com o dia; a linha vem como o JSON; sem linha, null", async () => {
    resposta.chamadas.length = 0;
    resposta.atual = { data: [{ taxas: { versao: "cockpit_5" } }], error: null };
    expect(await fonteSupabase.lerTaxas("2026-12-15")).toEqual({ versao: "cockpit_5" });
    expect(resposta.chamadas).toEqual([["cockpit", "ler_taxas", { p_dia: "2026-12-15" }]]);
    resposta.atual = { data: [], error: null };
    expect(await fonteSupabase.lerTaxas(null)).toBeNull();
  });

  it("resposta que não é lista vira erro de leitura", async () => {
    resposta.atual = { data: { taxas: {} }, error: null };
    expect(await fonteSupabase.lerTaxas(null).catch((e: unknown) => e)).toBeInstanceOf(ErroDeLeitura);
  });
});

// Os Sinais (MOT-558) também: o código do PostgREST chega à tela, que mostra "ainda não liberado".
describe("fonteSupabase.lerSinais", () => {
  it.each(["PGRST106", "PGRST202"])("o erro %s chega com o código", async (codigo) => {
    resposta.atual = { data: null, error: { message: "ausente", code: codigo } };
    const erro = await fonteSupabase.lerSinais().catch((e: unknown) => e);
    expect(erro).toBeInstanceOf(ErroDeLeitura);
    expect((erro as InstanceType<typeof ErroDeLeitura>).codigo).toBe(codigo);
  });

  it("chama cockpit.ler_sinais sem argumento; a linha vem como o JSON; sem linha, null", async () => {
    resposta.chamadas.length = 0;
    resposta.atual = { data: [{ sinais: { versao: "sinais_1" } }], error: null };
    expect(await fonteSupabase.lerSinais()).toEqual({ versao: "sinais_1" });
    expect(resposta.chamadas).toEqual([["cockpit", "ler_sinais", undefined]]);
    resposta.atual = { data: [], error: null };
    expect(await fonteSupabase.lerSinais()).toBeNull();
  });

  it("resposta que não é lista vira erro de leitura", async () => {
    resposta.atual = { data: { sinais: {} }, error: null };
    expect(await fonteSupabase.lerSinais().catch((e: unknown) => e)).toBeInstanceOf(ErroDeLeitura);
  });
});

describe("Links de PR: clientes e gravação pelas funções do banco (MOT-481)", () => {
  const dados = {
    veiculo: "Jornal Exemplo",
    url: "https://jornal.example/a",
    titulo: "Título",
    publicado_em: "2026-12-01",
    tipo_conteudo: "materia",
    midia: null,
    tier: 2,
    alcance: 1000,
    alcance_fonte: "Fonte A",
    backlink: true,
  };
  const argumentos = {
    p_veiculo: "Jornal Exemplo",
    p_url: "https://jornal.example/a",
    p_titulo: "Título",
    p_publicado_em: "2026-12-01",
    p_tipo_conteudo: "materia",
    p_midia: null,
    p_tier: 2,
    p_alcance: 1000,
    p_alcance_fonte: "Fonte A",
    p_backlink: true,
  };

  it("listar_clientes: o count (bigint) vira número", async () => {
    resposta.chamadas = [];
    resposta.atual = { data: [{ marca: "marca-exemplo", nome: "Marca Exemplo", materias: "12" }], error: null };
    expect(await fonteSupabase.listarClientes()).toEqual([{ marca: "marca-exemplo", nome: "Marca Exemplo", materias: 12 }]);
    expect(resposta.chamadas).toEqual([["clipping", "listar_clientes", undefined]]);
  });

  it("incluir_materia e corrigir_materia: os argumentos com os nomes da função e o id devolvido", async () => {
    resposta.chamadas = [];
    resposta.atual = { data: 41, error: null };
    expect(await fonteSupabase.incluirMateria("marca-exemplo", dados)).toBe(41);
    expect(await fonteSupabase.corrigirMateria(7, dados)).toBe(41);
    expect(resposta.chamadas).toEqual([
      ["clipping", "incluir_materia", { p_marca: "marca-exemplo", ...argumentos }],
      ["clipping", "corrigir_materia", { p_id: 7, ...argumentos }],
    ]);
  });

  it("erro do banco vira ErroDeGravacao com o código e o detalhe; resposta sem id também é erro", async () => {
    const { ErroDeGravacao } = await import("./fonte");
    resposta.atual = { data: null, error: { message: "repetido", code: "23505", details: "id 3" } };
    const e = await fonteSupabase.incluirMateria("marca-exemplo", dados).catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ErroDeGravacao);
    expect([(e as InstanceType<typeof ErroDeGravacao>).codigo, (e as InstanceType<typeof ErroDeGravacao>).detalhe]).toEqual(["23505", "id 3"]);
    resposta.atual = { data: null, error: null };
    await expect(fonteSupabase.corrigirMateria(1, dados)).rejects.toBeInstanceOf(ErroDeGravacao);
  });
});
