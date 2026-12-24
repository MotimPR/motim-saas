import { cleanup, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it } from "vitest";
import { AUDIENCIAS_DEMO, MATERIAS_DEMO } from "../demo/materias";
import { LEITURA_DEMO } from "../demo/dados";
import type { Fonte } from "../fonte";
import { fonteCom } from "../testes_apoio";
import { LinksDePr } from "./LinksDePr";
import { MesPronto, rotuloDoMes, TEXTOS_MES_PADRAO } from "./MesPronto";
import type { MateriaDoMes } from "./mes";

// O mês pronto na tela (MOT-485). Dados inventados da "Marca Exemplo" (src/demo/materias.ts).

const T = TEXTOS_MES_PADRAO;
afterEach(cleanup);

function valor(chave: string): string {
  const el = document.querySelector(`[data-indicador="${chave}"] dd`);
  if (!el) throw new Error("indicador ausente: " + chave);
  return el.textContent ?? "";
}

describe("MesPronto", () => {
  it("abre no mês mais novo, com as contagens e 'sem dado' (nunca 0) no que o cadastro não tem", () => {
    render(<MesPronto materias={MATERIAS_DEMO} />);
    expect(screen.getByRole("heading", { name: T.titulo })).toBeTruthy();
    const mes = screen.getByLabelText(T.mes) as HTMLSelectElement;
    expect(mes.value).toBe("2026-11");
    expect(valor("insercoes")).toBe("2");
    expect(valor("veiculos")).toBe("2");
    expect(valor("links_vivos")).toBe("1");
    for (const c of ["tier1", "tier2", "entrevistas", "backlinks", "audiencia", "meta", "porta_voz", "pauta"]) {
      expect(valor(c)).toBe(T.sem_dado);
      expect(document.querySelector(`[data-indicador="${c}"]`)!.className).toBe("linha-sem-dado");
    }
  });

  it("trocar o mês recalcula; o acumulado do ano soma de janeiro até o mês", async () => {
    render(<MesPronto materias={MATERIAS_DEMO} />);
    await userEvent.selectOptions(screen.getByLabelText(T.mes), "2026-07");
    expect(valor("insercoes")).toBe("1");
    expect(document.querySelector('[data-indicador="insercoes"]')!.textContent).toContain("Conteúdo de marca: 1");
    // 2026: fev, mar, abr, mai, jun, jul = 6 matérias até julho (a de dez/2025 não entra).
    expect(valor("insercoes_ano")).toBe("6");
  });

  it("com dado no cadastro, o indicador acende com a cobertura", () => {
    const ms: MateriaDoMes[] = [
      { ...MATERIAS_DEMO[0]!, tier: 1, backlink: true, porta_voz: "Pessoa Exemplo" },
      { ...MATERIAS_DEMO[1]! },
    ];
    render(<MesPronto materias={ms} />);
    expect(valor("tier1")).toBe("1");
    expect(valor("backlinks")).toBe("1");
    expect(valor("porta_voz")).toBe("Pessoa Exemplo (1)");
    expect(document.querySelector('[data-indicador="backlinks"]')!.textContent).toContain("1 de 2 matérias com o dado");
    expect(valor("meta")).toBe(T.sem_dado);
  });

  it("links vivos de um mês sem checagem aparece como sem dado, com o motivo", () => {
    const ms: MateriaDoMes[] = [{ ...MATERIAS_DEMO[0]!, resultado: null, checada_em: null }, { ...MATERIAS_DEMO[1]!, resultado: "nao_pedida" }];
    render(<MesPronto materias={ms} />);
    expect(valor("links_vivos")).toBe(T.sem_dado);
    expect(document.querySelector('[data-indicador="links_vivos"]')!.textContent).toContain(T.notas.links_vivos_sem);
  });

  it("sem matéria não mostra o painel", () => {
    const { container } = render(<MesPronto materias={[]} />);
    expect(container.textContent).toBe("");
  });

  it("rótulo do mês em português", () => {
    expect(rotuloDoMes(T, "2025-10")).toBe("out/2025");
  });

  it("aparece na página dos Links de PR, acima da lista, com uma leitura de matérias e uma de audiências", async () => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO);
    render(<LinksDePr fonte={fonte} />);
    expect(await screen.findByRole("heading", { name: T.titulo })).toBeTruthy();
    expect(fonte.pedidos).toHaveLength(1);
    expect(fonte.pedidosAudiencias).toEqual(["motim"]);
  });
});

