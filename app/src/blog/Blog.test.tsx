import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { bancoDoBlog, INDICE_DEMO } from "../demo/blog";
import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import { moduloDoCaminho } from "../modulos";
import Blog, { rotaDo } from "./Blog";
import { LIMITE_DA_BUSCA, TIPOS_DE_IMAGEM } from "./fonteBlog";
import { checarTexto, itensParaGravar } from "./checar";
import { oQueFalta } from "./Publicar";
import { ACOMPANHAR } from "./Escrever";
import { FICHA_VAZIA } from "./TelaDaFicha";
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
    expect(screen.getByRole("table", { name: T.lista.abas.fichas }).textContent).toContain("Prova");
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

  it("o banco cria o texto vazio, e a tela leva o título provisório; se o título falhar, o texto abre assim mesmo", async () => {
    const banco = bancoDoBlog();
    const completa = async (titulo: string) => {
      const id = await banco.salvarFicha(null, { ...FICHA_VAZIA, tipo_texto: "noticia_da_casa", titulo_provisorio: titulo, angulo: "Um ângulo.", prova: "Uma prova.", perguntas: ["Uma pergunta?"] });
      await banco.decidirParecido(id, "novo", null, []);
      return id;
    };
    const criado = await banco.criarTexto(await completa("Direto no banco"));
    expect((await banco.lerTexto(criado.texto)).versao).toMatchObject({ titulo: null, id: criado.versao, revisao: criado.revisao });
    const abrirDaFicha = async (titulo: string) => {
      window.history.replaceState(null, "", `/blog/ficha/${await completa(titulo)}`);
      render(<Blog fonte={banco} />);
      fireEvent.click(await screen.findByRole("button", { name: T.ficha.abrir }));
      await screen.findByRole("textbox", { name: T.escrever.corpo });
      return (screen.getByLabelText(T.escrever.titulo) as HTMLInputElement).value;
    };
    expect(await abrirDaFicha(" Título da ficha ")).toBe("Título da ficha");
    expect(await banco.listarVersoes(Number(window.location.pathname.split("/").at(-1)))).toMatchObject([{ numero: 1, titulo: "Título da ficha" }]);
    cleanup();
    vi.spyOn(banco, "salvarRascunho").mockRejectedValueOnce(new ErroDeGravacao("rede"));
    expect(await abrirDaFicha("Outro título")).toBe("");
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

  it("voltar pelo navegador mostra na lista o que foi gravado na saída", async () => {
    window.history.replaceState(null, "", "/blog");
    const { banco } = await abrir(RASCUNHO);
    // A gravação da saída demora mais que a leitura da lista.
    const gravar = banco.salvarRascunho;
    vi.spyOn(banco, "salvarRascunho").mockImplementation(async (...a) => (await new Promise((ok) => setTimeout(ok, 150)), gravar(...a)));
    escrever(T.escrever.titulo, "Título da saída");
    act(() => {
      window.history.replaceState(null, "", "/blog");
      window.dispatchEvent(new PopStateEvent("popstate"));
    });
    await screen.findByRole("link", { name: "Título da saída" });
  });

  it("voltar pelo navegador depois de salvo também lê a lista de novo", async () => {
    await abrir(RASCUNHO);
    escrever(T.escrever.titulo, "Título já salvo");
    await salvou();
    act(() => {
      window.history.replaceState(null, "", "/blog");
      window.dispatchEvent(new PopStateEvent("popstate"));
    });
    await screen.findByRole("link", { name: "Título já salvo" });
  });

  it("o painel que abre fora da vista é trazido para a vista, com o foco nele", async () => {
    await abrir(RASCUNHO);
    const rolou = vi.fn();
    Element.prototype.scrollIntoView = function (this: Element) { rolou(this.id); };
    const topo = vi.spyOn(Element.prototype, "getBoundingClientRect").mockReturnValue({ top: 5000 } as DOMRect);
    try {
      clicar(/^Publicar/);
      expect(document.activeElement!.id).toBe("blog-publicar");
      expect(rolou.mock.calls).toEqual([["blog-publicar"]]);
      fireEvent.click(within(screen.getByRole("region", { name: T.publicar.titulo })).getAllByRole("button")[0]!);
      expect(rolou.mock.calls.at(-1)).toEqual(["blog-abas"]);
      expect(document.activeElement!.getAttribute("role")).toBe("tab");
      // À vista, só o foco muda.
      rolou.mockClear();
      topo.mockReturnValue({ top: 100 } as DOMRect);
      clicar(/^Publicar/);
      expect(document.activeElement!.id).toBe("blog-publicar");
      expect(rolou).not.toHaveBeenCalled();
    } finally {
      delete (Element.prototype as Partial<Element>).scrollIntoView;
    }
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
    clicar("Publicar: falta 1");
    expect(screen.getByRole("region", { name: T.publicar.titulo }).textContent).toContain(T.checagem.sem_indice);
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

  describe("depois do pedido", () => {
    const painel = () => screen.getByRole("region", { name: T.publicar.titulo });
    const AGORA = new Date().toISOString();
    /** Uma correção pequena pedida pela tela, num texto que já está no ar. */
    async function pedir(chamar?: (b: ReturnType<typeof bancoDoBlog>) => void) {
      const banco = bancoDoBlog();
      const robo = vi.spyOn(banco, "chamarRobo");
      chamar?.(banco);
      const { id } = await abrir(NO_AR, banco);
      aba("google");
      escrever(T.google.titulo_seo, "Press release que o jornalista lê até o fim");
      clicar(/^Publicar/);
      within(painel()).queryAllByRole("checkbox").forEach((c) => fireEvent.click(c));
      escrever(T.publicar.nome, "Pessoa Exemplo");
      clicar(T.publicar.assinar, painel());
      await within(painel()).findByText(T.publicar.na_fila_espera);
      return { banco, id, robo };
    }
    const passo = async (fazer: () => void) => {
      fazer();
      await act(() => vi.advanceTimersByTimeAsync(ACOMPANHAR));
    };

    it("chama o robô uma vez e acompanha até a página conferida", async () => {
      vi.useFakeTimers({ shouldAdvanceTime: true });
      const { banco, id, robo } = await pedir();
      expect(robo).toHaveBeenCalledTimes(1);
      expect(within(painel()).queryByRole("button", { name: T.publicar.chamar })).toBeNull();
      await passo(() => banco.robo(id, { situacao: "publicando", iniciado_em: new Date().toISOString() }));
      await within(painel()).findByText(T.publicar.em_andamento);
      expect(within(painel()).queryByRole("button")).toBeNull();
      await passo(() => banco.robo(id, { situacao: "no_ar" }));
      await within(painel()).findByText(T.publicar.conferindo);
      await passo(() => banco.robo(id, { confirmado_em: AGORA }));
      await within(painel()).findByText(/a página foi conferida em/);
      // acabou de publicar: não há o que resolver
      expect(painel().textContent).toContain(T.publicar.igual);
      expect(painel().textContent).not.toContain(T.publicar.falta);
      expect(screen.getByRole("button", { name: T.escrever.publicar })).toBeTruthy();
    });

    it("o robô não respondeu: diz isso, guarda o pedido e deixa chamar de novo", async () => {
      const { banco, id, robo } = await pedir((b) => vi.spyOn(b, "chamarRobo").mockRejectedValueOnce(new ErroDeGravacao("x", "ROBO")));
      expect(within(painel()).getByRole("alert").textContent).toContain(T.erros.ROBO);
      expect((await banco.lerTexto(id)).pedido?.situacao).toBe("na_fila");
      clicar(T.publicar.chamar, painel());
      await waitFor(() => expect(within(painel()).queryByRole("alert")).toBeNull());
      expect(robo).toHaveBeenCalledTimes(2);
    });

    it("publicação parada há mais de 30 minutos: chamar de novo ou cancelar", async () => {
      vi.useFakeTimers({ shouldAdvanceTime: true });
      const { banco, id } = await pedir();
      await passo(() => banco.robo(id, { situacao: "publicando", iniciado_em: new Date(Date.now() - 31 * 60_000).toISOString() }));
      await within(painel()).findByRole("button", { name: T.publicar.chamar });
      within(painel()).getByRole("button", { name: T.publicar.cancelar });
    });

    it("a página não apareceu: mostra o motivo do robô e o botão, e dá para publicar de novo", async () => {
      vi.useFakeTimers({ shouldAdvanceTime: true });
      const { banco, id, robo } = await pedir();
      await passo(() => banco.robo(id, { situacao: "no_ar", aviso: "A página ainda não apareceu." }));
      await within(painel()).findByText("A página ainda não apareceu.");
      clicar(T.publicar.chamar, painel());
      await within(painel()).findByText(T.publicar.chamado);
      expect(robo).toHaveBeenCalledTimes(2);
      // a nova conferência chega à tela sozinha
      await passo(() => banco.robo(id, { confirmado_em: AGORA, aviso: null }));
      await within(painel()).findByText(/a página foi conferida em/);
      expect(within(painel()).queryByText(T.publicar.chamado)).toBeNull();
    });

    it("gravado no site e a conferência não terminou em 30 minutos: chamar o robô de novo", async () => {
      vi.useFakeTimers({ shouldAdvanceTime: true });
      const { banco, id } = await pedir();
      await passo(() => banco.robo(id, { situacao: "no_ar" }));
      await within(painel()).findByText(T.publicar.conferindo);
      expect(within(painel()).queryByRole("button", { name: T.publicar.chamar })).toBeNull();
      await passo(() => banco.robo(id, { concluido_em: new Date(Date.now() - 31 * 60_000).toISOString() }));
      await within(painel()).findByText(T.publicar.conferencia_parada);
      within(painel()).getByRole("button", { name: T.publicar.chamar });
    });

    it("texto marcado para conferência: o painel só oferece o robô, e a marca some quando ele acerta", async () => {
      vi.useFakeTimers({ shouldAdvanceTime: true });
      const banco = bancoDoBlog();
      const robo = vi.spyOn(banco, "chamarRobo");
      const id = (await banco.listarTextos()).find((t) => t.titulo === NO_AR)!.id;
      banco.marcarParaConferir(id, true);
      await abrir(NO_AR, banco);
      clicar(/^Publicar/);
      clicar(T.publicar.conferir_chamar, painel());
      await within(painel()).findByText(T.publicar.chamado);
      expect(robo).toHaveBeenCalledTimes(1);
      await passo(() => banco.marcarParaConferir(id, false));
      await waitFor(() => expect(within(painel()).queryByText(T.publicar.conferir)).toBeNull());
    });
  });

  it("link que o robô barraria no outro texto não é aceito, e a tela diz por quê", async () => {
    const banco = bancoDoBlog();
    const lista = await banco.listarTextos();
    const este = lista.find((t) => t.titulo === RASCUNHO)!;
    const outro = lista.find((t) => t.situacao === "no_ar")!;
    const antes = /<p>[^<]*<\/p>/.exec((await banco.lerTexto(outro.id)).versao.corpo!)![0];
    const sugerir = (frase: string) =>
      banco.sugerirLink({ de_texto: outro.id, para_texto: este.id, ancora: "veja", trecho_antes: antes, trecho_depois: antes.replace("</p>", ` ${frase} <a href="/blog/${este.endereco}/">veja</a></p>`), frase_nova: true, por_maquina: false });
    await sugerir("Uma pesquisa mostrou que 73% das empresas fazem isso:");
    const decidir = vi.spyOn(banco, "decidirLink");
    await abrir(RASCUNHO, banco);
    aba("links");
    fireEvent.click(await screen.findByRole("button", { name: T.links.por }));
    expect((await screen.findByRole("alert")).textContent).toContain(T.links.estraga.split(" {")[0]);
    expect(decidir).not.toHaveBeenCalled();
  });

  it("busca com & acha o texto que a tem", async () => {
    const { banco } = await abrir(RASCUNHO);
    const buscar = vi.spyOn(banco, "buscarNoAr");
    aba("links");
    escrever(T.links.termo, "P&D");
    clicar(T.links.buscar);
    fireEvent.click(await screen.findByRole("button", { name: T.links.por }));
    await screen.findByText(T.links.aceito);
    expect(buscar).toHaveBeenCalledWith("P&amp;D");
    expect(screen.getByText("P&D").tagName).toBe("Q");
  });

  it("busca que bate no teto do banco não diz que nenhum texto tem a expressão", async () => {
    const { banco } = await abrir(RASCUNHO);
    const buscar = vi.spyOn(banco, "buscarNoAr").mockResolvedValue(Array.from({ length: LIMITE_DA_BUSCA }, (_, n) => ({ id: 1000 + n, endereco: `t-${n}`, titulo: `T ${n}`, corpo: "<h2>assessoria de imprensa</h2>" })));
    aba("links");
    clicar(T.links.buscar);
    await screen.findByText(T.links.nenhum_nos_novos);
    buscar.mockResolvedValue([]);
    clicar(T.links.buscar);
    await screen.findByText(T.links.nenhum_lugar);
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
    escrever(T.publicar.nome, "Pessoa Exemplo");
    fireEvent.submit(painel.querySelector("form")!);
    await screen.findByText(T.publicar.na_fila_espera);
    expect((await banco.lerTexto(id)).pedido).toMatchObject({ modo: "correcao", tipo: "atualizar" });
  });

  it("texto no ar sem mudança só publica para levar um link aceito", async () => {
    const { banco, id } = await abrir(NO_AR);
    clicar(/^Publicar/);
    const painel = () => screen.getByRole("region", { name: T.publicar.titulo });
    expect(painel().textContent).toContain(T.publicar.igual);
    // Um link que sai deste texto entra pela publicação do outro: não conta aqui.
    const outro = (await banco.listarTextos()).find((t) => t.id !== id && t.situacao === "no_ar")!;
    const lugar = async (de: number, para: { id: number; endereco: string | null }) => {
      const antes = /<p>[^<]*<\/p>/.exec((await banco.lerTexto(de)).versao.corpo!)![0];
      return { de_texto: de, para_texto: para.id, ancora: "veja", trecho_antes: antes, trecho_depois: antes.replace("</p>", ` <a href="/blog/${para.endereco}/">veja</a></p>`), frase_nova: true, por_maquina: false };
    };
    const este = (await banco.listarTextos()).find((t) => t.id === id)!;
    await banco.decidirLink(await banco.sugerirLink(await lugar(id, outro)), true);
    expect((await banco.listarLinks(id)).map((l) => l.vai_na_publicacao)).toEqual([false]);
    await banco.decidirLink(await banco.sugerirLink(await lugar(outro.id, este)), true);
    cleanup();
    window.history.replaceState(null, "", `/blog/${id}`);
    render(<Blog fonte={banco} />);
    await screen.findByRole("textbox", { name: T.escrever.corpo });
    clicar(/^Publicar/);
    expect(painel().textContent).toContain(outro.titulo);
    within(painel()).queryAllByRole("checkbox").forEach((c) => fireEvent.click(c));
    escrever(T.publicar.nome, "Pessoa Exemplo");
    clicar(T.publicar.assinar, painel());
    await screen.findByText(T.publicar.na_fila_espera);
    expect((await banco.lerTexto(id)).pedido).toMatchObject({ modo: "correcao", tipo: "atualizar" });
  });

  it("imagem guardada sem descrição ou origem barra antes da assinatura, mesmo fora de uso", async () => {
    const banco = bancoDoBlog();
    const id = (await banco.listarTextos()).find((t) => t.titulo === NO_AR)!.id;
    const dados = { caminho: "/wp-content/uploads/2026/12/teste.png", descricao: "Uma mesa", origem_tipo: "banco_de_imagens" as const, origem: null, largura: 10, altura: 10 };
    const imagem = await banco.enviarImagem(id, { bytes: new Uint8Array([1]), sha256: "a".repeat(64), tipo_mime: "image/png" } as never, dados);
    await abrir(NO_AR, banco);
    escrever(T.escrever.titulo, "Outro título para o release");
    await salvou(2);
    clicar(/^Publicar/);
    const painel = screen.getByRole("region", { name: T.publicar.titulo });
    fireEvent.click(within(painel).getByRole("button", { name: T.erros.MB015 }));
    expect(screen.getByRole("tabpanel").textContent).toContain(T.imagens.falta);
    clicar(T.imagens.remover);
    await waitFor(async () => expect((await banco.lerTexto(id)).imagens.some((i) => i.id === imagem)).toBe(false));
    clicar(/^Publicar/);
    expect(screen.queryByRole("button", { name: T.erros.MB015 })).toBeNull();
  });

  it("quem já assinava no ar também precisa do OK registrado, como no banco", async () => {
    const banco = bancoDoBlog();
    const id = (await banco.listarTextos()).find((t) => t.titulo === NO_AR)!.id;
    const lido = await banco.lerTexto(id);
    const autor = INDICE_DEMO.autores![0]!;
    const noAr = { ...lido.versao, autor };
    const campos = { ...noAr, titulo: "Outro título para o release" };
    const falta = (autorizacoes: typeof lido.autorizacoes) => {
      const aberto = { ...lido, autorizacoes };
      const itens = checarTexto(campos, "correcao", { aberto, noAr, links: [], numeros: [], indice: INDICE_DEMO, enderecos: new Map(), hoje: "2026-12-25" });
      return oQueFalta({ aberto, noAr, links: [], campos, itens, modo: "correcao" }).filter((f) => f.ir === "detalhes");
    };
    expect(falta([])).toEqual([{ frase: T.erros.MB010, ir: "detalhes" }]);
    expect(falta([{ id: 1, autor, ok_de: "Pessoa Exemplo", ok_em: "2026-12-20" }])).toEqual([]);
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

it("setas trocam de aba e levam o foco", async () => {
  await abrir(RASCUNHO);
  const abas = screen.getAllByRole("tab");
  fireEvent.keyDown(abas[0]!, { key: "ArrowLeft" });
  expect(document.activeElement).toBe(abas.at(-1));
  expect(abas.at(-1)!.getAttribute("aria-selected")).toBe("true");
  expect(abas.filter((a) => a.tabIndex === 0)).toEqual([abas.at(-1)]);
  fireEvent.keyDown(abas.at(-1)!, { key: "ArrowRight" });
  expect(document.activeElement).toBe(abas[0]);
});

it("o corte do detalhe não deixa meio emoji", () => {
  const [i] = itensParaGravar([{ nivel: "avisa", regra: "x", chave: "x", mensagem: `${"a".repeat(999)}😀` }]);
  expect(i!.detalhe).toBe("a".repeat(999));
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
