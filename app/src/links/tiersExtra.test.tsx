import { cleanup, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it } from "vitest";
import { LEITURA_DEMO } from "../demo/dados";
import { CADASTRO_DEMO, MATERIAS_DEMO, TIERS_DEMO } from "../demo/materias";
import type { CadastroDoCliente, Fonte, TierDaMateria } from "../fonte";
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

  it("a lista nova chega antes dos tiers: a matéria nova está carregando, e só vira não lida se a releitura acabar sem ela", async () => {
    let soltar: (v: TierDaMateria[]) => void = () => {};
    const doMes = MATERIAS_DEMO.find((x) => x.publicado_em.startsWith("2026-11") && x.tipo_conteudo === "materia")!;
    const listas = [MATERIAS_DEMO, [...MATERIAS_DEMO, { ...doMes, id: 999 }]];
    const respostas = [Promise.resolve(TIERS_DEMO), new Promise<TierDaMateria[]>((r) => (soltar = r))];
    let gravou = false;
    let n = 0;
    const fonte: Fonte = { ...base(), listarTiers: () => respostas[n++]!, listarMaterias: () => Promise.resolve(listas[gravou ? 1 : 0]!), incluirMateria: async () => ((gravou = true), 999) as never };
    render(<LinksDePr fonte={fonte} />);
    await waitFor(() => expect(valor()).toBe("1"));
    await lancar();
    const nota = () => document.querySelector('[data-indicador="tier1"]')!.textContent;
    await waitFor(() => expect(nota()).toContain("Carregando o tier de 1 de 3 matérias"));
    expect(nota()).not.toContain("Recarregue");
    soltar(TIERS_DEMO);
    await waitFor(() => expect(nota()).toContain("Tier não lido em 1 de 3 matérias"));
    expect(nota()).not.toContain("Carregando");
  });

  it("a releitura depois de gravar falha: não lido, sem o número antigo", async () => {
    let falhar: (e: Error) => void = () => {};
    const respostas = [Promise.resolve(TIERS_DEMO), new Promise<TierDaMateria[]>((_, r) => (falhar = r))];
    let n = 0;
    render(<LinksDePr fonte={{ ...base(), listarTiers: () => respostas[n++]! } satisfies Fonte} />);
    await waitFor(() => expect(valor()).toBe("1"));
    await lancar();
    await screen.findByText(T.gravada);
    falhar(new Error("caiu"));
    await waitFor(() => expect(valor()).toBe(T.mes.nao_lido));
    expect(screen.queryAllByText(T.mes.notas.tier_erro).length).toBe(3);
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

describe("a leitura do cadastro na página", () => {
  const entrevistas = () => document.querySelector('[data-indicador="entrevistas"] dd')?.textContent;
  const abrir = (segunda: Promise<CadastroDoCliente>) => {
    const respostas = [Promise.resolve(CADASTRO_DEMO), segunda];
    const marcas: string[] = [];
    render(<LinksDePr fonte={{ ...base(), lerCadastro: (marca) => (marcas.push(marca), respostas[marcas.length - 1]!) } satisfies Fonte} />);
    return marcas;
  };

  it("depois de gravar, lê o cadastro de novo e mostra o que chegou", async () => {
    let soltar: (v: CadastroDoCliente) => void = () => {};
    const marcas = abrir(new Promise((r) => (soltar = r)));
    await waitFor(() => expect(entrevistas()).toBe("1"));
    await lancar();
    await screen.findByText(T.gravada);
    expect(marcas).toEqual(["motim", "motim"]);
    expect(entrevistas()).toBe("1");
    soltar({ ...CADASTRO_DEMO, participacoes: CADASTRO_DEMO.participacoes.map((p) => ({ ...p, participacao: "entrevista" })) });
    await waitFor(() => expect(entrevistas()).toBe("2"));
  });

  it("a releitura depois de gravar falha: não lido nos três, sem o número antigo", async () => {
    let falhar: (e: Error) => void = () => {};
    abrir(new Promise((_, r) => (falhar = r)));
    await waitFor(() => expect(entrevistas()).toBe("1"));
    await lancar();
    await screen.findByText(T.gravada);
    falhar(new Error("caiu"));
    await waitFor(() => expect(entrevistas()).toBe(T.mes.nao_lido));
    expect(screen.queryAllByText(T.mes.notas.cadastro_erro)).toHaveLength(3);
  });
});
