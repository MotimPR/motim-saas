import { cleanup, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { Estado } from "./acesso";
import { App } from "./App";
import { LEITURA_DEMO } from "./demo/dados";
import { MATERIAS_DEMO } from "./demo/materias";
import type { Fonte, Materia } from "./fonte";
import { LinksDePr, MARCA_LINKS_DE_PR } from "./links/LinksDePr";
import { contarSituacoes, filtrar, normalizar, SEM_FILTRO, situacao, SITUACOES, TEXTOS_PADRAO, tituloUtil } from "./links/materias";
import { acessoFixo, fonteCom, marcarTodos } from "./testes_apoio";

// O módulo Links de PR (MOT-465). Dados inventados da "Marca Exemplo" (src/demo/materias.ts).

const membro: Estado = { tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" };
const T = TEXTOS_PADRAO;

beforeEach(() => window.history.replaceState(null, "", "/links-de-pr"));
afterEach(cleanup);

async function abrir(materias: Materia[] = MATERIAS_DEMO, textos = T) {
  const fonte = fonteCom(LEITURA_DEMO, undefined, materias);
  render(<LinksDePr fonte={fonte} textos={textos} />);
  await screen.findByRole("heading", { name: textos.titulo });
  // Os clientes chegam antes das matérias (MOT-481); o botão de lançar só aparece com as matérias lidas.
  await screen.findByRole("button", { name: textos.lancar });
  return fonte;
}

function linhas(): HTMLTableRowElement[] {
  return [...document.querySelectorAll<HTMLTableRowElement>("table.tabela-links tbody tr")];
}

function resumo(): string {
  return screen.getByRole("status").textContent ?? "";
}

describe("Links de PR na casca", () => {
  it("/links-de-pr abre a tela (não o 'em breve') e pede as matérias da marca uma vez só", async () => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO);
    render(<App acesso={acessoFixo(membro)} fonte={fonte} />);
    expect(await screen.findByRole("heading", { name: "Links de PR" })).toBeTruthy();
    await screen.findByRole("table");
    expect(window.location.pathname).toBe("/links-de-pr");
    expect(fonte.pedidos).toEqual([`materias ${MARCA_LINKS_DE_PR}`]);
    expect(screen.queryByText("em breve", { selector: "main .selo" })).toBeNull();
    const item = screen.getByRole("link", { name: /Links de PR/ });
    expect(item.getAttribute("aria-current")).toBe("page");
    expect(within(item).queryByText("em breve")).toBeNull();
    expect(linhas()).toHaveLength(MATERIAS_DEMO.length);
  });
});

