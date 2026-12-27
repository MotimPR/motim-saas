import { describe, expect, it } from "vitest";
import { eventoDe, eventosDeExemplo } from "../demo/eventos";
import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import {
  conferir, conferirEventos, conferirHistorico, erroDeGravacao, erroDeLeitura, filtrar, FormatoInesperado, FORMATOS, grupoDe, intervaloInvertido, linkSeguro,
  linhasDaMudanca, NAO_ENCONTRADO, nomeDoGrupo, ondeE, ONLINE, opcoes, oQueMudou, parecidos, preenchidos, preparar, quandoE, rascunhoDe, SEGMENTOS, SEM_FILTRO, temFiltro, UFS,
  valorDoHistorico, type Evento, type Filtros, type Rascunho,
} from "./regras";
import T from "./textos.json";

// As regras da agenda de eventos (P-MOT-28). Eventos INVENTADOS (src/demo/eventos.ts).
const HOJE = "2027-03-10";
const e = (id: number, x: Partial<Evento> = {}) => eventoDe(id, x);
const f = (x: Partial<Filtros>): Filtros => ({ ...SEM_FILTRO, ...x });
const ids = (eventos: Evento[], x: Partial<Filtros>) => filtrar(preparar(eventos), f(x), HOJE).map((i) => i.e.id);

describe("o que veio do banco", () => {
  it("aceita a linha inteira, com null no que não foi encontrado", () => {
    expect(conferirEventos([e(1)])).toHaveLength(1);
    expect(conferirEventos(eventosDeExemplo(HOJE, 40))).toHaveLength(40);
  });

  it("coluna que não veio é erro de formato, e não 'não encontrado'", () => {
    for (const campo of Object.keys(e(1))) {
      const linha: Record<string, unknown> = { ...e(1) };
      delete linha[campo];
      expect(() => conferirEventos([linha]), campo).toThrow(FormatoInesperado);
    }
  });

  it("recusa tipo trocado", () => {
    const errados: Array<Record<string, unknown>> = [{ id: "1" }, { nome: "" }, { inicio: "10/04/2027" }, { fontes: "a" }, { outros_segmentos: null }, { acompanhado: null }, { cidade: 3 }, { prazo: 0 }];
    for (const x of errados) expect(() => conferirEventos([{ ...e(1), ...x }]), JSON.stringify(x)).toThrow(FormatoInesperado);
    expect(() => conferirEventos([null])).toThrow(FormatoInesperado);
  });

  it("confere o histórico do mesmo jeito", () => {
    const m = { quando: "2027-01-02T10:00:00Z", tipo: "mudanca", campos: { cidade: { de: null, para: "Recife" } }, por_email: null };
    expect(conferirHistorico([m])).toHaveLength(1);
    for (const x of [{ quando: "ontem" }, { campos: null }, { campos: { cidade: "Recife" } }, { por_email: undefined }]) expect(() => conferirHistorico([{ ...m, ...x }])).toThrow(FormatoInesperado);
  });
});

