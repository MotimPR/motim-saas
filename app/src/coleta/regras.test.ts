import { describe, expect, it, vi } from "vitest";
import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import { bancoDaColeta } from "../demo/coleta";
import { coletaSupabase, lerAchado, lerEstudo, lerGasto, lerPedido, lerResposta, lerResultado } from "./fonteColeta";
import {
  cabeNoTeto, contar, escreverTeto, faltaGastar, faseDo, formularioDe, formularioVazio, fraseDoErro, lerTeto, linkSeguro, livreNoMes, marcaVazia, montarPedido, mudou, naoLigado, podeCancelar, quantosMeses, rotaDo, separar, somarMeses, tetoSugerido, usd, usdExato, usdLivre, valorMenor, viradaDoMes, type Formulario,
} from "./regras";
import T from "./textos.json";

const GRUPO = { buscas: 12, inteiras: 12, cortadas: 0, com_falha: 0, pendentes: 0, canceladas: 0, lido_ate_o_fim: true, ate_a_pagina: null, materias: 2, a_mais: 2 };
const LEITURA = { completo: true, materias: 2, materias_parciais: 2, materias_total: "3", buscas_com_falha: 1, nome: GRUPO, geral: { ...GRUPO, inteiras: 10, cortadas: 1, com_falha: 1, lido_ate_o_fim: false, ate_a_pagina: 3, a_mais: 1 }, porta_voz: { ...GRUPO, buscas: 0, inteiras: 0, lido_ate_o_fim: false, materias: 0, a_mais: 0 } };
const LINHA = {
  ...LEITURA, completo: false, marcas_sem_busca_por_nome: 0,
  id: 7, titulo: "Marca Exemplo", situacao: "estimado", parada_motivo: null, pedido_por_email: "voce@exemplo.test", pedido_em: "2026-12-20T10:00:00Z", meu: true,
  inicio: "2025-12-01", fim: "2026-11-30", marcas: ["Marca Exemplo"], estimativa_id: 3, custo_esperado_usd: "0.1200", custo_maximo_usd: 1.5, tarefas_da_conta: 24, chamadas_max: 300,
  estimativa_aprovada: false, precisa_de_conta_nova: false, precisa_de_ok: true, autorizado_usd: null, gasto_usd: 0, buscas: 24, buscas_encerradas: 0, buscas_com_problema: 0, materias: null, materias_parciais: 0, proxima_reserva_usd: "0.003000",
};

const resposta = vi.hoisted(() => ({ data: null as unknown, error: null as { message: string; code?: string } | null }));
vi.mock("../supabase", () => ({ supabase: () => ({ schema: () => ({ rpc: () => ({ range: async (de: number) => (de ? { data: [], error: null } : { ...resposta })})})})}));