describe("selo de link vivo", () => {
  it("cada situação da checagem tem o seu selo, com o texto do JSON", async () => {
    await abrir();
    expect(document.querySelectorAll(".selo-link")).toHaveLength(MATERIAS_DEMO.length);
    const vistos = [...document.querySelectorAll(".selo-link")].map((e) => e.getAttribute("data-situacao"));
    expect(new Set(vistos)).toEqual(
      new Set(["viva", "redirecionada", "nao_encontrada", "bloqueada", "erro_rede", "inicio", "erro_http", "robots_proibe", "nao_pedida", "redirecionamentos_demais", "nunca"]),
    );
    for (const el of document.querySelectorAll(".selo-link")) {
      const s = el.getAttribute("data-situacao") as keyof typeof T.situacoes;
      expect(el.textContent).toBe(T.situacoes[s]);
    }
  });

  it("vivo, redirecionado, não encontrado, bloqueado e erro de rede: selo, tom e data da checagem (dia de Brasília)", async () => {
    await abrir();
    const esperado: Array<[string, string, string]> = [
      ["viva", "vivo", "vivo"],
      ["redirecionada", "redirecionado", "aviso"],
      ["nao_encontrada", "não encontrado", "morto"],
      ["bloqueada", "bloqueado", "neutro"],
      ["erro_rede", "erro de rede", "neutro"],
    ];
    for (const [s, texto, classe] of esperado) {
      const selo = document.querySelector(`.selo-link[data-situacao="${s}"]`)!;
      expect(selo.textContent).toBe(texto);
      expect(selo.classList.contains(classe)).toBe(true);
      expect(selo.parentElement!.textContent).toContain("checado em 16/12/2026");
    }
  });

  it("redirecionado: o endereço final ao passar o mouse", async () => {
    await abrir();
    const selo = document.querySelector('.selo-link[data-situacao="redirecionada"]')!;
    expect(selo.getAttribute("title")).toContain("Endereço final: https://revista.example/nova/2");
    // nos outros, não aparece endereço final
    expect(document.querySelector('.selo-link[data-situacao="inicio"]')!.getAttribute("title")).not.toContain("Endereço final");
  });

  it("nunca checado: selo neutro e sem data", async () => {
    await abrir();
    const selos = [...document.querySelectorAll('.selo-link[data-situacao="nunca"]')];
    expect(selos).toHaveLength(2);
    for (const s of selos) {
      expect(s.textContent).toBe("nunca checado");
      expect(s.classList.contains("neutro")).toBe(true);
      expect(s.parentElement!.textContent).not.toContain("checado em");
    }
  });

  it("valor que a migração não lista: selo neutro 'situação desconhecida', sem quebrar a tela", async () => {
    await abrir([{ ...MATERIAS_DEMO[0]!, resultado: "algo_novo" }, { ...MATERIAS_DEMO[1]!, resultado: "nunca" }]);
    const selos = [...document.querySelectorAll(".selo-link")];
    expect(selos.map((s) => s.getAttribute("data-situacao"))).toEqual(["desconhecida", "desconhecida"]);
    expect(selos[0]!.textContent).toBe("situação desconhecida");
    expect(selos[0]!.classList.contains("neutro")).toBe(true);
  });

  it("situacao() cobre todos os valores do check de clipping.checagens.resultado", () => {
    const doBanco = ["viva", "redirecionada", "inicio", "nao_encontrada", "erro_http", "bloqueada", "robots_proibe", "nao_pedida", "erro_rede", "redirecionamentos_demais"];
    for (const r of doBanco) expect(situacao({ resultado: r })).toBe(r);
    expect(situacao({ resultado: null })).toBe("nunca");
    for (const s of SITUACOES) {
      expect(T.situacoes[s], s).toBeTruthy();
      expect(T.explica_situacao[s], s).toBeTruthy();
    }
  });
});

describe("título como texto do link", () => {
  it("o título é o texto do link; a URL só no title", async () => {
    await abrir();
    const link = screen.getByRole("link", { name: "Marca Exemplo lança produto novo" });
    expect(link.getAttribute("href")).toBe("https://jornal.example/marca-exemplo/1");
    expect(link.getAttribute("title")).toBe("https://jornal.example/marca-exemplo/1");
    expect(link.getAttribute("rel")).toBe("noopener noreferrer");
    const linha = link.closest("tr")!;
    expect(linha.textContent).toContain("Jornal Exemplo");
    expect(linha.textContent).toContain("20/11/2026");
  });

  it("título só de espaços ou vazio cai para o veículo e a data, nunca texto vazio", async () => {
    await abrir([
      { ...MATERIAS_DEMO[10]! },
      { ...MATERIAS_DEMO[11]!, titulo: "" },
      { ...MATERIAS_DEMO[0]!, id: 99, titulo: null },
    ]);
    expect(screen.getByRole("link", { name: "Gazeta Exemplar, 12/12/2025" }).getAttribute("href")).toBe("https://gazeta.example/11");
    expect(screen.getByRole("link", { name: "Gazeta Exemplar, 30/06/2025" })).toBeTruthy();
    expect(screen.getByRole("link", { name: "Jornal Exemplo, 20/11/2026" })).toBeTruthy();
    for (const a of document.querySelectorAll("table a")) expect((a.textContent ?? "").trim()).not.toBe("");
    expect(tituloUtil(" \t\n ")).toBeNull();
    expect(tituloUtil("  Título  ")).toBe("Título");
  });

  it("endereço que não é http(s) não vira link; texto do banco entra como texto", async () => {
    const malicioso = '<img src=x onerror="alert(1)">';
    await abrir([{ ...MATERIAS_DEMO[0]!, url_original: "javascript:alert(1)", titulo: malicioso }]);
    expect(screen.queryByRole("link", { name: malicioso })).toBeNull();
    expect(screen.getByText(malicioso)).toBeTruthy();
    expect(document.querySelector("img[onerror]")).toBeNull();
    expect(document.querySelector('a[href^="javascript"]')).toBeNull();
  });
});

