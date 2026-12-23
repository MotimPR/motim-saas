import { describe, expect, it } from "vitest";
import type { Audiencia, Materia } from "../fonte";
import { audienciaDoMes, indicadoresDoMes, mesesComMateria, tierEfetivo, type MateriaDoMes } from "./mes";

// O mês pronto (MOT-485). Dados inventados da "Marca Exemplo": veículos e endereços fictícios.

function m(id: number, campos: Partial<MateriaDoMes>): MateriaDoMes {
  return {
    id,
    veiculo: "Jornal Exemplo",
    url_original: `https://jornal.example/${id}`,
    titulo: `Matéria ${id}`,
    publicado_em: "2026-10-10",
    tipo_conteudo: "materia",
    checada_em: null,
    resultado: null,
    status_http: null,
    url_final: null,
    ...campos,
  };
}

describe("meses", () => {
  it("lista os meses com matéria, do mais novo ao mais antigo, sem repetir", () => {
    const ms: Materia[] = [m(1, { publicado_em: "2026-03-01" }), m(2, { publicado_em: "2026-10-31" }), m(3, { publicado_em: "2026-10-01" }), m(4, { publicado_em: "2025-12-31" })];
    expect(mesesComMateria(ms)).toEqual(["2026-10", "2026-03", "2025-12"]);
    expect(mesesComMateria([])).toEqual([]);
  });
});

describe("o que dá hoje: contagens", () => {
  const ms = [
    m(1, { publicado_em: "2026-10-01", resultado: "viva" }),
    m(2, { publicado_em: "2026-10-31", veiculo: "Revista Modelo", tipo_conteudo: "conteudo_de_marca", resultado: "nao_encontrada" }),
    m(3, { publicado_em: "2026-10-15", resultado: "viva" }),
    m(4, { publicado_em: "2026-09-30", resultado: "viva" }),
    m(5, { publicado_em: "2026-01-02" }),
    m(6, { publicado_em: "2025-12-31" }),
    m(7, { publicado_em: "2026-11-01" }),
  ];
  const i = indicadoresDoMes(ms, "2026-10");

  it("inserções do mês, com a divisão por tipo, e os limites do mês (dia 1 e dia 31 entram)", () => {
    expect(i.insercoes).toBe(3);
    expect(i.porTipo).toEqual([
      ["materia", 2],
      ["conteudo_de_marca", 1],
    ]);
  });

  it("veículos distintos e links vivos do mês", () => {
    expect(i.veiculos).toBe(2);
    expect(i.linksVivos).toEqual({ valor: 2, preenchidas: 3, total: 3 });
  });

  it("acumulado no ano vai de janeiro até o mês: não pega o ano anterior nem o mês seguinte", () => {
    expect(i.insercoesNoAno).toBe(5);
  });

  it("mês sem matéria dá zero inserções (contagem real), e os indicadores de cadastro ficam sem dado", () => {
    const vazio = indicadoresDoMes(ms, "2026-05");
    expect(vazio.insercoes).toBe(0);
    expect(vazio.tier1.valor).toBeNull();
  });
});

describe("sem dado nunca vira zero", () => {
  const ms = [m(1, {}), m(2, {}), m(3, { tier: null, tier_padrao: null, backlink: null, porta_voz: "  ", pauta: "" })];
  const i = indicadoresDoMes(ms, "2026-10");

  it("campo ausente, null ou texto em branco = sem dado (null), não 0", () => {
    for (const c of [i.tier1, i.tier2, i.backlinks, i.porPortaVoz, i.porPauta]) {
      expect(c.valor).toBeNull();
      expect(c.preenchidas).toBe(0);
      expect(c.total).toBe(3);
    }
    expect(i.audiencia).toEqual({ valor: null, veiculos: 1, semDado: 1, soOutraMedida: 0, meses: [] });
  });

  it("links vivos: mês sem checagem conclusiva é sem dado, não 0 (revisão da #128, A1)", () => {
    const j = indicadoresDoMes(
      [m(1, {}), m(2, { resultado: "nao_pedida" }), m(3, { resultado: "bloqueada" }), m(4, { resultado: "robots_proibe" }), m(5, { resultado: "erro_rede" })],
      "2026-10",
    );
    expect(j.linksVivos).toEqual({ valor: null, preenchidas: 0, total: 5 });
  });

  it("links vivos: checagem parcial mostra a cobertura; link caído é 0 de verdade", () => {
    const j = indicadoresDoMes([m(1, { resultado: "viva" }), m(2, { resultado: "nao_encontrada" }), m(3, {}), m(4, { resultado: "redirecionada" })], "2026-10");
    expect(j.linksVivos).toEqual({ valor: 1, preenchidas: 3, total: 4 });
    const caidos = indicadoresDoMes([m(1, { resultado: "nao_encontrada" }), m(2, { resultado: "erro_http" })], "2026-10");
    expect(caidos.linksVivos).toEqual({ valor: 0, preenchidas: 2, total: 2 });
  });

  it("backlink false preenchido conta como dado (0 backlinks de verdade)", () => {
    const j = indicadoresDoMes([m(1, { backlink: false }), m(2, {})], "2026-10");
    expect(j.backlinks).toEqual({ valor: 0, preenchidas: 1, total: 2 });
  });
});