describe("leitura do banco: o que falta é erro, nunca zero", () => {
  it("resposta sem corpo ou com erro não é lista vazia", async () => {
    for (const ler of [() => coletaSupabase.listarAchados(7), () => coletaSupabase.resultado(7), () => coletaSupabase.listarEstudos(), () => coletaSupabase.listarTarefas(7)]) {
      Object.assign(resposta, { data: null, error: null });
      await expect(ler()).rejects.toThrow(/não devolveu uma lista/);
      Object.assign(resposta, { data: null, error: { message: "fora do ar" } });
      await expect(ler()).rejects.toThrow("fora do ar");
      Object.assign(resposta, { data: [], error: null });
      expect(await ler()).toEqual([]);
    }
  });
  it("estudo: número em texto vira número, e nulo continua nulo", () => {
    const e = lerEstudo(LINHA);
    expect(e.conta).toEqual({ estimativa: 3, esperado_usd: 0.12, maximo_usd: 1.5, buscas: 24, chamadas_max: 300 });
    expect(e.materias).toBeNull();
    expect(e.autorizado_usd).toBeNull();
    expect(e.proxima_reserva_usd).toBe(0.003);
    const { proxima_reserva_usd: _p, ...semCampo } = LINHA; // o banco sem a coluna: a lista abre, e o valor menor não é oferecido
    expect([lerEstudo(semCampo), lerEstudo({ ...LINHA, proxima_reserva_usd: null })].map((x) => x.proxima_reserva_usd)).toEqual([null, null]);
    expect(() => lerEstudo({ ...LINHA, proxima_reserva_usd: "x" })).toThrow(ErroDeLeitura);
    expect(lerEstudo({ ...LINHA, estimativa_id: null, custo_esperado_usd: null }).conta).toBeNull();
  });
  it.each(["materias", "completo", "buscas_com_falha", "marcas_sem_busca_por_nome", "materias_total", "nome", "geral", "porta_voz", "autorizado_usd", "gasto_usd", "meu", "marcas", "precisa_de_conta_nova", "precisa_de_ok", "estimativa_id"])("estudo sem %s é erro", (campo) => {
    const { [campo as keyof typeof LINHA]: _fora, ...resto } = LINHA;
    expect(() => lerEstudo(resto)).toThrow(ErroDeLeitura);
  });
  it("tarefa: grupo, leitura e problema vêm do banco, e valor desconhecido é erro", async () => {
    const t = { id: 1, marca_ordem: 0, termo: "Marca Exemplo", de: null, ate: null, desfecho: "falhou", grupo: "geral", leitura: "falha", problema: true };
    Object.assign(resposta, { data: [t], error: null });
    expect(await coletaSupabase.listarTarefas(7)).toEqual([t]);
    for (const x of [{ grupo: "outro" }, { leitura: undefined }, { problema: null }]) {
      Object.assign(resposta, { data: [{ ...t, ...x }], error: null });
      await expect(coletaSupabase.listarTarefas(7)).rejects.toThrow(ErroDeLeitura);
    }
  });
  it("mudou: a situação, a conta ou o OK de outra pessoa, cada um sozinho", () => {
    const e = lerEstudo(LINHA);
    expect(mudou(e, { ...e, gasto_usd: 1, buscas_encerradas: 3 })).toBe(false);
    for (const x of [undefined, { ...e, situacao: "parado" as const }, { ...e, conta: { ...e.conta!, estimativa: 4 } }, { ...e, conta: null }, { ...e, conta_aprovada: true }]) expect(mudou(e, x)).toBe(true);
  });
  it.each([["situacao", "nova"], ["gasto_usd", ""], ["gasto_usd", "NaN"], ["inicio", "01/12/2025"], ["meu", "true"]])("estudo com %s = %j é erro", (campo, valor) => {
    expect(() => lerEstudo({ ...LINHA, [campo]: valor })).toThrow(ErroDeLeitura);
  });
  it("gasto, resultado e matéria", () => {
    expect(() => lerGasto(null)).toThrow(ErroDeLeitura);
    expect(() => lerGasto({ mes: "2026-12-01", limite_usd: 150, gasto_usd: 1, fixos_usd: 0 })).toThrow(ErroDeLeitura);
    const m = { marca_ordem: 0, marca: "A", sem_link: 0, ...LEITURA };
    expect(lerResultado(m)).toEqual({ ...m, materias_total: 3 });
    expect(lerResultado({ ...m, completo: false, materias: null }).materias).toBeNull();
    // O número final só existe no completo: resposta que se contradiz não vira número nem "incompleto".
    for (const x of [{ completo: false }, { materias: null }]) expect(() => lerResultado({ ...m, ...x })).toThrow(ErroDeLeitura);
    for (const k of ["sem_link", ...Object.keys(LEITURA)]) expect(() => lerResultado({ ...m, [k]: undefined }), k).toThrow(ErroDeLeitura);
    for (const k of Object.keys(GRUPO)) expect(() => lerResultado({ ...m, geral: { ...GRUPO, [k]: undefined } }), k).toThrow(ErroDeLeitura);
    const a = { id: 1, veiculo: null, titulo: null, publicado_em: null, data_texto: null, url: null, marcas: [0], fora_do_periodo: false };
    expect(lerAchado(a).marcas).toEqual([0]);
    expect(() => lerAchado({ ...a, fora_do_periodo: undefined })).toThrow(ErroDeLeitura);
  });
  it("resposta de aprovar e iniciar: só ok verdadeiro é ok", () => {
    expect(lerResposta({ ok: true })).toEqual({ ok: true });
    expect(lerResposta({ ok: true, concluido: true })).toEqual({ ok: true, concluido: true });
    expect(lerResposta({ ok: false, motivo: "limite_mensal", limite_usd: 150, gasto_do_mes_usd: 149, comprometido_usd: 0.5, teto_pedido_usd: 2 })).toEqual({ ok: false, motivo: "limite_mensal", livre_usd: 0.5, teto_usd: 2 });
    // Ao retomar, o banco manda o que falta gastar do OK, e não um teto pedido; com o mês acima do limite, nem o comprometido.
    expect(lerResposta({ ok: false, motivo: "limite_mensal", limite_usd: 5, gasto_do_mes_usd: 2, comprometido_usd: 0, falta_gastar_usd: 4.8 })).toEqual({ ok: false, motivo: "limite_mensal", livre_usd: 3, teto_usd: 4.8 });
    expect(lerResposta({ ok: false, motivo: "limite_mensal", limite_usd: 5, gasto_do_mes_usd: 5.2 })).toEqual({ ok: false, motivo: "limite_mensal", livre_usd: 0, teto_usd: null });
    expect(lerResposta({ ok: false, motivo: "limite_mensal", limite_usd: 5, gasto_do_mes_usd: 2 })).toMatchObject({ livre_usd: null });
    expect(lerResposta({ ok: false, motivo: "preco_mudou" })).toEqual({ ok: false, motivo: "preco_mudou", livre_usd: null, teto_usd: null });
    for (const r of [null, {}, { ok: "true" }, { ok: false }, []]) expect(() => lerResposta(r)).toThrow(ErroDeLeitura);
  });
});