describe("filtros, busca e resumo do topo", () => {
  it("o resumo conta o total e cada situação", async () => {
    await abrir();
    const r = resumo();
    expect(r).toContain("12 matérias");
    expect(r).toContain("1 vivo");
    expect(r).toContain("2 nunca checado");
  });

  it("busca no título e no veículo, sem acento e sem caixa; muda a lista e o resumo", async () => {
    await abrir();
    const busca = screen.getByLabelText(T.filtros.busca);
    await userEvent.type(busca, "gestao");
    expect(linhas()).toHaveLength(1);
    expect(resumo()).toContain("1 de 12 matérias");
    expect(resumo()).toContain("1 nunca checado");
    await userEvent.clear(busca);
    await userEvent.type(busca, "REVISTA modelo");
    expect(linhas()).toHaveLength(2);
    expect(resumo()).toContain("2 de 12 matérias");
    expect(resumo()).not.toContain("vivo");
  });

  it("filtro por veículo, tipo e situação", async () => {
    await abrir();
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.veiculo), "Portal Fictício");
    expect(linhas()).toHaveLength(2);
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.situacao), "nao_encontrada");
    expect(linhas()).toHaveLength(1);
    expect(resumo()).toContain("1 de 12 matérias");
    await userEvent.click(screen.getByRole("button", { name: T.limpar }));
    expect(linhas()).toHaveLength(12);
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.tipo), "conteudo_de_marca");
    expect(linhas()).toHaveLength(2);
    expect([...(screen.getByLabelText(T.filtros.tipo) as HTMLSelectElement).options].map((o) => o.textContent)).toEqual([
      "Todos",
      "Conteúdo de marca (2)",
      "Matéria (10)",
    ]);
  });

  it("filtro por período de publicação, com as duas pontas incluídas", async () => {
    await abrir();
    await userEvent.type(screen.getByLabelText(T.filtros.de), "2026-07-01");
    await userEvent.type(screen.getByLabelText(T.filtros.ate), "2026-09-15");
    expect(linhas()).toHaveLength(3);
    expect(resumo()).toContain("3 de 12 matérias");
  });

  it("filtro sem resultado: aviso e Limpar filtros", async () => {
    await abrir();
    await userEvent.type(screen.getByLabelText(T.filtros.busca), "nada disso existe");
    expect(screen.queryByRole("table")).toBeNull();
    expect(screen.getByText(T.sem_resultado)).toBeTruthy();
    expect(resumo()).toContain("0 de 12 matérias");
    await userEvent.click(screen.getByRole("button", { name: T.limpar }));
    expect(linhas()).toHaveLength(12);
  });

  it("funções puras: filtrar e contar", () => {
    expect(filtrar(MATERIAS_DEMO, SEM_FILTRO)).toHaveLength(12);
    expect(normalizar("Gestão ÀÉ")).toBe("gestao ae");
    expect(contarSituacoes(MATERIAS_DEMO).find(([s]) => s === "nunca")).toEqual(["nunca", 2]);
  });
});

describe("estados", () => {
  it("carregando, depois a lista", async () => {
    let soltar: ((m: Materia[]) => void) | null = null;
    const fonte: Fonte = {
      ...fonteCom(LEITURA_DEMO),
      listarMaterias: () => new Promise<Materia[]>((r) => (soltar = r)),
    };
    render(<LinksDePr fonte={fonte} />);
    expect(screen.getByText(T.carregando_clientes)).toBeTruthy();
    expect(await screen.findByText(T.carregando)).toBeTruthy();
    // o aviso aparece antes de o efeito pedir as matérias: soltar antes do pedido não soltaria nada
    await waitFor(() => expect(soltar).not.toBeNull());
    soltar!(MATERIAS_DEMO);
    await screen.findByRole("table");
  });

  it("erro na leitura: aviso, sem lista", async () => {
    const fonte: Fonte = { ...fonteCom(LEITURA_DEMO), listarMaterias: () => Promise.reject(new Error("falhou")) };
    render(<LinksDePr fonte={fonte} />);
    expect((await screen.findByRole("alert")).textContent).toBe(T.erro);
    expect(screen.queryByRole("table")).toBeNull();
  });

  it("marca sem matérias (também quem não é membro: a função devolve zero linhas): aviso, sem lista nem filtros", async () => {
    await abrir([]);
    expect(screen.getByText(T.sem_materias)).toBeTruthy();
    expect(screen.queryByRole("table")).toBeNull();
    expect(screen.queryByLabelText(T.filtros.busca)).toBeNull();
  });
});

