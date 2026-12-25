import { describe, expect, it } from "vitest";
import type { Audiencia, CadastroDoCliente, Materia, TierDaMateria } from "../fonte";
import { audienciaDoMes, indicadoresDoMes, mesesComMateria, type MateriaDoMes } from "./mes";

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
    expect(vazio.tiers.tier1).toEqual({ valor: null, preenchidas: 0, total: 0, camadas: [] });
  });
});

describe("sem dado nunca vira zero", () => {
  const ms = [m(1, {}), m(2, {}), m(3, { tier: null, backlink: null })];
  const i = indicadoresDoMes(ms, "2026-10");

  it("campo ausente, null ou texto em branco = sem dado (null), não 0", () => {
    for (const c of [i.tiers.tier1, i.tiers.especializado, i.tiers.regional, i.tiers.semSubtipo, i.backlinks, i.entrevistas, i.porPortaVoz, i.porPauta]) {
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

describe("entrevistas, porta-voz e pauta pelo cadastro (MOT-519)", () => {
  type P = CadastroDoCliente["participacoes"][number];
  const p = (materia_id: number, participacao: string | null, porta_vozes: P["porta_vozes"] = [], pauta_id: number | null = null): P => ({ materia_id, participacao, porta_vozes, pauta_id });
  const voz = (id: number, nome: string, ativo = true) => ({ id, nome, cargo: null, ativo });
  const cad = (participacoes: P[]): CadastroDoCliente => ({
    participacoes,
    portaVozes: [voz(1, "Pessoa A"), voz(2, "Pessoa B", false)],
    pautas: [
      { id: 1, nome: "Pauta 1", origem: "proativa", ativa: true },
      { id: 2, nome: "Pauta 2", origem: "reativa", ativa: false },
    ],
  });
  const mes = (ms: MateriaDoMes[], ps: P[]) => indicadoresDoMes(ms, "2026-10", [], [], cad(ps));

  it("entrevista: aspa de release, menção e artigo não contam; a não classificada só baixa a cobertura", () => {
    const i = mes([1, 2, 3, 4, 5].map((id) => m(id, {})), [p(1, "entrevista"), p(2, "citacao_de_material"), p(3, "mencao"), p(4, "artigo_assinado"), p(5, null)]);
    expect(i.entrevistas).toEqual({ valor: 1, preenchidas: 4, total: 5, outrosTipos: [] });
  });

  it("entrevista marcada em release ou em post do veículo fica fora da conta, com a quantidade", () => {
    const i = mes([m(1, {}), m(2, { tipo_conteudo: "release" }), m(3, { tipo_conteudo: "post_do_veiculo" })], [p(1, "mencao"), p(2, "entrevista"), p(3, "entrevista")]);
    expect(i.entrevistas).toEqual({ valor: 0, preenchidas: 1, total: 1, outrosTipos: [["post_do_veiculo", 1], ["release", 1]] });
  });

  it("nenhuma classificada: sem dado, não 0", () => {
    const i = mes([m(1, {}), m(2, {})], [p(1, null)]);
    expect(i.entrevistas).toEqual({ valor: null, preenchidas: 0, total: 2, outrosTipos: [] });
    expect(i.porPortaVoz).toEqual({ valor: null, preenchidas: 0, total: 2, semPortaVoz: 0, mencionados: [], comVarios: false });
    expect(i.porPauta.valor).toBeNull();
  });

  it("a matéria conta para cada porta-voz com fala; sem porta-voz é diferente de não preenchido", () => {
    const i = mes([1, 2, 3, 4].map((id) => m(id, {})), [
      p(1, "entrevista", [{ id: 1, papel: "entrevistado" }, { id: 2, papel: "citado_de_material" }]),
      p(2, "artigo_assinado", [{ id: 2, papel: "autor" }]),
      p(3, "mencao"),
      p(4, null),
    ]);
    expect(i.porPortaVoz).toEqual({ valor: [["Pessoa B", 2], ["Pessoa A", 1]], preenchidas: 3, total: 4, semPortaVoz: 1, mencionados: [], comVarios: true });
  });

  it("mencionado sem fala sai à parte, e a matéria não vira sem porta-voz", () => {
    const i = mes([m(1, {})], [p(1, "mencao", [{ id: 1, papel: "mencionado" }])]);
    expect(i.porPortaVoz).toEqual({ valor: [], preenchidas: 1, total: 1, semPortaVoz: 0, mencionados: [["Pessoa A", 1]], comVarios: false });
  });

  it("porta-voz sem a participação classificada conta como preenchido", () => {
    expect(mes([m(1, {})], [p(1, null, [{ id: 1, papel: "entrevistado" }])]).porPortaVoz).toMatchObject({ valor: [["Pessoa A", 1]], preenchidas: 1, semPortaVoz: 0 });
  });

  it("por pauta: matérias, entrevistas e backlinks, com a origem, da maior para a menor; falta de dado fica nula", () => {
    const ms = [m(1, { backlink: true }), m(2, { backlink: false }), m(3, {}), m(4, {}), m(5, { tipo_conteudo: "release" })];
    const i = mes(ms, [p(1, "entrevista", [], 2), p(2, "mencao", [], 2), p(3, null, [], 1), p(5, "entrevista", [], 2)]);
    expect(i.porPauta).toEqual({
      valor: [
        { nome: "Pauta 2", origem: "reativa", materias: 3, entrevistas: { valor: 1, preenchidas: 2, total: 2 }, backlinks: { valor: 1, preenchidas: 2, total: 3 } },
        { nome: "Pauta 1", origem: "proativa", materias: 1, entrevistas: { valor: null, preenchidas: 0, total: 1 }, backlinks: { valor: null, preenchidas: 0, total: 1 } },
      ],
      preenchidas: 4,
      total: 5,
    });
  });

  it("id que o cadastro lido não tem conta sem nome, em vez de sumir; participação de outro mês não entra", () => {
    const i = mes([m(1, {}), m(2, { publicado_em: "2026-09-30" })], [p(1, "entrevista", [{ id: 9, papel: "entrevistado" }], 9), p(2, "entrevista", [{ id: 1, papel: "entrevistado" }], 1)]);
    expect(i.entrevistas.valor).toBe(1);
    expect(i.porPortaVoz.valor).toEqual([[null, 1]]);
    expect(i.porPauta.valor).toEqual([{ nome: null, origem: null, materias: 1, entrevistas: { valor: 1, preenchidas: 1, total: 1 }, backlinks: { valor: null, preenchidas: 0, total: 1 } }]);
  });

  it("pauta preenchida em parte: o zero de entrevistas e de backlinks vem com a cobertura", () => {
    const i = mes([m(1, { backlink: false }), ...[2, 3, 4, 5].map((id) => m(id, {}))], [p(1, "mencao", [], 1), ...[2, 3, 4, 5].map((id) => p(id, null, [], 1))]);
    expect(i.porPauta.valor).toEqual([
      { nome: "Pauta 1", origem: "proativa", materias: 5, entrevistas: { valor: 0, preenchidas: 1, total: 5 }, backlinks: { valor: 0, preenchidas: 1, total: 5 } },
    ]);
  });
});

describe("Tier 1 e Tier 2 pelo tier efetivo do banco (MOT-519)", () => {
  const t = (materia_id: number, tier: number | null, camada: string | null = "veiculo", subtipo_tier2: string | null = null): TierDaMateria => ({ materia_id, tier, camada, subtipo_tier2 });
  const tiersDe = (ms: MateriaDoMes[], tiers: TierDaMateria[]) => indicadoresDoMes(ms, "2026-10", [], tiers).tiers;

  it("vale o tier que o banco devolveu, mesmo com outro gravado na matéria", () => {
    const r = tiersDe([m(1, { tier: 1 }), m(2, { tier: 1 })], [t(1, 2, "cliente", "especializado"), t(2, null, null)]);
    expect(r.tier1).toEqual({ valor: 0, preenchidas: 1, total: 2, camadas: [] });
    expect(r.especializado).toEqual({ valor: 1, preenchidas: 1, total: 2, camadas: [["cliente", 1]] });
  });

  it("cada linha conta as suas, com quantas cada camada decidiu, da que vale mais para a que vale menos", () => {
    const ms = [1, 2, 3, 4, 5, 6, 7, 8].map((id) => m(id, {}));
    const r = tiersDe(ms, [
      t(1, 1), t(2, 1, "materia"), t(3, 1), t(4, 2, "setor", "especializado"),
      t(5, 2, "cliente", "regional_premium"), t(6, 2, "materia"), t(7, 3), t(8, null, null),
    ]);
    expect(r.tier1).toEqual({ valor: 3, preenchidas: 7, total: 8, camadas: [["materia", 1], ["veiculo", 2]] });
    expect(r.especializado).toEqual({ valor: 1, preenchidas: 7, total: 8, camadas: [["setor", 1]] });
    expect(r.regional).toEqual({ valor: 1, preenchidas: 7, total: 8, camadas: [["cliente", 1]] });
    expect(r.semSubtipo).toEqual({ valor: 1, preenchidas: 7, total: 8, camadas: [["materia", 1]] });
  });

  it("só o tipo matéria conta; os outros tipos do mês saem à parte, com a quantidade, e seguem nas inserções", () => {
    const ms = [m(1, {}), m(2, { tipo_conteudo: "conteudo_de_marca" }), m(3, { tipo_conteudo: "post_do_veiculo" }), m(4, { tipo_conteudo: "conteudo_de_marca" })];
    const i = indicadoresDoMes(ms, "2026-10", [], ms.map((x) => t(x.id, 1)));
    expect(i.tiers.tier1).toEqual({ valor: 1, preenchidas: 1, total: 1, camadas: [["veiculo", 1]] });
    expect(i.tiers.outrosTipos).toEqual([["conteudo_de_marca", 2], ["post_do_veiculo", 1]]);
    expect(i.insercoes).toBe(4);
  });

  it("mês só com outros tipos: sem dado, não 0", () => {
    expect(tiersDe([m(1, { tipo_conteudo: "release" })], [t(1, 1)]).tier1).toEqual({ valor: null, preenchidas: 0, total: 0, camadas: [] });
  });

  it("tier fora de 1 a 3 conta como sem tier; matéria que a leitura não trouxe é não lida; a de outro mês e a de outro tipo não entram", () => {
    const ms = [m(1, {}), m(2, {}), m(3, {}), m(4, { publicado_em: "2026-09-30" }), m(5, { tipo_conteudo: "release" })];
    expect(tiersDe(ms, [t(1, 1), t(2, 7), t(4, 1)]).tier1).toEqual({ valor: 1, preenchidas: 1, total: 3, camadas: [["veiculo", 1]] });
    expect(tiersDe(ms, [t(2, 7)]).tier1.valor).toBeNull();
    expect(tiersDe(ms, [t(1, 1), t(2, 7), t(4, 1)]).naoLidas).toBe(1);
    expect(tiersDe(ms, []).naoLidas).toBe(3);
    expect(tiersDe(ms, [t(1, null, null), t(2, null, null), t(3, 1)]).naoLidas).toBe(0);
  });

  it("subtipo que a tela não conhece vai para a linha sem subtipo, e não some do Tier 2", () => {
    const r = tiersDe([m(1, {})], [t(1, 2, "veiculo", "novo")]);
    expect([r.especializado.valor, r.regional.valor, r.semSubtipo.valor]).toEqual([0, 0, 1]);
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

describe("cada site conta uma vez (MOT-541)", () => {
  const a = (veiculo: string, site: string | null, valor: number | string, campos: Partial<Audiencia> = {}): Audiencia => ({
    veiculo,
    metrica: "trafego_de_busca",
    mes_referencia: "2026-10-01",
    valor,
    fonte: "semrush",
    site,
    base: "br",
    ...campos,
  });

  it("dois veículos no mesmo site, os dois com matéria no mês, não dobram a audiência", () => {
    const ms = [m(1, { veiculo: "Jornal Exemplo" }), m(2, { veiculo: "Exemplo Jornal" }), m(3, { veiculo: "Revista Modelo" })];
    const medicoes = [a("Jornal Exemplo", "jornal.example", 1000), a("Exemplo Jornal", "jornal.example", 1000), a("Revista Modelo", "revista.example", 200)];
    expect(indicadoresDoMes(ms, "2026-10", medicoes).audiencia).toEqual({ valor: 1200, veiculos: 3, semDado: 0, soOutraMedida: 0, meses: ["2026-10"] });
    // o mesmo valor em sites diferentes soma os dois
    expect(audienciaDoMes(["A", "B"], [a("A", "a.example", 1000), a("B", "b.example", 1000)], "2026-10").valor).toBe(2000);
  });

  it("no mesmo site com medições de meses diferentes, vale a mais nova, em qualquer ordem", () => {
    const lista = [a("A", "a.example", 5, { mes_referencia: "2026-08-01" }), a("B", "a.example", 7, { mes_referencia: "2026-09-01" })];
    for (const l of [lista, [...lista].reverse()]) {
      expect(audienciaDoMes(["A", "B"], l, "2026-10")).toEqual({ valor: 7, veiculos: 2, semDado: 0, soOutraMedida: 0, meses: ["2026-09"] });
    }
  });

  it("com o portal e a parte no mês, entra só o portal; só com a parte, entra a parte", () => {
    const portal = a("Portal", "portal.example", 100);
    for (const site of ["folha.portal.example", "portal.example/secao", "x.folha.portal.example/secao"]) {
      const parte = a("Folha", site, 30, { mes_referencia: "2026-09-01" });
      for (const l of [[portal, parte], [parte, portal]]) {
        expect(audienciaDoMes(["Portal", "Folha"], l, "2026-10"), site).toEqual({ valor: 100, veiculos: 2, semDado: 0, soOutraMedida: 0, meses: ["2026-10"] });
      }
      expect(audienciaDoMes(["Folha"], [portal, parte], "2026-10").valor, site).toBe(30);
    }
  });

  it("nome parecido não é parte: outro domínio que termina igual e duas seções do mesmo portal somam", () => {
    expect(audienciaDoMes(["A", "B"], [a("A", "portal.example", 100), a("B", "meuportal.example", 30)], "2026-10").valor).toBe(130);
    expect(audienciaDoMes(["A", "B"], [a("A", "portal.example/a", 100), a("B", "portal.example/b", 30)], "2026-10").valor).toBe(130);
  });

  it("portal com zero medido não tira a parte da conta", () => {
    const r = audienciaDoMes(["Portal", "Folha"], [a("Portal", "portal.example", 0), a("Folha", "folha.portal.example", 30)], "2026-10");
    expect(r).toMatchObject({ valor: 30, semDado: 1 });
  });

  it("portal com matéria e sem medição nenhuma não tira a parte da conta, e aparece como sem dado", () => {
    const ms = [m(1, { veiculo: "Portal" }), m(2, { veiculo: "Folha" })];
    const parte = a("Folha", "folha.portal.example", 30);
    expect(indicadoresDoMes(ms, "2026-10", [parte]).audiencia).toEqual({ valor: 30, veiculos: 2, semDado: 1, soOutraMedida: 0, meses: ["2026-10"] });
  });

  it("zero medido é sem dado, não volta para a medição mais velha nem conta como outra medida", () => {
    const l = [a("A", "a.example", 0), a("A", "a.example", 500, { mes_referencia: "2026-09-01" }), a("A", null, 9, { metrica: "visitas", base: null })];
    expect(audienciaDoMes(["A"], l, "2026-10")).toEqual({ valor: null, veiculos: 1, semDado: 1, soOutraMedida: 0, meses: [] });
  });

  it("outra métrica com zero não conta como outra medida, e valor vazio não é medição", () => {
    expect(audienciaDoMes(["A"], [a("A", null, 0, { metrica: "visitas", base: null })], "2026-10")).toMatchObject({ semDado: 1, soOutraMedida: 0 });
    const l = [a("A", "a.example", ""), a("A", "a.example", 5, { mes_referencia: "2026-09-01" })];
    expect(audienciaDoMes(["A"], l, "2026-10").valor).toBe(5);
  });

  it("medição de outra base de país não entra na soma e conta como outra medida", () => {
    const l = [a("A", "a.example", 900, { base: "us" }), a("B", "b.example", 10)];
    expect(audienciaDoMes(["A", "B"], l, "2026-10")).toEqual({ valor: 10, veiculos: 2, semDado: 1, soOutraMedida: 1, meses: ["2026-10"] });
  });
});
