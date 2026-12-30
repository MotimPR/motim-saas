import { describe, expect, it } from "vitest";
import { metasEmMemoria } from "../demo/metas";
import { ErroDeGravacao, type LinhaDeMeta, type Materia, type TierDaMateria } from "../fonte";
import { indicadoresDoMes } from "./mes";
import {
  alcancado,
  autoriaDaMeta,
  autoriaDoCiclo,
  cicloDoMes,
  ciclosDe,
  comOAberto,
  conferirCiclo,
  conferirMeta,
  conferirRetirada,
  erroDaMeta,
  mesesDosCiclos,
  motivoLimpo,
  percentualDoRitmo,
  periodoDoCiclo,
  rascunhoDoCiclo,
  type Meta,
} from "./metas";

// As regras das metas (MOT-515), com dados inventados.

const linha = (campos: Partial<LinhaDeMeta>): LinhaDeMeta => ({
  ciclo_id: 1,
  inicio: "2026-07-01",
  fim: "2026-12-31",
  meses: 6,
  indicador: "total",
  valor: 12,
  ritmo_mensal: 2,
  em_contagem: false,
  criado_em: "2026-06-29T14:00:00Z",
  atualizado_em: "2026-06-29T14:00:00Z",
  criado_por_email: "pessoa@motim.cc",
  atualizado_por_email: null,
  ...campos,
});
const meta = (valor: number, indicador: Meta["indicador"] = "total"): Meta => ({ indicador, valor, ritmo: 1, emContagem: false, criadoEm: "", criadoPor: null });
const doisCiclos = ciclosDe([linha({}), linha({ ciclo_id: 2, inicio: "2027-01-01", fim: "2027-03-31", meses: 3, indicador: null, valor: null })]);
const primeiro = doisCiclos.find((c) => c.id === 1)!;

describe("ciclos", () => {
  it("agrupa por ciclo, o mais novo primeiro, com as metas na ordem dos indicadores e o ciclo sem meta vazio", () => {
    const cs = ciclosDe([
      linha({ indicador: "backlinks" }),
      linha({ indicador: "tier_1", ritmo_mensal: "1.5000", em_contagem: true }),
      linha({}),
      linha({ indicador: "desconhecido" }),
      linha({ ciclo_id: 2, inicio: "2027-01-01", fim: "2027-03-31", meses: 3, indicador: null, valor: null }),
    ]);
    expect(cs.map((c) => [c.id, c.metas.map((m) => m.indicador)])).toEqual([[2, []], [1, ["total", "tier_1", "backlinks"]]]);
    expect(cs[1]!.metas[1]).toMatchObject({ ritmo: 1.5, emContagem: true });
  });

  it("o mês do ciclo vai do primeiro ao último, sem os vizinhos", () => {
    expect(["2026-06", "2026-07", "2026-12", "2027-01", "2027-04"].map((m) => cicloDoMes(doisCiclos, m)?.id ?? null)).toEqual([null, 1, 1, 2, null]);
  });

  it("os meses para escolher param no mês de hoje e atravessam o ano", () => {
    expect(mesesDosCiclos(doisCiclos, "2027-01-15").sort()).toEqual(["2026-07", "2026-08", "2026-09", "2026-10", "2026-11", "2026-12", "2027-01"]);
    expect(mesesDosCiclos(doisCiclos, "2026-06-30")).toEqual([]);
  });
});

