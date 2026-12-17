// A tela do relatório para o cliente (MOT-429), com o bloco `relatorio` da demonstração (saído do Python para a marca
// fictícia, tests/test_geo_painel_relatorio_do_app.py).
import { cleanup, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { Estado } from "./acesso";
import { App } from "./App";
import relatorioDemo from "./demo/relatorio.json";
import { PAINEL_DEMO } from "./demo/secoes";
import { Folhas } from "./painel/Relatorio";
import { conferirRelatorio, type Relatorio } from "./painel/tipos_relatorio";
import { acessoFixo, fonteCom } from "./testes_apoio";

const membro: Estado = { tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" };
const SENTINELA = "SENTINELA-NAO-PODE-SAIR";

beforeEach(() => window.history.replaceState(null, "", "/"));
afterEach(cleanup);

function relatorio(): Relatorio {
  const c = conferirRelatorio(PAINEL_DEMO);
  if (!c.ok) throw new Error(c.motivo);
  return c.relatorio;
}

function copia<T>(v: T): T {
  return JSON.parse(JSON.stringify(v)) as T;
}

describe("relatório para o cliente", () => {
  it("o bloco da demonstração passa na conferência", () => {
    expect(conferirRelatorio(PAINEL_DEMO).ok).toBe(true);
  });

  it("recusa painel sem o bloco, versão desconhecida ou texto faltando, dizendo o que faltou", () => {
    const sem = conferirRelatorio({ ...PAINEL_DEMO, relatorio: undefined });
    expect(sem.ok).toBe(false);
    const velho = conferirRelatorio({ ...PAINEL_DEMO, relatorio: { ...relatorioDemo, versao: 1 } });
    expect(!velho.ok && velho.motivo).toContain("versão 1");
    const bloco = copia(relatorioDemo) as { textos: { rotulos: Record<string, unknown> } };
    delete bloco.textos.rotulos.grafico;
    const falta = conferirRelatorio({ ...PAINEL_DEMO, relatorio: bloco });
    expect(!falta.ok && falta.motivo).toContain('"textos.rotulos.grafico"');
  });

  it("desenha as cinco seções e a capa só com o texto do bloco", () => {
    const R = relatorio();
    render(<Folhas relatorio={R} />);
    const T = R.textos;
    expect(screen.getByRole("heading", { level: 1, name: T.titulo })).toBeTruthy();
    for (const s of ["presenca", "evolucao", "concorrentes", "materias", "confianca"] as const) {
      expect(screen.getByRole("heading", { level: 2, name: T.secoes[s].titulo })).toBeTruthy();
      expect(screen.getAllByText(T.secoes[s].resposta).length).toBeGreaterThan(0);
    }
    // A assinatura vai em toda folha: a capa e as cinco seções.
    expect(screen.getAllByText(T.rodape)).toHaveLength(6);
    // A marca do cliente fica destacada na tabela dos concorrentes.
    const linha = screen.getByRole("row", { name: /Marca Exemplo/ });
    expect(linha.className).toBe("destaque");
    // Um gráfico por IA, e a troca de modelo da demonstração (ChatGPT) marcada com a linha tracejada.
    const graficos = document.querySelectorAll(".grafico-ia svg");
    expect(graficos.length).toBe(R.motores.length);
    const trocas = Object.values(R.evolucao.trocas_de_modelo).flat().length;
    expect(trocas).toBeGreaterThan(0);
    expect(document.querySelectorAll('.grafico-ia line[style*="stroke-dasharray"]').length).toBe(trocas);
  });

  it("não mostra nada que esteja fora do bloco do relatório", () => {
    // O resto do painel cheio de sentinelas: a tela lê só o bloco, então nenhuma aparece.
    const painel = copia(PAINEL_DEMO) as unknown as Record<string, unknown>;
    for (const k of Object.keys(painel)) if (k !== "relatorio") painel[k] = SENTINELA;
    const c = conferirRelatorio(painel);
    expect(c.ok).toBe(true);
    if (!c.ok) return;
    const { container } = render(<Folhas relatorio={c.relatorio} />);
    expect(container.textContent).not.toContain(SENTINELA);
    expect(container.textContent).not.toMatch(/custo|token|US\$/i);
  });

  it("abre pelo botão do painel, salva pela impressão e volta", async () => {
    const imprimir = vi.spyOn(window, "print").mockImplementation(() => {});
    render(<App acesso={acessoFixo(membro)} fonte={fonteCom(PAINEL_DEMO)} />);
    const usuario = userEvent.setup();
    await usuario.click(await screen.findByRole("button", { name: "Relatório para o cliente" }));
    const T = relatorio().textos;
    expect(screen.getByRole("heading", { level: 1, name: T.titulo })).toBeTruthy();
    expect(document.title).toContain(T.marca);
    await usuario.click(screen.getByRole("button", { name: "Salvar em PDF" }));
    expect(imprimir).toHaveBeenCalledTimes(1);
    await usuario.click(screen.getByRole("button", { name: "Voltar ao painel" }));
    expect(await screen.findByRole("heading", { name: "As IAs falam da Marca Exemplo?" })).toBeTruthy();
    imprimir.mockRestore();
  });

  it("painel de antes do relatório avisa e não abre folha vazia", async () => {
    const antigo = { ...PAINEL_DEMO, versao: 4, relatorio: undefined };
    render(<App acesso={acessoFixo(membro)} fonte={fonteCom(antigo)} />);
    await userEvent.setup().click(await screen.findByRole("button", { name: "Relatório para o cliente" }));
    const alerta = await screen.findByRole("alert");
    expect(within(alerta).getByText(/antes do relatório/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Salvar em PDF" })).toBeNull();
  });
});
