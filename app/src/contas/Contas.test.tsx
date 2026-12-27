import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { App } from "../App";
import { bancoDeContas, contaDe } from "../demo/contas";
import { LEITURA_DEMO } from "../demo/dados";
import { bancoDeEventos, eventoDe } from "../demo/eventos";
import { SEGMENTOS } from "../eventos/regras";
import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import { acessoFixo, fonteCom } from "../testes_apoio";
import { Contas } from "./Contas";
import type { FonteDeContas } from "./fonteContas";
import { cidadeDe, conferir, LIMITES, rascunhoDe, rotaDo, type Conta } from "./regras";
import T from "./textos.json";

// As contas do Porta-vozes (MOT-588 e MOT-589), com o banco em memória da demonstração. Empresas e pessoas INVENTADAS.
const EU = "Ana Exemplo";
const ALFA = "/porta-vozes/contas/alfa";
const CONTAS: Conta[] = [
  contaDe("alfa", "Empresa Alfa", { setores: ["Saúde"], setor_na_ficha: "Healthtech", setores_de_quem_compra: ["Educação"], cidades: ["Recife/PE"], concorrentes: ["Concorrente Um"], escopo: "Imprensa" }),
  contaDe("beta", "Empresa Beta", { setores: ["Educação"], quem_atende: "Bruno Exemplo", conferido_em: "2026-12-20T14:30:00Z", conferido_por_nome: "Bruno Exemplo", setores_de_quem_compra: [] }),
  contaDe("gama", "Empresa Gama", { setor_na_ficha: "Deep tech" }),
];
const PESSOAS = { beta: [{ id: 7, nome: "Carla Exemplo", cargo: "CEO", ativo: true }] };
const banco = () => bancoDeContas(CONTAS, PESSOAS, { nome: EU, email: "ana@motim.cc" });

