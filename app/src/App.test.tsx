import { act, cleanup, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { Estado } from "./acesso";
import { App } from "./App";
import { LEITURA_DEMO } from "./demo/dados";
import { compararRodadas } from "./fonte";
import { diaEmBrasilia } from "./painel/PresencaEmIa";
import { pct } from "./painel/numeros";
import { acessoFixo, fonteCom, marcarTodos, RODADAS } from "./testes_apoio";

beforeEach(() => window.history.replaceState(null, "", "/"));
afterEach(cleanup);

describe("telas de fora da casca", () => {
  it("sem login mostra Entrar com o Google e nada do painel", async () => {
    const fonte = fonteCom(LEITURA_DEMO);
    render(<App acesso={acessoFixo({ tipo: "entrar" })} fonte={fonte} />);
    expect(await screen.findByRole("button", { name: "Entrar com o Google" })).toBeTruthy();
    expect(screen.getByText("Só para contas @motim.cc.")).toBeTruthy();
    expect(fonte.pedidos).toEqual([]);
  });

  it("conta @motim.cc fora da lista: Sem acesso, sem pedir dado nenhum", async () => {
    const fonte = fonteCom(LEITURA_DEMO);
    const acesso = acessoFixo({ tipo: "sem-acesso", email: "pessoa@motim.cc", motivo: "fora-da-lista" });
    render(<App acesso={acesso} fonte={fonte} />);
    expect(await screen.findByRole("heading", { name: "Sua conta ainda não está liberada" })).toBeTruthy();
    expect(screen.getByText("pessoa@motim.cc")).toBeTruthy();
    await userEvent.click(screen.getByRole("button", { name: "Sair" }));
    expect(acesso.saidas).toBe(1);
    expect(fonte.pedidos).toEqual([]);
  });

  it("conta de fora do domínio: a outra mensagem", async () => {
    render(
      <App acesso={acessoFixo({ tipo: "sem-acesso", email: "fulano@exemplo.invalid", motivo: "fora-do-dominio" })} fonte={fonteCom(LEITURA_DEMO)} />,
    );
    expect(await screen.findByRole("heading", { name: "Esta conta não é da MOTIM" })).toBeTruthy();
  });
});

describe("casca e módulo Presença em IA", () => {
  const membro: Estado = { tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" };

  it("abre na raiz e troca o endereço para /presenca-em-ia; lê a rodada mais nova com painel", async () => {
    const fonte = fonteCom(LEITURA_DEMO);
    render(<App acesso={acessoFixo(membro)} fonte={fonte} />);
    expect(await screen.findByRole("heading", { name: "As IAs falam da Marca Exemplo?" })).toBeTruthy();
    expect(window.location.pathname).toBe("/presenca-em-ia");
    expect(fonte.pedidos).toEqual(["listar", "ler marca-exemplo 2026-12-11"]);
    const rodada = screen.getByLabelText(/Rodada/) as HTMLSelectElement;
    expect([...rodada.options].map((o) => o.textContent)).toEqual(["11/12", "10/12"]);
  });

  it("a seção 1 mostra o que veio no JSON: resposta, sinal, réguas e mudança", async () => {
    render(<App acesso={acessoFixo(membro)} fonte={fonteCom(LEITURA_DEMO)} />);
    await screen.findByRole("heading", { name: "As IAs falam da Marca Exemplo?" });
    const vg = LEITURA_DEMO.visao_geral["4sem"].sem_marca;
    const secao = document.getElementById("presenca")!;
    expect(within(secao).getByText(LEITURA_DEMO.leitura["4sem"].sem_marca.soma!.secoes.presenca.resposta)).toBeTruthy();
    // uma régua por IA e a das somadas, no recorte padrão ("em cada IA, lado a lado")
    const reguas = secao.querySelectorAll(".regua");
    expect([...reguas].map((r) => r.getAttribute("data-ia"))).toEqual(["chatgpt", "claude", "gemini", "perplexity", "soma"]);
    const perplexity = secao.querySelector('.regua[data-ia="perplexity"]')!;
    const iv = vg.perplexity!.metricas.mencionada!;
    expect(perplexity.querySelector(".valor strong")!.textContent).toBe(pct(iv.est));
    expect(perplexity.querySelector(".mudanca")!.textContent).toBe("subiu 7 pontos");
    expect(secao.querySelector('.regua[data-ia="claude"] .mudanca')!.textContent).toBe("caiu 6 pontos");
    expect(secao.querySelector('.regua[data-ia="chatgpt"] .mudanca')!.textContent).toBe("sem mudança clara");
    expect(within(secao).getByText("O ChatGPT trocou de modelo entre os dois períodos: a mudança mistura modelos.")).toBeTruthy();
  });

  it("Gemini sem medida em 'Com matéria de PR'; trocar o período muda a nota e a comparação", async () => {
    render(<App acesso={acessoFixo(membro)} fonte={fonteCom(LEITURA_DEMO)} />);
    await screen.findByRole("heading", { name: "As IAs falam da Marca Exemplo?" });
    await userEvent.click(screen.getByRole("button", { name: "Com matéria de PR" }));
    const secao = document.getElementById("presenca")!;
    expect(secao.querySelector('.regua[data-ia="gemini"] .sem-medida')!.textContent).toBe(
      "Sem medida: esta IA não mostra o endereço das páginas que lê.",
    );
    await userEvent.selectOptions(screen.getByLabelText("Período"), "tudo");
    // a métrica escolhida fica ao trocar o recorte, como no painel estático
    expect(screen.getByRole("button", { name: "Com matéria de PR" }).getAttribute("aria-pressed")).toBe("true");
    expect(within(secao).getByText(LEITURA_DEMO.textos.pagina.presenca.nota.tudo)).toBeTruthy();
    expect(secao.querySelector('.regua[data-ia="perplexity"] .mudanca')!.textContent).toBe("sem período anterior");
  });

  it("painel numa versão que o app não conhece: aviso, sem desenhar", async () => {
    render(<App acesso={acessoFixo(membro)} fonte={fonteCom({ ...LEITURA_DEMO, versao: 99 })} />);
    expect(await screen.findByRole("alert")).toBeTruthy();
    expect(screen.getByRole("alert").textContent).toContain("versão 99");
    expect(document.getElementById("presenca")).toBeNull();
  });

  it("sem rodada com painel: avisa e não pede painel", async () => {
    const fonte = fonteCom(LEITURA_DEMO, [RODADAS[2]!]);
    render(<App acesso={acessoFixo(membro)} fonte={fonte} />);
    expect(await screen.findByText(/Nenhuma rodada com painel gravado ainda/)).toBeTruthy();
    expect(fonte.pedidos).toEqual(["listar"]);
  });

  it("texto do banco entra como texto, nunca como HTML", async () => {
    const malicioso = '<img src=x onerror="alert(1)">';
    const leitura = structuredClone(LEITURA_DEMO);
    leitura.leitura["4sem"].sem_marca.soma!.secoes.presenca.resposta = malicioso;
    leitura.textos.perguntas.presenca = malicioso;
    render(<App acesso={acessoFixo(membro)} fonte={fonteCom(leitura)} />);
    expect(await screen.findAllByText(malicioso)).toHaveLength(2);
    expect(document.querySelector("img[onerror]")).toBeNull();
  });

  it("os módulos em breve abrem a tela sem dado e mudam o endereço", async () => {
    const fonte = fonteCom(LEITURA_DEMO);
    render(<App acesso={acessoFixo(membro)} fonte={fonte} />);
    await screen.findByRole("heading", { name: "As IAs falam da Marca Exemplo?" });
    await userEvent.click(screen.getByRole("link", { name: /Cockpit de pré-vendas/ }));
    expect(window.location.pathname).toBe("/cockpit");
    expect(screen.getByRole("heading", { name: "Cockpit de pré-vendas" })).toBeTruthy();
    expect(screen.getByRole("link", { name: /Cockpit de pré-vendas/ }).getAttribute("aria-current")).toBe("page");
    await act(async () => {
      window.history.back();
    });
  });
});


describe("o painel que veio diferente do esperado (revisão da #66)", () => {
  const membro: Estado = { tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" };

  async function abrirMenuDaConta() {
    await userEvent.click(screen.getByRole("button", { name: "Conta de Pessoa do time" }));
    return screen.getByRole("button", { name: "Sair" });
  }

  it("painel v3 sem uma chave de textos.pagina: aviso com a chave, e a casca e o Sair ficam de pé", async () => {
    const leitura = structuredClone(LEITURA_DEMO) as unknown as { textos: { pagina: { presenca: { metricas: Record<string, unknown> } } } };
    delete leitura.textos.pagina.presenca.metricas.link_pr;
    const acesso = acessoFixo(membro);
    render(<App acesso={acesso} fonte={fonteCom(leitura)} />);
    const alerta = await screen.findByRole("alert");
    expect(alerta.textContent).toContain('falta "textos.pagina.presenca.metricas.link_pr.nome"');
    expect(document.getElementById("presenca")).toBeNull();
    await userEvent.click(await abrirMenuDaConta());
    expect(acesso.saidas).toBe(1);
  });

  it("uma seção que quebra ao desenhar fica no limite de erro dela: aviso no lugar da seção, seletores e casca de pé", async () => {
    const leitura = structuredClone(LEITURA_DEMO) as unknown as { leitura: Record<string, Record<string, Record<string, { secoes: { presenca: Record<string, unknown> } }>>> };
    delete leitura.leitura["4sem"]!["sem_marca"]!["soma"]!.secoes.presenca.sinal;
    const erroDoConsole = console.error;
    console.error = () => {};
    try {
      render(<App acesso={acessoFixo(membro)} fonte={fonteCom(leitura)} />);
      const alerta = await screen.findByRole("alert");
      expect(alerta.textContent).toBe("O painel gravado veio num formato que este app não sabe mostrar.");
      expect(document.getElementById("presenca")).toBeNull();
      // os seletores ficam: trocar o recorte para um que tem sinal desenha a seção de novo
      await userEvent.selectOptions(screen.getByLabelText("Período"), "tudo");
      expect(document.getElementById("presenca")).not.toBeNull();
      expect(screen.queryByRole("alert")).toBeNull();
    } finally {
      console.error = erroDoConsole;
    }
    expect(screen.getByRole("navigation", { name: "Módulos" })).toBeTruthy();
    expect(screen.getByRole("button", { name: "Conta de Pessoa do time" })).toBeTruthy();
  });

  it("a mudança segue a direcao do Python, não o significativa", async () => {
    const L = structuredClone(LEITURA_DEMO);
    const c = L.visao_geral["4sem"].sem_marca.chatgpt!.comparacao!.mencionada as { direcao: string; significativa: boolean };
    c.significativa = false;
    c.direcao = "sobe";
    const p = L.visao_geral["4sem"].sem_marca.perplexity!.comparacao!.mencionada as { direcao: string; significativa: boolean };
    p.direcao = "estavel";
    render(<App acesso={acessoFixo(membro)} fonte={fonteCom(L)} />);
    await screen.findByRole("heading", { name: "As IAs falam da Marca Exemplo?" });
    const secao = document.getElementById("presenca")!;
    expect(secao.querySelector('.regua[data-ia="chatgpt"] .mudanca')!.className).toBe("mudanca sobe");
    expect(secao.querySelector('.regua[data-ia="perplexity"] .mudanca')!.textContent).toBe("sem mudança clara");
    const celulas = [...secao.querySelectorAll("td")].map((td) => td.textContent ?? "");
    // gemini (estavel na demonstração) e perplexity (estavel aqui); chatgpt passou a "sobe" mesmo sem significativa
    expect(celulas.filter((t) => t.endsWith(", cabe na oscilação"))).toHaveLength(2);
  });

  it("comparação sem direcao: aviso com o caminho, sem desenhar", async () => {
    const L = structuredClone(LEITURA_DEMO);
    delete (L.visao_geral["4sem"].sem_marca.claude!.comparacao!.mencionada as { direcao?: string }).direcao;
    render(<App acesso={acessoFixo(membro)} fonte={fonteCom(L)} />);
    expect((await screen.findByRole("alert")).textContent).toContain('falta "visao_geral.4sem.sem_marca.claude.comparacao.mencionada.direcao"');
    expect(document.getElementById("presenca")).toBeNull();
  });

  it("painel sem versão: aviso sem 'undefined'", async () => {
    const { versao: _versao, ...semVersao } = LEITURA_DEMO;
    render(<App acesso={acessoFixo(membro)} fonte={fonteCom(semVersao)} />);
    expect((await screen.findByRole("alert")).textContent).toBe("O painel gravado não diz a versão do formato.");
  });

  it("as frases vêm do JSON: com moldes marcados, a tela mostra exatamente os moldes preenchidos", async () => {
    const L = structuredClone(LEITURA_DEMO);
    const P = L.textos.pagina;
    // Todo molde de textos.pagina vira a marca do caminho dele (revisão da #66, A2); os marcadores {x} ficam. Depois,
    // nenhum pedaço do texto original pode aparecer na tela: texto que aparecer veio escrito no React.
    const originais = marcarTodos(P);
    P.mudanca.sobe = "SOBE<{pontos}>";
    P.mudanca.desce = "DESCE<{pontos}>";
    P.mudanca.estavel = "ESTAVEL_X";
    P.mudanca.sem_anterior = "SEM_ANTERIOR_X";
    P.regua.sem_medida = "SEM_MEDIDA_X";
    P.regua.somadas = "SOMADAS_X";
    P.presenca.troca_modelo = { chatgpt: "TROCA_X" };
    P.presenca.tabela.oscilacao = "|OSC_X";
    P.unidades.ponto = ["PT", "PTS"];
    render(<App acesso={acessoFixo(membro)} fonte={fonteCom(L)} />);
    await screen.findByRole("heading", { name: "As IAs falam da Marca Exemplo?" });
    const secao = document.getElementById("presenca")!;
    const mudanca = (ia: string) => secao.querySelector(`.regua[data-ia="${ia}"] .mudanca`)!.textContent;
    expect(mudanca("perplexity")).toBe("SOBE<7 PTS>");
    expect(mudanca("claude")).toBe("DESCE<6 PTS>");
    expect(mudanca("chatgpt")).toBe("ESTAVEL_X");
    expect(secao.querySelector('.regua[data-ia="soma"] strong')!.textContent).toBe("SOMADAS_X");
    expect(within(secao).getByText("TROCA_X")).toBeTruthy();
    const celulas = [...secao.querySelectorAll("td")].map((td) => td.textContent ?? "");
    expect(celulas.some((t) => t.endsWith("|OSC_X"))).toBe(true);
    await userEvent.click(screen.getByRole("button", { name: P.presenca.metricas.link_pr.nome }));
    expect(secao.querySelector('.regua[data-ia="gemini"] .sem-medida')!.textContent).toBe("SEM_MEDIDA_X");
    expect(within(secao).getByText("⟦presenca.como_ler.titulo⟧")).toBeTruthy();
    expect(screen.getByText("⟦recorte.por_que.titulo⟧")).toBeTruthy();
    await userEvent.selectOptions(screen.getByLabelText("⟦recorte.rotulos.janela⟧"), "tudo");
    expect(mudanca("perplexity")).toBe("SEM_ANTERIOR_X");
    // pedaço que também está no resto do JSON (a resposta, o sinal) pode aparecer por lá; os outros, não
    const resto = JSON.stringify({ ...L, textos: { ...L.textos, pagina: null } });
    const tela = document.body.textContent ?? "";
    expect(originais.filter((pedaco) => !resto.includes(pedaco) && tela.includes(pedaco))).toEqual([]);
  });
});

describe("ordem das rodadas, a mesma do Python (revisão da #66, adendo)", () => {
  it("compararRodadas: dia mais novo, a sem sufixo antes das de conferência", () => {
    const lista = ["2026-12-16-teste", "2026-12-15", "2026-12-16-2", "2026-12-16-10", "2026-12-16"];
    expect([...lista].sort(compararRodadas)).toEqual(["2026-12-16", "2026-12-16-teste", "2026-12-16-2", "2026-12-16-10", "2026-12-15"]);
  });

  it("o app abre na rodada sem sufixo do dia mais novo", async () => {
    const rodadas = ["2026-12-16-teste", "2026-12-16-2", "2026-12-16-10", "2026-12-16", "2026-12-15"].map((rodada) => ({
      marca: "marca-exemplo",
      rodada,
      gravada_em: "2026-12-16T12:00:00Z",
      painel_gerado_em: "2026-12-16T12:30:00Z",
    }));
    const fonte = fonteCom(LEITURA_DEMO, rodadas);
    render(<App acesso={acessoFixo({ tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" })} fonte={fonte} />);
    await screen.findByRole("heading", { name: "As IAs falam da Marca Exemplo?" });
    expect(fonte.pedidos).toEqual(["listar", "ler marca-exemplo 2026-12-16"]);
  });
});

describe("tela de erro e data", () => {
  it("erro ao conferir o acesso: Tentar de novo e Sair", async () => {
    const acesso = acessoFixo({ tipo: "erro", mensagem: "Não deu para conferir o seu acesso agora." });
    render(<App acesso={acesso} fonte={fonteCom(LEITURA_DEMO)} />);
    expect(await screen.findByRole("button", { name: "Tentar de novo" })).toBeTruthy();
    await userEvent.click(screen.getByRole("button", { name: "Sair" }));
    expect(acesso.saidas).toBe(1);
  });

  it("'Atualizado em' usa o dia de Brasília", () => {
    expect(diaEmBrasilia("2026-12-17T01:30:00Z")).toBe("2026-12-16");
    expect(diaEmBrasilia("2026-12-17T03:30:00Z")).toBe("2026-12-17");
  });
});

describe("regras do código do app", () => {
  function fontes(pasta: string): string[] {
    return readdirSync(pasta).flatMap((nome: string) => {
      const caminho = join(pasta, nome);
      if (statSync(caminho).isDirectory()) return fontes(caminho);
      return /\.(ts|tsx)$/.test(nome) && !/\.test\.tsx?$/.test(nome) ? [caminho] : [];
    });
  }

  it("nenhum innerHTML, dangerouslySetInnerHTML, eval ou fetch direto", () => {
    const achados: string[] = [];
    for (const arquivo of fontes(join(process.cwd(), "src"))) {
      const texto = readFileSync(arquivo, "utf8");
      for (const proibido of [/dangerouslySetInnerHTML/, /\.innerHTML\b/, /\.outerHTML\b/, /insertAdjacentHTML/, /\beval\(/, /new Function\(/, /\bfetch\(/]) {
        if (proibido.test(texto)) achados.push(`${arquivo}: ${proibido}`);
      }
    }
    expect(achados).toEqual([]);
  });
});
