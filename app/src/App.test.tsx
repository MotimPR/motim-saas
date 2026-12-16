import { act, cleanup, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { Acesso, Estado } from "./acesso";
import { App } from "./App";
import { LEITURA_DEMO } from "./demo/dados";
import type { Fonte, Painel, Rodada } from "./fonte";
import { pct } from "./painel/numeros";

function acessoFixo(estado: Estado): Acesso & { saidas: number } {
  const a = {
    saidas: 0,
    observar(aoMudar: (e: Estado) => void) {
      aoMudar(estado);
      return () => {};
    },
    async entrar() {},
    async sair() {
      a.saidas++;
    },
  };
  return a;
}

const RODADAS: Rodada[] = [
  { marca: "marca-exemplo", rodada: "2026-12-11", gravada_em: "2026-12-11T12:00:00Z", painel_gerado_em: "2026-12-11T12:30:00Z" },
  { marca: "marca-exemplo", rodada: "2026-12-10", gravada_em: "2026-12-10T12:00:00Z", painel_gerado_em: "2026-12-10T12:30:00Z" },
  { marca: "marca-exemplo", rodada: "2026-12-09", gravada_em: "2026-12-09T12:00:00Z", painel_gerado_em: null },
];

function fonteCom(leitura: unknown, rodadas = RODADAS): Fonte & { pedidos: string[] } {
  const f = {
    pedidos: [] as string[],
    async listarRodadas() {
      f.pedidos.push("listar");
      return rodadas;
    },
    async lerPainel(marca: string, rodada: string): Promise<Painel> {
      f.pedidos.push(`ler ${marca} ${rodada}`);
      return { marca, rodada, versao_calculo: "teste", gerado_em: "2026-12-11T12:30:00Z", leitura };
    },
  };
  return f;
}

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
