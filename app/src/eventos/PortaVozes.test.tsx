import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { App } from "../App";
import { LEITURA_DEMO } from "../demo/dados";
import { bancoDeEventos, eventoDe, eventosDeExemplo } from "../demo/eventos";
import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import { MODULOS } from "../modulos";
import { acessoFixo, fonteCom } from "../testes_apoio";
import type { FonteDeEventos } from "./fonteEventos";
import { PortaVozes, rotaDo } from "./PortaVozes";
import { FORMATOS, limiteDe, SEGMENTOS, UFS, type Evento } from "./regras";
import T from "./textos.json";

// A tela do Porta-vozes (P-MOT-28), com o banco em memória da demonstração. Eventos INVENTADOS.
const HOJE = "2027-03-10";
const BASE: Evento[] = [
  eventoDe(1, { nome: "Congresso Alfa", inicio: "2027-04-10", fim: "2027-04-12", cidade: "Recife", uf: "PE", segmento: "Saúde", organizador: "Associação Alfa", porta: "candidatura", porta_situacao: "aberta", porta_link: "https://exemplo.test/p", prazo: "2027-03-20", porta_conferida_em: "2027-03-01", acompanhado: true }),
  eventoDe(2, { nome: "Feira Beta", inicio: "2027-04-20", cidade: "Curitiba", uf: "PR", segmento: "Educação" }),
  eventoDe(3, { nome: "Encontro Gama", porta_conferida_em: "2027-03-02" }),
  eventoDe(4, { nome: "Evento que passou", inicio: "2027-02-01" }),
];

beforeEach(() => window.history.replaceState(null, "", "/porta-vozes"));
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

async function abrir(fonte: FonteDeEventos = bancoDeEventos(BASE), caminho = "/porta-vozes") {
  window.history.replaceState(null, "", caminho);
  render(<PortaVozes fonte={fonte} hoje={HOJE} />);
  await waitFor(() => expect(screen.queryByText(T.carregando)).toBeNull());
  return fonte;
}
const nomes = () => [...document.querySelectorAll("tbody td.col-evento a")].map((a) => a.textContent);
const linha = (nome: string) => screen.getByRole("link", { name: nome }).closest("tr")!;
const celulas = (nome: string) => [...linha(nome).children].map((c) => c.textContent);
const dado = (nome: string) => [...document.querySelectorAll("dt")].find((d) => d.textContent === nome)?.nextElementSibling?.textContent;
const botao = (nome: string | RegExp) => screen.getByRole("button", { name: nome });
const clicar = (nome: string | RegExp) => userEvent.click(botao(nome));
const status = () => screen.getAllByRole("status").map((s) => s.textContent).join("|");