describe("dinheiro", () => {
  it("livre no mês não fica negativo", () => {
    const g = { mes: "2026-12-01", limite_usd: 150, gasto_usd: 100, fixos_usd: 0, comprometido_usd: 20 };
    expect(livreNoMes(g)).toBe(30);
    expect(livreNoMes({ ...g, gasto_usd: 200 })).toBe(0);
  });
  it("teto sugerido: o dobro do provável, para cima no centavo, sem passar do pior caso", () => {
    expect(tetoSugerido(0.1152, 5)).toBe(0.24);
    expect(tetoSugerido(0.12, 5)).toBe(0.24);
    expect(tetoSugerido(3, 4.5)).toBe(4.5);
    expect(tetoSugerido(0.0021, 0.0036)).toBe(0.0036);
  });
  it("o que a tela escreve no campo volta igual", () => {
    for (const [v, t] of [[0.24, "0,24"], [4.5, "4,50"], [0.0036, "0,0036"], [10, "10,00"], [0.125, "0,125"]] as const) {
      expect(escreverTeto(v)).toBe(t);
      expect(lerTeto(t, 20)).toBe(v);
    }
  });
  it.each(["", "0", "0,00", "-1", "abc", "1.000,00", "1,23456", "5,01", "1e2", "NaN"])("teto %j não vale com pior caso de 5", (t) => expect(lerTeto(t, 5)).toBeNull());
  it("valor pequeno não aparece como zero", () => {
    expect(usd(0)).toBe("US$ 0,00");
    expect(usd(0.0012)).toBe(T.menos_de_um_centavo);
    expect(usd(1234.5)).toBe("US$ 1.234,50");
    // O que resta nunca aparece maior do que é, e o teto aparece como o banco o grava.
    expect([0.4567, 0.45, 0.29, 0.21 - 0.2, 1234.569, 0.0067, 0.3 - 0.1 - 0.2, 0].map(usdLivre)).toEqual(["US$ 0,45", "US$ 0,45", "US$ 0,29", "US$ 0,01", "US$ 1.234,56", T.menos_de_um_centavo, "US$ 0,00", "US$ 0,00"]);
    expect([0.4567, 0.7, 1234.5, 0.003, 0].map(usdExato)).toEqual(["US$ 0,4567", "US$ 0,70", "US$ 1.234,50", "US$ 0,003", "US$ 0,00"]);
    expect(contar(1, ["um", "muitos"])).toBe("1 um");
  });
  it("valor menor: o que resta no mês, para baixo, e só se paga a próxima busca", () => {
    const e = lerEstudo(LINHA); // a próxima busca reserva 0,003
    expect([0.45, 0.45678, 0.003, 0.0029, 0].map((livre) => valorMenor(e, livre))).toEqual([0.45, 0.4567, 0.003, null, null]);
    expect(cabeNoTeto(150 - 149.9 - 0.05)).toBe(0.05); // a sobra da conta em ponto flutuante não come uma casa
    expect(valorMenor({ ...e, proxima_reserva_usd: 0.00301 }, 0.00305)).toBeNull(); // o banco corta o teto em 0,0030
    expect(valorMenor({ ...e, proxima_reserva_usd: 0 }, 0.001)).toBe(0.001);
    expect(valorMenor({ ...e, proxima_reserva_usd: 0 }, 0)).toBeNull();
    expect(valorMenor({ ...e, proxima_reserva_usd: null }, 1)).toBeNull();
    expect(valorMenor({ ...e, conta: { ...e.conta!, maximo_usd: 0 } }, 1)).toBeNull();
    expect([faltaGastar(e), faltaGastar({ ...e, autorizado_usd: 2, gasto_usd: 0.5 }), faltaGastar({ ...e, autorizado_usd: 1, gasto_usd: 1.2 })]).toEqual([0, 1.5, 0]);
  });
  it("a virada do mês atravessa o ano", () => expect([viradaDoMes("2026-12-01"), viradaDoMes("2026-03-01")]).toEqual(["01/01/2027", "01/04/2026"]));
});

