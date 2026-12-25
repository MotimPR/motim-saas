import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { bancoDoBlog } from "../demo/blog";
import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import { moduloDoCaminho } from "../modulos";
import Blog, { rotaDo } from "./Blog";
import { TIPOS_DE_IMAGEM } from "./fonteBlog";
import { ESPERA } from "./rascunho";
import T from "./textos.json";
import { datasVisiveis, fraseDoErro } from "./uteis";

// O módulo Blog contra o banco em memória da demonstração. Textos INVENTADOS.
const RASCUNHO = "Como medir o resultado da assessoria de imprensa";
const NO_AR = "Press release que o jornalista lê";

beforeEach(() => window.history.replaceState(null, "", "/blog"));
afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.restoreAllMocks();
});

const clicar = (nome: string | RegExp, onde: HTMLElement = document.body) => fireEvent.click(within(onde).getByRole("button", { name: nome }));
const escrever = (rotulo: string | RegExp, valor: string) => fireEvent.change(screen.getByLabelText(rotulo), { target: { value: valor } });
const aba = (nome: keyof typeof T.abas) => fireEvent.click(screen.getByRole("tab", { name: new RegExp(`^${T.abas[nome]}`) }));

async function abrir(titulo: string, banco = bancoDoBlog()) {
  render(<Blog fonte={banco} />);
  fireEvent.click(await screen.findByRole("link", { name: titulo }));
  await screen.findByRole("textbox", { name: T.escrever.corpo });
  const id = (await banco.listarTextos()).find((t) => t.titulo === titulo)!.id;
  return { banco, id };
}
const salvou = (n = 1) => waitFor(() => expect(screen.getByRole("status").textContent).toMatch(new RegExp(`^Versão ${n}, salvo às`)), { timeout: ESPERA + 3000 });

describe("lista", () => {
  it("mostra os textos com situação e datas, filtra e busca sem acento", async () => {
    render(<Blog fonte={bancoDoBlog()} />);
    const tabela = await screen.findByRole("table", { name: T.lista.tabela });
    expect(within(tabela).getAllByRole("row")).toHaveLength(6);
    expect(tabela.textContent).toContain("atualizado em 02/12/2026");
    fireEvent.change(screen.getByLabelText(T.lista.filtro), { target: { value: "rascunho" } });
    expect(within(tabela).getAllByRole("link").map((l) => l.textContent)).toEqual([RASCUNHO]);
    fireEvent.change(screen.getByLabelText(T.lista.filtro), { target: { value: "todos" } });
    escrever(T.lista.busca, "jornalista le");
    expect(within(tabela).getAllByRole("link").map((l) => l.textContent)).toEqual([NO_AR]);
    fireEvent.click(screen.getByRole("tab", { name: /^Fichas/ }));
    expect(screen.getByRole("table", { name: T.lista.abas.fichas }).textContent).toContain(T.ficha.faltas.prova);
  });

  it("banco sem o módulo: diz isso e deixa tentar de novo", async () => {
    const banco = bancoDoBlog();
    const listar = vi.spyOn(banco, "listarTextos").mockRejectedValueOnce(new ErroDeLeitura("x", "PGRST106"));
    render(<Blog fonte={banco} />);
    expect((await screen.findByRole("alert")).textContent).toContain(T.erros.PGRST106);
    clicar(T.tentar_de_novo);
    await screen.findByRole("table");
    expect(listar).toHaveBeenCalledTimes(2);
  });

  it("endereços: cada tela tem o seu, e o que não existe abre a lista", () => {
    expect(rotaDo("/blog/12/")).toEqual({ tela: "texto", id: 12 });
    expect(rotaDo("/blog/ficha/nova/12")).toEqual({ tela: "ficha", id: null, atualizar: 12 });
    expect(rotaDo("/blog/ficha/7")).toEqual({ tela: "ficha", id: 7, atualizar: null });
    for (const c of ["/blog", "/blog/", "/blog/abc", "/blog/0", "/blog/ficha"]) expect(rotaDo(c)).toEqual({ tela: "lista" });
    expect(moduloDoCaminho("/blog/ficha/7").caminho).toBe("/blog");
    expect(moduloDoCaminho("/sinais/7").caminho).not.toBe("/sinais"); // só o Blog tem endereços abaixo do dele
  });
});