describe("na casca", () => {
  it("o menu tem Porta-vozes, e o título diz que é a agenda", async () => {
    render(<App acesso={acessoFixo({ tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" })} fonte={{ ...fonteCom(LEITURA_DEMO), eventos: bancoDeEventos(BASE) }} />);
    expect(await screen.findByRole("heading", { level: 1, name: "Porta-vozes: agenda de eventos" })).toBeTruthy();
    expect(screen.getByRole("link", { name: "Porta-vozes" }).getAttribute("aria-current")).toBe("page");
    // o nome no menu, com a ficha aberta, volta para a agenda
    await userEvent.click(await screen.findByRole("link", { name: "Congresso Alfa" }));
    expect(window.location.pathname).toBe("/porta-vozes/1");
    await userEvent.click(screen.getByRole("link", { name: "Porta-vozes" }));
    expect(window.location.pathname).toBe("/porta-vozes");
    expect(MODULOS.filter((m) => m.nome === "Porta-vozes")).toHaveLength(1);
  });

  it("cada endereço abre a sua tela", () => {
    const r = (c: string) => rotaDo(`/porta-vozes${c}`);
    expect([r(""), r("/"), r("/x"), r("/0"), r("/1e3")]).toEqual(Array(5).fill({ tela: "agenda" }));
    expect([r("/novo"), r("/excluidos/")]).toEqual([{ tela: "novo" }, { tela: "excluidos" }]);
    expect([r("/12"), r("/12/corrigir"), r("/12/x")]).toEqual([{ tela: "ficha", id: 12 }, { tela: "corrigir", id: 12 }, { tela: "ficha", id: 12 }]);
  });
});

describe("a leitura", () => {
  const quebrada = (e: unknown): FonteDeEventos => ({ ...bancoDeEventos(BASE), listar: async () => Promise.reject(e) });

  it("erro do banco aparece como erro, e nunca como lista vazia", async () => {
    await abrir(quebrada(new ErroDeLeitura("statement timeout", "57014")));
    expect(screen.getByRole("alert").textContent).toContain(T.leitura.falhou);
    expect(document.body.textContent).not.toContain(T.agenda.base_vazia);
    expect(document.body.textContent).not.toMatch(/\b0 (de|eventos)/);
    expect(document.body.textContent).not.toContain("statement timeout");
  });

  it("o que não está ligado, o que é recusado e o formato estranho têm cada um o seu aviso", async () => {
    for (const [e, frase] of [[new ErroDeLeitura("x", "PGRST106"), T.leitura.nao_ligado], [new ErroDeLeitura("x", "42501"), T.leitura.sem_acesso]] as const) {
      await abrir(quebrada(e));
      expect(screen.getByRole("alert").textContent).toContain(frase);
      cleanup();
    }
    await abrir({ ...bancoDeEventos(BASE), listar: async () => [{ id: 1, nome: "Sem as outras colunas" }] });
    expect(screen.getByRole("alert").textContent).toContain(T.leitura.formato);
    expect(document.body.textContent).not.toContain("Sem as outras colunas");
  });

  it("'Tentar de novo' lê outra vez", async () => {
    const boa = bancoDeEventos(BASE);
    let vezes = 0;
    await abrir({ ...boa, listar: (x) => (vezes++ ? boa.listar(x) : Promise.reject(new Error("rede"))) });
    await clicar(T.tentar_de_novo);
    await waitFor(() => expect(nomes()).toHaveLength(3));
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("base vazia de verdade diz que o banco respondeu", async () => {
    await abrir(bancoDeEventos([]));
    expect(document.body.textContent).toContain(T.agenda.base_vazia);
    expect(screen.queryByRole("alert")).toBeNull();
  });
});

describe("a agenda", () => {
  it("mostra em ordem, por mês, e o que falta como 'não encontrado'", async () => {
    await abrir();
    expect(nomes()).toEqual(["Congresso Alfa", "Feira Beta", "Encontro Gama"]);
    expect([...document.querySelectorAll("tr.grupo")].map((g) => g.textContent)).toEqual(["abril de 2027 (2)", "Data não encontrada (1)"]);
    expect(celulas("Congresso Alfa")).toEqual(["10/04/2027 a 12/04/2027", "Congresso AlfaAssociação Alfa", "Recife, PE", "Saúde", "Candidaturaaberta", "20/03/2027", "Acompanhado"]);
    expect(celulas("Encontro Gama")).toEqual(["não encontrada", "Encontro Gama", "não encontrado", "não encontrado", "não encontrada", "não encontrado", "Acompanhar"]);
    expect(document.querySelector(".eventos-cifras")!.textContent).toBe("4 eventos na base1 com porta encontrada1 de 30 acompanhados");
  });

  it("filtra, conta e limpa", async () => {
    await abrir();
    await userEvent.type(screen.getByLabelText(T.filtros.busca), "beta");
    expect(nomes()).toEqual(["Feira Beta"]);
    expect(status()).toContain("1 de 4 eventos");
    await clicar(T.filtros.limpar);
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.porta), "Candidatura (1)");
    expect(nomes()).toEqual(["Congresso Alfa"]);
    await clicar(T.filtros.limpar);
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.cidade), "Curitiba (1)");
    expect(nomes()).toEqual(["Feira Beta"]);
    await userEvent.click(screen.getByLabelText(T.filtros.acompanhados));
    expect(nomes()).toEqual([]);
    expect(document.body.textContent).toContain(T.agenda.nenhum);
  });

  it("entre duas datas diz quantos sem data ficaram fora, e avisa do intervalo ao contrário", async () => {
    await abrir();
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.quando), "entre");
    fireEvent.change(screen.getByLabelText(T.filtros.de), { target: { value: "2027-04-15" } });
    expect(nomes()).toEqual(["Feira Beta"]);
    expect(status()).toContain("1 sem nenhuma data ficaram fora deste intervalo.");
    fireEvent.change(screen.getByLabelText(T.filtros.ate), { target: { value: "2027-04-01" } });
    expect(document.body.textContent).toContain(T.agenda.intervalo);
  });

  it("com a base do tamanho da de verdade, só as primeiras linhas entram na página", async () => {
    await abrir(bancoDeEventos(eventosDeExemplo(HOJE, 1850)));
    expect(nomes()).toHaveLength(100);
    expect(document.querySelector(".eventos-cifras")!.textContent).toContain("1.850 eventos na base");
    await clicar(/Mostrar mais/);
    expect(nomes()).toHaveLength(200);
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.quando), "todos");
    expect(nomes()).toHaveLength(100); // filtro novo volta ao começo
  });

  it("volta como estava: o filtro fica, e o foco cai no evento aberto", async () => {
    await abrir();
    await userEvent.type(screen.getByLabelText(T.filtros.busca), "beta");
    await userEvent.click(screen.getByRole("link", { name: "Feira Beta" }));
    expect(screen.getByRole("heading", { level: 2, name: "Feira Beta" })).toBeTruthy();
    await userEvent.click(screen.getByRole("link", { name: T.ficha.voltar }));
    expect(nomes()).toEqual(["Feira Beta"]);
    expect(document.activeElement?.textContent).toBe("Feira Beta");
  });

  it("marcar dois eventos em seguida grava os dois; dois cliques no mesmo, um só", async () => {
    const fonte = bancoDeEventos(BASE);
    const soltar: Array<() => void> = [];
    const original = fonte.acompanhar;
    const gravar = vi.spyOn(fonte, "acompanhar").mockImplementation((id, sim) => new Promise((ok, erro) => soltar.push(() => void original(id, sim).then(ok, erro))));
    await abrir(fonte);
    await clicar("Acompanhar: Feira Beta");
    await clicar("Acompanhar: Feira Beta");
    await clicar("Acompanhar: Encontro Gama");
    expect(gravar.mock.calls).toEqual([[2, true], [3, true]]);
    soltar.reverse().forEach((f) => f());
    await screen.findByRole("button", { name: "Acompanhado: Feira Beta" });
    await screen.findByRole("button", { name: "Acompanhado: Encontro Gama" });
  });

  it("acompanhar marca na hora, sem reler a base; o banco que recusa não marca", async () => {
    const fonte = bancoDeEventos(BASE);
    const listar = vi.spyOn(fonte, "listar");
    await abrir(fonte);
    await clicar("Acompanhar: Feira Beta");
    expect(botao("Acompanhado: Feira Beta").getAttribute("aria-pressed")).toBe("true");
    expect(document.querySelector(".eventos-cifras")!.textContent).toContain("2 de 30 acompanhados");
    expect(listar).toHaveBeenCalledTimes(1);
    vi.spyOn(fonte, "acompanhar").mockRejectedValue(new ErroDeGravacao("x", "54000"));
    await clicar("Acompanhar: Encontro Gama");
    expect(screen.getByRole("alert").textContent).toBe("Encontro Gama: Já são 30 eventos acompanhados. Tire um antes de pôr outro.");
    expect(botao("Acompanhar: Encontro Gama").getAttribute("aria-pressed")).toBe("false");
  });
});