describe("audiência potencial dos veículos na tela (MOT-514)", () => {
  const linha = () => document.querySelector('[data-indicador="audiencia"]')!.textContent ?? "";

  it("mostra a soma, a medida com a fonte e o mês e quantos veículos ficaram sem dado; nunca reais", () => {
    render(<MesPronto materias={MATERIAS_DEMO} audiencias={{ tipo: "pronto", valor: AUDIENCIAS_DEMO }} />);
    expect(valor("audiencia")).toBe((1200000).toLocaleString("pt-BR"));
    expect(linha()).toContain("Audiência potencial dos veículos");
    expect(linha()).toContain("Tráfego de busca estimado no Brasil (Semrush), cada site contado uma vez; site que é parte de um portal já contado não soma. Medição de out/2026.");
    expect(linha()).toContain("Veículos sem dado: 1 de 2.");
    expect(linha()).toContain("fora da soma: 1.");
    expect(document.body.textContent).not.toMatch(/R\$|Impactos/);
  });

  it("sem medição nenhuma (a migração ainda não aplicada): sem dado, com quantos veículos", () => {
    render(<MesPronto materias={MATERIAS_DEMO} audiencias={{ tipo: "pronto", valor: [] }} />);
    expect(valor("audiencia")).toBe(T.sem_dado);
    expect(linha()).toContain("Veículos sem dado: 2 de 2.");
    expect(document.querySelector('[data-indicador="audiencia"] [aria-live="polite"]')?.textContent).toContain("Veículos sem dado");
  });

  it.each([
    ["zero medido", { valor: 0 }],
    ["só a base dos Estados Unidos", { valor: 500, base: "us" }],
  ])("%s: sem dado, e a frase não diz que falta toda medição", (_, campos) => {
    const medicao = { veiculo: MATERIAS_DEMO[0]!.veiculo, metrica: "trafego_de_busca", mes_referencia: "2026-10-01", fonte: "semrush", site: "exemplo.com.br", base: "br", ...campos };
    render(<MesPronto materias={MATERIAS_DEMO} audiencias={{ tipo: "pronto", valor: [medicao] }} />);
    expect(valor("audiencia")).toBe(T.sem_dado);
    expect(linha()).toContain("Sem tráfego de busca estimado no Brasil (Semrush)");
    expect(linha()).toContain("nos 3 meses anteriores, ou a mais recente deu zero.");
    expect(linha()).not.toContain("Ainda não há medição");
  });

  it("a leitura das audiências falha: só o indicador fica como não lido, com o motivo, e a página segue", async () => {
    const fonte: Fonte = { ...fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO), listarAudiencias: () => Promise.reject(new Error("caiu")) };
    render(<LinksDePr fonte={fonte} />);
    expect((await screen.findByText(T.notas.audiencia_erro)).getAttribute("aria-live")).toBe("polite");
    expect(valor("audiencia")).toBe(T.nao_lido);
    expect(valor("insercoes")).toBe("2");
  });

  it("enquanto carrega, diz que está carregando", async () => {
    const fonte: Fonte = { ...fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO), listarAudiencias: () => new Promise(() => {}) };
    render(<LinksDePr fonte={fonte} />);
    const nota = await screen.findByText(T.notas.audiencia_carregando);
    expect(nota.getAttribute("aria-live")).toBe("polite");
    expect(valor("audiencia")).toBe(T.carregando);
  });

  it("trocar de cliente lê as audiências do outro, e a resposta atrasada do anterior não vale", async () => {
    let soltar: (v: typeof AUDIENCIAS_DEMO) => void = () => {};
    const fonte: Fonte = {
      ...fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO),
      listarAudiencias: (marca) => (marca === "motim" ? new Promise((r) => (soltar = r)) : Promise.resolve([])),
    };
    render(<LinksDePr fonte={fonte} />);
    await screen.findByText(T.notas.audiencia_carregando);
    await userEvent.selectOptions(screen.getByLabelText("Cliente"), "marca-exemplo");
    await screen.findByText(/Veículos sem dado: 2 de 2/);
    soltar(AUDIENCIAS_DEMO);
    await new Promise((r) => setTimeout(r, 0));
    expect(valor("audiencia")).toBe(T.sem_dado);
  });
});