describe("o que acende quando o cadastro tiver o dado", () => {
  it("tier: o da matéria vence o do veículo; fora de 1 a 3 não conta", () => {
    expect(tierEfetivo(m(1, { tier: 2, tier_padrao: 1 }))).toBe(2);
    expect(tierEfetivo(m(1, { tier: null, tier_padrao: 1 }))).toBe(1);
    expect(tierEfetivo(m(1, { tier: 7, tier_padrao: null }))).toBeNull();
    const i = indicadoresDoMes([m(1, { tier: 1 }), m(2, { tier_padrao: 1 }), m(3, { tier: 2 }), m(4, {})], "2026-10");
    expect(i.tier1).toEqual({ valor: 2, preenchidas: 3, total: 4 });
    expect(i.tier2).toEqual({ valor: 1, preenchidas: 3, total: 4 });
  });

  it("porta-voz e pauta contam por nome, do maior para o menor", () => {
    const i = indicadoresDoMes(
      [m(1, { porta_voz: "Pessoa B", pauta: "Pauta 1" }), m(2, { porta_voz: "Pessoa A " }), m(3, { porta_voz: "Pessoa A" }), m(4, {})],
      "2026-10",
    );
    expect(i.porPortaVoz).toEqual({ valor: [["Pessoa A", 2], ["Pessoa B", 1]], preenchidas: 3, total: 4 });
    expect(i.porPauta).toEqual({ valor: [["Pauta 1", 1]], preenchidas: 1, total: 4 });
  });
});

describe("audiência potencial dos veículos (MOT-514)", () => {
  const a = (veiculo: string, mes: string, valor: number | string, campos: Partial<Audiencia> = {}): Audiencia => ({
    veiculo,
    metrica: "trafego_de_busca",
    mes_referencia: mes + "-01",
    valor,
    fonte: "semrush",
    ...campos,
  });

  it("o mesmo veículo em três matérias no mês soma a audiência dele uma vez", () => {
    const ms = [m(1, {}), m(2, { publicado_em: "2026-10-20" }), m(3, { publicado_em: "2026-10-31" }), m(4, { veiculo: "Revista Modelo" })];
    const i = indicadoresDoMes(ms, "2026-10", [a("Jornal Exemplo", "2026-10", 1000), a("Revista Modelo", "2026-10", "2500")]);
    expect(i.audiencia).toEqual({ valor: 3500, veiculos: 2, semDado: 0, soOutraMedida: 0, meses: ["2026-10"] });
  });

  it("o alcance de planilha gravado na matéria não entra", () => {
    const ms = [m(1, { alcance: 5000, alcance_fonte: "planilha" })];
    expect(indicadoresDoMes(ms, "2026-10").audiencia.valor).toBeNull();
  });

  it("só contam os veículos com matéria no mês do relatório", () => {
    const ms = [m(1, {}), m(2, { veiculo: "Revista Modelo", publicado_em: "2026-09-30" })];
    const i = indicadoresDoMes(ms, "2026-10", [a("Jornal Exemplo", "2026-10", 10), a("Revista Modelo", "2026-10", 99)]);
    expect(i.audiencia.valor).toBe(10);
    expect(i.audiencia.veiculos).toBe(1);
  });

  it("vale a medição mais nova até o mês, em qualquer ordem; a posterior ao mês nunca entra", () => {
    const medicoes = [a("J", "2026-08", 8), a("J", "2026-11", 11), a("J", "2026-09", 9), a("J", "2026-07", 7)];
    for (const lista of [medicoes, [...medicoes].reverse()]) {
      expect(audienciaDoMes(["J"], lista, "2026-10")).toMatchObject({ valor: 9, meses: ["2026-09"] });
    }
    expect(audienciaDoMes(["J"], [a("J", "2026-11", 11)], "2026-10").valor).toBeNull();
  });

  it("a medição vale até 3 meses para trás, também na virada do ano", () => {
    expect(audienciaDoMes(["J"], [a("J", "2026-11", 5)], "2027-02").valor).toBe(5);
    expect(audienciaDoMes(["J"], [a("J", "2026-10", 5)], "2027-02")).toMatchObject({ valor: null, semDado: 1 });
  });

  it("veículo só com visitantes únicos conta como sem dado e não entra na soma", () => {
    const so = [a("A", "2026-10", 900, { metrica: "visitantes_unicos" })];
    expect(audienciaDoMes(["A"], so, "2026-10")).toEqual({ valor: null, veiculos: 1, semDado: 1, soOutraMedida: 1, meses: [] });
    expect(audienciaDoMes(["A", "B"], [...so, a("B", "2026-10", 100)], "2026-10")).toMatchObject({ valor: 100, semDado: 1, soOutraMedida: 1 });
  });

  it("outra métrica ou outra fonte não entra na soma, nem no lugar da do Semrush; vencida nem é contada à parte", () => {
    const r = audienciaDoMes(
      ["A", "B", "C", "D"],
      [
        a("A", "2026-09", 100),
        a("A", "2026-10", 900, { metrica: "visitas" }),
        a("B", "2026-10", 50, { fonte: "similarweb" }),
        a("C", "2026-01", 70, { metrica: "visitas" }),
      ],
      "2026-10",
    );
    expect(r).toEqual({ valor: 100, veiculos: 4, semDado: 3, soOutraMedida: 1, meses: ["2026-09"] });
  });

  it("os meses das medições somadas aparecem todos, sem repetir; valor zero ou ilegível não é medição", () => {
    const r = audienciaDoMes(
      ["A", "B", "C", "D", "E"],
      [a("A", "2026-10", 1), a("B", "2026-10", 2), a("C", "2026-09", 3), a("D", "2026-10", 0), a("E", "2026-10", "x")],
      "2026-10",
    );
    expect(r).toEqual({ valor: 6, veiculos: 5, semDado: 2, soOutraMedida: 0, meses: ["2026-09", "2026-10"] });
  });
});
