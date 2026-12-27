import type { Editor } from "@tiptap/react";
import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { bancoDoBlog } from "../demo/blog";
import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import Blog from "./Blog";
import { guardadas } from "./guardadas";
import { ESPERA } from "./rascunho";
import T from "./textos.json";

// Nada do que a pessoa escreveu some sem aviso, e a tela e o banco ficam iguais. Textos INVENTADOS.
const RASCUNHO = "Como medir o resultado da assessoria de imprensa";
const NO_AR = "Press release que o jornalista lê";
const OUTRO_NO_AR = "Como escolher um porta-voz";
const MEU = "Título só meu";
const DELA = "Título dela";
const G = T.guardadas;
const F = T.ficha;

beforeEach(() => window.history.replaceState(null, "", "/blog"));
afterEach(() => {
  cleanup();
  window.sessionStorage.clear();
  vi.restoreAllMocks();
});

const clicar = (nome: string | RegExp) => fireEvent.click(screen.getByRole("button", { name: nome }));
const escrever = (rotulo: string, v: string) => fireEvent.change(screen.getByLabelText(rotulo), { target: { value: v } });
const editor = () => (document.querySelector(".blog-corpo") as unknown as { editor: Editor }).editor;
const pausa = (ms = 300) => act(() => new Promise<void>((ok) => void setTimeout(ok, ms)));
const irPara = (c: string) =>
  act(() => {
    window.history.replaceState(null, "", c);
    window.dispatchEvent(new PopStateEvent("popstate"));
  });
type Banco = ReturnType<typeof bancoDoBlog>;
const idDe = async (b: Banco, t: string) => (await b.listarTextos()).find((x) => x.titulo === t)!.id;
const titulos = async (b: Banco, id: number) => (await b.listarVersoes(id)).map((v) => v.titulo);
async function abrir(t: string, banco = bancoDoBlog()) {
  const id = await idDe(banco, t);
  window.history.replaceState(null, "", `/blog/${id}`);
  render(<Blog fonte={banco} />);
  await screen.findByRole("textbox", { name: T.escrever.corpo });
  return { banco, id };
}
async function conflito() {
  const aberto = await abrir(RASCUNHO);
  aberto.banco.outraPessoaGrava(aberto.id, { titulo: DELA });
  escrever(T.escrever.titulo, MEU);
  await screen.findByText(T.escrever.conflito, undefined, { timeout: ESPERA + 3000 });
  return aberto;
}

