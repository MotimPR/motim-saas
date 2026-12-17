// Seções 2 a 7 do painel (MOT-420), com o painel de demonstração na versão 4 (dados e textos inventados).
import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { Estado } from "./acesso";
import { App } from "./App";
import { LEITURA_DEMO } from "./demo/dados";
import { PAINEL_DEMO } from "./demo/secoes";
import { LinkSeguro } from "./painel/comum";
import { preencher } from "./painel/numeros";
import { conferirSecoes } from "./painel/tipos_secoes";
import { acessoFixo, fonteCom, marcarTodos } from "./testes_apoio";

const membro: Estado = { tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" };
const IDS = ["evolucao", "perguntas", "concorrentes", "fontes", "materias", "confianca"] as const;

beforeEach(() => window.history.replaceState(null, "", "/"));
afterEach(cleanup);

async function abrir(leitura: unknown) {
  render(<App acesso={acessoFixo(membro)} fonte={fonteCom(leitura)} />);
  await screen.findByRole("heading", { name: "As IAs falam da Marca Exemplo?" });
}

function secao(id: string): HTMLElement {
  const s = document.getElementById(id);
  if (!s) throw new Error(`seção ${id} não está na tela`);
  return s;
}

function semConsole<T>(f: () => Promise<T>): Promise<T> {
  const erro = console.error;
  console.error = () => {};
  return f().finally(() => {
    console.error = erro;
  });
}

describe("seções 2 a 7", () => {
  it("o painel de demonstração passa na conferência das seções", () => {
    expect(conferirSecoes(PAINEL_DEMO as unknown as Record<string, unknown>, PAINEL_DEMO.motores)).toBeNull();
  });

  it("cada seção mostra a pergunta e a resposta do recorte, na ordem do painel", async () => {
    await abrir(PAINEL_DEMO);
    const ordem = [...document.querySelectorAll("section.bloco")].map((s) => s.id);
    expect(ordem).toEqual(["presenca", ...IDS]);
    const lida = PAINEL_DEMO.leitura["4sem"].sem_marca.soma!;
    for (const id of IDS) {
      const s = secao(id);
      expect(within(s).getByText(PAINEL_DEMO.textos.perguntas[id])).toBeTruthy();
      expect(within(s).getByText(lida.secoes[id].resposta)).toBeTruthy();
    }
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("trocar o recorte troca a resposta das seções", async () => {
    await abrir(PAINEL_DEMO);
    await userEvent.selectOptions(screen.getByLabelText("Período"), "tudo");
    await userEvent.selectOptions(screen.getByLabelText("Perguntas"), "todas");
    const lida = PAINEL_DEMO.leitura.tudo.todas.soma!;
    for (const id of IDS) expect(within(secao(id)).getByText(lida.secoes[id].resposta)).toBeTruthy();
  });

  it("painel v3: a seção 1 desenha e as outras seis viram um aviso", async () => {
    await abrir(LEITURA_DEMO);
    expect(screen.getByText(/As outras seis seções do painel aparecem a partir da próxima rodada gravada/)).toBeTruthy();
    for (const id of IDS) expect(document.getElementById(id)).toBeNull();
    expect(document.getElementById("presenca")).not.toBeNull();
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("v4 sem uma chave de texto das seções: aviso com o caminho no lugar delas, a seção 1 de pé", async () => {
    const L = structuredClone(PAINEL_DEMO);
    const fontes = L.textos.pagina.fontes as unknown as Record<string, unknown>;
    const chave = Object.keys(fontes)[0]!;
    delete fontes[chave];
    await abrir(L);
    expect(screen.getByRole("alert").textContent).toContain(`falta "textos.pagina.fontes.${chave}`);
    expect(document.getElementById("presenca")).not.toBeNull();
    for (const id of IDS) expect(document.getElementById(id)).toBeNull();
  });

  it("v4 sem um dado de topo das seções: o mesmo aviso", async () => {
    const L = structuredClone(PAINEL_DEMO) as unknown as Record<string, unknown>;
    delete L.materias;
    await abrir(L);
    expect(screen.getByRole("alert").textContent).toContain('falta "materias');
    expect(document.getElementById("presenca")).not.toBeNull();
  });

  it("uma seção que quebra ao desenhar fica no limite de erro dela; as outras e a seção 1 ficam", async () => {
    const L = structuredClone(PAINEL_DEMO);
    (L.fontes as unknown as { dominios: unknown }).dominios = null;
    await semConsole(async () => {
      await abrir(L);
      const alertas = screen.getAllByRole("alert");
      expect(alertas).toHaveLength(1);
      expect(alertas[0]!.textContent).toBe("O painel gravado veio num formato que este app não sabe mostrar.");
      expect(document.getElementById("fontes")).toBeNull();
      for (const id of IDS.filter((i) => i !== "fontes")) expect(document.getElementById(id)).not.toBeNull();
      expect(document.getElementById("presenca")).not.toBeNull();
    });
  });

  it("Evolução: as setas do teclado movem a dica pelo gráfico", async () => {
    await abrir(PAINEL_DEMO);
    const s = secao("evolucao");
    const area = within(s).getAllByLabelText(PAINEL_DEMO.textos.pagina.evolucao.setas)[0]!;
    const dica = s.querySelector<HTMLElement>(".dica")!;
    expect(dica.style.display).toBe("none");
    fireEvent.focus(area);
    fireEvent.keyDown(area, { key: "ArrowLeft" });
    expect(dica.style.display).toBe("block");
    const antes = dica.textContent;
    expect(antes).toMatch(/\d{2}\/\d{2}\/2026/);
    fireEvent.keyDown(area, { key: "ArrowLeft" });
    expect(dica.textContent).not.toBe(antes);
    fireEvent.blur(area);
    expect(dica.style.display).toBe("none");
  });

  it("Perguntas: as abas de grupo filtram a lista", async () => {
    await abrir(PAINEL_DEMO);
    const s = secao("perguntas");
    const grupo = within(s).getByRole("group", { name: PAINEL_DEMO.textos.pagina.perguntas.aba_rotulo });
    const botoes = within(grupo).getAllByRole("button");
    const linhas = () => s.querySelectorAll("details.pergunta-linha").length;
    const todas = linhas();
    // a primeira aba mostra todas; cada outra, só as do grupo, com o número dela no rótulo
    expect(botoes[0]!.getAttribute("aria-pressed")).toBe("true");
    expect(botoes[0]!.textContent).toContain(`(${todas})`);
    for (const b of botoes.slice(1)) {
      await userEvent.click(b);
      expect(b.getAttribute("aria-pressed")).toBe("true");
      expect(b.textContent).toContain(`(${linhas()})`);
      expect(linhas()).toBeLessThan(todas);
    }
  });

  it("Perguntas: a resposta só é montada ao abrir a linha; vem como texto, com a marca em destaque e endereço não-http fora do link", async () => {
    const L = structuredClone(PAINEL_DEMO);
    const malicioso = '<img src=x onerror="alert(1)">';
    const p = L.perguntas.find((q) => q.id === "exemplo-06")!;
    const r = p.recentes.perplexity!;
    r.texto = malicioso + " " + r.texto;
    r.trechos_marca = r.trechos_marca.map(([a, b]) => [a + malicioso.length + 1, b + malicioso.length + 1]);
    await abrir(L);
    // a pergunta exemplo-06 cita a marca: só aparece no filtro das que citam
    await userEvent.selectOptions(screen.getByLabelText("Perguntas"), "com_marca");
    const linha = [...secao("perguntas").querySelectorAll<HTMLDetailsElement>("details.pergunta-linha")].find((d) =>
      d.querySelector("summary")!.textContent!.includes(p.texto),
    )!;
    expect(linha.querySelector(".aspas")).toBeNull();
    await userEvent.click(linha.querySelector("summary")!);
    expect(linha.open).toBe(true);
    expect(linha.querySelector(".aspas")).not.toBeNull();
    expect(linha.textContent).toContain(malicioso);
    expect(document.querySelector("img[onerror]")).toBeNull();
    expect([...linha.querySelectorAll("mark")].map((m) => m.textContent)).toContain("Marca Exemplo");
    expect([...document.querySelectorAll("a")].filter((a) => !/^https?:/.test(a.getAttribute("href") ?? "") && a.getAttribute("href") !== null && !a.getAttribute("href")!.startsWith("/"))).toEqual([]);
    expect([...linha.querySelectorAll("span.url")].map((x) => x.textContent)).toContain("javascript:alert(1)");
    for (const a of linha.querySelectorAll("a.url")) {
      expect(a.getAttribute("rel")).toBe("noopener noreferrer");
      expect(a.getAttribute("target")).toBe("_blank");
    }
  });
});

describe("as frases das seções 2 a 7 vêm do JSON (revisão da #66, A2, estendida)", () => {
  it("com todos os moldes marcados, nenhum pedaço do texto original aparece na tela, nem em dica ou rótulo", async () => {
    const L = structuredClone(PAINEL_DEMO);
    const originais = marcarTodos(L.textos.pagina);
    await abrir(L);
    const vistos: string[] = [];
    // só as seções 2 a 7 (a casca e a seção 1 têm testes próprios); a dica do gráfico fica dentro da seção dela
    const guardar = () => {
      for (const id of IDS) {
        const s = secao(id);
        vistos.push(s.textContent ?? "");
        for (const el of s.querySelectorAll("[title],[aria-label]")) {
          vistos.push(el.getAttribute("title") ?? "", el.getAttribute("aria-label") ?? "");
        }
      }
    };
    guardar();
    for (const id of IDS) {
      const s = secao(id);
      // cada aba de cada grupo de abas, e cada detalhe aberto (as respostas só aparecem com a linha aberta)
      for (const b of [...s.querySelectorAll<HTMLButtonElement>(".abas button")]) {
        if (!b.isConnected) continue;
        await userEvent.click(b);
        guardar();
      }
      for (const d of [...s.querySelectorAll<HTMLDetailsElement>("details")]) {
        if (!d.isConnected || d.open) continue;
        await userEvent.click(d.querySelector("summary")!);
      }
      guardar();
    }
    const area = within(secao("evolucao")).getAllByLabelText("⟦evolucao.setas⟧")[0]!;
    fireEvent.focus(area);
    fireEvent.keyDown(area, { key: "ArrowLeft" });
    guardar();
    expect(screen.queryByRole("alert")).toBeNull();
    // pedaço que também está no resto do JSON (dados, respostas, nomes) pode aparecer por lá; os outros, não
    const resto = JSON.stringify({ ...L, textos: { ...L.textos, pagina: null } });
    const tela = vistos.join("\n");
    // o nome do molde dentro da marca (⟦perguntas.tabela.recusas⟧) não conta como texto
    const semMarcas = tela.replace(/⟦[^⟧]*⟧/g, "⟦⟧");
    expect(originais.filter((pedaco) => !resto.includes(pedaco) && semMarcas.includes(pedaco))).toEqual([]);
    // e os moldes marcados aparecem: a tela leu deles
    for (const id of IDS) expect(tela).toContain(`⟦${id}.`);
  });

  it.each([
    ["sem leitura do recorte: as seis seções", true, IDS],
    ["com leitura, sem os dados do recorte: concorrentes, fontes e matérias", false, ["concorrentes", "fontes", "materias"]],
  ] as const)("recorte %s mostram o aviso de recorte sem dado, também vindo do JSON", async (_nome, semLeitura, comAviso) => {
    const L = structuredClone(PAINEL_DEMO);
    const originais = marcarTodos(L.textos.pagina);
    // o Gemini some do recorte padrão (4 semanas, perguntas que não citam a marca)
    type PorMotor = Record<string, unknown>;
    if (semLeitura) delete (L.leitura["4sem"].sem_marca as PorMotor).gemini;
    delete (L.concorrentes["4sem"].sem_marca as PorMotor).gemini;
    delete (L.fontes.mix["4sem"].sem_marca as PorMotor).gemini;
    delete (L.fontes.quadrantes["4sem"].sem_marca as PorMotor).gemini;
    delete (L.materias.recortes["4sem"].sem_marca as PorMotor).gemini;
    expect(conferirSecoes(L as unknown as Record<string, unknown>, L.motores)).toBeNull();
    await abrir(L);
    await userEvent.selectOptions(screen.getByLabelText("⟦recorte.rotulos.motor⟧"), "gemini");
    expect(screen.queryByRole("alert")).toBeNull();
    const vistos: string[] = [];
    for (const id of IDS) {
      const s = secao(id);
      const aviso = s.querySelector(".sem-dado")?.textContent;
      if ((comAviso as readonly string[]).includes(id)) expect(aviso).toBe("⟦regua.sem_recorte⟧");
      else expect(aviso ?? null).not.toBe("⟦regua.sem_recorte⟧");
      vistos.push(s.textContent ?? "", ...[...s.querySelectorAll("[title],[aria-label]")].flatMap((e) => [e.getAttribute("title") ?? "", e.getAttribute("aria-label") ?? ""]));
    }
    const resto = JSON.stringify({ ...L, textos: { ...L.textos, pagina: null } });
    const semMarcas = vistos.join("\n").replace(/⟦[^⟧]*⟧/g, "⟦⟧");
    expect(originais.filter((pedaco) => !resto.includes(pedaco) && semMarcas.includes(pedaco))).toEqual([]);
  });
});

describe("pontos menores da revisão da #85", () => {
  // As quatro conferências de conferirSecoes que nenhum teste derrubava: cada uma vira o alerta com o caminho.
  it.each<[string, (L: Record<string, any>) => void, string]>([
    ["unidade das seções", (L) => delete L.textos.pagina.unidades.recusa, "textos.pagina.unidades.recusa"],
    ["texto por IA", (L) => delete L.textos.pagina.evolucao.sem_medida.chatgpt, "textos.pagina.evolucao.sem_medida.chatgpt"],
    ["itens do como ler", (L) => (L.textos.pagina.fontes.como_ler.itens = [["a"]]), "textos.pagina.fontes.como_ler.itens"],
    ["leitura de um recorte", (L) => delete L.leitura["4sem"].sem_marca.soma.secoes.fontes, "leitura.4sem.sem_marca.soma.secoes.fontes"],
  ])("conferirSecoes pega a falta de %s", async (_nome, estragar, caminho) => {
    const L = structuredClone(PAINEL_DEMO) as unknown as Record<string, any>;
    estragar(L);
    expect(conferirSecoes(L, PAINEL_DEMO.motores)).toBe(caminho);
    await abrir(L);
    expect(screen.getByRole("alert").textContent).toContain(`(falta "${caminho}")`);
    expect(document.getElementById("presenca")).not.toBeNull();
    for (const id of IDS) expect(document.getElementById(id)).toBeNull();
  });

  it("Evolução: dia sem ponto mostra a dica sem valor, sem lançar no handler", async () => {
    const L = structuredClone(PAINEL_DEMO);
    for (const dm of Object.values(L.evolucao.sem_marca)) if (dm) dm.pontos = dm.pontos.slice(0, -3);
    await abrir(L);
    const s = secao("evolucao");
    const area = within(s).getAllByLabelText(PAINEL_DEMO.textos.pagina.evolucao.setas)[0]!;
    const dica = s.querySelector<HTMLElement>(".dica")!;
    fireEvent.focus(area);
    fireEvent.keyDown(area, { key: "ArrowLeft" });
    expect(dica.style.display).toBe("block");
    expect(dica.textContent).toMatch(/\d{2}\/\d{2}\/2026/);
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it('tipo vindo do dado com nome de propriedade herdada ("__proto__", "constructor") aparece como o próprio nome', async () => {
    const L = structuredClone(PAINEL_DEMO);
    for (const porFiltro of Object.values(L.fontes.mix))
      for (const porMotor of Object.values(porFiltro))
        for (const mx of Object.values(porMotor)) {
          if (!mx) continue;
          Object.defineProperty(mx.tipos, "__proto__", { value: [1, 1], enumerable: true, configurable: true, writable: true });
        }
    L.eventos.gerais = [{ dia: L.dias[L.dias.length - 1]!, tipo: "constructor", texto: "evento de teste" }];
    L.materias.cadastro[0]!.tipo = "constructor";
    // e o tipo de um site citado, que passa pela Etiqueta
    for (const porFiltro of Object.values(L.fontes.dominios)) for (const d of Object.values(porFiltro)) d.linhas[0]!.tipo = "__proto__";
    await semConsole(async () => {
      await abrir(L);
      expect(IDS.filter((id) => !document.getElementById(id))).toEqual([]);
      expect(screen.queryByRole("alert")).toBeNull();
      expect(within(secao("fontes")).getAllByText("__proto__").length).toBeGreaterThan(0);
      expect(within(secao("evolucao")).getAllByText("constructor").length).toBeGreaterThan(0);
      expect(within(secao("materias")).getAllByText("constructor").length).toBeGreaterThan(0);
    });
  });

  it("marcador do molde com nome de propriedade herdada fica como está", () => {
    expect(preencher("{constructor} {__proto__} {x}", { x: "1" })).toBe("{constructor} {__proto__} 1");
  });

  it("endereço com usuário ou senha não vira link", () => {
    render(
      <p>
        <LinkSeguro url="http://usuario:senha@site.example/" />
        <LinkSeguro url="https://so-usuario@site.example/" />
        <LinkSeguro url="https://site.example/pagina" />
      </p>,
    );
    expect(screen.getByText("http://usuario:senha@site.example/").tagName).toBe("SPAN");
    expect(screen.getByText("https://so-usuario@site.example/").tagName).toBe("SPAN");
    expect(screen.getByText("https://site.example/pagina").tagName).toBe("A");
  });
});

describe("MOT-457: o título da matéria é o texto do link", () => {
  function linksDa(id: string): HTMLAnchorElement[] {
    return [...secao(id).querySelectorAll<HTMLAnchorElement>("a.url")];
  }

  it("Fontes: o texto é o título, o veículo fica ao lado, a URL só no title; sem título cai para o domínio", async () => {
    await abrir(PAINEL_DEMO);
    const links = linksDa("fontes");
    expect(links.length).toBe(PAINEL_DEMO.fontes.links.linhas.length);
    for (const a of links) {
      expect(a.textContent).not.toBe("");
      expect(a.textContent).not.toBe(a.getAttribute("href"));
      expect(a.getAttribute("title")).toBe(a.getAttribute("href"));
    }
    const porHref = (url: string) => links.find((a) => a.getAttribute("href") === url)!;
    // link com título da página: o título é o texto e o domínio vem ao lado
    const comTitulo = porHref("https://concorrente-alfa.example/pagina-de-exemplo");
    expect(comTitulo.textContent).toBe("Página de exemplo 1");
    expect(comTitulo.nextElementSibling?.textContent).toBe("concorrente-alfa.example");
    // link que é matéria do cadastro: vale o título e o veículo do cadastro
    const materia = porHref("https://portal-de-noticias.example/pagina-de-exemplo");
    expect(materia.textContent).toBe("Matéria fictícia antiga");
    expect(materia.nextElementSibling?.textContent).toBe("Portal de Notícias (fictício)");
    // sem título: o texto é o domínio, sem repetir o domínio ao lado
    const semTitulo = porHref("https://revista-de-negocios.example/pagina-de-exemplo");
    expect(semTitulo.textContent).toBe("revista-de-negocios.example");
    expect(semTitulo.nextElementSibling).toBeNull();
  });

  it("Fontes: sem título nem domínio, o texto é o endereço, nunca vazio", async () => {
    const L = structuredClone(PAINEL_DEMO);
    const l = L.fontes.links.linhas[0]!;
    l.titulo = null;
    l.dominio = null;
    await abrir(L);
    const a = linksDa("fontes").find((x) => x.getAttribute("href") === l.url)!;
    expect(a.textContent).toBe(l.url);
  });

  it("Matérias: o texto é o título; sem título cai para o veículo (a data fica na coluna ao lado)", async () => {
    const L = structuredClone(PAINEL_DEMO);
    L.materias.cadastro[1]!.titulo = "";
    await abrir(L);
    const links = linksDa("materias");
    expect(links.length).toBeGreaterThan(0);
    for (const a of links) {
      expect(a.textContent).not.toBe("");
      expect(a.getAttribute("title")).toBe(a.getAttribute("href"));
    }
    expect(links.map((a) => a.textContent)).toContain("Matéria fictícia antiga");
    const semTitulo = links.filter((a) => a.getAttribute("href") === L.materias.cadastro[1]!.url);
    expect(semTitulo.length).toBeGreaterThan(0);
    for (const a of semTitulo) {
      expect(a.textContent).toBe("Revista de Negócios (fictícia)");
      expect(a.closest("tr")!.textContent).toContain("02/03/2026");
    }
  });

  it("LinkSeguro: o endereço vai no title do link", () => {
    render(<LinkSeguro url="https://site.example/pagina" texto="Título da página" />);
    const a = screen.getByText("Título da página");
    expect(a.tagName).toBe("A");
    expect(a.getAttribute("title")).toBe("https://site.example/pagina");
  });
});