describe("ficha", () => {
  it("só abre o editor completa, com a decisão sobre os parecidos", async () => {
    const banco = bancoDoBlog();
    render(<Blog fonte={banco} />);
    await screen.findByRole("table");
    clicar(T.lista.novo);
    const F = T.ficha;
    expect(window.location.pathname).toBe("/blog/ficha/nova");
    fireEvent.change(screen.getByLabelText(F.tipo_texto), { target: { value: "metodo" } });
    escrever(F.titulo_provisorio, "Como treinar um porta-voz");
    escrever(F.perguntas, "Como treinar um porta-voz?\n\nComo preparar o porta-voz?");
    escrever(F.termo_principal, "porta-voz");
    escrever(F.leitor, "Marketing");
    escrever(F.momento, "Pesquisa");
    escrever(F.pagina_principal, "/assessoria-de-imprensa/");
    escrever(F.pagina_destino, "/contato/");
    escrever(F.angulo, "O roteiro que a equipe usa.");
    escrever(F.prova, "Roteiro próprio.");
    expect(screen.getByRole("complementary").textContent).toContain("Como escolher um porta-voz");
    expect(screen.getByRole("button", { name: F.abrir })).toHaveProperty("disabled", true);
    clicar(F.decisoes.novo);
    clicar(F.abrir);
    await screen.findByRole("textbox", { name: T.escrever.corpo });
    const novo = (await banco.listarTextos()).find((t) => t.titulo === "Como treinar um porta-voz")!;
    expect(window.location.pathname).toBe(`/blog/${novo.id}`);
    expect(novo.ficha!.perguntas).toEqual(["Como treinar um porta-voz?", "Como preparar o porta-voz?"]);
  });

  it("atualizar um texto parecido leva a ele, sem criar outro", async () => {
    const banco = bancoDoBlog();
    const id = (await banco.listarTextos()).find((t) => t.titulo === NO_AR)!.id;
    window.history.replaceState(null, "", `/blog/ficha/nova/${id}`);
    render(<Blog fonte={banco} />);
    await screen.findByRole("heading", { name: T.ficha.nova });
    expect(screen.getByRole("button", { name: T.ficha.decisoes.atualizar, pressed: true })).toBeTruthy();
    clicar(T.ficha.salvar);
    await screen.findByText(new RegExp(T.ficha.salva));
    const [f] = (await banco.listarFichas()).filter((x) => x.texto === id);
    expect(f).toMatchObject({ natureza: "atualizacao", decisao: "atualizar" });
    expect(await banco.listarTextos()).toHaveLength(5);
  });
});

