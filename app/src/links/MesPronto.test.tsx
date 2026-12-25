import { cleanup, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it } from "vitest";
import { AUDIENCIAS_DEMO, CADASTRO_DEMO, MATERIAS_DEMO, TIERS_DEMO } from "../demo/materias";
import { LEITURA_DEMO } from "../demo/dados";
import type { CadastroDoCliente, Fonte, TierDaMateria } from "../fonte";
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

const semTier = (ms: MateriaDoMes[]): TierDaMateria[] => ms.map((x) => ({ materia_id: x.id, tier: null, subtipo_tier2: null, camada: null }));

describe("MesPronto", () => {
  it("abre no mês mais novo, com as contagens e 'sem dado' (nunca 0) no que o cadastro não tem", () => {
    render(<MesPronto materias={MATERIAS_DEMO} tiers={{ tipo: "pronto", valor: semTier(MATERIAS_DEMO) }} />);
    expect(screen.getByRole("heading", { name: T.titulo })).toBeTruthy();
    const mes = screen.getByLabelText(T.mes) as HTMLSelectElement;
    expect(mes.value).toBe("2026-11");
    expect(valor("insercoes")).toBe("2");
    expect(valor("veiculos")).toBe("2");
    expect(valor("links_vivos")).toBe("1");
    for (const c of ["tier1", "tier2_especializado", "tier2_regional", "entrevistas", "backlinks", "audiencia", "meta", "porta_voz", "pauta"]) {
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
      { ...MATERIAS_DEMO[0]!, backlink: true },
      { ...MATERIAS_DEMO[1]! },
    ];
    render(<MesPronto materias={ms} />);
    expect(valor("backlinks")).toBe("1");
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

  it("aparece na página dos Links de PR, acima da lista, com uma leitura de matérias, uma de audiências, uma de tiers e uma do cadastro", async () => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO);
    render(<LinksDePr fonte={fonte} />);
    expect(await screen.findByRole("heading", { name: T.titulo })).toBeTruthy();
    expect(fonte.pedidos).toHaveLength(1);
    expect(fonte.pedidosAudiencias).toEqual(["motim"]);
    expect(fonte.pedidosTiers).toEqual(["motim"]);
    expect(fonte.pedidosCadastro).toEqual(["motim"]);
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

describe("Tier 1 e Tier 2 na tela (MOT-519)", () => {
  const nota = (chave: string) => document.querySelector(`[data-indicador="${chave}"]`)?.textContent ?? "";
  const pronto = (valor: TierDaMateria[]) => ({ tipo: "pronto" as const, valor });
  const LINHAS = ["tier1", "tier2_especializado", "tier2_regional"];

  it("abre o Tier 2 em especializados e regional premium, com quem decidiu e a cobertura", () => {
    render(<MesPronto materias={MATERIAS_DEMO} tiers={pronto(TIERS_DEMO)} />);
    expect(LINHAS.map(valor)).toEqual(["1", "1", "0"]);
    expect(nota("tier1")).toContain("Quem decidiu o tier: padrão do veículo: 1.");
    expect(nota("tier2_especializado")).toContain("Quem decidiu o tier: exceção do cliente: 1.");
    expect(nota("tier2_regional")).not.toContain("Quem decidiu");
    expect(document.querySelector('[data-indicador="tier2_sem_subtipo"]')).toBeNull();
  });

  it("tier 2 sem subtipo ganha linha própria, com o que falta", async () => {
    render(<MesPronto materias={MATERIAS_DEMO} tiers={pronto(TIERS_DEMO)} />);
    await userEvent.selectOptions(screen.getByLabelText(T.mes), "2026-06");
    expect(valor("tier2_sem_subtipo")).toBe("1");
    expect(nota("tier2_sem_subtipo")).toContain(T.notas.tier_sem_subtipo);
  });

  it("mês só com conteúdo de marca: sem dado, com o motivo e a quantidade que ficou fora", async () => {
    render(<MesPronto materias={MATERIAS_DEMO} tiers={pronto(TIERS_DEMO)} />);
    await userEvent.selectOptions(screen.getByLabelText(T.mes), "2026-07");
    for (const c of LINHAS) {
      expect(valor(c)).toBe(T.sem_dado);
      expect(nota(c)).toContain(T.notas.sem_materia);
      expect(nota(c)).toContain("Fora da conta: Conteúdo de marca: 1.");
    }
    expect(valor("insercoes")).toBe("1");
  });

  it("matérias sem tier em camada nenhuma: sem dado, com o motivo", () => {
    render(<MesPronto materias={MATERIAS_DEMO} tiers={pronto(semTier(MATERIAS_DEMO))} />);
    expect(valor("tier1")).toBe(T.sem_dado);
    expect(nota("tier1")).toContain(T.notas.tier_sem);
    expect(nota("tier1")).not.toContain("não lido");
  });

  it("matéria que a leitura dos tiers não trouxe é 'não lido', nunca 'sem tier'", () => {
    const { rerender } = render(<MesPronto materias={MATERIAS_DEMO} tiers={pronto([])} />);
    for (const c of LINHAS) {
      expect(valor(c)).toBe(T.nao_lido);
      expect(nota(c)).toContain("Tier não lido em 2 de 2 matérias");
      expect(nota(c)).not.toContain(T.notas.tier_sem);
    }
    const doMes = MATERIAS_DEMO.filter((x) => x.publicado_em.startsWith("2026-11"));
    rerender(<MesPronto materias={MATERIAS_DEMO} tiers={pronto([{ materia_id: doMes[0]!.id, tier: 1, subtipo_tier2: null, camada: "veiculo" }])} />);
    expect(valor("tier1")).toBe("1");
    expect(nota("tier1")).toContain("Tier não lido em 1 de 2 matérias");
    rerender(<MesPronto materias={MATERIAS_DEMO} tiers={pronto(semTier(doMes.slice(1)))} />);
    expect(valor("tier1")).toBe(T.nao_lido);
    expect(nota("tier1")).not.toContain(T.notas.tier_sem);
    expect(nota("tier1")).toContain("Tier não lido em 1 de 2 matérias");
  });

  it("zero com matéria por ler não é afirmado; o que já foi contado é", () => {
    const [a] = MATERIAS_DEMO.filter((x) => x.publicado_em.startsWith("2026-11"));
    render(<MesPronto materias={MATERIAS_DEMO} tiers={pronto([{ materia_id: a!.id, tier: 2, subtipo_tier2: "especializado", camada: "veiculo" }])} />);
    expect(valor("tier2_especializado")).toBe("1");
    expect(valor("tier1")).toBe(T.nao_lido);
    expect(valor("tier2_regional")).toBe(T.nao_lido);
  });

  it("em releitura: o mês inteiro sem linha é 'carregando', e o que já está na tela diz que está atualizando", () => {
    const { rerender } = render(<MesPronto materias={MATERIAS_DEMO} tiers={{ ...pronto([]), relendo: true }} />);
    for (const c of LINHAS) {
      expect(valor(c)).toBe(T.carregando);
      expect(nota(c)).toContain("Carregando o tier de 2 de 2 matérias");
    }
    rerender(<MesPronto materias={MATERIAS_DEMO} tiers={{ ...pronto(TIERS_DEMO), relendo: true }} />);
    expect(valor("tier1")).toBe("1");
    expect(nota("tier1")).toContain(T.notas.tier_atualizando);
    rerender(<MesPronto materias={MATERIAS_DEMO} tiers={pronto(TIERS_DEMO)} />);
    expect(nota("tier1")).not.toContain(T.notas.tier_atualizando);
    rerender(<MesPronto materias={MATERIAS_DEMO} tiers={{ ...pronto(semTier(MATERIAS_DEMO)), relendo: true }} />);
    expect(nota("tier1")).toContain(T.notas.tier_atualizando);
    expect(nota("tier1")).not.toContain(T.notas.tier_sem);
  });

  it("a leitura dos tiers falha (a rota ainda não existe no banco): não lido, sem calcular por conta própria, e a página segue", async () => {
    const comTier: MateriaDoMes[] = MATERIAS_DEMO.map((x) => ({ ...x, tier: 1 }));
    const fonte: Fonte = { ...fonteCom(LEITURA_DEMO, undefined, comTier), listarTiers: () => Promise.reject(new Error("ausente")) };
    render(<LinksDePr fonte={fonte} />);
    expect((await screen.findAllByText(T.notas.tier_erro)).map((e) => e.getAttribute("aria-live"))).toEqual(["polite", null, null]);
    for (const c of LINHAS) expect(valor(c)).toBe(T.nao_lido);
    expect(valor("insercoes")).toBe("2");
  });

  it("enquanto carrega, diz que está carregando", async () => {
    const fonte: Fonte = { ...fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO), listarTiers: () => new Promise(() => {}) };
    render(<LinksDePr fonte={fonte} />);
    await screen.findAllByText(T.notas.tier_carregando);
    for (const c of LINHAS) expect(valor(c)).toBe(T.carregando);
  });

  it("trocar de cliente lê os tiers do outro, e a resposta atrasada do anterior não vale", async () => {
    let soltar: (v: TierDaMateria[]) => void = () => {};
    const fonte: Fonte = {
      ...fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO),
      listarTiers: (marca) => (marca === "motim" ? new Promise((r) => (soltar = r)) : Promise.resolve(semTier(MATERIAS_DEMO))),
    };
    render(<LinksDePr fonte={fonte} />);
    await screen.findAllByText(T.notas.tier_carregando);
    await userEvent.selectOptions(screen.getByLabelText("Cliente"), "marca-exemplo");
    await waitFor(() => expect(valor("tier1")).toBe(T.sem_dado));
    soltar(TIERS_DEMO);
    await new Promise((r) => setTimeout(r, 0));
    expect(valor("tier1")).toBe(T.sem_dado);
  });
});

describe("entrevistas, porta-voz e pauta na tela (MOT-519)", () => {
  const nota = (chave: string) => document.querySelector(`[data-indicador="${chave}"]`)?.textContent ?? "";
  const pronto = (campos: Partial<CadastroDoCliente> = {}) => ({ tipo: "pronto" as const, valor: { ...CADASTRO_DEMO, ...campos } });
  const LINHAS = ["entrevistas", "porta_voz", "pauta"];

  it("mostra a contagem, a nota da contagem cheia, o sem porta-voz e cada pauta com a origem", () => {
    render(<MesPronto materias={MATERIAS_DEMO} cadastro={pronto()} />);
    expect(LINHAS.map(valor)).toEqual(["1", "Pessoa Exemplo (1), Pessoa Modelo (1)", "Pautas: 1"]);
    expect(nota("porta_voz")).toContain(T.notas.porta_voz_varios);
    expect(nota("porta_voz")).toContain("Sem porta-voz: 1.");
    expect(nota("porta_voz")).not.toContain("Não preenchido");
    expect(nota("pauta")).toContain("Lançamento fictício (proativa). Matérias: 2. Entrevistas: 1. Backlinks: sem dado.");
  });

  it("nada classificado no mês: sem dado nos três, com o motivo", async () => {
    render(<MesPronto materias={MATERIAS_DEMO} cadastro={pronto()} />);
    await userEvent.selectOptions(screen.getByLabelText(T.mes), "2026-08");
    for (const c of LINHAS) expect(valor(c)).toBe(T.sem_dado);
    expect(nota("entrevistas")).toContain(T.notas.entrevistas_sem);
    expect(nota("porta_voz")).toContain(T.notas.porta_voz_sem);
    expect(nota("pauta")).toContain(T.notas.pauta_sem);
  });

  it("entrevista marcada em conteúdo de marca: sem dado, e a nota diz o que ficou fora", async () => {
    const participacoes = [{ materia_id: 5, participacao: "entrevista", pauta_id: null, porta_vozes: [{ id: 1, papel: "mencionado" }] }];
    render(<MesPronto materias={MATERIAS_DEMO} cadastro={pronto({ participacoes })} />);
    await userEvent.selectOptions(screen.getByLabelText(T.mes), "2026-07");
    expect(valor("entrevistas")).toBe(T.sem_dado);
    expect(nota("entrevistas")).toContain("Fora da conta: Conteúdo de marca: 1.");
    expect(valor("porta_voz")).toBe(T.notas.ninguem_com_fala);
    expect(nota("porta_voz")).toContain("Só mencionados, sem fala: Pessoa Exemplo (1).");
  });

  it("parte sem preencher aparece separada do sem porta-voz", () => {
    const participacoes = CADASTRO_DEMO.participacoes.filter((x) => x.materia_id === 2);
    render(<MesPronto materias={MATERIAS_DEMO} cadastro={pronto({ participacoes })} />);
    expect(nota("porta_voz")).toContain("Sem porta-voz: 1. Não preenchido: 1.");
  });

  it("pauta preenchida em parte: cada número diz de quantas matérias tem o dado", () => {
    const participacoes = [1, 2].map((materia_id) => ({ materia_id, participacao: materia_id === 1 ? "mencao" : null, pauta_id: 1, porta_vozes: [] }));
    const materias = MATERIAS_DEMO.map((x) => ({ ...x, backlink: x.id === 1 ? false : null }) as MateriaDoMes);
    render(<MesPronto materias={materias} cadastro={pronto({ participacoes })} />);
    expect(nota("pauta")).toContain("Matérias: 2. Entrevistas: 0 (1 de 2 matérias com o dado). Backlinks: 0 (1 de 2 matérias com o dado).");
  });

  it("a leitura do cadastro falha: os três ficam como não lidos, e a página segue", async () => {
    const fonte: Fonte = { ...fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO), lerCadastro: () => Promise.reject(new Error("caiu")) };
    render(<LinksDePr fonte={fonte} />);
    expect(await screen.findAllByText(T.notas.cadastro_erro)).toHaveLength(3);
    for (const c of LINHAS) expect(valor(c)).toBe(T.nao_lido);
    expect(valor("insercoes")).toBe("2");
  });

  it("trocar de cliente lê o cadastro do outro, e a resposta atrasada do anterior não vale", async () => {
    let soltar: (v: CadastroDoCliente) => void = () => {};
    const fonte: Fonte = {
      ...fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO),
      lerCadastro: (marca) => (marca === "motim" ? new Promise((r) => (soltar = r)) : Promise.resolve({ participacoes: [], portaVozes: [], pautas: [] })),
    };
    render(<LinksDePr fonte={fonte} />);
    await screen.findAllByText(T.notas.cadastro_carregando);
    await userEvent.selectOptions(screen.getByLabelText("Cliente"), "marca-exemplo");
    await waitFor(() => expect(valor("entrevistas")).toBe(T.sem_dado));
    soltar(CADASTRO_DEMO);
    await new Promise((r) => setTimeout(r, 0));
    expect(valor("entrevistas")).toBe(T.sem_dado);
  });
});
