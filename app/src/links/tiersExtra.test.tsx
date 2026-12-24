import { cleanup, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it } from "vitest";
import { LEITURA_DEMO } from "../demo/dados";
import { MATERIAS_DEMO, TIERS_DEMO } from "../demo/materias";
import type { Fonte, TierDaMateria } from "../fonte";
import { fonteCom } from "../testes_apoio";
import { LinksDePr } from "./LinksDePr";
import { TEXTOS_PADRAO } from "./materias";

// A leitura dos tiers na página (MOT-519), depois de gravar e na troca de cliente. Dados inventados da "Marca Exemplo".
afterEach(cleanup);
const T = TEXTOS_PADRAO;
const F = T.formulario;
const valor = () => document.querySelector('[data-indicador="tier1"] dd')?.textContent;
const base = () => fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO);
const veiculo = (materia_id: number): TierDaMateria => ({ materia_id, tier: 1, subtipo_tier2: null, camada: "veiculo" });

async function lancar() {
  await userEvent.click(await screen.findByRole("button", { name: T.lancar }));
  const campos: Array<[string, string]> = [[F.data, "2026-10-20"], [F.veiculo, "Jornal Exemplo"], [F.titulo, "Nova"], [F.url, "https://jornal.example/nova"]];
  for (const [rotulo, v] of campos) await userEvent.type(within(screen.getByRole("form")).getByLabelText(rotulo), v);
  await userEvent.click(screen.getByRole("button", { name: F.gravar }));
}

describe("a leitura dos tiers na página", () => {
  it("depois de gravar, lê os tiers de novo e mostra os que chegaram, sem voltar a carregando", async () => {
    let soltar: (v: TierDaMateria[]) => void = () => {};
    const respostas = [Promise.resolve(TIERS_DEMO), new Promise<TierDaMateria[]>((r) => (soltar = r))];
    let n = 0;
    render(<LinksDePr fonte={{ ...base(), listarTiers: () => respostas[n++]! } satisfies Fonte} />);
    await waitFor(() => expect(valor()).toBe("1"));
    await lancar();
    await screen.findByText(T.gravada);
    expect(n).toBe(2);
    expect(valor()).toBe("1");
    soltar([veiculo(1), veiculo(2)]);
    await waitFor(() => expect(valor()).toBe("2"));
  });

  it("a falha atrasada do cliente anterior não apaga a leitura do cliente aberto", async () => {
    let falhar: (e: Error) => void = () => {};
    const listarTiers: Fonte["listarTiers"] = (marca) => (marca === "motim" ? new Promise((_, r) => (falhar = r)) : Promise.resolve(TIERS_DEMO));
    render(<LinksDePr fonte={{ ...base(), listarTiers }} />);
    await screen.findAllByText(T.mes.notas.tier_carregando);
    await userEvent.selectOptions(screen.getByLabelText("Cliente"), "marca-exemplo");
    await waitFor(() => expect(valor()).toBe("1"));
    falhar(new Error("caiu"));
    await new Promise((r) => setTimeout(r, 0));
    expect(valor()).toBe("1");
  });

  it("ao trocar de cliente, o tier do anterior não fica na tela enquanto o do novo carrega", async () => {
    const listarTiers: Fonte["listarTiers"] = (marca) => (marca === "motim" ? Promise.resolve(TIERS_DEMO) : new Promise(() => {}));
    render(<LinksDePr fonte={{ ...base(), listarTiers }} />);
    await waitFor(() => expect(valor()).toBe("1"));
    await userEvent.selectOptions(screen.getByLabelText("Cliente"), "marca-exemplo");
    await screen.findAllByText(T.mes.notas.tier_carregando);
    expect(valor()).toBe(T.mes.carregando);
  });
});