describe("alcançado", () => {
  const m = (id: number, tipo_conteudo = "materia"): Materia => ({ id, veiculo: "V", url_original: "https://v.example/" + id, titulo: "t", publicado_em: "2026-11-02", tipo_conteudo, checada_em: null, resultado: null, status_http: null, url_final: null });
  const t = (materia_id: number, tier: number, subtipo_tier2: string | null = null): TierDaMateria => ({ materia_id, tier, subtipo_tier2, camada: "veiculo" });

  it("Tier 2 soma os dois subtipos e o sem subtipo; tier só conta matéria; total conta tudo", () => {
    const ind = indicadoresDoMes(
      [m(1), m(2), m(3), m(4), m(5), m(6, "release"), m(7, "conteudo_de_marca")],
      "2026-11",
      [],
      [t(1, 1), t(2, 2, "especializado"), t(3, 2, "regional_premium"), t(4, 2), t(5, 3), t(6, 1), t(7, 3)],
    );
    const v = (i: Parameters<typeof alcancado>[1]) => alcancado(ind, i).valor;
    expect([v("total"), v("tier_1"), v("tier_2"), v("tier_2_especializado"), v("tier_2_regional"), v("tier_3")]).toEqual([7, 1, 3, 1, 1, 1]);
    // sem o dado no cadastro, nulo, nunca zero
    expect([v("entrevistas"), v("backlinks")]).toEqual([null, null]);
  });
});

describe("percentual do ritmo", () => {
  it("usa a conta sem arredondar: quem não chegou não lê 100%, quem fez algo não lê 0%, e quem passou não é empurrado", () => {
    expect(percentualDoRitmo(2, meta(12), 6)).toBe(100);
    expect(percentualDoRitmo(1, meta(12), 6)).toBe(50);
    expect(percentualDoRitmo(0, meta(12), 6)).toBe(0);
    expect(percentualDoRitmo(3, meta(10), 3)).toBe(90);
    expect(percentualDoRitmo(997, meta(1000), 1)).toBe(99);
    expect(percentualDoRitmo(1, meta(1000), 1)).toBe(1);
    expect(percentualDoRitmo(1999, meta(1000), 1)).toBe(199);
  });
});

describe("quem cadastrou e quem corrigiu", () => {
  it("lê o cadastro, a última correção com o motivo e a retirada de antes", async () => {
    const { linhas, historico } = await metasEmMemoria().lerMetas("motim");
    const c = ciclosDe(linhas)[0]!;
    const de = (i: string) => autoriaDaMeta(historico, c.id, c.metas.find((m) => m.indicador === i)!);
    expect(autoriaDoCiclo(historico, c.id)).toEqual({ cadastro: { em: "2026-06-29T14:00:00Z", por: "pessoa@motim.cc" }, retiradaAntes: null, correcao: null });
    expect(de("total")).toMatchObject({ retiradaAntes: null, correcao: null });
    expect(de("tier_1").correcao).toMatchObject({ valor_antes: 9, valor_depois: 6, motivo: "Contrato revisto em agosto", mudado_por_email: "outra.pessoa@motim.cc" });
    // listar_metas diria só "cadastrada": o histórico conta a retirada
    expect(de("tier_2")).toMatchObject({ cadastro: { em: "2026-08-04T12:00:00Z" }, retiradaAntes: { em: "2026-08-03T18:30:00Z", por: "outra.pessoa@motim.cc" }, correcao: null });
    expect(de("entrevistas").cadastro!.por).toBeNull();
  });

  it("correção de antes da retirada não vale para a meta nova", async () => {
    const f = metasEmMemoria(false, () => "2026-10-01T12:00:00Z");
    const id = await f.definirCiclo("x", "2026-07-01", "2026-12-31");
    await f.definirMeta(id, "total", 10, null);
    await f.definirMeta(id, "total", 11, "a");
    await f.retirarMeta(id, "total", "b");
    await f.definirMeta(id, "total", 12, null);
    const { linhas, historico } = await f.lerMetas("x");
    const a = () => autoriaDaMeta(historico, id, ciclosDe(linhas)[0]!.metas[0]!);
    expect(a()).toMatchObject({ correcao: null, retiradaAntes: { por: "pessoa@motim.cc" } });
  });
});

