import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { Estado } from "./acesso";
import { App } from "./App";
import { Cockpit } from "./cockpit/Cockpit";
import { TEXTOS_PADRAO, type Textos } from "./cockpit/painel";
import { BASE_PEQUENA, basePequena, lerTaxasDoCockpit, TaxasInvalidas, type TaxasDoCockpit } from "./cockpit/taxas";
import { COCKPIT_DEMO, FILA_DEMO, RELACIONAMENTOS_DEMO, TAXAS_DEMO } from "./demo/cockpit";
import { LEITURA_DEMO } from "./demo/dados";
import { fonteDemo } from "./demo/demo";
import { ErroDeLeitura } from "./fonte";
import { acessoFixo, fonteCom, marcarTodos } from "./testes_apoio";

// As taxas do Cockpit (MOT-522). Números e qualificadores INVENTADOS (src/demo/cockpit.ts).

const membro: Estado = { tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" };
const T = TEXTOS_PADRAO;
const X = T.taxas;
const SENTINELA = "SENTINELA-NAO-PODE-SAIR";
const TITULO = "Taxas de resposta e de reunião · 16/11 a 15/12/2026";

beforeEach(() => window.history.replaceState(null, "", "/cockpit"));
afterEach(cleanup);

function copia(): TaxasDoCockpit {
  return structuredClone(TAXAS_DEMO);
}

function fonteDas(taxas: unknown) {
  return fonteCom(
    LEITURA_DEMO,
    undefined,
    [],
    structuredClone(COCKPIT_DEMO),
    structuredClone(FILA_DEMO),
    structuredClone(RELACIONAMENTOS_DEMO),
    undefined,
    taxas,
  );
}

async function abrir(taxas: unknown = copia(), textos?: Textos) {
  const fonte = fonteDas(taxas);
  render(<Cockpit fonte={fonte} textos={textos} />);
  await waitFor(() => expect(secao().textContent).not.toContain((textos ?? T).taxas.carregando));
  return fonte;
}

function secao(): HTMLElement {
  return document.querySelector<HTMLElement>('section[aria-labelledby="t-taxas"]')!;
}

function cabecalhos(rotulo: string): string[] {
  const grupo = within(secao()).getByRole("group", { name: rotulo });
  return [...grupo.querySelectorAll("thead th")].map((th) => th.textContent ?? "");
}

function linhas(rotulo: string): string[][] {
  const grupo = within(secao()).getByRole("group", { name: rotulo });
  return [...grupo.querySelectorAll("tbody tr")].map((tr) => [...tr.children].map((td) => td.textContent ?? ""));
}

describe("as taxas na casca", () => {
  it("/cockpit mostra as taxas abaixo do Painel, pedidas uma vez, sem mudar os pedidos dos outros blocos", async () => {
    const fonte = fonteDas(copia());
    render(<App acesso={acessoFixo(membro)} fonte={fonte} />);
    await screen.findByRole("heading", { name: TITULO });
    await screen.findByRole("heading", { name: "Atividades de 15/12/2026" });
    expect(fonte.pedidosTaxas).toEqual(["taxas padrão"]);
    expect(fonte.pedidos).toEqual(["cockpit padrão"]);
    expect(fonte.pedidosFila).toEqual(["fila padrão"]);
    expect(fonte.pedidosRelacionamentos).toEqual(["relacionamentos padrão"]);
    const funil = document.querySelector('section[aria-labelledby="t-painel"]')!;
    expect(funil.compareDocumentPosition(secao()) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
  });

  it("trocar o dia do Painel pede as taxas daquele dia", async () => {
    const fonte = await abrir();
    fireEvent.change(await screen.findByLabelText(T.dia), { target: { value: "2026-12-10" } });
    await waitFor(() => expect(fonte.pedidosTaxas).toEqual(["taxas padrão", "taxas 2026-12-10"]));
  });

  it("a resposta atrasada de um dia anterior não substitui a do dia escolhido", async () => {
    const fonte = fonteDas(copia());
    const soltar: Array<(v: unknown) => void> = [];
    fonte.lerTaxas = () => new Promise((ok) => soltar.push(ok));
    render(<Cockpit fonte={fonte} />);
    fireEvent.change(await screen.findByLabelText(T.dia), { target: { value: "2026-12-10" } });
    await waitFor(() => expect(soltar).toHaveLength(2));
    soltar[1]!({ ...copia(), dia: "2026-12-10", de: "2026-11-11" });
    await screen.findByRole("heading", { name: "Taxas de resposta e de reunião · 11/11 a 10/12/2026" });
    soltar[0]!(copia());
    await new Promise((ok) => setTimeout(ok, 20));
    expect(screen.queryByRole("heading", { name: TITULO })).toBeNull();
  });

  it("o erro atrasado de um dia anterior não substitui o dia escolhido, e a carga nova não mostra os números do anterior", async () => {
    const fonte = await abrir();
    const pedidos: Array<{ ok: (v: unknown) => void; falha: (e: unknown) => void }> = [];
    fonte.lerTaxas = () => new Promise((ok, falha) => pedidos.push({ ok, falha }));
    fireEvent.change(await screen.findByLabelText(T.dia), { target: { value: "2026-12-09" } });
    await waitFor(() => expect(pedidos).toHaveLength(1));
    // Enquanto o dia novo carrega, nenhum número do dia anterior fica na tela.
    expect(within(secao()).getByText(X.carregando)).toBeTruthy();
    expect(secao().querySelector(".cifras, table")).toBeNull();
    fireEvent.change(await screen.findByLabelText(T.dia), { target: { value: "2026-12-10" } });
    await waitFor(() => expect(pedidos).toHaveLength(2));
    pedidos[1]!.ok({ ...copia(), dia: "2026-12-10", de: "2026-11-11" });
    const doDia = { name: "Taxas de resposta e de reunião · 11/11 a 10/12/2026" };
    await screen.findByRole("heading", doDia);
    pedidos[0]!.falha(new ErroDeLeitura("queda", "42501"));
    await new Promise((ok) => setTimeout(ok, 20));
    expect(screen.getByRole("heading", doDia)).toBeTruthy();
    expect(within(secao()).queryByRole("alert")).toBeNull();
  });
});

describe("os números", () => {
  it("o time: abordadas, e as duas taxas com numerador e denominador", async () => {
    await abrir();
    expect(secao().querySelector(".cifras")!.textContent).toBe(
      "80 pessoas abordadas12 de 80 · 15% responderam5 de 80 · 6,3% com reunião marcada",
    );
    expect(
      within(secao()).getByText(
        "3 pessoas têm resposta anotada sem data e nenhuma outra que conte no período; essa resposta não entra na taxa.",
      ),
    ).toBeTruthy();
  });

  it("as quatro notas que explicam a conta estão na tela", async () => {
    await abrir();
    for (const nota of [X.explica, X.aviso_reuniao, X.sem_qualificador_explica, X.linhas_nao_somam]) {
      expect(within(secao()).getByText(nota), nota).toBeTruthy();
    }
  });

  it("cada número fica sob o próprio cabeçalho", async () => {
    await abrir();
    // Escrito aqui, e não lido de textos.json: trocar dois cabeçalhos lá tem de derrubar este teste.
    expect(cabecalhos(X.por_cadencia)).toEqual(["Cadência", "Abordadas", "Responderam", "Reunião marcada"]);
    expect(cabecalhos(X.por_qualificador)).toEqual(["Qualificador", "Abordadas", "Responderam", "Reunião marcada"]);
  });

  it("por cadência, na ordem da função, com a encerrada e a base pequena marcadas", async () => {
    await abrir();
    expect(linhas(X.por_cadencia)).toEqual([
      ["exemplo_alfa · cad. 101", "52", "9 de 52 · 17%", "4 de 52 · 7,7%"],
      ["exemplo_beta · cad. 102cadência encerradabase pequena", "29", "3 de 29 · 10%", "1 de 29 · 3,4%"],
      ["sem estratégia · cad. 103base pequena", "1", "0 de 1 · 0%", "0 de 1 · 0%"],
    ]);
  });

  it("por qualificador, com a linha de quem não tem nome anotado; 30 pessoas não é base pequena", async () => {
    await abrir();
    expect(linhas(X.por_qualificador)).toEqual([
      ["Qualificador Alfa", "41", "8 de 41 · 20%", "4 de 41 · 9,8%"],
      ["Qualificador Betabase pequena", "12", "1 de 12 · 8,3%", "0 de 12 · 0%"],
      ["sem qualificador anotado", "30", "3 de 30 · 10%", "1 de 30 · 3,3%"],
    ]);
  });

  it("singular: uma pessoa abordada e uma só com resposta sem data", async () => {
    const t = copia();
    t.time = { tocadas: 1, responderam: 1, com_reuniao: 0, so_resposta_sem_data: 1 };
    await abrir(t);
    expect(secao().querySelector(".cifras")!.textContent).toBe(
      "1 pessoa abordada1 de 1 · 100% responderam0 de 1 · 0% com reunião marcada",
    );
    expect(within(secao()).getByText(X.sem_data_um)).toBeTruthy();
  });

  it("sem resposta sem data, a frase dela não aparece", async () => {
    const t = copia();
    t.time.so_resposta_sem_data = 0;
    await abrir(t);
    expect(secao().textContent).not.toContain("sem data e nenhuma outra");
  });
});

describe("base pequena e denominador zero", () => {
  it("o aviso só aparece quando alguma base é pequena", async () => {
    await abrir();
    expect(within(secao()).getByRole("note").textContent).toContain("menos de 30 pessoas");
    cleanup();
    const t = copia();
    t.por_cadencia = t.por_cadencia.slice(0, 1);
    t.por_qualificador = t.por_qualificador.slice(0, 1);
    await abrir(t);
    expect(within(secao()).queryByRole("note")).toBeNull();
    expect(secao().textContent).not.toContain(X.base_pequena);
  });

  it("o limite: 29 é pequena, 30 não, 0 não tem base", () => {
    const c = (tocadas: number) => basePequena({ tocadas, responderam: 0, com_reuniao: 0 });
    expect(BASE_PEQUENA).toBe(30);
    expect([0, 1, 29, 30].map(c)).toEqual([false, true, true, false]);
  });

  it("ninguém abordado: diz isso, sem 0%, sem NaN e sem tabela", async () => {
    const t = copia();
    t.time = { tocadas: 0, responderam: 0, com_reuniao: 0, so_resposta_sem_data: 0 };
    t.por_cadencia = [];
    t.por_qualificador = [];
    await abrir(t);
    expect(within(secao()).getByText("Ninguém foi abordado de 16/11/2026 a 15/12/2026, então não há taxa para mostrar.")).toBeTruthy();
    expect(secao().querySelector("table")).toBeNull();
    expect(secao().textContent).not.toMatch(/%|NaN/);
  });
});

describe("antes de a migração ser aplicada, e nas falhas", () => {
  it.each(["PGRST106", "PGRST202"])("função ausente (%s): aviso discreto, sem alerta, e o resto do Cockpit funciona", async (codigo) => {
    const fonte = fonteDas(null);
    fonte.lerTaxas = async () => {
      throw new ErroDeLeitura("ausente", codigo);
    };
    render(<Cockpit fonte={fonte} />);
    expect(await screen.findByText(X.nao_liberado)).toBeTruthy();
    expect(await screen.findByRole("heading", { name: "Atividades de 15/12/2026" })).toBeTruthy();
    expect(await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" })).toBeTruthy();
    expect(await screen.findByRole("tablist", { name: T.relacionamentos.abas_rotulo })).toBeTruthy();
    expect(screen.queryByRole("alert")).toBeNull();
    // O dia do Painel segue trocando.
    fireEvent.change(screen.getByLabelText(T.dia), { target: { value: "2026-12-10" } });
    await waitFor(() => expect(fonte.pedidos).toEqual(["cockpit padrão", "cockpit 2026-12-10"]));
    expect(await screen.findByText(X.nao_liberado)).toBeTruthy();
  });

  it.each([
    ["sem permissão", new ErroDeLeitura("permissão", "42501")],
    ["queda de rede, sem código", new ErroDeLeitura("Failed to fetch")],
    ["erro que não veio do banco", new TypeError("Failed to fetch")],
  ])("%s: alerta só no bloco das taxas; sem linha, diz que não vieram", async (_, erro) => {
    const fonte = fonteDas(null);
    fonte.lerTaxas = async () => {
      throw erro;
    };
    render(<Cockpit fonte={fonte} />);
    expect((await screen.findByRole("alert")).textContent).toBe(X.erro);
    expect(await screen.findByRole("heading", { name: "Atividades de 15/12/2026" })).toBeTruthy();
    cleanup();
    await abrir(null);
    expect(within(secao()).getByText(X.sem_resposta)).toBeTruthy();
  });

  it("o Painel não liberado não derruba as taxas", async () => {
    const fonte = fonteDas(copia());
    fonte.lerCockpit = async () => {
      throw new ErroDeLeitura("ausente", "PGRST202");
    };
    render(<Cockpit fonte={fonte} />);
    expect(await screen.findByRole("heading", { name: TITULO })).toBeTruthy();
    expect(await screen.findByText(T.nao_liberado)).toBeTruthy();
  });

  it("formato que a tela não conhece vira aviso, nunca número", async () => {
    await abrir({ ...copia(), versao: "cockpit_6" });
    expect(within(secao()).getByRole("alert").textContent).toBe(X.formato_invalido);
    expect(secao().querySelector("table")).toBeNull();
  });
});

describe("o formato e os textos", () => {
  it("lerTaxasDoCockpit recusa versão, datas, contagem e conta impossível", () => {
    expect(lerTaxasDoCockpit(copia()).time.tocadas).toBe(80);
    const estragos: Array<(t: any) => void> = [
      (t) => (t.versao = "cockpit_1"),
      (t) => (t.dia = "15/12/2026"),
      (t) => (t.de = null),
      (t) => (t.de = "2026-12-16"),
      (t) => delete t.time,
      (t) => (t.time.tocadas = "80"),
      (t) => (t.time.responderam = 81),
      (t) => (t.time.com_reuniao = 81),
      (t) => (t.time.responderam = -1),
      (t) => (t.time.responderam = 1.5),
      (t) => delete t.time.so_resposta_sem_data,
      (t) => (t.por_cadencia = null),
      (t) => (t.por_cadencia[0].cadencia = "101"),
      (t) => (t.por_cadencia[0].estrategia = 1),
      (t) => delete t.por_cadencia[0].situacao,
      (t) => (t.por_cadencia[0].responderam = 53),
      (t) => (t.por_qualificador = {}),
      (t) => delete t.por_qualificador[0].qualificador,
      (t) => (t.por_qualificador[0].tocadas = null),
    ];
    estragos.forEach((estragar, i) => {
      const t = copia();
      estragar(t);
      expect(() => lerTaxasDoCockpit(t), `estrago ${i}`).toThrow(TaxasInvalidas);
    });
    for (const v of [null, [], "x", 1]) expect(() => lerTaxasDoCockpit(v)).toThrow(TaxasInvalidas);
  });

  it("campo que a tela não conhece não aparece; controle: num campo que ela mostra, aparece", async () => {
    const t = copia() as any;
    t.nome = SENTINELA;
    t.time.email = SENTINELA;
    t.por_cadencia[0].pessoa = SENTINELA;
    t.por_qualificador[0].chave = SENTINELA;
    await abrir(t);
    expect(document.body.textContent).not.toContain(SENTINELA);
    cleanup();
    t.por_qualificador[0].qualificador = SENTINELA;
    await abrir(t);
    expect(document.body.textContent).toContain(SENTINELA);
  });

  it("nenhuma frase fica escrita na tela: todas vêm de textos.json", async () => {
    const textos = structuredClone(TEXTOS_PADRAO);
    const pedacos = marcarTodos(textos.taxas);
    expect(pedacos.length).toBeGreaterThan(15);
    // Nomes sem a palavra "Qualificador", que também é texto da tela.
    const t = copia();
    t.por_qualificador = t.por_qualificador.map((q, i) => ({ ...q, qualificador: q.qualificador && `Nome ${i}` }));
    await abrir(t, textos);
    // Sem as marcas, que levam o nome da chave ("responderam" é chave e texto).
    const resto = secao().textContent!.replace(/⟦[^⟧]*⟧/g, "|");
    for (const p of pedacos) expect(resto, p).not.toContain(p);
  });

  it("a demonstração responde no formato da função, também com o dia escolhido", async () => {
    expect(lerTaxasDoCockpit(await fonteDemo.lerTaxas(null))).toEqual(TAXAS_DEMO);
    const t = lerTaxasDoCockpit(await fonteDemo.lerTaxas("2026-12-10"));
    expect([t.de, t.dia]).toEqual(["2026-11-11", "2026-12-10"]);
  });
});