describe("a ficha", () => {
  it("mostra a porta, o prazo, a fonte e o histórico", async () => {
    await abrir(undefined, "/porta-vozes/1");
    expect([dado("Porta"), dado("Situação da porta"), dado("Prazo"), dado("Porta procurada em")]).toEqual(["Candidatura", "aberta", "20/03/2027", "01/03/2027"]);
    const link = screen.getByRole("link", { name: "https://exemplo.test/evento-1 (abre em outra aba)" });
    expect([link.getAttribute("href"), link.getAttribute("target"), link.getAttribute("rel")]).toEqual(["https://exemplo.test/evento-1", "_blank", "noopener noreferrer"]);
    expect(await screen.findByText(T.historico.inclusao)).toBeTruthy();
    expect(document.querySelector(".eventos-historico")!.textContent).toContain("carga ou rotina automática");
  });

  it("separa a porta procurada e não achada da que ninguém procurou", async () => {
    await abrir(undefined, "/porta-vozes/3");
    expect(dado("Porta")).toBe("não encontrada. Procurada em 02/03/2027.");
    cleanup();
    await abrir(undefined, "/porta-vozes/2");
    expect(dado("Porta")).toBe(T.ficha.porta_nunca);
  });

  it("endereço perigoso fica como texto", async () => {
    await abrir(bancoDeEventos([eventoDe(1, { link: "https://banco.test@exemplo.test/x" })]), "/porta-vozes/1");
    expect(screen.queryByRole("link", { name: /banco\.test/ })).toBeNull();
    expect(dado("Página do evento")).toBe("https://banco.test@exemplo.test/x");
  });

  it("histórico que não lê é aviso, e o resto da ficha fica", async () => {
    await abrir({ ...bancoDeEventos(BASE), historico: async () => Promise.reject(new Error("x")) }, "/porta-vozes/1");
    expect((await screen.findByRole("alert")).textContent).toContain(T.historico.falhou);
    expect(dado("Porta")).toBe("Candidatura");
  });

  it("evento que não existe: procura entre os excluídos antes de dizer que não há", async () => {
    await abrir(undefined, "/porta-vozes/99");
    expect(await screen.findByText(T.ficha.nao_existe)).toBeTruthy();
  });

  it("se a procura falha, diz que falhou, e não que o evento não existe", async () => {
    const boa = bancoDeEventos(BASE);
    await abrir({ ...boa, listar: (x) => (x ? Promise.reject(new Error("rede")) : boa.listar(x)) }, "/porta-vozes/99");
    expect((await screen.findByRole("alert")).textContent).toContain(T.leitura.desatualizada);
    expect(document.body.textContent).not.toContain(T.ficha.nao_existe);
    expect(document.body.textContent).not.toContain(T.ficha.procurando); // nem "Procurando" sem fim ao lado do erro
  });

  it("exclui com motivo, mostra entre os excluídos e restaura", async () => {
    await abrir(undefined, "/porta-vozes/1");
    await clicar(T.ficha.excluir);
    expect(document.activeElement).toBe(screen.getByLabelText(T.ficha.motivo));
    expect((botao(T.ficha.confirmar_excluir) as HTMLButtonElement).disabled).toBe(true);
    await userEvent.type(screen.getByLabelText(T.ficha.motivo), "Repetido");
    await clicar(T.ficha.confirmar_excluir);
    await waitFor(() => expect(status()).toContain(T.ficha.foi_excluido));
    expect(document.querySelector(".eventos-excluido")!.textContent).toMatch(/^Excluído em .* Motivo: Repetido\.$/);
    expect(screen.queryByRole("button", { name: T.ficha.corrigir })).toBeNull();

    await userEvent.click(screen.getByRole("link", { name: T.ficha.voltar }));
    expect(nomes()).not.toContain("Congresso Alfa");
    await userEvent.click(screen.getByRole("link", { name: T.agenda.excluidos }));
    await userEvent.click(await screen.findByRole("link", { name: "Congresso Alfa" }));
    await clicar(T.ficha.restaurar);
    await waitFor(() => expect(status()).toContain(T.ficha.foi_restaurado));
    expect(botao(T.ficha.acompanhar)).toBeTruthy(); // volta sem o acompanhamento
    expect(document.querySelector(".eventos-historico")!.textContent).toContain("Excluído da agenda. Motivo: Repetido");
    expect(document.querySelector(".eventos-historico li")!.textContent).toContain(T.historico.restauracao);
  });

  it("restaurar um que já tem outro igual leva até ele", async () => {
    const fonte = bancoDeEventos([...BASE, eventoDe(5, { nome: "Feira Beta", inicio: "2027-04-20", excluido_em: "2027-03-01T10:00:00Z", motivo_exclusao: "Repetido" })]);
    await abrir(fonte, "/porta-vozes/5");
    await userEvent.click(await screen.findByRole("button", { name: T.ficha.restaurar }));
    await userEvent.click(await screen.findByRole("link", { name: T.erros.ver_repetido }));
    expect(window.location.pathname).toBe("/porta-vozes/2");
  });

  it("gravou, mas a releitura falhou: diz as duas coisas", async () => {
    const boa = bancoDeEventos(BASE);
    let leituras = 0;
    await abrir({ ...boa, listar: (x) => (leituras++ ? Promise.reject(new Error("rede")) : boa.listar(x)) }, "/porta-vozes/1/corrigir");
    await userEvent.clear(screen.getByLabelText("Cidade"));
    await clicar(T.formulario.gravar_corrigir);
    expect((await screen.findByRole("alert")).textContent).toContain(T.leitura.desatualizada);
    expect(status()).toContain(T.ficha.corrigido);
  });
});