describe("fase e papéis", () => {
  const e = lerEstudo(LINHA);
  it("cada situação leva a uma fase", () => {
    expect(faseDo({ ...e, situacao: "rascunho", conta: null })).toBe("sem_conta");
    expect(faseDo(e)).toBe("espera_ok");
    expect(faseDo({ ...e, precisa_de_conta_nova: true })).toBe("conta_vencida");
    const comOk = { ...e, conta_aprovada: true, precisa_de_ok: false };
    expect(faseDo({ ...comOk, situacao: "aprovado" })).toBe("pode_comecar");
    expect(faseDo({ ...comOk, situacao: "aprovado", precisa_de_conta_nova: true })).toBe("conta_vencida");
    expect(faseDo({ ...comOk, situacao: "parado", parada_motivo: "pedido" })).toBe("pode_comecar");
    // Conta sem custo: começa sem OK, menos depois de um custo acima da reserva, quando o banco exige o OK com teto zero.
    const gratis = { ...e, conta: { ...e.conta!, maximo_usd: 0, esperado_usd: 0 } };
    expect([faseDo({ ...gratis, precisa_de_ok: false }), faseDo(gratis)]).toEqual(["pode_comecar", "espera_ok"]);
    expect([lerTeto(escreverTeto(tetoSugerido(0, 0)), 0), lerTeto("0", 5), lerTeto("0,01", 0)]).toEqual([0, null, null]);
    expect(faseDo({ ...e, situacao: "rodando", precisa_de_conta_nova: true })).toBe("buscando");
    expect(faseDo({ ...e, situacao: "cancelado" })).toBe("encerrado");
  });
  it("cancela só o aprovador ou quem pediu", () => {
    const deOutro = { ...e, meu: false };
    expect([podeCancelar(3, deOutro), podeCancelar(2, e), podeCancelar(2, deOutro), podeCancelar(1, e), podeCancelar(3, { ...e, situacao: "concluido" as const })]).toEqual([true, true, false, false, false]);
  });
});