describe("sair do texto com mudança por salvar", () => {
  it("a gravação da saída deu certo: nenhum aviso, e nada fica no navegador", async () => {
    const { banco, id } = await abrir(RASCUNHO);
    escrever(T.escrever.titulo, MEU);
    clicar(T.escrever.voltar);
    await screen.findByRole("link", { name: MEU });
    expect(screen.queryByRole("alert")).toBeNull();
    expect(guardadas()).toEqual([]);
    expect((await banco.lerTexto(id)).versao.titulo).toBe(MEU);
  });

  it("em conflito: a lista avisa, e o texto oferece o que não foi salvo como versão nova", async () => {
    const { banco, id } = await conflito();
    clicar(T.escrever.voltar);
    clicar(await screen.findByRole("button", { name: G.abrir_texto }).then(() => G.abrir_texto));
    await screen.findByRole("textbox", { name: T.escrever.corpo });
    expect((screen.getByLabelText(T.escrever.titulo) as HTMLInputElement).value).toBe(DELA);
    clicar(G.usar);
    await waitFor(async () => expect((await banco.lerTexto(id)).versao.titulo).toBe(MEU));
    await waitFor(() => expect(screen.queryByRole("button", { name: G.usar })).toBeNull());
    expect((screen.getByLabelText(T.escrever.titulo) as HTMLInputElement).value).toBe(MEU);
    expect(await titulos(banco, id)).toContain(DELA);
    expect(guardadas()).toEqual([]);
  });

  it("com a rede fora, pelo voltar do navegador: avisa, segura o fechar da aba e deixa descartar", async () => {
    const { banco } = await abrir(RASCUNHO);
    vi.spyOn(banco, "salvarRascunho").mockRejectedValue(new ErroDeGravacao("rede"));
    escrever(T.escrever.titulo, MEU);
    irPara("/blog");
    expect((await screen.findByRole("alert")).textContent).toContain(MEU);
    const fechar = () => window.dispatchEvent(new Event("beforeunload", { cancelable: true }));
    expect(fechar()).toBe(false);
    clicar(G.descartar);
    expect(screen.queryByRole("alert")).toBeNull();
    expect(fechar()).toBe(true);
  });

  it("a gravação chegou ao banco e só a resposta se perdeu: o aviso some assim que a tela consegue ler o banco", async () => {
    const { banco } = await abrir(RASCUNHO);
    const gravar = banco.salvarRascunho;
    vi.spyOn(banco, "salvarRascunho").mockImplementation(async (...a) => (await gravar(...a), Promise.reject(new ErroDeGravacao("rede"))));
    vi.spyOn(banco, "lerTexto").mockRejectedValueOnce(new ErroDeLeitura("rede"));
    escrever(T.escrever.titulo, MEU);
    clicar(T.escrever.voltar);
    expect((await screen.findByRole("alert")).textContent).toContain(MEU);
    irPara("/blog");
    await waitFor(() => expect(screen.queryByRole("alert")).toBeNull());
    expect(guardadas()).toEqual([]);
  });

  it("reabrir logo depois de sair espera a gravação da saída", async () => {
    const { banco, id } = await abrir(RASCUNHO);
    const gravar = banco.salvarRascunho;
    vi.spyOn(banco, "salvarRascunho").mockImplementation(async (...a) => (await new Promise((ok) => setTimeout(ok, 300)), gravar(...a)));
    escrever(T.escrever.titulo, MEU);
    irPara("/blog");
    irPara(`/blog/${id}`);
    await screen.findByRole("textbox", { name: T.escrever.corpo });
    expect((screen.getByLabelText(T.escrever.titulo) as HTMLInputElement).value).toBe(MEU);
    expect(screen.queryByRole("button", { name: G.usar })).toBeNull();
  });
});

describe("trocar o texto inteiro", () => {
  it("voltar à versão dela põe a minha no histórico antes", async () => {
    const { banco, id } = await conflito();
    clicar(T.escrever.conflito_dela);
    fireEvent.click(await screen.findByRole("button", { name: T.versoes.voltar }));
    await waitFor(() => expect((screen.getByLabelText(T.escrever.titulo) as HTMLInputElement).value).toBe(DELA));
    expect(await titulos(banco, id)).toEqual(expect.arrayContaining([MEU, DELA]));
    expect((await banco.lerTexto(id)).versao.titulo).toBe(DELA);
  });

  it("durante a troca ninguém escreve, e a troca que falha deixa tudo como estava", async () => {
    const banco = bancoDoBlog();
    const ler = banco.lerTexto;
    vi.spyOn(banco, "lerTexto").mockImplementation(async (i) => ({ ...(await ler(i)), base_desatualizada: true }));
    const { id } = await abrir(NO_AR, banco);
    act(() => void editor().commands.insertContentAt(0, "<p>ANTES</p>"));
    await waitFor(async () => expect((await ler(id)).versao.corpo).toContain("ANTES"), { timeout: ESPERA + 3000 });
    await pausa();
    let falhar = (_e: Error) => {};
    vi.spyOn(banco, "salvarRascunho").mockImplementationOnce(() => new Promise((_ok, nao) => (falhar = nao)));
    clicar(T.escrever.base_recomecar);
    await pausa();
    expect(editor().isEditable).toBe(false);
    escrever(T.escrever.titulo, "No meio da troca");
    expect((screen.getByLabelText(T.escrever.titulo) as HTMLInputElement).value).toBe(NO_AR);
    act(() => falhar(new ErroDeGravacao("rede")));
    await screen.findByText(new RegExp(T.escrever.nao_salvou));
    expect(editor().isEditable).toBe(true);
    expect(editor().getText()).toContain("ANTES");
    clicar(T.tentar_de_novo);
    await pausa();
    expect((await ler(id)).versao.corpo).toContain("ANTES");
  });

  it("a falha ao resolver o conflito mantém os botões, e tentar de novo grava", async () => {
    const { banco, id } = await conflito();
    vi.spyOn(banco, "lerTexto").mockRejectedValueOnce(new ErroDeLeitura("rede"));
    clicar(T.escrever.conflito_minha);
    await screen.findByRole("button", { name: T.tentar_de_novo });
    expect(screen.getByRole("button", { name: T.escrever.conflito_minha })).toBeTruthy();
    clicar(T.tentar_de_novo);
    await waitFor(async () => expect((await banco.lerTexto(id)).versao.titulo).toBe(MEU));
    await waitFor(() => expect(screen.queryByText(T.escrever.conflito)).toBeNull());
  });

  it.each(["a leitura do banco", "a gravação da troca"])("voltar à versão dela falha (%s): tentar de novo repete a troca", async (onde) => {
    const { banco, id } = await conflito();
    clicar(T.escrever.conflito_dela);
    const voltar = await screen.findByRole("button", { name: T.versoes.voltar });
    const gravar = banco.salvarRascunho;
    if (onde === "a leitura do banco") vi.spyOn(banco, "lerTexto").mockRejectedValueOnce(new ErroDeLeitura("rede"));
    else vi.spyOn(banco, "salvarRascunho").mockImplementationOnce(gravar).mockRejectedValueOnce(new ErroDeGravacao("rede"));
    fireEvent.click(voltar);
    fireEvent.click(await screen.findByRole("button", { name: T.tentar_de_novo }));
    await waitFor(() => expect((screen.getByLabelText(T.escrever.titulo) as HTMLInputElement).value).toBe(DELA));
    expect((await banco.lerTexto(id)).versao.titulo).toBe(DELA);
    expect((await titulos(banco, id)).filter((t) => t === MEU)).toHaveLength(1);
    await waitFor(() => expect(screen.queryByText(T.escrever.conflito)).toBeNull());
  });
});