describe("como cada coisa aparece", () => {
  it("a data: dia, período, mês, ano e nenhuma", () => {
    expect(quandoE(e(1, { inicio: "2027-04-10" }))).toBe("10/04/2027");
    expect(quandoE(e(1, { inicio: "2027-04-10", fim: "2027-04-10" }))).toBe("10/04/2027");
    expect(quandoE(e(1, { inicio: "2027-04-10", fim: "2027-04-12" }))).toBe("10/04/2027 a 12/04/2027");
    expect(quandoE(e(1, { previsto: "2027-04" }))).toBe("abril de 2027, dia não encontrado");
    expect(quandoE(e(1, { previsto: "2027" }))).toBe("2027, dia não encontrado");
    expect(quandoE(e(1))).toBeNull();
  });

  it("o lugar: o online sem cidade é online, e não 'não encontrada'", () => {
    expect(ondeE(e(1, { cidade: "Recife", uf: "PE" }))).toBe("Recife, PE");
    expect(ondeE(e(1, { cidade: "Recife" }))).toBe("Recife");
    expect(ondeE(e(1, { uf: "PE" }))).toBe("PE");
    expect(ondeE(e(1, { modalidade: "online" }))).toBe("Online");
    expect(ondeE(e(1, { modalidade: "presencial" }))).toBeNull();
  });

  it("só http e https viram link, sem usuário nem senha", () => {
    expect(linkSeguro("https://exemplo.test/a")).toBe("https://exemplo.test/a");
    expect(linkSeguro("http://exemplo.test/")).toBe("http://exemplo.test/");
    for (const ruim of ["javascript:alert(1)", "https://banco.test@exemplo.test/", "exemplo.test", "", null]) expect(linkSeguro(ruim)).toBeNull();
  });

  it("o valor no histórico: vazio nunca é zero nem 'null'", () => {
    expect(valorDoHistorico("prazo", null)).toBe("não encontrado");
    expect(valorDoHistorico("outros_segmentos", [])).toBe("não encontrado");
    expect(valorDoHistorico("prazo", "2027-04-10")).toBe("10/04/2027");
    expect(valorDoHistorico("previsto", "2027-04")).toBe("abril de 2027");
    expect(valorDoHistorico("porta", "cota")).toBe("Cota de patrocínio");
    expect(valorDoHistorico("porta", "constructor")).toBe("constructor");
    expect(valorDoHistorico("acompanhado", false)).toBe("não");
    expect(valorDoHistorico("excluido_em", "2027-04-10T01:30:00+00:00")).toBe("09/04/2027 22:30"); // hora de São Paulo
  });
});

describe("o histórico", () => {
  const linhas = (campos: Record<string, { de: unknown; para: unknown }>, tipo = "mudanca") => linhasDaMudanca({ quando: "2027-01-02T10:00:00Z", tipo, campos, por_email: null });

  it("excluir e restaurar aparecem como uma ação, sem 'não encontrado' no lugar de vazio", () => {
    expect(linhas({ excluido_em: { de: null, para: "2027-01-02T10:00:00Z" }, motivo_exclusao: { de: null, para: "Repetido" }, acompanhado: { de: true, para: false } })).toEqual(["Excluído da agenda. Motivo: Repetido", "Acompanhado: de sim para não"]);
    expect(linhas({ motivo_exclusao: { de: "Repetido", para: null }, excluido_em: { de: "2027-01-02T10:00:00Z", para: null } })).toEqual(["Restaurado na agenda"]);
  });

  it("os campos vêm na ordem da ficha, e o que a tela não conhece aparece como veio", () => {
    expect(linhas({ novo_campo: { de: 1, para: 2 }, prazo: { de: null, para: "2027-02-01" }, nome: { de: "A", para: "B" } })).toEqual(["novo_campo: de 1 para 2", "Nome do evento: de A para B", "Prazo: de não encontrado para 01/02/2027"]);
    expect(linhas({}, "inclusao")).toEqual(["Incluído na base"]);
  });
});

