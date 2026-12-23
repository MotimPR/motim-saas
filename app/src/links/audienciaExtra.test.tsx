import { cleanup, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it } from "vitest";
import { LEITURA_DEMO } from "../demo/dados";
import { AUDIENCIAS_DEMO, MATERIAS_DEMO } from "../demo/materias";
import type { Audiencia, Fonte } from "../fonte";
import { fonteCom } from "../testes_apoio";
import { LinksDePr } from "./LinksDePr";
import { TEXTOS_PADRAO } from "./materias";
import { audienciaDoMes } from "./mes";
import { MesPronto } from "./MesPronto";

// Complemento dos testes da audiência (MOT-514). Dados inventados da "Marca Exemplo".
afterEach(cleanup);
const T = TEXTOS_PADRAO;
const F = T.formulario;
const valor = () => document.querySelector('[data-indicador="audiencia"] dd')?.textContent;

const a = (veiculo: string, mes: string, v: number | string, campos: Partial<Audiencia> = {}): Audiencia => ({
  veiculo,
  metrica: "trafego_de_busca",
  mes_referencia: mes + "-01",
  valor: v,
  fonte: "semrush",
  ...campos,
});

async function lancar() {
  await userEvent.click(await screen.findByRole("button", { name: T.lancar }));
  const campos: Array<[string, string]> = [[F.data, "2026-10-20"], [F.veiculo, "Jornal Exemplo"], [F.titulo, "Nova"], [F.url, "https://jornal.example/nova"]];
  for (const [rotulo, v] of campos) await userEvent.type(within(screen.getByRole("form")).getByLabelText(rotulo), v);
  await userEvent.click(screen.getByRole("button", { name: F.gravar }));
}

describe("a contagem de quem só tem outra medida", () => {
  it("só conta veículo do mês, com medição vigente e valor de medição", () => {
    const outra = { metrica: "visitas" };
    const r = audienciaDoMes(
      ["A", "B", "C"],
      [a("Fora do mês", "2026-10", 5, outra), a("A", "2026-11", 5, outra), a("B", "2026-10", 0, outra), a("C", "2026-10", 5, outra)],
      "2026-10",
    );
    expect(r).toEqual({ valor: null, veiculos: 3, semDado: 3, soOutraMedida: 1, meses: [] });
  });
});

describe("a leitura das audiências na página", () => {
  it("depois de gravar uma matéria, lê as audiências de novo e mostra a medição que chegou, sem voltar a carregando", async () => {
    let soltar: (v: Audiencia[]) => void = () => {};
    const respostas = [Promise.resolve(AUDIENCIAS_DEMO), new Promise<Audiencia[]>((r) => (soltar = r))];
    let n = 0;
    const fonte: Fonte = { ...fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO), listarAudiencias: () => respostas[n++]! };
    render(<LinksDePr fonte={fonte} />);
    await waitFor(() => expect(valor()).toBe((1200000).toLocaleString("pt-BR")));
    await lancar();
    await screen.findByText(T.gravada);
    expect(n).toBe(2);
    expect(valor()).toBe((1200000).toLocaleString("pt-BR"));
    soltar([a("Jornal Exemplo", "2026-10", 7)]);
    await waitFor(() => expect(valor()).toBe("7"));
  });

  it("a falha atrasada do cliente anterior não apaga a leitura do cliente aberto", async () => {
    let falhar: (e: Error) => void = () => {};
    const fonte: Fonte = {
      ...fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO),
      listarAudiencias: (marca) => (marca === "motim" ? new Promise((_, r) => (falhar = r)) : Promise.resolve(AUDIENCIAS_DEMO)),
    };
    render(<LinksDePr fonte={fonte} />);
    await screen.findByText(T.mes.notas.audiencia_carregando);
    await userEvent.selectOptions(screen.getByLabelText("Cliente"), "marca-exemplo");
    await waitFor(() => expect(valor()).toBe((1200000).toLocaleString("pt-BR")));
    falhar(new Error("caiu"));
    await new Promise((r) => setTimeout(r, 0));
    expect(valor()).toBe((1200000).toLocaleString("pt-BR"));
  });

  it("ao trocar de cliente, a audiência do anterior não fica na tela enquanto a do novo carrega", async () => {
    const fonte: Fonte = {
      ...fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO),
      listarAudiencias: (marca) => (marca === "motim" ? Promise.resolve(AUDIENCIAS_DEMO) : new Promise(() => {})),
    };
    render(<LinksDePr fonte={fonte} />);
    await waitFor(() => expect(valor()).toBe((1200000).toLocaleString("pt-BR")));
    await userEvent.selectOptions(screen.getByLabelText("Cliente"), "marca-exemplo");
    expect(await screen.findByText(T.mes.notas.audiencia_carregando)).toBeTruthy();
    expect(valor()).toBe(T.mes.carregando);
  });
});

describe("a nota da audiência", () => {
  const linha = () => document.querySelector('[data-indicador="audiencia"]')!.textContent ?? "";
  const m = (id: number, veiculo: string) => ({ ...MATERIAS_DEMO[0]!, id, veiculo, publicado_em: "2026-10-05" });

  it("conta veículos (não matérias), separa sem dado de outra medida e diz a vigência", () => {
    const ms = [m(1, "A"), m(2, "A"), m(3, "B"), m(4, "C")];
    render(<MesPronto materias={ms} audiencias={{ tipo: "pronto", valor: [a("B", "2026-10", 5, { metrica: "visitas" })] }} />);
    expect(linha()).toContain("nem nos 3 meses anteriores");
    expect(linha()).toContain("Veículos sem dado: 3 de 3.");
    expect(linha()).toContain("fora da soma: 1.");
  });
});