it("de um texto direto para outro pelo histórico: cada um com o seu conteúdo", async () => {
  const { banco, id } = await abrir(NO_AR);
  const outro = await idDe(banco, OUTRO_NO_AR);
  const corpos = [(await banco.lerTexto(id)).versao.corpo, (await banco.lerTexto(outro)).versao.corpo];
  irPara(`/blog/${outro}`);
  await screen.findByRole("heading", { level: 1, name: OUTRO_NO_AR });
  escrever(T.escrever.titulo, MEU);
  irPara(`/blog/${id}`);
  await screen.findByRole("heading", { level: 1, name: NO_AR });
  await waitFor(async () => expect((await banco.lerTexto(outro)).versao.titulo).toBe(MEU));
  expect([(await banco.lerTexto(id)).versao.corpo, (await banco.lerTexto(outro)).versao.corpo]).toEqual(corpos);
});

describe("ficha", () => {
  const nova = async () => {
    const banco = bancoDoBlog();
    window.history.replaceState(null, "", "/blog/ficha/nova");
    render(<Blog fonte={banco} />);
    await screen.findByRole("heading", { name: F.nova });
    return banco;
  };

  it("sair sem salvar avisa, e continuar traz tudo de volta", async () => {
    await nova();
    escrever(F.titulo_provisorio, "Ficha pela metade");
    escrever(F.perguntas, "Uma pergunta?");
    clicar(F.voltar);
    expect((await screen.findByRole("alert")).textContent).toContain("Ficha pela metade");
    clicar(G.abrir_ficha);
    await screen.findByRole("heading", { name: F.nova });
    expect((screen.getByLabelText(F.titulo_provisorio) as HTMLInputElement).value).toBe("Ficha pela metade");
    expect((screen.getByLabelText(F.perguntas) as HTMLTextAreaElement).value).toBe("Uma pergunta?");
    clicar(F.salvar);
    await screen.findByText(new RegExp(F.salva));
    clicar(F.voltar);
    await screen.findByRole("table");
    await pausa();
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("o que foi escrito durante a gravação, antes de sair, continua guardado e volta para a mesma ficha", async () => {
    const banco = await nova();
    const antes = (await banco.listarFichas()).length;
    const salvar = banco.salvarFicha;
    let soltar = () => {};
    vi.spyOn(banco, "salvarFicha").mockImplementationOnce(async (...a) => (await new Promise<void>((ok) => (soltar = ok)), salvar(...a)));
    escrever(F.titulo_provisorio, "Primeira escrita");
    clicar(F.salvar);
    escrever(F.titulo_provisorio, "Segunda escrita");
    clicar(F.voltar);
    await screen.findByRole("alert");
    await act(async () => soltar());
    await pausa();
    expect(screen.getByRole("alert").textContent).toContain("Segunda escrita");
    clicar(G.abrir_ficha);
    await screen.findByRole("heading", { name: F.titulo });
    clicar(F.salvar);
    await screen.findByText(new RegExp(F.salva));
    const fichas = await banco.listarFichas();
    expect(fichas).toHaveLength(antes + 1);
    expect(fichas.at(-1)!.titulo_provisorio).toBe("Segunda escrita");
    expect(guardadas()).toEqual([]);
  });

  it("sair sem mexer não avisa", async () => {
    await nova();
    clicar(F.voltar);
    await screen.findByRole("table");
    await pausa();
    expect(guardadas()).toEqual([]);
  });

  it("mais de cinco perguntas: diz quantas tirar e não salva pela metade", async () => {
    const banco = await nova();
    const salvar = vi.spyOn(banco, "salvarFicha");
    escrever(F.perguntas, ["a", "b", "c", "d", "e", "f", "g"].join("\n"));
    expect(screen.getByText(F.perguntas_demais.replace("{n}", "2"))).toBeTruthy();
    clicar(F.salvar);
    await screen.findByRole("alert");
    expect(salvar).not.toHaveBeenCalled();
  });

  it("mudar a decisão, salvar, voltar à primeira e salvar: o banco fica com a primeira", async () => {
    const banco = await nova();
    const decidir = vi.spyOn(banco, "decidirParecido");
    escrever(F.termo_principal, "press release");
    escrever(F.perguntas, "Como escrever um press release que o jornalista lê?");
    const salvarCom = async (nome: string) => {
      fireEvent.click(screen.getAllByRole("button", { name: nome })[0]!);
      clicar(F.salvar);
      await screen.findByText(new RegExp(F.salva));
    };
    await salvarCom(F.decisoes.atualizar);
    await salvarCom(F.decisoes.juntar);
    await salvarCom(F.decisoes.atualizar);
    expect(decidir.mock.calls.map((c) => c[1])).toEqual(["atualizar", "juntar", "atualizar"]);
    clicar(F.salvar);
    await pausa();
    expect(decidir).toHaveBeenCalledTimes(3); // sem mudança, não registra de novo
  });
});

describe("formulário de link", () => {
  const comLink = async () => {
    await abrir(NO_AR);
    act(() => void editor().chain().insertContentAt(0, '<p><a href="/geo/" rel="nofollow ugc">trecho com link</a></p>').setTextSelection(4).run());
    clicar(T.barra.link);
    return screen.getByRole("group", { name: T.link.titulo });
  };

  it("mudar o destino e marcar patrocinado mantém as outras marcas do link", async () => {
    const form = await comLink();
    fireEvent.click(within(form).getByRole("checkbox"));
    escrever(T.link.destino, "/blog/");
    clicar(T.link.por);
    const a = new DOMParser().parseFromString(editor().getHTML(), "text/html").querySelector("a")!;
    expect([a.getAttribute("href"), a.getAttribute("rel")]).toEqual(["/blog/", "nofollow ugc sponsored"]);
  });

  it("Enter em Cancelar ou em Tirar o link não põe o link; no campo, põe", async () => {
    const form = await comLink();
    escrever(T.link.destino, "/blog/");
    for (const nome of [T.cancelar, T.link.tirar]) {
      expect(fireEvent.keyDown(within(form).getByRole("button", { name: nome }), { key: "Enter" })).toBe(true);
      expect(editor().getHTML()).toContain('href="/geo/"');
    }
    fireEvent.keyDown(screen.getByLabelText(T.link.destino), { key: "Enter" });
    expect(editor().getHTML()).toContain('href="/blog/"');
  });
});
