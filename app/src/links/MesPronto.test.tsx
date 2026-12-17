import { cleanup, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it } from "vitest";
import { MATERIAS_DEMO } from "../demo/materias";
import { LEITURA_DEMO } from "../demo/dados";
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
    for (const c of ["tier1", "tier2", "entrevistas", "backlinks", "impactos", "meta", "porta_voz", "pauta"]) {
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
      { ...MATERIAS_DEMO[0]!, tier: 1, alcance: 1200, alcance_fonte: "Fonte Exemplo", backlink: true, porta_voz: "Pessoa Exemplo" },
      { ...MATERIAS_DEMO[1]! },
    ];
    render(<MesPronto materias={ms} />);
    expect(valor("tier1")).toBe("1");
    expect(valor("impactos")).toBe((1200).toLocaleString("pt-BR"));
    expect(valor("backlinks")).toBe("1");
    expect(valor("porta_voz")).toBe("Pessoa Exemplo (1)");
    expect(document.querySelector('[data-indicador="impactos"]')!.textContent).toContain("1 de 2 matérias com o dado");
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

  it("aparece na página dos Links de PR, acima da lista, sem pedir nada a mais ao banco", async () => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO);
    render(<LinksDePr fonte={fonte} />);
    expect(await screen.findByRole("heading", { name: T.titulo })).toBeTruthy();
    expect(fonte.pedidos).toHaveLength(1);
  });
});