describe("as frases da tela vêm de textos.json (regra de 16/12)", () => {
  it("com todos os textos marcados, nenhum pedaço do texto original aparece na tela, nem em dica ou rótulo", async () => {
    const marcados = structuredClone(TEXTOS_PADRAO);
    const originais = marcarTodos(marcados);
    await abrir(MATERIAS_DEMO, marcados);
    const vistos: string[] = [];
    const guardar = () => {
      vistos.push(document.body.textContent ?? "");
      for (const el of document.querySelectorAll("[title],[aria-label],option")) {
        vistos.push(el.getAttribute("title") ?? "", el.getAttribute("aria-label") ?? "", el.textContent ?? "");
      }
    };
    guardar();
    await userEvent.type(screen.getByLabelText("⟦filtros.busca⟧"), "nada disso existe");
    guardar();
    // O formulário (MOT-481): aberto, mandado vazio (os problemas aparecem) e com um link de Drive.
    await userEvent.click(screen.getByRole("button", { name: "⟦lancar⟧" }));
    guardar();
    await userEvent.click(screen.getByRole("button", { name: "⟦formulario.gravar⟧" }));
    guardar();
    await userEvent.type(screen.getByLabelText("⟦formulario.url⟧"), "https://drive.google.com/x");
    await userEvent.type(screen.getByLabelText("⟦formulario.alcance_fonte⟧"), "planilha");
    await userEvent.click(screen.getByRole("button", { name: "⟦formulario.gravar⟧" }));
    guardar();
    const tudo = vistos.join("\n");
    // os dados inventados da Marca Exemplo podem repetir palavras dos textos ("matéria"); só os pedaços que não estão nos dados contam
    const dados = JSON.stringify(MATERIAS_DEMO);
    const achados = originais.filter((p) => tudo.includes(p) && !dados.includes(p));
    expect(achados).toEqual([]);
    expect(tudo).toContain("⟦titulo⟧");
    expect(tudo).toContain("⟦situacoes.viva⟧");
  });
});

describe("marca do tipo de link (MOT-483)", () => {
  const base = MATERIAS_DEMO[0]!;
  const com = (id: number, url_original: string): Materia => ({ ...base, id, url_original });

  it("Drive, encurtador e post de rede social levam a marca na linha, com a explicação; matéria não leva nada", async () => {
    await abrir([
      com(1, "https://drive.google.com/file/d/x/view"),
      com(2, "https://bit.ly/abc"),
      com(3, "https://www.instagram.com/p/abc/"),
      com(4, "https://veiculo.example/materia"),
    ]);
    const marcas = [...document.querySelectorAll(".marca-tipo-de-link")];
    expect(marcas.map((e) => e.getAttribute("data-tipo-de-link")).sort()).toEqual(["drive", "encurtador", "rede_social"]);
    for (const e of marcas) {
      const tipo = e.getAttribute("data-tipo-de-link") as "drive" | "encurtador" | "rede_social";
      expect(e.textContent).toBe(T.tipos_de_link[tipo]);
      expect(e.getAttribute("title")).toBe(T.explica_tipo_de_link[tipo]);
    }
    expect(linhas()).toHaveLength(4);
  });

  it("os dados de demonstração (só matérias) não ganham marca", async () => {
    await abrir();
    expect(document.querySelectorAll(".marca-tipo-de-link")).toHaveLength(0);
  });
});