describe("o período do ciclo no tempo", () => {
  it("a última correção do período é a que aparece, e o histórico usa o período de hoje; de ciclo excluído, o último que teve", async () => {
    const f = metasEmMemoria(false, () => "2026-10-01T12:00:00Z");
    const id = await f.definirCiclo("x", "2026-07-01", "2026-12-31");
    await f.corrigirCiclo(id, "2026-08-01", "2026-12-31", "primeira");
    await f.corrigirCiclo(id, "2026-08-01", "2027-01-31", "segunda");
    const { linhas, historico } = await f.lerMetas("x");
    expect(autoriaDoCiclo(historico, id).correcao).toMatchObject({ motivo: "segunda", inicio_antes: "2026-08-01", fim_antes: "2026-12-31" });
    expect(periodoDoCiclo(ciclosDe(linhas), historico, id)).toMatchObject({ inicio: "2026-08-01", fim: "2027-01-31" });
    expect(periodoDoCiclo([], historico, id)).toEqual({ inicio: "2026-08-01", fim: "2027-01-31" });
    const exclusao = { ...historico[2]!, inicio_antes: "2026-08-01", fim_antes: "2027-01-31", inicio_depois: null, fim_depois: null };
    expect(periodoDoCiclo([], [exclusao], id)).toEqual({ inicio: "2026-08-01", fim: "2027-01-31" });
    expect(periodoDoCiclo([], historico, 99)).toBeNull();
  });
});

describe("o que está aberto fica no lugar", () => {
  const ids = (r: ReturnType<typeof comOAberto>) => r.ciclos.map((c) => [c.id, c.metas.map((m) => m.indicador)]);
  it("sem nada aberto, ou com o alvo ainda na leitura, nada muda", () => {
    expect(comOAberto(doisCiclos, null, null)).toEqual({ ciclos: doisCiclos, cicloSumiu: false, metaSumiu: false });
    expect(comOAberto(doisCiclos, primeiro, primeiro.metas[0]!)).toEqual({ ciclos: doisCiclos, cicloSumiu: false, metaSumiu: false });
  });

  it("a meta que sumiu volta na posição dela, e o ciclo que sumiu volta sem as outras metas, cada um marcado", () => {
    const lidos = ciclosDe([linha({}), linha({ indicador: "backlinks" }), linha({ ciclo_id: 2, inicio: "2027-01-01", fim: "2027-03-31", meses: 3, indicador: null, valor: null })]);
    const semMeta = comOAberto(lidos, primeiro, meta(6, "tier_1"));
    expect(ids(semMeta)).toEqual([[2, []], [1, ["total", "tier_1", "backlinks"]]]);
    expect([semMeta.cicloSumiu, semMeta.metaSumiu]).toEqual([false, true]);
    const semCiclo = comOAberto(lidos.slice(0, 1), primeiro, meta(6, "tier_1"));
    expect(ids(semCiclo)).toEqual([[2, []], [1, ["tier_1"]]]);
    expect([semCiclo.cicloSumiu, semCiclo.metaSumiu]).toEqual([true, true]);
    expect(ids(comOAberto(lidos.slice(0, 1), primeiro, null))).toEqual([[2, []], [1, []]]);
  });
});

describe("conferir o ciclo", () => {
  const r = (de: string, ate: string, motivo = "") => ({ anoInicio: de.slice(0, 4), mesInicio: de.slice(5), anoFim: ate.slice(0, 4), mesFim: ate.slice(5), motivo });

  it("vira o dia 1 e o último dia, com fevereiro bissexto", () => {
    expect(conferirCiclo(r("2028-01", "2028-02"), doisCiclos, null)).toEqual({ ok: true, inicio: "2028-01-01", fim: "2028-02-29", motivo: "" });
  });

  it("recusa o que falta, a ordem trocada, mais de 24 meses e o mês já ocupado, dizendo qual ciclo", () => {
    expect(conferirCiclo({ ...r("2028-01", "2028-02"), mesInicio: "", anoFim: "" }, [], null)).toMatchObject({ problemas: { inicio: "inicio", fim: "fim" } });
    expect(conferirCiclo(r("2028-03", "2028-02"), [], null)).toMatchObject({ problemas: { fim: "ordem" } });
    expect(conferirCiclo(r("2028-01", "2029-12"), [], null).ok).toBe(true);
    expect(conferirCiclo(r("2028-01", "2030-01"), [], null)).toMatchObject({ problemas: { fim: "duracao" } });
    expect(conferirCiclo(r("2026-12", "2026-12"), doisCiclos, null)).toMatchObject({ problemas: { fim: "ocupado" }, outro: { id: 1 } });
    expect(conferirCiclo(r("2026-01", "2026-06"), doisCiclos, null).ok).toBe(true);
  });

  it("na correção: pede motivo, recusa o mesmo período, não esbarra nele mesmo e esbarra no outro", () => {
    expect(conferirCiclo(rascunhoDoCiclo(primeiro), doisCiclos, primeiro)).toMatchObject({ problemas: { fim: "mesmo_periodo", motivo: "motivo" } });
    expect(conferirCiclo(r("2026-08", "2026-12", " porque sim "), doisCiclos, primeiro)).toEqual({ ok: true, inicio: "2026-08-01", fim: "2026-12-31", motivo: "porque sim" });
    expect(conferirCiclo(r("2026-08", "2027-01", "x"), doisCiclos, primeiro)).toMatchObject({ problemas: { fim: "ocupado" }, outro: { id: 2 } });
  });
});