describe("escrever", () => {
  it("salva sozinho só o que mudou, e abrir não muda nada", async () => {
    const banco = bancoDoBlog();
    const salvar = vi.spyOn(banco, "salvarRascunho");
    const { id } = await abrir(RASCUNHO, banco);
    await act(() => new Promise((ok) => setTimeout(ok, ESPERA + 200)));
    expect(salvar).not.toHaveBeenCalled();
    escrever(T.escrever.titulo, "Título novo");
    await waitFor(() => expect(salvar).toHaveBeenCalledTimes(1), { timeout: ESPERA + 2000 });
    expect(salvar.mock.calls[0]!.slice(3)).toEqual([{ titulo: "Título novo" }, false, null]);
    await salvou();
    expect((await banco.lerTexto(id)).versao.titulo).toBe("Título novo");
  });

  it("outra pessoa gravou antes: para, não perde nada e grava a minha como versão nova", async () => {
    const { banco, id } = await abrir(RASCUNHO);
    banco.outraPessoaGrava(id, { titulo: "Título dela" });
    escrever(T.escrever.titulo, "Título meu");
    const aviso = await screen.findByText(T.escrever.conflito, undefined, { timeout: ESPERA + 3000 });
    expect((await banco.lerTexto(id)).versao.titulo).toBe("Título dela");
    clicar(T.escrever.conflito_minha, aviso.parentElement!);
    await salvou(3);
    expect((await banco.lerTexto(id)).versao.titulo).toBe("Título meu");
    expect((await banco.listarVersoes(id)).map((v) => v.titulo)).toEqual(["Título meu", "Título dela", RASCUNHO]);
  });

  it("sair da tela com mudança por salvar grava", async () => {
    const { banco, id } = await abrir(RASCUNHO);
    escrever(T.escrever.resumo, "Resposta de saída");
    clicar(T.escrever.voltar);
    await waitFor(async () => expect((await banco.lerTexto(id)).versao.resumo).toBe("Resposta de saída"));
  });

  it("voltar a uma versão anterior cria versão nova com o conteúdo dela", async () => {
    const { banco, id } = await abrir(NO_AR);
    escrever(T.escrever.titulo, "Outro título");
    await salvou(2);
    aba("versoes");
    fireEvent.click(await screen.findByRole("button", { name: "Ver a versão 1" }));
    expect((await screen.findByRole("region", { name: T.previa.rotulo })).textContent).toContain(NO_AR);
    clicar(T.versoes.voltar);
    await salvou(3);
    expect((await banco.lerTexto(id)).versao.titulo).toBe(NO_AR);
  });

  it("a prévia mostra o texto como a página, sem link que tire a pessoa da tela", async () => {
    await abrir(RASCUNHO);
    clicar(T.escrever.previa);
    const previa = screen.getByRole("region", { name: T.previa.rotulo });
    expect(within(previa).getByRole("heading", { level: 1 }).textContent).toBe(RASCUNHO);
    expect(within(previa).getByRole("table")).toBeTruthy();
    expect(fireEvent.click(within(previa).getByRole("link"))).toBe(false);
  });

  it("sem o índice do site dá para escrever e salvar, mas não para publicar", async () => {
    await abrir(RASCUNHO, bancoDoBlog({ indice: null }));
    expect(screen.getByRole("tabpanel").textContent).toContain(T.checagem.sem_indice);
    expect(screen.getByRole("button", { name: "Publicar: falta 1" })).toBeTruthy();
    escrever(T.escrever.titulo, "Outro");
    await salvou();
  });
});

