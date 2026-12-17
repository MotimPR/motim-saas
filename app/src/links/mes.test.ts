import { describe, expect, it } from "vitest";
import type { Materia } from "../fonte";
import { indicadoresDoMes, mesesComMateria, tierEfetivo, type MateriaDoMes } from "./mes";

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
  const ms = [m(1, {}), m(2, {}), m(3, { tier: null, tier_padrao: null, alcance: null, backlink: null, porta_voz: "  ", pauta: "" })];
  const i = indicadoresDoMes(ms, "2026-10");

  it("campo ausente, null ou texto em branco = sem dado (null), não 0", () => {
    for (const c of [i.tier1, i.tier2, i.backlinks, i.impactos, i.porPortaVoz, i.porPauta]) {
      expect(c.valor).toBeNull();
      expect(c.preenchidas).toBe(0);
      expect(c.total).toBe(3);
    }
    expect(i.fontesDoAlcance).toEqual([]);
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

  it("alcance em texto vazio não conta como preenchido (nit da revisão da #128)", () => {
    const j = indicadoresDoMes([m(1, { alcance: "", alcance_fonte: "Fonte A" }), m(2, { alcance: "  ", alcance_fonte: "Fonte A" })], "2026-10");
    expect(j.impactos.valor).toBeNull();
    expect(j.fontesDoAlcance).toEqual([]);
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

  it("impactos somam o alcance (também quando vem como texto) e guardam as fontes", () => {
    const i = indicadoresDoMes(
      [m(1, { alcance: 1000, alcance_fonte: "Fonte B" }), m(2, { alcance: "2500", alcance_fonte: "Fonte A" }), m(3, { alcance: -5, alcance_fonte: "Fonte C" }), m(4, {})],
      "2026-10",
    );
    expect(i.impactos).toEqual({ valor: 3500, preenchidas: 2, total: 4 });
    expect(i.fontesDoAlcance).toEqual(["Fonte A", "Fonte B"]);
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