describe("conferir a meta", () => {
  const c = (valor: string, original: Meta | null = null, motivo = "") => conferirMeta({ indicador: "total", valor, motivo }, original);

  it("campo vazio é problema, nunca nulo, que no banco tira a meta", () => {
    for (const v of ["", "   "]) {
      expect(c(v)).toEqual({ ok: false, problemas: { valor: "valor" } });
      expect(c(v, meta(5), "x")).toEqual({ ok: false, problemas: { valor: "valor" } });
    }
  });

  it("só inteiro de 1 a 100.000, com ponto de milhar", () => {
    expect(["1", "100000", "1.200", " 40 "].map((v) => (c(v) as { valor?: number }).valor)).toEqual([1, 100000, 1200, 40]);
    for (const v of ["0", "-1", "100001", "1,5", "1.5", "dez", "1e3"]) expect(c(v).ok, v).toBe(false);
  });

  it("a primeira não pede motivo; a correção pede, e recusa o mesmo valor", () => {
    expect(c("5")).toEqual({ ok: true, indicador: "total", valor: 5, motivo: null });
    expect(c("5", meta(5))).toMatchObject({ problemas: { valor: "mesmo_valor", motivo: "motivo" } });
    expect(c("6", meta(5), " novo ")).toEqual({ ok: true, indicador: "total", valor: 6, motivo: "novo" });
    expect(conferirMeta({ indicador: "", valor: "5", motivo: "" }, null)).toMatchObject({ problemas: { indicador: "indicador" } });
  });

  it("motivo só de espaço ou marca invisível é sem motivo; o limite é 500", () => {
    expect(motivoLimpo("\u200b\u00a0 \ufeff\u2066")).toBe("");
    expect(conferirRetirada("\u200b ")).toEqual({ ok: false, problema: "motivo" });
    expect(conferirRetirada("a".repeat(500)).ok).toBe(true);
    expect(conferirRetirada("a".repeat(501))).toEqual({ ok: false, problema: "motivo_longo" });
  });
});

describe("o erro do banco", () => {
  const e = (codigo?: string, detalhe?: string) => erroDaMeta(new ErroDeGravacao("função x()", codigo, detalhe), doisCiclos);
  it("traduz cada código, e o período ocupado diz qual ciclo quando ele está na lista", () => {
    expect(e("23505", "ciclo 1")).toEqual({ chave: "ocupado", ciclo: primeiro });
    expect(e("23505", "ciclo 99")).toEqual({ chave: "ocupado", ciclo: undefined });
    expect(["42501", "23503", "P0002", "23514", "23502", "XX000", undefined].map((c) => e(c).chave)).toEqual(["sem_permissao", "sem_cliente", "sumiu", "recusado", "recusado", "outro", "outro"]);
    expect(erroDaMeta(new TypeError("Failed to fetch"), [])).toEqual({ chave: "outro" });
  });
});