describe("ordem e filtros", () => {
  const eventos = [
    e(1),
    e(2, { previsto: "2027" }),
    e(3, { previsto: "2027-04" }),
    e(4, { inicio: "2027-04-30" }),
    e(5, { inicio: "2027-04-02", fim: "2027-04-04", cidade: "São Paulo", uf: "SP", segmento: "Saúde", porta: "cota" }),
    e(6, { inicio: "2027-03-08", fim: "2027-03-10", cidade: "Sao Paulo", segmento: "Educação", outros_segmentos: ["Saúde"], acompanhado: true }),
    e(7, { inicio: "2027-03-08", fim: "2027-03-09", modalidade: "online" }),
    e(8, { previsto: "2027-02" }),
    e(9, { previsto: "2026" }),
  ];

  it("vem por data; o sem dia fica depois dos dias do mês, e o sem data no fim", () => {
    expect(preparar(eventos).map((i) => i.e.id)).toEqual([9, 8, 6, 7, 5, 4, 3, 2, 1]);
    expect(preparar(eventos).map(grupoDe)).toEqual(["2026", "2027-02", "2027-03", "2027-03", "2027-04", "2027-04", "2027-04", "2027", "9999"]);
    expect(["2027-04", "2027", "9999"].map(nomeDoGrupo)).toEqual(["abril de 2027", "2027, mês não encontrado", "Data não encontrada"]);
  });

  it("de hoje em diante: o que termina hoje fica, o de ontem sai, e o sem data fica", () => {
    expect(ids(eventos, {})).toEqual([6, 5, 4, 3, 2, 1]);
    expect(ids(eventos, { quando: "passados" })).toEqual([9, 8, 7]);
    expect(ids(eventos, { quando: "todos" })).toHaveLength(9);
    expect(ids(eventos, { quando: "sem_dia" })).toEqual([9, 8, 3, 2, 1]);
  });

  it("entre duas datas: basta um dia cair dentro, e o sem data nenhuma fica fora", () => {
    expect(ids(eventos, { quando: "entre", de: "2027-04-04", ate: "2027-04-29" })).toEqual([5, 3, 2]);
    expect(ids(eventos, { quando: "entre", de: "2027-04-05", ate: "2027-04-29" })).toEqual([3, 2]);
    expect(ids(eventos, { quando: "entre", ate: "2027-03-08" })).toEqual([9, 8, 6, 7, 2]);
    expect(ids(eventos, { quando: "entre" })).not.toContain(1);
    expect(intervaloInvertido(f({ quando: "entre", de: "2027-04-02", ate: "2027-04-01" }))).toBe(true);
    expect(intervaloInvertido(f({ quando: "entre", de: "2027-04-02" }))).toBe(false);
  });

  it("cidade, segmento, porta e acompanhados", () => {
    const todos = { quando: "todos" } as const;
    expect(ids(eventos, { ...todos, cidade: "sao paulo" })).toEqual([6, 5]);
    expect(ids(eventos, { ...todos, cidade: ONLINE })).toEqual([7]);
    expect(ids(eventos, { ...todos, segmento: "Saúde" })).toEqual([6, 5]);
    expect(ids(eventos, { ...todos, porta: "cota" })).toEqual([5]);
    expect(ids(eventos, { ...todos, porta: NAO_ENCONTRADO })).toHaveLength(8);
    expect(ids(eventos, { ...todos, acompanhados: true })).toEqual([6]);
  });

  it("a busca não liga para acento, caixa nem ordem das palavras", () => {
    const l = [e(1, { nome: "Fórum da Indústria", cidade: "Belém" }), e(2, { nome: "Feira da Indústria" })];
    expect(ids(l, { busca: " INDUSTRIA  forum " })).toEqual([1]);
    expect(ids(l, { busca: "belem" })).toEqual([1]);
    expect(ids(l, { busca: "." })).toEqual([]);
  });

  it("as opções contam com os outros filtros, e o que falta vem por último", () => {
    const o = (x: Partial<Filtros>, l: "cidade" | "segmento" | "porta") => opcoes(preparar(eventos), f(x), HOJE, l).map((p) => `${p.nome}=${p.n}`);
    expect(o({ quando: "todos" }, "cidade")).toEqual(["Sao Paulo=2", "não encontrada=6", "Online, sem cidade=1"]);
    expect(o({ quando: "todos", cidade: "sao paulo" }, "segmento")).toEqual(["Educação=1", "Saúde=2"]);
    expect(o({ quando: "todos", segmento: "Educação" }, "porta")).toEqual(["não encontrada=1"]);
    expect(o({ quando: "passados", porta: "cota" }, "porta")).toEqual(["Cota de patrocínio=0", "não encontrada=3"]); // a escolhida não some
  });

  it("diz quando há filtro", () => {
    expect(temFiltro(SEM_FILTRO)).toBe(false);
    expect(temFiltro(f({ quando: "todos" }))).toBe(true);
    expect(temFiltro(f({ acompanhados: true }))).toBe(true);
  });
});