describe("pedido", () => {
  const HOJE = "2026-12-26";
  const f = (parte: Partial<Formulario> = {}): Formulario => ({ ...formularioVazio(HOJE), marcas: [{ ...marcaVazia(), nome: " Marca Exemplo " }], ...parte });
  const problemas = (x: Formulario) => {
    const r = montarPedido(x, HOJE);
    return "problemas" in r ? Object.keys(r.problemas) : [];
  };
  const pedido = (x: Formulario) => {
    const r = montarPedido(x, HOJE);
    if (!("pedido" in r)) throw new Error(JSON.stringify(r.problemas));
    return r.pedido;
  };
  it("começa com os 12 últimos meses fechados", () => {
    expect([f().de, f().ate, quantosMeses(f().de, f().ate)]).toEqual(["2025-12", "2026-11", 12]);
    expect([somarMeses("2026-01", -1), somarMeses("2026-12", 1)]).toEqual(["2025-12", "2027-01"]);
  });
  it("monta as consultas no formato do banco", () => {
    const p = pedido(f({ marcas: [{ nome: "Marca Exemplo", variacoes: "MarcaExemplo, marca exemplo,", vozes: "Pessoa Exemplo", excluir: "Exemplo Clube" }, { ...marcaVazia(), nome: "Outra" }, marcaVazia()] }));
    expect(p).toMatchObject({ titulo: "Marca Exemplo e 1 concorrente", inicio: "2025-12-01", fim: "2026-11-30", marcas: ["Marca Exemplo", "Outra"] });
    expect(p.consultas.map((c) => [c.marca, c.termo, c.tipo, c.busca, c.janelas, c.paginas, c.excluir.length])).toEqual([
      [0, "Marca Exemplo", "nome", "noticias", "mensal", 10, 1],
      [0, "Marca Exemplo", "nome", "geral", "mensal", 3, 1],
      [0, "MarcaExemplo", "variacao", "noticias", "mensal", 10, 1],
      [0, "MarcaExemplo", "variacao", "geral", "mensal", 3, 1],
      [0, "Pessoa Exemplo", "porta_voz", "noticias", "unica", 5, 1],
      [1, "Outra", "nome", "noticias", "mensal", 10, 0],
      [1, "Outra", "nome", "geral", "mensal", 3, 0],
    ]);
  });
  it("não repete termo na mesma busca, como o banco exige", () => {
    const p = pedido(f({ marcas: [{ ...marcaVazia(), nome: "Pessoa Exemplo", vozes: "pessoa exemplo, Outra Pessoa" }] }));
    const chaves = p.consultas.map((c) => `${c.marca}|${c.termo.toLowerCase()}|${c.busca}`);
    expect(new Set(chaves).size).toBe(chaves.length);
    // Sem a busca de notícias, o porta-voz com o nome da marca é a única busca de notícias dele, e fica.
    expect(pedido(f({ noticias: false, marcas: [{ ...marcaVazia(), nome: "Pessoa Exemplo", vozes: "pessoa exemplo" }] })).consultas).toHaveLength(2);
  });
  it("mês que ainda corre vai até hoje; fevereiro acaba no dia certo", () => {
    expect(pedido(f({ de: "2026-01", ate: "2026-12" })).fim).toBe(HOJE);
    expect(pedido(f({ de: "2026-01", ate: "2026-02" })).fim).toBe("2026-02-28");
  });
  it("título cabe nos 120 caracteres do banco", () => {
    const p = pedido(f({ marcas: [{ ...marcaVazia(), nome: "a".repeat(120) }, { ...marcaVazia(), nome: "Outra" }] }));
    expect(p.titulo).toHaveLength(120);
    expect(p.titulo.endsWith("e 1 concorrente")).toBe(true);
  });
  it("diz o que falta", () => {
    expect(problemas(f({ marcas: [marcaVazia()] }))).toEqual(["nome"]);
    expect(problemas(f({ marcas: [f().marcas[0]!, { ...marcaVazia(), excluir: "x" }] }))).toEqual(["repetida"]);
    expect(problemas(f({ marcas: [f().marcas[0]!, { ...marcaVazia(), nome: "MARCA EXEMPLO" }] }))).toEqual(["repetida"]);
    for (const [de, ate] of [["", "2026-11"], ["2026-11", "2026-13"], ["2026-11", "2026-10"], ["2025-01", "2026-11"], ["2026-11", "2027-01"], ["nov", "dez"]] as const) expect(problemas(f({ de, ate }))).toEqual(["periodo"]);
    expect(problemas(f({ noticias: false, geral: false }))).toEqual(["onde"]);
    expect(problemas(f({ marcas: [{ ...f().marcas[0]!, variacoes: Array.from({ length: 101 }, (_, i) => `n${i}`).join(",") }] }))).toEqual(["termos"]);
  });
  it("o pedido gravado volta ao formulário e sai igual", () => {
    const p = pedido(f({ marcas: [{ nome: "Marca Exemplo", variacoes: "ME, M. Exemplo", vozes: "Pessoa Exemplo", excluir: "Clube" }, { ...marcaVazia(), nome: "Outra" }] }));
    expect(pedido(formularioDe(lerPedido(p)))).toEqual(p);
    expect(separar(" a, ,A,b ")).toEqual(["a", "b"]);
  });
});