let perguntas: string[];
let resposta: boolean;
beforeEach(() => {
  perguntas = [];
  resposta = true;
  vi.spyOn(window, "confirm").mockImplementation((frase) => (perguntas.push(String(frase)), resposta));
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

async function abrir<F extends FonteDeContas>(fonte: F, caminho = "/porta-vozes/contas"): Promise<F> {
  window.history.replaceState(null, "", caminho);
  render(<Contas fonte={fonte} eu={EU} />);
  await waitFor(() => {
    for (const espera of [T.carregando, T.pessoas.carregando, T.historico.carregando]) expect(screen.queryByText(espera)).toBeNull();
  });
  return fonte;
}
const texto = () => document.body.textContent ?? "";
const botao = (nome: string | RegExp) => screen.getByRole("button", { name: nome });
const clicar = (nome: string | RegExp) => userEvent.click(botao(nome));
const clicarLink = (nome: string) => userEvent.click(screen.getByRole("link", { name: nome }));
const dado = (nome: string) => [...document.querySelectorAll("dt")].find((d) => d.textContent === nome)?.nextElementSibling?.textContent;
const celulas = (nome: string) => [...screen.getByRole("link", { name: nome }).closest("tr")!.children].map((c) => c.textContent);
const historico = () => [...document.querySelectorAll("section[aria-labelledby=co-historico] li")].map((l) => l.textContent ?? "");
const setores = (rotulo: string) => within(screen.getByRole("group", { name: new RegExp(`^${rotulo}`) }));
const escrever = (rotulo: string, valor: string) => fireEvent.change(screen.getByLabelText(rotulo), { target: { value: valor } });
/** Alguém apaga a pessoa depois da releitura e antes da gravação. */
const apagadaAoGravar = (fonte: FonteDeContas) =>
  vi.spyOn(fonte, "corrigirPortaVoz").mockImplementation(async () => {
    vi.spyOn(fonte, "portaVozes").mockResolvedValue([]);
    throw new ErroDeGravacao("x", "P0002");
  });
const status = () => screen.getAllByRole("status").map((s) => s.textContent).join("|");
const hoje = new Intl.DateTimeFormat("pt-BR", { timeZone: "America/Sao_Paulo", day: "2-digit", month: "2-digit", year: "numeric" }).format(new Date());

describe("no módulo", () => {
  const app = async (caminho: string) => {
    window.history.replaceState(null, "", caminho);
    const eventos = bancoDeEventos([eventoDe(1, { nome: "Congresso Alfa", inicio: "2099-04-10" })]);
    render(<App acesso={acessoFixo({ tipo: "membro", nome: EU, email: "ana@motim.cc" })} fonte={{ ...fonteCom(LEITURA_DEMO), eventos, contas: banco() }} />);
    await screen.findByRole("navigation", { name: T.partes.rotulo });
  };
  const aqui = () => within(screen.getByRole("navigation", { name: T.partes.rotulo })).getAllByRole("link").filter((a) => a.getAttribute("aria-current") === "page").map((a) => a.textContent);

  it("a agenda e as contas trocam pelo menu do módulo, cada uma com o seu endereço", async () => {
    await app("/porta-vozes");
    expect(aqui()).toEqual([T.partes.agenda]);
    expect(await screen.findByRole("link", { name: "Congresso Alfa" })).toBeTruthy();
    await userEvent.click(screen.getByRole("link", { name: T.partes.contas }));
    expect(window.location.pathname).toBe("/porta-vozes/contas");
    expect(aqui()).toEqual([T.partes.contas]);
    expect(await screen.findByRole("link", { name: "Empresa Alfa" })).toBeTruthy();
    await userEvent.click(screen.getByRole("link", { name: T.partes.agenda }));
    expect(await screen.findByRole("link", { name: "Congresso Alfa" })).toBeTruthy();
    await act(async () => window.history.back());
    expect(await screen.findByRole("link", { name: "Empresa Alfa" })).toBeTruthy();
  });

  it("o link de uma conta abre nela, e o nome do módulo no menu volta para a agenda", async () => {
    await app(ALFA);
    expect(await screen.findByRole("heading", { name: "Empresa Alfa" })).toBeTruthy();
    await userEvent.click(screen.getByRole("link", { name: "Porta-vozes" }));
    expect(window.location.pathname).toBe("/porta-vozes");
    expect(await screen.findByRole("link", { name: "Congresso Alfa" })).toBeTruthy();
  });

  it("com correção sem gravar, o menu pergunta antes de sair, e uma vez só", async () => {
    await app(`${ALFA}/corrigir`);
    await screen.findByRole("form");
    escrever(T.campos.escopo, "Outro escopo");
    resposta = false;
    await userEvent.click(screen.getByRole("link", { name: "Cockpit de pré-vendas" }));
    expect(perguntas).toEqual([T.formulario.sair]);
    expect(window.location.pathname).toBe(`${ALFA}/corrigir`);
    expect(screen.getByLabelText<HTMLTextAreaElement>(T.campos.escopo).value).toBe("Outro escopo");
    resposta = true;
    await userEvent.click(screen.getByRole("link", { name: T.partes.agenda }));
    expect(perguntas).toHaveLength(2);
    expect(window.location.pathname).toBe("/porta-vozes");
    expect(await screen.findByRole("link", { name: "Congresso Alfa" })).toBeTruthy();
  });

  it("cada endereço abre a sua tela", () => {
    const r = (c: string) => rotaDo(`/porta-vozes/contas${c}`);
    expect([r(""), r("/"), r("/%")]).toEqual(Array(3).fill({ tela: "lista" }));
    expect([r("/alfa"), r("/alfa/"), r("/alfa/x"), r("/a%20b")]).toEqual([{ tela: "conta", marca: "alfa" }, { tela: "conta", marca: "alfa" }, { tela: "conta", marca: "alfa" }, { tela: "conta", marca: "a b" }]);
    expect(r("/alfa/corrigir")).toEqual({ tela: "corrigir", marca: "alfa" });
  });
});

describe("a leitura", () => {
  const quebrada = (e: unknown): FonteDeContas => ({ ...banco(), listar: async () => Promise.reject(e) });

  it("falha aparece como falha, e nunca como lista vazia nem com o texto do banco", async () => {
    await abrir(quebrada(new ErroDeLeitura("statement timeout", "57014")));
    expect(screen.getByRole("alert").textContent).toContain(T.leitura.falhou);
    expect(texto()).not.toContain(T.lista.base_vazia);
    expect(texto()).not.toContain("statement timeout");
  });

  it.each([
    ["PGRST106", T.leitura.nao_ligado],
    ["PGRST202", T.leitura.nao_ligado],
    ["42501", T.leitura.sem_acesso],
  ])("%s diz o que é", async (codigo, frase) => {
    await abrir(quebrada(new ErroDeLeitura("x", codigo)));
    expect(screen.getByRole("alert").textContent).toContain(frase);
  });

  it("coluna que não veio é erro de formato, e nada aparece", async () => {
    const { quem_atende: _, ...semColuna } = CONTAS[0]!;
    await abrir({ ...banco(), listar: async () => [CONTAS[1], semColuna] });
    expect(screen.getByRole("alert").textContent).toContain(T.leitura.formato);
    expect(screen.queryByText("Empresa Beta")).toBeNull();
  });

  it("conferido sem dizer por quem também é erro de formato", async () => {
    await abrir({ ...banco(), listar: async () => [{ ...CONTAS[1], conferido_por_nome: null }] });
    expect(screen.getByRole("alert").textContent).toContain(T.leitura.formato);
  });

  it("banco sem nenhuma conta diz que respondeu", async () => {
    await abrir(bancoDeContas([]));
    expect(texto()).toContain(T.lista.base_vazia);
  });

  it("a falha dos porta-vozes e a do histórico não viram lista vazia, e dá para tentar de novo", async () => {
    const fonte = banco();
    const { portaVozes, historico: ler } = fonte;
    fonte.portaVozes = fonte.historico = async () => Promise.reject(new ErroDeLeitura("x"));
    await abrir(fonte, ALFA);
    expect(screen.getAllByRole("alert").map((a) => a.querySelector("p")?.textContent)).toEqual([T.pessoas.falhou, T.historico.falhou]);
    expect(texto()).not.toContain(T.pessoas.vazio);
    expect(texto()).not.toContain(T.historico.nenhuma);
    Object.assign(fonte, { portaVozes, historico: ler });
    for (const b of screen.getAllByRole("button", { name: "Tentar de novo" })) await userEvent.click(b);
    await waitFor(() => expect(screen.queryAllByRole("alert")).toEqual([]));
    expect(texto()).toContain(T.pessoas.vazio);
  });
});

describe("a lista", () => {
  it("mostra quem atende e se o perfil foi conferido, e o que falta como não encontrado", async () => {
    await abrir(banco());
    expect(celulas("Empresa Alfa")).toEqual(["Empresa Alfa", "Saúde", "Recife/PE", T.perfil.quem_atende_vazio, T.lista.rascunho]);
    expect(celulas("Empresa Beta")).toEqual(["Empresa Beta", "Educação", T.vazio, "Bruno Exemplo", "Conferido por Bruno Exemplo em 20/12/2026"]);
    expect(celulas("Empresa Gama")).toEqual(["Empresa Gama", T.vazio, T.vazio, T.perfil.quem_atende_vazio, T.lista.rascunho]);
    expect(texto()).toContain("3 contas2 ainda não conferidas2 sem quem atende");
  });

  it("os filtros somam, e limpar volta a mostrar tudo", async () => {
    await abrir(banco());
    const nomes = () => [...document.querySelectorAll("tbody a")].map((a) => a.textContent);
    escrever(T.lista.busca, "saude");
    expect(nomes()).toEqual(["Empresa Alfa"]);
    escrever(T.lista.busca, "");
    fireEvent.change(screen.getByLabelText(T.lista.situacao), { target: { value: "rascunho" } });
    expect(nomes()).toEqual(["Empresa Alfa", "Empresa Gama"]);
    fireEvent.change(screen.getByLabelText(T.lista.quem), { target: { value: "Bruno Exemplo" } });
    expect(nomes()).toEqual([]);
    expect(texto()).toContain(T.lista.nenhuma);
    await clicar(T.lista.limpar);
    expect(nomes()).toHaveLength(3);
    await userEvent.selectOptions(screen.getByLabelText(T.lista.quem), T.perfil.quem_atende_vazio);
    expect(nomes()).toEqual(["Empresa Alfa", "Empresa Gama"]);
  });

  it("na volta, o foco cai na conta aberta por último e o filtro continua", async () => {
    await abrir(banco());
    escrever(T.lista.busca, "empresa g");
    await userEvent.click(screen.getByRole("link", { name: "Empresa Gama" }));
    await userEvent.click(screen.getByRole("link", { name: T.conta.voltar }));
    expect(document.activeElement?.textContent).toBe("Empresa Gama");
    expect(screen.getByLabelText<HTMLInputElement>(T.lista.busca).value).toBe("empresa g");
  });

  it("endereço de conta que não existe diz isso", async () => {
    await abrir(banco(), "/porta-vozes/contas/nada");
    expect(status()).toContain(T.conta.nao_existe);
  });
});

describe("US-01-ASSESSOR: o perfil", () => {
  it("AC1: o rascunho mostra o aviso, e cada campo tem o valor ou não encontrado", async () => {
    await abrir(banco(), ALFA);
    expect(screen.getByText(T.perfil.nao_conferido)).toBeTruthy();
    expect(Object.values(T.campos).map((nome) => [nome, dado(nome)])).toEqual([
      ["Quem atende", "Ninguém indicado"], ["Setores da conta", "Saúde"], ["Setor como estava na ficha", "Healthtech"], ["Setores de quem compra dela", "Educação"],
      ["Cidades onde atua", "Recife/PE"], ["Concorrentes", "Concorrente Um"], ["Escopo do contrato", "Imprensa"], ["Renovação do contrato", "não encontrada"],
    ]);
  });

  it("a lista vazia de quem compra é nenhum, e não não encontrado", async () => {
    await abrir(banco(), "/porta-vozes/contas/beta");
    expect(dado(T.campos.setores_de_quem_compra)).toBe("nenhum");
  });

  it("AC2: confirmar mostra o meu nome e a data de hoje, e o aviso some", async () => {
    await abrir(banco(), ALFA);
    await clicar(T.perfil.confirmar);
    expect(await screen.findByText(`Conferido por ${EU} em ${hoje}`)).toBeTruthy();
    expect(screen.queryByText(T.perfil.nao_conferido)).toBeNull();
    expect(screen.queryByRole("button", { name: T.perfil.confirmar })).toBeNull();
    expect(status()).toContain(T.conta.foi_conferido);
    await waitFor(() => expect(historico()[0]).toMatch(/por ana(?=Perfil conferido$)/));
  });

  it("AC3: a correção manda só o que mudou, volta para a conta e fica conferida por mim", async () => {
    const fonte = await abrir(banco(), ALFA);
    const corrigir = vi.spyOn(fonte, "corrigir");
    await clicar(T.conta.corrigir);
    await userEvent.click(setores(T.campos.setores_de_quem_compra).getByLabelText("Educação"));
    await userEvent.click(setores(T.campos.setores_de_quem_compra).getByLabelText("Varejo e e-commerce"));
    await clicar(T.formulario.gravar);
    expect(await screen.findByText(`Conferido por ${EU} em ${hoje}`)).toBeTruthy();
    expect(corrigir.mock.calls).toEqual([["alfa", 1, { setores_de_quem_compra: ["Varejo e e-commerce"] }]]);
    expect(window.location.pathname).toBe(ALFA);
    expect(dado(T.campos.setores_de_quem_compra)).toBe("Varejo e e-commerce");
    expect(status()).toContain(T.conta.foi_corrigido);
    await waitFor(() => expect(historico()[0]).toContain("Setores de quem compra dela: de Educação para Varejo e e-commerce"));
    expect(perguntas).toEqual([]);
  });

  it("AC4: eu me indico em uma conta sem ninguém, e apareço no perfil e na lista", async () => {
    await abrir(banco(), ALFA);
    await clicar(T.conta.atendo);
    await waitFor(() => expect(dado(T.campos.quem_atende)).toBe(EU));
    expect(screen.getByText(T.perfil.nao_conferido)).toBeTruthy(); // indicar alguém não confere o resto
    expect(screen.queryByRole("button", { name: T.conta.atendo })).toBeNull();
    await userEvent.click(screen.getByRole("link", { name: T.conta.voltar }));
    expect(celulas("Empresa Alfa")[3]).toBe(EU);
  });

  it("AC4: a conta mudou de mãos, e o anterior continua no histórico", async () => {
    await abrir(banco(), "/porta-vozes/contas/beta");
    expect(screen.queryByRole("button", { name: T.conta.atendo })).toBeNull(); // já há alguém: a troca é pela correção
    await clicar(T.conta.corrigir);
    await clicar(T.formulario.sou_eu);
    await clicar(T.formulario.gravar);
    await waitFor(() => expect(dado(T.campos.quem_atende)).toBe(EU));
    await waitFor(() => expect(historico()[0]).toContain(`Quem atende: de Bruno Exemplo para ${EU}`));
    await userEvent.click(screen.getByRole("link", { name: T.conta.voltar }));
    expect(celulas("Empresa Beta")[3]).toBe(EU);
  });

  it("AC4: na conta sem setor, trocar só quem atende grava, e mexer em mais alguma coisa pede o setor", async () => {
    const fonte = await abrir(bancoDeContas([{ ...CONTAS[2]!, quem_atende: "Bruno Exemplo" }], {}, { nome: EU, email: "ana@motim.cc" }), "/porta-vozes/contas/gama/corrigir");
    const corrigir = vi.spyOn(fonte, "corrigir");
    await clicar(T.formulario.sou_eu);
    escrever(T.campos.escopo, "Imprensa");
    await clicar(T.formulario.gravar);
    expect(texto()).toContain(T.perfil.sem_setor);
    expect(corrigir).not.toHaveBeenCalled();
    escrever(T.campos.escopo, "");
    await clicar(T.formulario.gravar);
    await waitFor(() => expect(dado(T.campos.quem_atende)).toBe(EU));
    expect(corrigir.mock.calls).toEqual([["gama", 1, { quem_atende: EU }]]);
    expect(screen.getByText(T.perfil.nao_conferido)).toBeTruthy();
  });

  it("AC5: tirar o setor e trocar quem atende também não grava", async () => {
    const fonte = await abrir(banco(), `${ALFA}/corrigir`);
    const corrigir = vi.spyOn(fonte, "corrigir");
    await clicar(T.formulario.sou_eu);
    await userEvent.click(setores(T.campos.setores).getByLabelText("Saúde"));
    await clicar(T.formulario.gravar);
    expect(texto()).toContain(T.perfil.sem_setor);
    expect(corrigir).not.toHaveBeenCalled();
  });

  it("AC5: sem setor nenhum, nada é gravado e a mensagem diz por quê", async () => {
    const fonte = await abrir(banco(), `${ALFA}/corrigir`);
    const corrigir = vi.spyOn(fonte, "corrigir");
    await userEvent.click(setores(T.campos.setores).getByLabelText("Saúde"));
    await clicar(T.formulario.gravar);
    expect(texto()).toContain("Escolha pelo menos um setor. Sem ele, a conta não recebe sugestões.");
    expect(corrigir).not.toHaveBeenCalled();
    expect(document.activeElement?.getAttribute("type")).toBe("checkbox");
  });

  it("AC5: o perfil que veio sem setor não é confirmado", async () => {
    const fonte = await abrir(banco(), "/porta-vozes/contas/gama");
    const ida = vi.spyOn(fonte, "conferir");
    await clicar(T.perfil.confirmar);
    expect(screen.getByRole("alert").textContent).toContain(T.perfil.sem_setor);
    expect(ida).not.toHaveBeenCalled();
  });

  it("AC6: outra pessoa gravou antes; vejo o que mudou, o meu texto fica e a mudança dela também", async () => {
    const fonte = await abrir(banco(), `${ALFA}/corrigir`);
    const corrigir = vi.spyOn(fonte, "corrigir");
    escrever(T.campos.escopo, "Imprensa e conteúdo");
    escrever(T.campos.cidades, "Natal/RN");
    fonte.outraPessoa("alfa", { cidades: ["Olinda/PE"], concorrentes: ["Concorrente Dois"] });
    await clicar(T.formulario.gravar);
    const aviso = await screen.findByRole("alert");
    expect(aviso.textContent).toContain(T.conflito.titulo);
    expect(aviso.textContent).toContain("por colega");
    expect(aviso.textContent).not.toContain(T.historico.inclusao); // só o que veio depois da minha leitura
    expect(aviso.textContent).toContain("Cidades onde atua: de Recife/PE para Olinda/PE");
    expect(aviso.textContent).toContain("Concorrentes: de Concorrente Um para Concorrente Dois");
    expect(aviso.textContent).toContain("Você e a outra pessoa mudaram: Cidades onde atua.");
    const valor = (rotulo: string) => screen.getByLabelText<HTMLTextAreaElement>(rotulo).value;
    expect([valor(T.campos.escopo), valor(T.campos.cidades), valor(T.campos.concorrentes)]).toEqual(["Imprensa e conteúdo", "Natal/RN", "Concorrente Dois"]);
    expect((await fonte.listar())[0]).toMatchObject({ escopo: "Imprensa", cidades: ["Olinda/PE"] }); // nada meu foi gravado ainda
    await clicar(T.conflito.gravar);
    await waitFor(() => expect(window.location.pathname).toBe(ALFA));
    expect(corrigir.mock.calls[1]).toEqual(["alfa", 4, { escopo: "Imprensa e conteúdo", cidades: ["Natal/RN"] }]);
    expect((await fonte.listar())[0]).toMatchObject({ escopo: "Imprensa e conteúdo", cidades: ["Natal/RN"], concorrentes: ["Concorrente Dois"] });
  });

  it("AC6: no segundo conflito seguido, o campo do primeiro continua na lista dos dois, até eu ficar com o valor dela", async () => {
    const fonte = await abrir(banco(), `${ALFA}/corrigir`);
    const conflito = async (dados: object) => {
      fonte.outraPessoa("alfa", dados);
      await userEvent.click(document.querySelector<HTMLElement>("form [type=submit]")!);
      await waitFor(() => expect(botao(T.conflito.gravar)).toHaveProperty("disabled", false));
      return /mudaram: (.+?)\. Aqui/.exec(texto())?.[1];
    };
    escrever(T.campos.escopo, "Meu texto");
    escrever(T.campos.concorrentes, "Meu concorrente");
    expect(await conflito({ escopo: "Texto dela" })).toBe(T.campos.escopo);
    expect(await conflito({ concorrentes: ["Concorrente Dois"] })).toBe(`${T.campos.escopo}; ${T.campos.concorrentes}`);
    expect(await conflito({ escopo: "Texto dela, de novo" })).toBe(`${T.campos.concorrentes}; ${T.campos.escopo}`); // uma vez cada um
    escrever(T.campos.escopo, "Texto dela, de novo");
    expect(await conflito({ cidades: ["Olinda/PE"] })).toBe(T.campos.concorrentes);
  });

  it("AC6: confirmar um perfil que mudou mostra o que mudou e pede para confirmar de novo", async () => {
    const fonte = await abrir(banco(), ALFA);
    fonte.outraPessoa("alfa", { quem_atende: "Colega Exemplo" });
    await clicar(T.perfil.confirmar);
    const aviso = await screen.findByRole("alert");
    expect(aviso.textContent).toContain("Quem atende: de Ninguém indicado para Colega Exemplo");
    expect(aviso.textContent).toContain(T.conflito.confirmar);
    expect(dado(T.campos.quem_atende)).toBe("Colega Exemplo");
    expect(screen.getByText(T.perfil.nao_conferido)).toBeTruthy();
    await clicar(T.perfil.confirmar);
    expect(await screen.findByText(`Conferido por ${EU} em ${hoje}`)).toBeTruthy();
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("AC6: dois se indicam ao mesmo tempo, e o segundo não apaga o primeiro", async () => {
    const fonte = await abrir(banco(), ALFA);
    fonte.outraPessoa("alfa", { quem_atende: "Colega Exemplo" });
    await clicar(T.conta.atendo);
    expect((await screen.findByRole("alert")).textContent).toContain("Colega Exemplo");
    expect(screen.queryByRole("button", { name: T.conta.atendo })).toBeNull();
    expect(texto()).toContain("Quem atende esta conta agora é Colega Exemplo.");
    expect((await fonte.listar())[0]).toMatchObject({ quem_atende: "Colega Exemplo" });
  });

  it("AC6: eu me indico em um perfil que mudou, e a tela pede a indicação de novo, e não a conferência", async () => {
    const fonte = await abrir(banco(), ALFA);
    fonte.outraPessoa("alfa", { escopo: "Eventos" });
    await clicar(T.conta.atendo);
    const aviso = await screen.findByRole("alert");
    expect(aviso.textContent).toContain(T.conflito.atender);
    expect(aviso.textContent).not.toContain(T.conflito.confirmar);
    await clicar(T.conta.atendo);
    await waitFor(() => expect(dado(T.campos.quem_atende)).toBe(EU));
  });

  it("AC6: se a outra pessoa já conferiu, a tela não manda confirmar de novo", async () => {
    const fonte = await abrir(banco(), ALFA);
    fonte.outraPessoa("alfa", { escopo: "Eventos" }); // corrigir confere
    await clicar(T.perfil.confirmar);
    const aviso = await screen.findByRole("alert");
    expect(screen.queryByRole("button", { name: T.perfil.confirmar })).toBeNull();
    expect(aviso.textContent).toContain(T.conflito.ja_conferido);
    expect(aviso.textContent).not.toContain(T.conflito.confirmar);
  });

  describe.each(["listar", "historico"] as const)("conflito em que a leitura de %s falha", (leitura) => {
    it("na correção, o texto fica, e gravar de novo volta a mostrar o que mudou", async () => {
      const fonte = await abrir(banco(), `${ALFA}/corrigir`);
      escrever(T.campos.escopo, "Meu texto");
      fonte.outraPessoa("alfa", { escopo: "Texto dela" });
      vi.spyOn(fonte, leitura).mockRejectedValueOnce(new ErroDeLeitura("x"));
      await clicar(T.formulario.gravar);
      expect((await screen.findByRole("alert")).textContent).toBe(T.erros.conflito_sem_leitura);
      expect(screen.getByLabelText<HTMLTextAreaElement>(T.campos.escopo).value).toBe("Meu texto");
      await clicar(T.formulario.gravar);
      expect((await screen.findByRole("alert")).textContent).toContain("Escopo do contrato: de Imprensa para Texto dela");
      expect((await fonte.listar())[0]).toMatchObject({ escopo: "Texto dela" });
    });

    it("na confirmação, o segundo clique não confirma o que a pessoa não viu", async () => {
      const fonte = await abrir(banco(), ALFA);
      fonte.outraPessoa("alfa", { quem_atende: "Colega Exemplo" });
      vi.spyOn(fonte, leitura).mockRejectedValueOnce(new ErroDeLeitura("x"));
      await clicar(T.perfil.confirmar);
      expect((await screen.findByRole("alert")).textContent).toBe(T.erros.conflito_sem_leitura);
      await clicar(T.perfil.confirmar);
      expect((await screen.findByRole("alert")).textContent).toContain("Quem atende: de Ninguém indicado para Colega Exemplo");
      expect((await fonte.listar())[0]).toMatchObject({ conferido_em: null });
    });
  });

  it.each([
    ["42501", T.erros.sem_acesso],
    ["P0002", T.erros.sumiu],
    ["23514", T.erros.regra],
    ["22007", T.erros.regra],
    ["PGRST202", T.erros.nao_ligado],
    ["57014", T.erros.geral],
    [undefined, T.erros.geral],
  ])("a gravação que falha com %s fica na tela com o que foi escrito", async (codigo, frase) => {
    const fonte = await abrir(banco(), `${ALFA}/corrigir`);
    vi.spyOn(fonte, "corrigir").mockRejectedValue(new ErroDeGravacao("texto do banco", codigo));
    escrever(T.campos.escopo, "Meu texto");
    await clicar(T.formulario.gravar);
    expect((await screen.findByRole("alert")).textContent).toBe(frase);
    expect(screen.getByLabelText<HTMLTextAreaElement>(T.campos.escopo).value).toBe("Meu texto");
    expect(botao(T.formulario.gravar)).toHaveProperty("disabled", false);
  });

  it("a conta que saiu do cadastro no meio da correção não leva o texto junto", async () => {
    const fonte = await abrir(banco(), `${ALFA}/corrigir`);
    escrever(T.campos.escopo, "Meu texto");
    vi.spyOn(fonte, "corrigir").mockImplementation(async () => {
      vi.spyOn(fonte, "listar").mockResolvedValue([CONTAS[1]]);
      throw new ErroDeGravacao("x", "P0002");
    });
    await clicar(T.formulario.gravar);
    expect((await screen.findByRole("alert")).textContent).toBe(T.erros.sumiu);
    await waitFor(() => expect(fonte.listar).toHaveBeenCalled());
    await act(async () => {});
    expect(screen.getByLabelText<HTMLTextAreaElement>(T.campos.escopo).value).toBe("Meu texto");
  });

  it("dois cliques gravam uma vez", async () => {
    const fonte = await abrir(banco(), ALFA);
    let soltar = () => {};
    const ida = vi.spyOn(fonte, "conferir").mockImplementation(() => new Promise((ok) => (soltar = () => ok(9))));
    fireEvent.click(botao(T.perfil.confirmar));
    fireEvent.click(screen.getAllByRole("button", { name: T.conta.gravando })[0]!);
    expect(ida).toHaveBeenCalledTimes(1);
    await act(async () => soltar());
  });

  it("sem mudança, não grava", async () => {
    const fonte = await abrir(banco(), `${ALFA}/corrigir`);
    const corrigir = vi.spyOn(fonte, "corrigir");
    escrever(T.campos.cidades, "Recife - PE\n");
    await clicar(T.formulario.gravar);
    expect(screen.getByRole("alert").textContent).toBe(T.formulario.nada_mudou);
    expect(corrigir).not.toHaveBeenCalled();
  });
});

describe("sair com mudança sem gravar", () => {
  it("o voltar do navegador pergunta; ficar mantém o texto e o endereço", async () => {
    await abrir(banco(), ALFA);
    await clicar(T.conta.corrigir);
    escrever(T.campos.escopo, "Meu texto");
    resposta = false;
    await act(async () => {
      window.history.back();
      await new Promise((ok) => setTimeout(ok, 50));
    });
    expect(perguntas).toEqual([T.formulario.sair]);
    expect(window.location.pathname).toBe(`${ALFA}/corrigir`);
    expect(screen.getByLabelText<HTMLTextAreaElement>(T.campos.escopo).value).toBe("Meu texto");
    resposta = true;
    await clicar(T.formulario.cancelar);
    expect(perguntas).toHaveLength(2);
    expect(dado(T.campos.escopo)).toBe("Imprensa");
  });

  it("durante a gravação, a pergunta não diz que nada vai ser gravado", async () => {
    const fonte = await abrir(banco(), `${ALFA}/corrigir`);
    let soltar!: () => void;
    const espera = new Promise<void>((ok) => (soltar = ok));
    const { corrigir } = fonte;
    vi.spyOn(fonte, "corrigir").mockImplementation(async (...a) => (await espera, corrigir(...a)));
    escrever(T.campos.escopo, "Outro escopo");
    await clicar(T.formulario.gravar);
    resposta = false;
    await clicarLink("Empresa Alfa");
    expect(perguntas).toEqual([T.formulario.sair_gravando]);
    await act(async () => soltar());
    await waitFor(() => expect(window.location.pathname).toBe(ALFA));
    expect(perguntas).toHaveLength(1);
  });

  it("fechar a aba pergunta só com mudança, e sair sem mudança não pergunta", async () => {
    await abrir(banco(), `${ALFA}/corrigir`);
    const fechar = () => {
      const e = new Event("beforeunload", { cancelable: true });
      window.dispatchEvent(e);
      return e.defaultPrevented;
    };
    expect(fechar()).toBe(false);
    escrever(T.campos.escopo, "Meu texto");
    expect(fechar()).toBe(true);
    escrever(T.campos.escopo, "Imprensa");
    expect(fechar()).toBe(false);
    await userEvent.click(screen.getByRole("link", { name: "Empresa Alfa" }));
    expect(perguntas).toEqual([]);
    expect(window.location.pathname).toBe(ALFA);
  });
});

// O botão que some, ou que fica desligado enquanto grava, derruba o foco no navegador. O jsdom só derruba quando o botão some.
describe("o foco depois de gravar", () => {
  /** Como no navegador: o foco cai na pintura seguinte ao botão ficar desligado, e só depois a recusa chega. */
  const recusaDepois = async () => {
    await new Promise((ok) => setTimeout(ok));
    (document.activeElement as HTMLElement).blur();
    throw new ErroDeGravacao("x", "57014");
  };

  it.each([T.perfil.confirmar, T.conta.atendo])("%s some, e o foco vai para o nome da conta", async (nome) => {
    await abrir(banco(), ALFA);
    await clicar(nome);
    await waitFor(() => expect(screen.queryByRole("button", { name: nome })).toBeNull());
    expect(document.activeElement).toBe(screen.getByRole("heading", { name: "Empresa Alfa" }));
  });

  it("a gravação que falha devolve o foco ao botão usado", async () => {
    const fonte = await abrir(banco(), ALFA);
    vi.spyOn(fonte, "corrigir").mockImplementation(recusaDepois);
    await clicar(T.conta.atendo);
    await screen.findByRole("alert");
    expect(document.activeElement).toBe(botao(T.conta.atendo));
    await clicar(T.conta.corrigir);
    escrever(T.campos.escopo, "Meu texto");
    await clicar(T.formulario.gravar);
    await screen.findByRole("alert");
    expect(document.activeElement).toBe(botao(T.formulario.gravar));
  });

  it("quem já levou o foco para outro lugar fica onde está", async () => {
    const fonte = await abrir(banco(), ALFA);
    const { conferir: gravar } = fonte;
    vi.spyOn(fonte, "conferir").mockImplementation(async (...a) => {
      await new Promise((ok) => setTimeout(ok)); // a gravação já começou
      screen.getByRole("link", { name: T.conta.voltar }).focus();
      return gravar(...a);
    });
    await clicar(T.perfil.confirmar);
    await waitFor(() => expect(screen.queryByRole("button", { name: T.perfil.confirmar })).toBeNull());
    expect(document.activeElement).toBe(screen.getByRole("link", { name: T.conta.voltar }));
  });

  it("o formulário de porta-voz que fecha devolve o foco ao botão que o abriu", async () => {
    await abrir(banco(), "/porta-vozes/contas/beta");
    const carla = `${T.pessoas.corrigir}: Carla Exemplo`;
    await clicar(carla);
    await clicar(T.pessoas.cancelar);
    expect(document.activeElement).toBe(botao(carla));
    await clicar(T.pessoas.incluir);
    escrever(T.pessoas.nome, "Davi Exemplo");
    await clicar(T.pessoas.gravar);
    await waitFor(() => expect(document.activeElement).toBe(botao(T.pessoas.incluir)));
  });

  it("se a pessoa saiu da lista, o foco vai para o botão de incluir", async () => {
    const fonte = await abrir(banco(), "/porta-vozes/contas/beta");
    await clicar(`${T.pessoas.corrigir}: Carla Exemplo`);
    apagadaAoGravar(fonte);
    escrever(T.pessoas.cargo, "Presidente");
    await clicar(T.pessoas.gravar);
    await screen.findByRole("alert");
    expect(document.activeElement).toBe(botao(T.pessoas.incluir));
  });

  it("marcar como não disponível devolve o foco ao botão usado, ou ao de incluir se a pessoa saiu da lista", async () => {
    const fonte = await abrir(banco(), "/porta-vozes/contas/beta");
    const { portaVozes } = fonte;
    vi.spyOn(fonte, "portaVozes").mockImplementation(async (marca) => {
      await new Promise((ok) => setTimeout(ok));
      (document.activeElement as HTMLElement).blur(); // o navegador tira o foco do botão desligado
      return portaVozes(marca);
    });
    await clicar(`${T.pessoas.desativar}: Carla Exemplo`);
    await waitFor(() => expect(document.activeElement).toBe(botao(`${T.pessoas.reativar}: Carla Exemplo`)));
    apagadaAoGravar(fonte);
    await clicar(`${T.pessoas.reativar}: Carla Exemplo`);
    await screen.findByText(T.pessoas.vazio, { exact: false });
    await waitFor(() => expect(document.activeElement).toBe(botao(T.pessoas.incluir)));
  });

  it("a recusa no formulário de porta-voz devolve o foco ao botão de gravar", async () => {
    const fonte = await abrir(banco(), ALFA);
    vi.spyOn(fonte, "incluirPortaVoz").mockImplementation(recusaDepois);
    await clicar(T.pessoas.incluir);
    escrever(T.pessoas.nome, "Davi Exemplo");
    await clicar(T.pessoas.gravar);
    await screen.findByRole("alert");
    expect(document.activeElement).toBe(botao(T.pessoas.gravar));
  });
});

describe("US-02-ASSESSOR: os porta-vozes", () => {
  const BETA = "/porta-vozes/contas/beta";
  const linhas = () => [...document.querySelectorAll(".contas-pessoas tbody tr")].map((l) => [...l.children].slice(0, 3).map((c) => c.textContent));
  const preencher = (nome: string, cargo = "") => (escrever(T.pessoas.nome, nome), escrever(T.pessoas.cargo, cargo));

  it("AC1 e AC2: a conta sem ninguém convida, e a pessoa incluída aparece na lista", async () => {
    const fonte = await abrir(banco(), ALFA);
    const incluir = vi.spyOn(fonte, "incluirPortaVoz");
    expect(texto()).toContain("Nenhum porta-voz cadastrado nesta conta.");
    await clicar(T.pessoas.incluir);
    expect(texto()).toContain(T.pessoas.so_nome_e_cargo);
    expect(within(screen.getByRole("form")).getAllByRole("textbox")).toHaveLength(2); // só nome e cargo
    preencher("  Davi   Exemplo ", "Diretor");
    await clicar(T.pessoas.gravar);
    await waitFor(() => expect(linhas()).toEqual([["Davi Exemplo", "Diretor", T.pessoas.disponivel]]));
    expect(incluir.mock.calls).toEqual([["alfa", "Davi Exemplo", "Diretor"]]);
    expect(status()).toContain("Davi Exemplo entrou na lista.");
    expect(window.location.pathname).toBe(ALFA);
  });

  it("sem cargo, aparece não encontrado; sem nome, não grava", async () => {
    const fonte = await abrir(banco(), ALFA);
    const incluir = vi.spyOn(fonte, "incluirPortaVoz");
    await clicar(T.pessoas.incluir);
    await clicar(T.pessoas.gravar);
    expect(texto()).toContain(T.pessoas.falta_nome);
    expect(incluir).not.toHaveBeenCalled();
    preencher("Davi Exemplo");
    await clicar(T.pessoas.gravar);
    await waitFor(() => expect(linhas()).toEqual([["Davi Exemplo", T.vazio, T.pessoas.disponivel]]));
    expect(incluir.mock.calls[0]![2]).toBeNull();
  });

  it("AC3: o nome repetido não grava e mostra quem já está cadastrado", async () => {
    const fonte = await abrir(banco(), BETA);
    await clicar(T.pessoas.incluir);
    preencher("carla exemplo", "Diretora");
    await clicar(T.pessoas.gravar);
    const aviso = await screen.findByRole("alert");
    expect(aviso.textContent).toBe("Esta pessoa já está na lista.Já cadastrada: Carla Exemplo, CEO.");
    expect(await fonte.portaVozes("beta")).toHaveLength(1);
    expect(screen.getByLabelText<HTMLInputElement>(T.pessoas.nome).value).toBe("carla exemplo");
  });

  it("AC3: repetido com quem entrou depois da leitura também mostra a pessoa", async () => {
    const fonte = await abrir(banco(), ALFA);
    await fonte.incluirPortaVoz("alfa", "Davi Exemplo", "Diretor");
    await clicar(T.pessoas.incluir);
    preencher("Davi Exemplo");
    await clicar(T.pessoas.gravar);
    expect((await screen.findByRole("alert")).textContent).toContain("Já cadastrada: Davi Exemplo, Diretor.");
  });

  it("AC4: a pessoa inativa continua na lista, marcada, e pode voltar", async () => {
    const fonte = await abrir(banco(), BETA);
    const corrigir = vi.spyOn(fonte, "corrigirPortaVoz");
    await clicar(`${T.pessoas.desativar}: Carla Exemplo`);
    await waitFor(() => expect(linhas()).toEqual([["Carla Exemplo", "CEO", "Não está mais disponível"]]));
    expect(corrigir.mock.calls).toEqual([[7, "Carla Exemplo", "CEO", false]]);
    await clicar(`${T.pessoas.reativar}: Carla Exemplo`);
    await waitFor(() => expect(linhas()[0]![2]).toBe(T.pessoas.disponivel));
  });

  it("a correção muda só o que a pessoa mudou, por cima do que outra gravou no meio", async () => {
    const fonte = await abrir(banco(), BETA);
    await fonte.corrigirPortaVoz(7, "Carla Exemplo", "Presidente", true);
    await clicar(`${T.pessoas.corrigir}: Carla Exemplo`);
    escrever(T.pessoas.nome, "Carla Exemplo Souza");
    await clicar(T.pessoas.gravar);
    await waitFor(() => expect(linhas()).toEqual([["Carla Exemplo Souza", "Presidente", T.pessoas.disponivel]]));
    expect(status()).toContain(T.pessoas.foi_corrigida);
  });

  describe.each(["23505", "57014"])("depois de uma gravação recusada com %s", (codigo) => {
    /** Abro com o cargo CEO, um colega grava Presidente, eu mudo o nome, e o banco recusa a primeira vez. */
    const recusada = async (cargo?: string) => {
      const fonte = await abrir(banco(), BETA);
      await clicar(`${T.pessoas.corrigir}: Carla Exemplo`);
      await fonte.corrigirPortaVoz(7, "Carla Exemplo", "Presidente", true);
      const corrigir = vi.spyOn(fonte, "corrigirPortaVoz").mockRejectedValueOnce(new ErroDeGravacao("x", codigo));
      escrever(T.pessoas.nome, "Carla Exemplo Souza");
      for (const c of cargo === undefined ? [] : ["outro", cargo]) escrever(T.pessoas.cargo, c);
      await clicar(T.pessoas.gravar);
      await screen.findByRole("alert");
      return corrigir;
    };
    const cargoNaTela = () => screen.getByLabelText<HTMLInputElement>(T.pessoas.cargo).value;

    it("gravar de novo não desfaz o cargo que outra pessoa corrigiu", async () => {
      const corrigir = await recusada();
      expect(cargoNaTela()).toBe("Presidente"); // não mexi nele: mostra o valor novo
      await clicar(T.pessoas.gravar);
      await waitFor(() => expect(linhas()).toEqual([["Carla Exemplo Souza", "Presidente", T.pessoas.disponivel]]));
      expect(corrigir.mock.calls).toEqual(Array(2).fill([7, "Carla Exemplo Souza", "Presidente", true]));
    });

    it("o cargo que eu mudei e desfiz também não vai, e a tela mostra o novo", async () => {
      const corrigir = await recusada("CEO");
      expect(cargoNaTela()).toBe("Presidente");
      await clicar(T.pessoas.gravar);
      await waitFor(() => expect(corrigir.mock.calls).toEqual(Array(2).fill([7, "Carla Exemplo Souza", "Presidente", true])));
    });

    it("espaço a mais não conta como mudança", async () => {
      const corrigir = await recusada(" CEO ");
      await clicar(T.pessoas.gravar);
      await waitFor(() => expect(corrigir.mock.lastCall).toEqual([7, "Carla Exemplo Souza", "Presidente", true]));
    });

    it("voltar ao cargo que eu tinha visto, sem ter visto o novo, não desfaz o novo", async () => {
      const corrigir = await recusada("Diretora"); // o meu texto esconde o Presidente
      escrever(T.pessoas.cargo, "CEO");
      await clicar(T.pessoas.gravar);
      await waitFor(() => expect(corrigir.mock.lastCall).toEqual([7, "Carla Exemplo Souza", "Presidente", true]));
    });

    it("o cargo que eu escrevo depois de ver o novo vai", async () => {
      const corrigir = await recusada();
      escrever(T.pessoas.cargo, "CEO");
      await clicar(T.pessoas.gravar);
      await waitFor(() => expect(corrigir.mock.lastCall).toEqual([7, "Carla Exemplo Souza", "CEO", true]));
    });

    it("o que eu escrevi continua na tela e vai na segunda vez", async () => {
      const corrigir = await recusada("Diretora");
      expect(cargoNaTela()).toBe("Diretora");
      await clicar(T.pessoas.gravar);
      await waitFor(() => expect(corrigir.mock.lastCall).toEqual([7, "Carla Exemplo Souza", "Diretora", true]));
    });
  });

  describe("uma gravação por vez", () => {
    const CARLA = "Carla Exemplo";
    const DAVI = "Davi Exemplo";
    const ligados = () => within(document.querySelector<HTMLElement>("section[aria-labelledby=co-pessoas]")!).getAllByRole<HTMLButtonElement>("button").filter((b) => !b.disabled).map((b) => b.getAttribute("aria-label") ?? b.textContent);
    const DA_LISTA = [`${T.pessoas.corrigir}: ${CARLA}`, `${T.pessoas.desativar}: ${CARLA}`, `${T.pessoas.corrigir}: ${DAVI}`, `${T.pessoas.desativar}: ${DAVI}`];
    const comDuas = async () => {
      const fonte = banco();
      await fonte.incluirPortaVoz("beta", DAVI, "Diretor");
      return abrir(fonte, BETA);
    };
    /** A gravação da rota dita só termina quando o teste manda. */
    const presa = async (rota: "corrigirPortaVoz" | "incluirPortaVoz") => {
      const fonte = await comDuas();
      const original = fonte[rota] as (...a: unknown[]) => Promise<number>;
      let soltar!: (erro?: Error) => void;
      const espera = new Promise<void>((ok, nao) => (soltar = (erro) => (erro ? nao(erro) : ok())));
      const espia = vi.spyOn(fonte, rota).mockImplementation(async (...a: unknown[]) => (await espera, original(...a)));
      return { fonte, espia, soltar: (erro?: Error) => act(async () => soltar(erro)) };
    };

    it("enquanto a correção de uma pessoa grava, não dá para abrir nem marcar outra, e tudo volta depois", async () => {
      const { espia, soltar } = await presa("corrigirPortaVoz");
      await clicar(DA_LISTA[0]!);
      expect(ligados()).toEqual([...DA_LISTA, T.pessoas.gravar, T.pessoas.cancelar]);
      escrever(T.pessoas.cargo, "Presidente");
      await clicar(T.pessoas.gravar);
      expect(ligados()).toEqual([]);
      await clicar(DA_LISTA[2]!);
      expect(screen.getByRole("form").getAttribute("aria-label")).toBe(DA_LISTA[0]);
      await soltar();
      await waitFor(() => expect(ligados()).toEqual([...DA_LISTA, T.pessoas.incluir]));
      expect(linhas()[0]).toEqual([CARLA, "Presidente", T.pessoas.disponivel]);
      expect(espia).toHaveBeenCalledTimes(1);
    });

    it("se essa gravação falha, o erro aparece no formulário dela, e tudo volta", async () => {
      const { soltar } = await presa("corrigirPortaVoz");
      await clicar(DA_LISTA[0]!);
      escrever(T.pessoas.cargo, "Presidente");
      await clicar(T.pessoas.gravar);
      await clicar(DA_LISTA[2]!);
      await soltar(new ErroDeGravacao("x", "57014"));
      expect(within(screen.getByRole("form", { name: DA_LISTA[0] })).getByRole("alert").textContent).toBe(T.erros.geral);
      expect(ligados()).toEqual([...DA_LISTA, T.pessoas.gravar, T.pessoas.cancelar]);
    });

    it("enquanto uma pessoa é marcada, também não dá para incluir, corrigir nem marcar outra", async () => {
      const { espia, soltar } = await presa("corrigirPortaVoz");
      await clicar(DA_LISTA[1]!);
      await waitFor(() => expect(espia).toHaveBeenCalled());
      expect(ligados()).toEqual([]);
      expect(DA_LISTA.map((n) => botao(n).getAttribute("aria-busy"))).toEqual([null, "true", null, "false"]);
      await clicar(T.pessoas.incluir);
      expect(screen.queryByRole("form")).toBeNull();
      await soltar(new ErroDeGravacao("x", "57014"));
      expect(screen.getByRole("alert").textContent).toBe(`${CARLA}: ${T.erros.geral}`);
      expect(ligados()).toEqual([...DA_LISTA, T.pessoas.incluir]);
      expect(espia).toHaveBeenCalledTimes(1);
    });

    it.each([T.pessoas.incluir, DA_LISTA[0]!])("%s com nome repetido: os botões só voltam com a recusa na tela", async (abre) => {
      const fonte = await comDuas();
      const { portaVozes, incluirPortaVoz, corrigirPortaVoz } = fonte;
      let soltar!: () => void;
      const espera = new Promise<void>((ok) => (soltar = ok));
      let presas = 0;
      /** Da gravação em diante, toda releitura fica presa. */
      const prender = () => void vi.spyOn(fonte, "portaVozes").mockImplementation(async (marca) => (presas++, await espera, portaVozes(marca)));
      vi.spyOn(fonte, "incluirPortaVoz").mockImplementation(async (...a) => (prender(), incluirPortaVoz(...a)));
      vi.spyOn(fonte, "corrigirPortaVoz").mockImplementation(async (...a) => (prender(), corrigirPortaVoz(...a)));
      await clicar(abre);
      escrever(T.pessoas.nome, "davi exemplo");
      await clicar(T.pessoas.gravar);
      await waitFor(() => expect(presas).toBe(1));
      await act(async () => new Promise((ok) => setTimeout(ok, 20))); // se a trava soltasse antes, já teria aparecido
      expect(ligados()).toEqual([]);
      expect(screen.queryByRole("alert")).toBeNull();
      await clicar(DA_LISTA[2]!);
      await act(async () => soltar());
      expect((await screen.findByRole("alert")).textContent).toContain(`Já cadastrada: ${DAVI}, Diretor.`);
      expect(screen.getByRole("form").getAttribute("aria-label")).toBe(abre);
      expect(screen.getByLabelText<HTMLInputElement>(T.pessoas.nome).value).toBe("davi exemplo");
      expect(ligados()).toEqual([...DA_LISTA, T.pessoas.gravar, T.pessoas.cancelar]);
    });

    it("quem foi para outra conta antes de terminar não lê nela o aviso desta", async () => {
      const { fonte, soltar } = await presa("incluirPortaVoz");
      await clicar(T.pessoas.incluir);
      preencher("Eva Exemplo");
      await clicar(T.pessoas.gravar);
      await clicarLink(T.conta.voltar);
      await clicarLink("Empresa Alfa");
      await soltar();
      await waitFor(async () => expect(await fonte.portaVozes("beta")).toHaveLength(3));
      await act(async () => new Promise((ok) => setTimeout(ok, 20)));
      expect(status()).toBe("");
    });

    it("nem perde o aviso da conta em que está, se a pessoa da outra saiu do cadastro", async () => {
      const { fonte, soltar } = await presa("corrigirPortaVoz");
      await clicar(DA_LISTA[0]!);
      escrever(T.pessoas.cargo, "Presidente");
      await clicar(T.pessoas.gravar);
      await clicarLink(T.conta.voltar);
      await clicarLink("Empresa Alfa");
      await clicar(T.conta.atendo);
      await waitFor(() => expect(status()).toBe(T.conta.foi_indicado));
      const antes = vi.spyOn(fonte, "portaVozes").mock.calls.length;
      await soltar(new ErroDeGravacao("x", "P0002"));
      await waitFor(() => expect(vi.mocked(fonte.portaVozes).mock.calls.length).toBeGreaterThan(antes)); // o ramo de quem saiu rodou
      await act(async () => new Promise((ok) => setTimeout(ok, 20)));
      expect(status()).toBe(T.conta.foi_indicado);
    });
  });

  it("as frases não prometem escolha para eventos, que nenhuma tela oferece ainda", async () => {
    await abrir(banco(), BETA);
    await clicar(`${T.pessoas.desativar}: Carla Exemplo`);
    await waitFor(() => expect(status()).toBe("Carla Exemplo ficou como não disponível e continua na lista."));
    await clicar(`${T.pessoas.reativar}: Carla Exemplo`);
    await waitFor(() => expect(status()).toBe("Carla Exemplo voltou a ficar disponível."));
    expect(JSON.stringify(T.pessoas)).not.toMatch(/evento|opções|indicad/i);
  });

  it("sem conseguir reler a lista, não grava por cima do que outra pessoa pode ter mudado", async () => {
    const fonte = await abrir(banco(), BETA);
    const corrigir = vi.spyOn(fonte, "corrigirPortaVoz");
    vi.spyOn(fonte, "portaVozes").mockRejectedValue(new ErroDeLeitura("x"));
    await clicar(`${T.pessoas.desativar}: Carla Exemplo`);
    await waitFor(() => expect(texto()).toContain(`Carla Exemplo: ${T.erros.geral}`));
    expect(corrigir).not.toHaveBeenCalled();
  });

  it("a gravação que falha deixa o nome e o cargo na tela", async () => {
    const fonte = await abrir(banco(), ALFA);
    vi.spyOn(fonte, "incluirPortaVoz").mockRejectedValue(new ErroDeGravacao("texto do banco", "57014"));
    await clicar(T.pessoas.incluir);
    preencher("Davi Exemplo", "Diretor");
    await clicar(T.pessoas.gravar);
    expect((await screen.findByRole("alert")).textContent).toBe(T.erros.geral);
    expect([T.pessoas.nome, T.pessoas.cargo].map((r) => screen.getByLabelText<HTMLInputElement>(r).value)).toEqual(["Davi Exemplo", "Diretor"]);
  });

  it("quem já tinha saído do cadastro não é gravado, e a tela diz, em vez de só fechar o formulário", async () => {
    const fonte = await abrir(banco(), BETA);
    const corrigir = vi.spyOn(fonte, "corrigirPortaVoz").mockRejectedValue(new ErroDeGravacao("x", "57014"));
    await clicar(`${T.pessoas.corrigir}: Carla Exemplo`);
    vi.spyOn(fonte, "portaVozes").mockResolvedValue([]);
    escrever(T.pessoas.cargo, "Presidente");
    await clicar(T.pessoas.gravar);
    expect((await screen.findByRole("alert")).textContent).toBe(`Carla Exemplo: ${T.pessoas.sumiu}`);
    expect(corrigir).not.toHaveBeenCalled();
  });

  it("quem foi apagado do cadastro no meio some da lista, e a tela diz", async () => {
    const fonte = await abrir(banco(), BETA);
    apagadaAoGravar(fonte);
    await clicar(`${T.pessoas.desativar}: Carla Exemplo`);
    expect((await screen.findByRole("alert")).textContent).toBe(`Carla Exemplo: ${T.pessoas.sumiu}`);
    expect(texto()).toContain(T.pessoas.vazio);
  });
});

describe("as regras", () => {
  it("a cidade entra com a UF, de vários jeitos", () => {
    expect(["Recife/PE", "Recife, pe", " Recife - PE ", "Mogi-Guaçu/SP", "Guarujá-SP"].map(cidadeDe)).toEqual(["Recife/PE", "Recife/PE", "Recife/PE", "Mogi-Guaçu/SP", "Guarujá/SP"]);
    expect(["Recife", "Recife/XX", "/PE", "Recife PE", "a/b/PE", "Lisboa/PT"].map(cidadeDe)).toEqual(Array(6).fill(null));
  });

  it("cada campo recusado diz o que fazer", () => {
    const r = rascunhoDe(CONTAS[0]!);
    const problemas = (x: object, pelaMetade = false) => {
      const c = conferir({ ...r, ...x }, pelaMetade);
      return c.ok ? {} : c.problemas;
    };
    const F = T.formulario.problemas;
    expect(problemas({})).toEqual({});
    expect(problemas({ cidades: "Recife/PE\nLisboa" })).toEqual({ cidades: 'Não deu para entender "Lisboa". Escreva a cidade e a UF, como Recife/PE.' });
    expect(problemas({ concorrentes: Array.from({ length: LIMITES.linhas + 1 }, (_, i) => `c${i}`).join("\n") })).toEqual({ concorrentes: "São no máximo 50 linhas." });
    expect(problemas({ concorrentes: "x".repeat(LIMITES.concorrente + 1), escopo: "x".repeat(LIMITES.escopo + 1) })).toEqual({ concorrentes: F.longo, escopo: F.longo });
    expect(problemas({ renovacao: "2019-12-31" })).toEqual({ renovacao: F.data });
    expect(problemas({}, true)).toEqual({ renovacao: F.data });
  });

  it("de quem compra: nada marcado é não encontrado, e nenhum é a lista vazia", async () => {
    const fonte = await abrir(banco(), `${ALFA}/corrigir`);
    const corrigir = vi.spyOn(fonte, "corrigir");
    const compra = setores(T.campos.setores_de_quem_compra);
    await userEvent.click(compra.getByLabelText(T.formulario.compra_nenhum));
    expect(compra.getByLabelText<HTMLInputElement>("Educação").checked).toBe(false);
    await userEvent.click(compra.getByLabelText("Saúde"));
    expect(compra.getByLabelText<HTMLInputElement>(T.formulario.compra_nenhum).checked).toBe(false);
    await userEvent.click(compra.getByLabelText(T.formulario.compra_nenhum));
    await clicar(T.formulario.gravar);
    await waitFor(() => expect(corrigir.mock.calls[0]![2]).toEqual({ setores_de_quem_compra: [] }));
    const c = conferir({ ...rascunhoDe(CONTAS[0]!), compra: [] });
    expect(c.ok && c.dados.setores_de_quem_compra).toBeNull();
  });

  it("os setores do formulário são os 16 da base de eventos", async () => {
    await abrir(banco(), `${ALFA}/corrigir`);
    expect(setores(T.campos.setores).getAllByRole("checkbox")).toHaveLength(SEGMENTOS.length);
  });

  it("nenhuma frase da tela tem travessão", () => {
    expect(JSON.stringify(T)).not.toMatch(/[\u2013\u2014]/);
  });
});