describe("incluir e corrigir", () => {
  const cheio = e(9, {
    nome: "Congresso Exemplo", inicio: "2027-04-10", fim: "2027-04-12", cidade: "Recife", uf: "PE", segmento: "Saúde", outros_segmentos: ["Educação", "IA e dados"],
    porta: "candidatura", porta_situacao: "aberta", porta_link: "https://exemplo.test/p", prazo: "2027-03-20", porta_conferida_em: "2027-03-01",
  });
  const mandaria = (ev: Evento, x: Partial<Rascunho>) => {
    const c = conferir({ ...rascunhoDe(ev), ...x }, [], ev);
    if (!c.ok) throw new Error(JSON.stringify(c.problemas));
    return oQueMudou(ev, c.dados);
  };
  const problemas = (x: Partial<Rascunho>, digitados: string[] = []) => {
    const c = conferir({ ...rascunhoDe(cheio), ...x }, digitados);
    return c.ok ? {} : c.problemas;
  };

  it("abrir e gravar sem mexer não manda nada, em evento de todo tipo", () => {
    for (const ev of [cheio, e(1), e(2, { previsto: "2027-04" }), e(3, { previsto: "2027" }), ...eventosDeExemplo(HOJE, 60)]) expect(mandaria(ev, {}), ev.nome).toEqual({});
  });

  it("só vai o campo que mudou; espaço a mais não é mudança, e limpar manda null", () => {
    expect(mandaria(cheio, { cidade: "Olinda" })).toEqual({ cidade: "Olinda" });
    expect(mandaria(cheio, { nome: "  Congresso \n Exemplo " })).toEqual({});
    expect(mandaria(cheio, { cidade: "  " })).toEqual({ cidade: null });
    expect(mandaria(cheio, { outros_segmentos: ["IA e dados", "Educação"] })).toEqual({});
  });

  it("texto gravado com espaço sobrando ou quebra de linha não vai junto na correção de outro campo", () => {
    const torto = e(6, { local: "Centro  de\nConvenções", organizador: " Associação Exemplo ", data_origem: " ", observacao: "Linha um.\n\nLinha dois." });
    expect(mandaria(torto, {})).toEqual({});
    expect(mandaria(torto, { uf: "PE" })).toEqual({ uf: "PE" });
    expect(mandaria(torto, { local: "Centro de Eventos", organizador: "" })).toEqual({ local: "Centro de Eventos", organizador: null });
  });

  it("trocar o dia pela previsão limpa o dia junto, como o banco exige", () => {
    expect(mandaria(cheio, { data: "previsto", ano: "2027", mes: "05" })).toEqual({ inicio: null, fim: null, previsto: "2027-05" });
    expect(mandaria(cheio, { data: "nenhuma" })).toEqual({ inicio: null, fim: null });
    expect(mandaria(e(2, { previsto: "2027-04" }), { data: "dia", inicio: "2027-04-09" })).toEqual({ inicio: "2027-04-09", previsto: null });
  });

  it("tirar a porta leva a situação, o link e o prazo", () => {
    expect(mandaria(cheio, { porta: "" })).toEqual({ porta: null, porta_situacao: null, porta_link: null, prazo: null });
  });

  it("o segmento principal não se repete entre os outros", () => {
    expect(mandaria(cheio, { segmento: "Educação" })).toEqual({ segmento: "Educação", outros_segmentos: ["IA e dados"] });
  });

  it("o que já estava gravado e a tela não aceitaria hoje não trava os outros campos, nem vai junto", () => {
    const antigo = { ...cheio, link: "https://banco.test@exemplo.test/x", porta_link: "https://a@exemplo.test/", outros_segmentos: ["Saúde", "Educação"] };
    expect(mandaria(antigo, { cidade: "Olinda" })).toEqual({ cidade: "Olinda" });
    expect(() => mandaria(antigo, { link: "https://outro@exemplo.test/x" })).toThrow('{"link":"link"}');
    expect(mandaria(antigo, { outros_segmentos: ["Saúde"] })).toEqual({ outros_segmentos: [] });
  });

  it("data digitada pela metade é problema, e não data apagada", () => {
    expect(problemas({ prazo: "" }, ["prazo"])).toEqual({ prazo: "data" });
    expect(problemas({ fim: "" }, ["fim"])).toEqual({ fim: "data" });
    expect(problemas({ inicio: "" }, ["inicio"])).toEqual({ inicio: "data" });
    expect(problemas({ inicio: "" })).toEqual({ inicio: "inicio" });
  });

  it("aponta o campo errado", () => {
    expect(problemas({ nome: " " })).toEqual({ nome: "nome" });
    expect(problemas({ nome: "a".repeat(301) })).toEqual({ nome: "longo" });
    for (const link of ["", "exemplo.test", "javascript:alert(1)", "https://exemplo.test/a b", "https:exemplo.test/a", "https:/exemplo.test", "HTTPS://exemplo.test/", "https://banco.test@exemplo.test/"]) expect(problemas({ link }), link).toEqual({ link: "link" });
    expect(problemas({ porta_link: "exemplo.test" })).toEqual({ porta_link: "link" });
    expect(problemas({ fim: "2027-04-09" })).toEqual({ fim: "fim" });
    expect(problemas({ inicio: "2019-12-31" })).toMatchObject({ inicio: "data" });
    expect(problemas({ prazo: "2040-01-01" })).toEqual({ prazo: "data" });
    expect(problemas({ data: "previsto", ano: "" })).toEqual({ ano: "ano" });
  });

  it("no evento novo vai só o preenchido", () => {
    const c = conferir({ ...rascunhoDe(null), nome: "Novo", link: "https://exemplo.test/n", data: "nenhuma" });
    expect(c.ok && preenchidos(c.dados)).toEqual({ nome: "Novo", link: "https://exemplo.test/n", perfil: "mercado" });
  });

  it("acha o nome parecido, sem confundir por palavra comum", () => {
    const base = [e(1, { nome: "Expo Alfa Beta 2027" }), e(2, { nome: "Congresso Brasileiro de Saúde Gama" }), e(3, { nome: "Alfa" }), e(4, { nome: "Fórum Delta" })];
    const nomes = (t: string, menos?: number) => parecidos(base, t, menos).map((x) => x.id);
    expect(nomes("expo alfa beta")).toEqual([1]);
    expect(nomes("Alfa Beta Expo, 5ª edição")).toEqual([1]);
    expect(nomes("Congresso Brasileiro de Direito")).toEqual([]);
    expect(nomes("Congresso Delta")).toEqual([4]);
    expect(nomes("Congresso")).toEqual([]);
    expect(nomes("expo alfa beta", 1)).toEqual([]);
  });

  it("as listas do formulário são as do banco", () => {
    expect([SEGMENTOS.length, FORMATOS.length, UFS.length]).toEqual([16, 8, 27]);
    expect(new Set([...SEGMENTOS, ...FORMATOS, ...UFS]).size).toBe(51);
  });
});