describe("incluir e corrigir", () => {
  it("inclui, vai para a ficha e aparece na agenda", async () => {
    const fonte = await abrir();
    const incluir = vi.spyOn(fonte, "incluir");
    await clicar(T.agenda.incluir);
    expect(window.location.pathname).toBe("/porta-vozes/novo");
    await userEvent.type(screen.getByLabelText("Nome do evento"), "Seminário Delta");
    await userEvent.type(screen.getByLabelText("Página do evento"), "https://exemplo.test/delta");
    await userEvent.click(screen.getByLabelText(T.formulario.data_opcoes.previsto));
    await userEvent.selectOptions(screen.getByLabelText("Ano"), "2027");
    await userEvent.selectOptions(screen.getByLabelText("Mês"), "maio");
    await clicar(T.formulario.gravar_incluir);
    await waitFor(() => expect(window.location.pathname).toBe("/porta-vozes/5"));
    expect(incluir).toHaveBeenCalledExactlyOnceWith({ nome: "Seminário Delta", link: "https://exemplo.test/delta", previsto: "2027-05", perfil: "mercado" });
    expect(status()).toContain(T.ficha.incluido);
    expect(document.querySelector(".eventos-quando")!.textContent).toBe("maio de 2027, dia não encontrado");
  });

  it("evento repetido: avisa e dá o link do que já existe, sem perder o escrito", async () => {
    await abrir(undefined, "/porta-vozes/novo");
    await userEvent.type(screen.getByLabelText("Nome do evento"), "feira beta");
    expect(document.querySelector(".eventos-parecidos")!.textContent).toContain("Feira Beta, 20/04/2027"); // avisa já ao escrever
    await userEvent.type(screen.getByLabelText("Página do evento"), "https://exemplo.test/outra");
    fireEvent.change(screen.getByLabelText("Começa em"), { target: { value: "2027-04-20" } });
    await clicar(T.formulario.gravar_incluir);
    const aviso = await screen.findByRole("alert");
    expect(aviso.textContent).toContain(T.erros.repetido);
    expect(within(aviso).getByRole("link").getAttribute("href")).toBe("/porta-vozes/2");
    expect((screen.getByLabelText("Nome do evento") as HTMLInputElement).value).toBe("feira beta");
  });

  it("corrige mandando só o que mudou, e o histórico conta quem foi", async () => {
    const fonte = await abrir(undefined, "/porta-vozes/1");
    const corrigir = vi.spyOn(fonte, "corrigir");
    await clicar(T.ficha.corrigir);
    await userEvent.selectOptions(screen.getByLabelText("Porta"), "Conversa com a organização");
    fireEvent.change(screen.getByLabelText("Prazo"), { target: { value: "" } });
    await clicar(T.formulario.gravar_corrigir);
    await waitFor(() => expect(window.location.pathname).toBe("/porta-vozes/1"));
    expect(corrigir).toHaveBeenCalledExactlyOnceWith(1, { porta: "conversa", prazo: null });
    expect(await screen.findByText("Porta: de Candidatura para Conversa com a organização")).toBeTruthy();
    expect(screen.getByText("Prazo: de 20/03/2027 para não encontrado")).toBeTruthy();
    expect(document.querySelector(".eventos-historico")!.textContent).toContain("por pessoa");
  });

  it("sem mudança não chama o banco; campo errado leva o foco", async () => {
    const fonte = await abrir(undefined, "/porta-vozes/1/corrigir");
    const corrigir = vi.spyOn(fonte, "corrigir");
    await clicar(T.formulario.gravar_corrigir);
    expect(screen.getByRole("alert").textContent).toBe(T.formulario.nada_mudou);
    await userEvent.clear(screen.getByLabelText("Página do evento"));
    await clicar(T.formulario.gravar_corrigir);
    expect(document.activeElement).toBe(screen.getByLabelText("Página do evento"));
    expect(document.activeElement!.getAttribute("aria-invalid")).toBe("true");
    expect(corrigir).not.toHaveBeenCalled();
  });

  it("data digitada pela metade não apaga a data gravada", async () => {
    const fonte = await abrir(undefined, "/porta-vozes/1/corrigir");
    const corrigir = vi.spyOn(fonte, "corrigir");
    const prazo = screen.getByLabelText("Prazo") as HTMLInputElement;
    fireEvent.change(prazo, { target: { value: "" } });
    Object.defineProperty(prazo, "validity", { value: { badInput: true } }); // "10/03/aaaa" no navegador
    await clicar(T.formulario.gravar_corrigir);
    expect(corrigir).not.toHaveBeenCalled();
    expect(document.body.textContent).toContain(T.formulario.problemas.data);
  });

  it("dois cliques em gravar gravam uma vez", async () => {
    const fonte = await abrir(undefined, "/porta-vozes/1/corrigir");
    let soltar = () => {};
    const corrigir = vi.spyOn(fonte, "corrigir").mockImplementation((id) => new Promise((ok) => (soltar = () => ok(id))));
    await userEvent.type(screen.getByLabelText("Cidade"), " Velho");
    const forma = screen.getByRole("form");
    fireEvent.submit(forma);
    fireEvent.submit(forma);
    await waitFor(() => expect(corrigir).toHaveBeenCalledTimes(1));
    soltar();
    await waitFor(() => expect(window.location.pathname).toBe("/porta-vozes/1"));
    expect(corrigir).toHaveBeenCalledTimes(1);
  });
});