describe("da checagem à publicação", () => {
  it("texto novo: fonte, link de entrada, leitura assinada e pedido na fila", async () => {
    const { banco, id } = await abrir(RASCUNHO);
    const checar = vi.spyOn(banco, "registrarChecagem");
    clicar(T.checagem.fonte);
    fireEvent.click(screen.getByLabelText(T.fonte.tipos.propria));
    clicar(T.fonte.salvar);
    expect(screen.getByRole("alert").textContent).toBe(T.fonte.falta);
    escrever(T.fonte.nome, "Acompanhamento próprio");
    escrever(T.fonte.periodo, "2026");
    escrever(T.fonte.por, "Direção");
    escrever(T.fonte.em, "2026-12-10");
    clicar(T.fonte.salvar);
    await screen.findByText(T.fonte.registradas);

    aba("google");
    clicar(T.google.titulo_seo_usar);
    escrever(T.google.descricao, "Medir a assessoria de imprensa pede três contas: matérias publicadas, mensagens presentes e busca pela marca. Veja como fazer.");
    aba("links");
    clicar(T.links.buscar);
    fireEvent.click((await screen.findAllByRole("button", { name: T.links.por }))[0]!);
    await screen.findByText(T.links.aceito);

    clicar(T.publicar.titulo);
    const painel = screen.getByRole("region", { name: T.publicar.titulo });
    clicar(T.publicar.assinar, painel);
    expect(within(painel).getByRole("alert").textContent).toBe(T.publicar.falta_marcar);
    within(painel).getAllByRole("checkbox").forEach((c) => fireEvent.click(c));
    escrever(T.publicar.nome, "Pessoa Exemplo");
    clicar(T.publicar.assinar, painel);
    await screen.findByText(T.publicar.na_fila_espera);
    expect((await banco.lerTexto(id)).pedido).toMatchObject({ situacao: "na_fila", modo: "texto", tipo: "publicar" });
    // A versão conferida é a que ficou salva, com o que foi escrito por último.
    const [versao] = checar.mock.calls[0]!;
    expect((await banco.lerVersao(versao)).titulo_seo).toBe(RASCUNHO);

    clicar(T.publicar.cancelar);
    await waitFor(async () => expect((await banco.lerTexto(id)).pedido).toBeNull());
  });

  it("'Não serve' tira o lugar da lista e não volta na busca", async () => {
    await abrir(RASCUNHO);
    aba("links");
    clicar(T.links.buscar);
    const antes = (await screen.findAllByRole("button", { name: T.links.nao_serve })).length;
    fireEvent.click(screen.getAllByRole("button", { name: T.links.nao_serve })[0]!);
    await waitFor(() => expect(screen.getAllByRole("button", { name: T.links.nao_serve })).toHaveLength(antes - 1));
  });

  it("texto no ar abre em correção pequena, avisa o número antigo sem fonte e publica sem data nova", async () => {
    const { banco, id } = await abrir(NO_AR);
    expect(screen.getByLabelText(T.checagem.modos.correcao)).toHaveProperty("checked", true);
    expect(document.body.textContent).toContain("com número ou pesquisa sem fonte: 1.");
    escrever(T.escrever.titulo, "Press release que o jornalista lê até o fim");
    await salvou(2);
    clicar(/^Publicar/);
    const painel = screen.getByRole("region", { name: T.publicar.titulo });
    within(painel).queryAllByRole("checkbox").forEach((c) => fireEvent.click(c));
    if (within(painel).queryByLabelText(T.publicar.nome)) escrever(T.publicar.nome, "Pessoa Exemplo");
    fireEvent.submit(painel.querySelector("form")!);
    await screen.findByText(T.publicar.na_fila_espera);
    expect((await banco.lerTexto(id)).pedido).toMatchObject({ modo: "correcao", tipo: "atualizar" });
  });

  it("mudança de conteúdo pede a ficha, e o que falta leva até ela", async () => {
    const { id } = await abrir(NO_AR);
    escrever(T.escrever.titulo, "Outro");
    fireEvent.click(screen.getByLabelText(T.checagem.modos.texto));
    clicar(/^Publicar/);
    clicar(T.publicar.ficha_nova);
    await screen.findByRole("heading", { name: T.ficha.nova });
    expect(window.location.pathname).toBe(`/blog/ficha/nova/${id}`);
  });
});

it("datas da prévia: as mesmas que o site mostra", () => {
  expect(datasVisiveis("2026-04-16", "2026-04-30")).toEqual({ publicado: null, atualizado: null });
  expect(datasVisiveis("2026-04-16", "2026-12-02")).toEqual({ publicado: null, atualizado: "2026-12-02" });
  expect(datasVisiveis("2026-12-25", "2026-12-25")).toEqual({ publicado: "2026-12-25", atualizado: null });
});

describe("frases", () => {
  it("todo código do banco tem frase, e o que a tela não conhece não vaza", () => {
    expect(fraseDoErro(new ErroDeGravacao("texto do banco", "MB052"))).toBe(T.erros.MB052);
    expect(fraseDoErro(new ErroDeGravacao("texto do banco", "MB016", "guia, faq"))).toBe("Campo fora do formato: guia do Leia também, perguntas frequentes.");
    expect(fraseDoErro(new ErroDeGravacao("texto do banco", "XX000"))).toBe(T.erros.geral);
    expect(fraseDoErro(new ErroDeGravacao("texto do banco", "constructor"))).toBe(T.erros.geral);
    expect(fraseDoErro(new Error("segredo"))).toBe(T.erros.geral);
  });
  it("imagem: só os cinco tipos do balde, sem SVG", () => expect(TIPOS_DE_IMAGEM).toEqual(["image/jpeg", "image/png", "image/webp", "image/avif", "image/gif"]));
});