describe("erros", () => {
  it("cada código da gravação tem a sua frase, e nenhuma é a do banco", () => {
    const de = (codigo?: string, detalhe?: string) => erroDeGravacao(new ErroDeGravacao("TEXTO DO BANCO", codigo, detalhe));
    expect(de("23505", "id 812")).toEqual({ frase: T.erros.repetido, id: 812 });
    expect(de("23505", "Key (lower(nome))=(x) already exists.")).toEqual({ frase: T.erros.repetido_agora, reler: true });
    expect(de("23505", "Key (lower(nome))=(fórum id 2027) already exists.").id).toBeUndefined(); // o "id" de dentro do nome
    expect(de("23505")).toEqual({ frase: T.erros.repetido_agora, reler: true });
    expect(de("P0002")).toEqual({ frase: T.erros.sumiu, reler: true });
    expect(de("54000").frase).toContain("30 eventos acompanhados");
    const frases = ["42501", "P0002", "54000", "22007", "23502", "23514", "PGRST106"].map((c) => de(c).frase);
    expect(new Set(frases).size).toBe(frases.length);
    expect(de("22008")).toEqual(de("22007"));
    expect(de("23514")).toEqual({ frase: T.erros.regra, reler: true });
    expect(de("22P02")).toEqual({ frase: T.erros.regra });
    expect(erroDeGravacao(new ErroDeGravacao("x", "23514"), true)).toEqual({ frase: T.erros.regra_na_correcao, reler: true });
    expect(erroDeGravacao(new ErroDeGravacao("x", "23502"), true)).toEqual(de("23502")); // só o check muda de frase
    for (const c of ["XX000", "", undefined]) expect(de(c)).toEqual({ frase: T.erros.geral });
    expect(erroDeGravacao(new TypeError("Failed to fetch"))).toEqual({ frase: T.erros.geral });
  });

  it("a leitura separa o que não está ligado, o que não pode e o que falhou", () => {
    const de = (codigo?: string) => erroDeLeitura(new ErroDeLeitura("x", codigo));
    expect([de("PGRST106"), de("PGRST202"), de("42501"), de("57014"), de()]).toEqual(["nao_ligado", "nao_ligado", "sem_acesso", "falhou", "falhou"]);
    expect(erroDeLeitura(new FormatoInesperado("x"))).toBe("formato");
    expect(erroDeLeitura(new Error("x"))).toBe("falhou");
  });
});