// Leituras e gravações que se cruzam. Cada uma só chega quando o teste solta, com o que o banco tinha quando foi pedida.
describe("quando a pessoa anda mais rápido que o banco", () => {
  const digitar = (campo: string, valor: string) => fireEvent.change(screen.getByLabelText(campo), { target: { value: valor } });
  const valor = (campo: string) => (screen.getByLabelText(campo) as HTMLInputElement).value;
  const ir = (nome: string) => userEvent.click(screen.getByRole("link", { name: nome }));
  const REDE = new Error("rede");

  function comEspera(eventos = BASE) {
    const boa = bancoDeEventos(eventos);
    const leituras: Array<{ excluidos: boolean; soltar: (erro?: Error) => Promise<void> }> = [];
    const gravacoes: Array<(erro?: Error) => Promise<void>> = [];
    const segura = { leituras: false, gravacoes: false };
    const prender = <V,>(p: Promise<V>, guardar: (soltar: (erro?: Error) => Promise<void>) => void) => {
      void p.catch(() => {});
      return new Promise<V>((ok, falhar) => guardar((erro) => act(async () => (erro ? falhar(erro) : ok(p)))));
    };
    const gravar = <A extends unknown[]>(f: (...a: A) => Promise<number>) => (...a: A) => (segura.gravacoes ? prender(f(...a), (s) => gravacoes.push(s)) : f(...a));
    const fonte: FonteDeEventos = {
      ...boa,
      listar: (x) => (segura.leituras ? prender(boa.listar(x), (soltar) => leituras.push({ excluidos: x, soltar })) : boa.listar(x)),
      incluir: gravar(boa.incluir),
      corrigir: gravar(boa.corrigir),
      acompanhar: gravar(boa.acompanhar),
      excluir: gravar(boa.excluir),
    };
    return { boa, fonte, leituras, gravacoes, segura };
  }

  it("base relida com a correção aberta: só vai o que a pessoa mudou, e o prazo que outra gravou fica", async () => {
    const { boa, fonte, leituras, segura } = comEspera();
    const corrigir = vi.spyOn(fonte, "corrigir");
    await abrir(fonte);
    await boa.corrigir(1, { prazo: "2027-03-25" }); // outra pessoa
    segura.leituras = true;
    await ir(T.agenda.excluidos); // pede a releitura, que só chega com o formulário aberto
    await ir(T.excluidos.voltar);
    await ir("Congresso Alfa");
    await clicar(T.ficha.corrigir);
    digitar("Local", "Auditório");
    segura.leituras = false;
    for (const l of leituras) await l.soltar();
    expect(valor("Local")).toBe("Auditório");
    await clicar(T.formulario.gravar_corrigir);
    await waitFor(() => expect(window.location.pathname).toBe("/porta-vozes/1"));
    expect(corrigir).toHaveBeenCalledExactlyOnceWith(1, { local: "Auditório" });
    expect([dado("Prazo"), dado("Local")]).toEqual(["25/03/2027", "Auditório"]);
  });

  it("evento excluído por outra pessoa com a correção aberta: diz isso sem perder o escrito, e a ficha mostra o motivo", async () => {
    const { boa, fonte } = comEspera();
    await abrir(fonte, "/porta-vozes/1/corrigir");
    await boa.excluir(1, "Repetido");
    digitar("Local", "Auditório");
    const listar = vi.spyOn(fonte, "listar");
    await clicar(T.formulario.gravar_corrigir);
    expect((await screen.findByRole("alert")).textContent).toContain(T.erros.sumiu);
    await waitFor(() => expect(listar.mock.calls).toEqual([[false], [true]])); // releu
    await act(async () => {});
    expect(valor("Local")).toBe("Auditório");
    await ir("Congresso Alfa");
    expect(document.querySelector(".eventos-excluido")!.textContent).toContain("Motivo: Repetido.");
  });

  it("gravar e ir para outro módulo: o endereço não volta para o evento", async () => {
    const { fonte, gravacoes, segura } = comEspera();
    window.history.replaceState(null, "", "/porta-vozes/1/corrigir");
    render(<App acesso={acessoFixo({ tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" })} fonte={{ ...fonteCom(LEITURA_DEMO), eventos: fonte }} />);
    await screen.findByLabelText("Local");
    digitar("Local", "Auditório");
    segura.gravacoes = true;
    await clicar(T.formulario.gravar_corrigir);
    await ir("Links de PR");
    const listar = vi.spyOn(fonte, "listar");
    await gravacoes[0]!();
    await waitFor(() => expect(listar).toHaveBeenCalled());
    await act(async () => {});
    expect(window.location.pathname).toBe("/links-de-pr");
  });

  it("gravar, voltar e começar outro evento: o que está escrito fica", async () => {
    const { fonte, gravacoes, segura } = comEspera();
    await abrir(fonte, "/porta-vozes/novo");
    digitar("Nome do evento", "Seminário Delta");
    digitar("Página do evento", "https://exemplo.test/delta");
    digitar("Começa em", "2027-05-05");
    segura.gravacoes = true;
    await clicar(T.formulario.gravar_incluir);
    await ir(T.ficha.voltar);
    await clicar(T.agenda.incluir); // o mesmo endereço, e outro formulário
    digitar("Nome do evento", "Jornada Épsilon");
    await gravacoes[0]!();
    await act(async () => {});
    expect([window.location.pathname, valor("Nome do evento")]).toEqual(["/porta-vozes/novo", "Jornada Épsilon"]);
    expect(status()).not.toContain(T.ficha.incluido);
    await ir(T.ficha.voltar);
    expect(nomes()).toContain("Seminário Delta"); // gravou e releu
  });

  it("excluir ou acompanhar um evento e abrir outro: o aviso não aparece na ficha errada", async () => {
    const { fonte, gravacoes, segura } = comEspera();
    await abrir(fonte, "/porta-vozes/1");
    segura.gravacoes = true;
    await clicar(T.ficha.deixar);
    await ir(T.ficha.voltar);
    await ir("Feira Beta");
    await gravacoes[0]!();
    await act(async () => {});
    expect(status()).not.toContain(T.ficha.deixou_de_acompanhar);
    await clicar(T.ficha.excluir);
    digitar(T.ficha.motivo, "Repetido");
    await clicar(T.ficha.confirmar_excluir);
    await ir(T.ficha.voltar);
    await ir("Congresso Alfa");
    await gravacoes[1]!();
    await act(async () => {});
    expect(status()).not.toContain(T.ficha.foi_excluido);
    await ir(T.ficha.voltar);
    expect(nomes()).toEqual(["Congresso Alfa", "Encontro Gama"]); // a exclusão valeu
  });

  it("acompanhar e logo abrir os excluídos: a releitura traz os excluídos também", async () => {
    const { fonte, leituras, gravacoes, segura } = comEspera([...BASE, eventoDe(5, { nome: "Evento excluído", excluido_em: "2027-03-01T10:00:00Z", motivo_exclusao: "Repetido" })]);
    await abrir(fonte);
    Object.assign(segura, { leituras: true, gravacoes: true });
    await clicar("Acompanhar: Feira Beta");
    await ir(T.agenda.excluidos);
    await gravacoes[0]!();
    for (const l of [...leituras]) await l.soltar();
    expect(nomes()).toEqual(["Evento excluído"]);
    expect(screen.queryByText(T.carregando)).toBeNull();
  });

  it("a leitura antiga que chega por último não desfaz a marca, nem mostra erro", async () => {
    for (const erro of [undefined, REDE]) {
      const { fonte, leituras, segura } = comEspera();
      await abrir(fonte);
      segura.leituras = true;
      await ir(T.agenda.excluidos);
      await ir(T.excluidos.voltar);
      const antigas = [...leituras];
      await clicar("Acompanhar: Feira Beta");
      for (const l of leituras.slice(antigas.length)) await l.soltar();
      for (const l of antigas) await l.soltar(erro);
      expect(botao("Acompanhado: Feira Beta").getAttribute("aria-pressed")).toBe("true");
      expect(screen.queryByRole("alert")).toBeNull();
      cleanup();
    }
  });

  it("excluídos que não leem: só o erro, sem 'Carregando' ao lado, e a agenda volta a ler sem eles", async () => {
    const boa = bancoDeEventos(BASE);
    const listar = vi.fn((x: boolean) => (x ? Promise.reject(REDE) : boa.listar(x)));
    await abrir({ ...boa, listar });
    await ir(T.agenda.excluidos);
    expect((await screen.findByRole("alert")).textContent).toContain(T.leitura.desatualizada);
    expect(screen.queryByText(T.carregando)).toBeNull();
    await ir(T.excluidos.voltar);
    await clicar(T.tentar_de_novo);
    await waitFor(() => expect(screen.queryByRole("alert")).toBeNull());
    expect(listar.mock.calls.at(-1)).toEqual([false]);
  });

  describe("os excluídos com uma correção ainda gravando", () => {
    const EXCLUIDO = eventoDe(5, { nome: "Evento excluído", excluido_em: "2027-03-01T10:00:00Z", motivo_exclusao: "Repetido" });
    const abrirEndereco = (caminho: string) => act(async () => (window.history.pushState(null, "", caminho), void window.dispatchEvent(new PopStateEvent("popstate"))));
    /** Grava uma correção que o banco demora a responder, e vai para outra tela com as leituras presas. */
    async function comCorrecaoPendente(destino: string) {
      const b = comEspera([...BASE, EXCLUIDO]);
      await abrir(b.fonte, "/porta-vozes/1/corrigir");
      digitar("Local", "Auditório");
      Object.assign(b.segura, { leituras: true, gravacoes: true });
      await clicar(T.formulario.gravar_corrigir);
      await abrirEndereco(destino);
      expect(b.leituras.map((l) => l.excluidos)).toEqual([false, true]);
      return b;
    }

    it("a leitura deles falha e a gravação termina depois: a lista aparece, e não um 'Carregando' sem fim", async () => {
      const { leituras, gravacoes } = await comCorrecaoPendente("/porta-vozes/excluidos");
      await leituras[1]!.soltar(REDE);
      expect(screen.getByRole("alert").textContent).toContain(T.leitura.desatualizada);
      await gravacoes[0]!();
      for (const l of leituras.slice(2)) await l.soltar();
      expect(nomes()).toEqual(["Evento excluído"]);
      expect(screen.queryByText(T.carregando)).toBeNull();
      expect(screen.queryByRole("alert")).toBeNull();
    });

    it("o endereço de um excluído: só diz que não há depois de ler os excluídos", async () => {
      for (const erro of [REDE, undefined]) {
        const { leituras, gravacoes } = await comCorrecaoPendente("/porta-vozes/5");
        if (erro) await leituras[1]!.soltar(erro); // a procura falha antes de a gravação terminar
        await gravacoes[0]!();
        if (!erro) for (const l of leituras.slice(0, 2)) await l.soltar(); // ou é substituída pela releitura
        expect(document.body.textContent).not.toContain(T.ficha.nao_existe);
        expect(leituras.slice(2).map((l) => l.excluidos)).toEqual([false, true]);
        for (const l of leituras.slice(2)) await l.soltar();
        expect(document.querySelector(".eventos-excluido")!.textContent).toContain("Motivo: Repetido.");
        cleanup();
      }
    });

    it("evento que entrou depois: a lista de excluídos que já estava na tela não serve para dizer que não há", async () => {
      const { boa, fonte, leituras, segura } = comEspera([...BASE, EXCLUIDO]);
      await abrir(fonte, "/porta-vozes/excluidos");
      await waitFor(() => expect(nomes()).toEqual(["Evento excluído"]));
      const id = await boa.incluir({ nome: "Seminário Delta", link: "https://exemplo.test/d", inicio: "2027-05-05" }); // outra pessoa
      segura.leituras = true;
      await abrirEndereco(`/porta-vozes/${id}`);
      expect(status()).toContain(T.ficha.procurando);
      for (const l of leituras) await l.soltar();
      expect(screen.getByRole("heading", { level: 2, name: "Seminário Delta" })).toBeTruthy();
    });
  });

  it("outra pessoa excluiu com o motivo aberto aqui: a ficha diz isso e já deixa restaurar", async () => {
    const { boa, fonte } = comEspera();
    await abrir(fonte, "/porta-vozes/1");
    await clicar(T.ficha.excluir);
    digitar(T.ficha.motivo, "Fora do Brasil");
    await boa.excluir(1, "Repetido");
    await clicar(T.ficha.confirmar_excluir);
    expect((await screen.findByRole("alert")).textContent).toContain(T.erros.sumiu);
    await userEvent.click(await screen.findByRole("button", { name: T.ficha.restaurar }));
    await waitFor(() => expect(status()).toContain(T.ficha.foi_restaurado));
    expect(screen.queryByLabelText(T.ficha.motivo)).toBeNull();
  });

  it("outra pessoa mudou o que a correção precisa: a frase diz isso, e corrigir de novo resolve", async () => {
    const casos = [
      { outra: { porta: null }, campo: "Prazo", novo: "2027-03-25", depois: "Prazo" },
      { outra: { inicio: "2027-04-20", fim: null }, campo: T.campos.fim, novo: "2027-04-15", depois: null },
    ] as const;
    for (const { outra, campo, novo, depois } of casos) {
      const { boa, fonte } = comEspera();
      await abrir(fonte, "/porta-vozes/1/corrigir");
      await boa.corrigir(1, outra);
      digitar(campo, novo);
      await clicar(T.formulario.gravar_corrigir);
      expect((await screen.findByRole("alert")).textContent).toContain(T.erros.regra_na_correcao);
      expect(valor(campo)).toBe(novo);
      await ir("Congresso Alfa");
      await clicar(T.ficha.corrigir);
      if (depois) expect(screen.queryByLabelText(depois)).toBeNull(); // sem porta, o prazo não se corrige
      else expect(valor(T.campos.inicio)).toBe("2027-04-20");
      digitar("Local", "Auditório");
      await clicar(T.formulario.gravar_corrigir);
      await waitFor(() => expect(status()).toContain(T.ficha.corrigido));
      expect(dado("Local")).toBe("Auditório");
      cleanup();
    }
  });

  it("a recusa do banco ao incluir manda conferir os campos, e não fala de outra pessoa", async () => {
    await abrir({ ...bancoDeEventos(BASE), incluir: () => Promise.reject(new ErroDeGravacao("x", "23514")) }, "/porta-vozes/novo");
    digitar("Nome do evento", "Seminário Delta");
    digitar("Página do evento", "https://exemplo.test/delta");
    digitar("Começa em", "2027-05-05");
    await clicar(T.formulario.gravar_incluir);
    expect((await screen.findByRole("alert")).textContent).toContain(T.erros.regra);
  });

  it("evento que sumiu e repetido sem o id: a agenda é relida, para a pessoa achar o que a frase manda procurar", async () => {
    const { boa, fonte } = comEspera();
    await abrir(fonte);
    await boa.excluir(2, "Repetido");
    await clicar("Acompanhar: Feira Beta");
    await waitFor(() => expect(nomes()).toEqual(["Congresso Alfa", "Encontro Gama"]));
    expect(screen.getByRole("alert").textContent).toBe(`Feira Beta: ${T.erros.sumiu}`);

    await clicar(T.agenda.incluir);
    digitar("Nome do evento", "Seminário Delta");
    digitar("Página do evento", "https://exemplo.test/delta");
    digitar("Começa em", "2027-05-05");
    await boa.incluir({ nome: "Seminário Delta", link: "https://exemplo.test/d", inicio: "2027-05-05" });
    vi.spyOn(fonte, "incluir").mockRejectedValue(new ErroDeGravacao("x", "23505", "Key (lower(nome))=(seminário delta) already exists."));
    await clicar(T.formulario.gravar_incluir);
    expect((await screen.findByRole("alert")).textContent).toContain(T.erros.repetido_agora);
    expect(await screen.findByRole("link", { name: /^Seminário Delta, 05\/05\/2027/ })).toBeTruthy();
    expect(valor("Página do evento")).toBe("https://exemplo.test/delta");
  });
});

describe("o banco e a tela", () => {
  // o arquivo sai de a_aplicar/ e ganha a data no nome quando a migração é aplicada
  const pasta = join(process.cwd(), "../banco_central/migracoes");
  const arquivo = [pasta, join(pasta, "a_aplicar")].flatMap((p) => readdirSync(p).map((n) => join(p, n))).find((n) => n.endsWith("saas_eventos_1_base_porta_e_historico.sql"))!;
  const sql = readFileSync(arquivo, "utf8").replaceAll("\r\n", "\n"); // no Windows o git troca o fim de linha

  it("as listas do formulário são as mesmas dos checks da migração", () => {
    const lista = (nome: string) => [...new Set([...sql.slice(sql.indexOf(`constraint ${nome} check`)).split("),\n")[0]!.matchAll(/'([^']+)'/g)].map((m) => m[1]))].sort();
    expect(lista("eventos_segmento")).toEqual([...SEGMENTOS].sort());
    expect(lista("eventos_formato")).toEqual([...FORMATOS].sort());
    expect(lista("eventos_uf")).toEqual([...UFS].sort());
    expect(lista("eventos_porta")).toEqual(Object.keys(T.portas).sort());
    expect(lista("eventos_porta_situacao")).toEqual(Object.keys(T.situacoes).sort());
    expect(lista("eventos_modalidade")).toEqual(Object.keys(T.modalidades).sort());
    expect(lista("eventos_perfil")).toEqual(Object.keys(T.perfis).sort());
  });

  it("o tamanho máximo de cada texto é o do banco", () => {
    const limites = [...sql.matchAll(/length\((\w+)\) (?:between 1 and|<=) (\d+)/g)].map((m) => [m[1]!, Number(m[2])] as const);
    expect(limites.map(([c]) => c).sort()).toEqual(["cidade", "data_origem", "link", "local", "nome", "observacao", "organizador", "porta_link"]);
    for (const [campo, limite] of limites) expect(limiteDe(campo), campo).toBe(limite);
  });

  it("o banco aceita só o link que o formulário aceita", () => {
    // mudou aqui, mude junto o conferir() do regras.ts, que escreve a mesma regra em JavaScript
    expect([...sql.matchAll(/(\w*link) ~ '([^']+)'/g)].map((m) => m.slice(1))).toEqual(["link", "porta_link"].map((c) => [c, "^https?://[^[:space:]]+$"]));
  });

  it("toda coluna da tabela tem nome em português na tela", () => {
    const corpo = sql.slice(sql.indexOf("create table eventos.eventos ("), sql.indexOf("constraint eventos_nome"));
    const colunas = [...corpo.matchAll(/^ {2}(\w+) +(?:bigint|text|date|boolean|timestamptz)/gm)].map((m) => m[1]!);
    expect(colunas).toHaveLength(26);
    expect(colunas.sort()).toEqual(Object.keys(eventoDe(1, {})).sort());
    expect(colunas.filter((c) => c !== "id" && !(c in T.campos))).toEqual([]);
  });
});