describe("endereço, link e erro", () => {
  it("rotas", () => {
    expect(rotaDo("/coleta/")).toEqual({ tela: "lista" });
    expect(rotaDo("/coleta/31")).toEqual({ tela: "estudo", id: 31 });
    expect(rotaDo("/coleta/novo/31")).toEqual({ tela: "novo", igual: 31, troca: null });
    expect(rotaDo("/coleta/corrigir/31")).toEqual({ tela: "novo", igual: 31, troca: 31 });
    for (const c of ["/coleta/0", "/coleta/x", "/coleta/corrigir", "/coleta/1e3"]) expect(rotaDo(c)).toEqual({ tela: "lista" });
  });
  it("só http e https viram link", () => {
    expect(linkSeguro("https://jornal.exemplo.test/a")).toBe("https://jornal.exemplo.test/a");
    for (const u of ["javascript:alert(1)", "data:text/html,x", " ", "jornal.exemplo.test", null]) expect(linkSeguro(u)).toBeNull();
  });
  it("erro sem código não diz que nada foi feito", () => {
    expect(fraseDoErro(new Error("rede"))).toBe(T.erros.sem_confirmacao);
    expect(fraseDoErro(new ErroDeGravacao("x", "constructor"))).toBe(T.erros.sem_confirmacao);
    expect(fraseDoErro(new ErroDeGravacao("x", "42501"))).toBe(T.erros["42501"]);
    expect([naoLigado(new ErroDeLeitura("x", "PGRST202")), naoLigado(new ErroDeLeitura("x", "42501"))]).toEqual([true, false]);
  });
});

it("a demonstração recusa o que o banco recusa", async () => {
  const b = bancoDaColeta({ nivel: 2 });
  await expect(b.aprovar(33, 330, 1)).rejects.toMatchObject({ codigo: "42501" });
  await expect(b.cancelar(31)).rejects.toMatchObject({ codigo: "42501" });
  await expect(b.iniciar(28)).rejects.toMatchObject({ codigo: "55000" });
});
