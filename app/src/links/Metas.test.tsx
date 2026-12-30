import { cleanup, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it, vi } from "vitest";
import { LEITURA_DEMO } from "../demo/dados";
import { CADASTRO_DEMO, MATERIAS_DEMO, TIERS_DEMO } from "../demo/materias";
import { metasEmMemoria } from "../demo/metas";
import { ErroDeGravacao, type Fonte, type Materia } from "../fonte";
import { fonteCom } from "../testes_apoio";
import { LinksDePr } from "./LinksDePr";
import { TEXTOS_PADRAO as T } from "./materias";
import { MesPronto } from "./MesPronto";
import type { CargaDasMetas } from "./MetasDoMes";

// As metas na tela (MOT-515): o ritmo do mês, o cadastro e a correção. Dados inventados.

const M = T.metas;
const HOJE = "2026-12-26";
afterEach(cleanup);

const prontas = async (): Promise<CargaDasMetas> => ({ tipo: "pronto", valor: await metasEmMemoria().lerMetas("motim") });
const pronto = <V,>(valor: V) => ({ tipo: "pronto" as const, valor });

function mes(metas: CargaDasMetas | undefined, extra: Partial<Parameters<typeof MesPronto>[0]> = {}) {
  render(<MesPronto materias={MATERIAS_DEMO} tiers={pronto(TIERS_DEMO)} cadastro={pronto(CADASTRO_DEMO)} metas={metas} hoje={HOJE} {...extra} />);
}
const linha = (i: string) => [...document.querySelectorAll(`[data-meta="${i}"] td`)].map((c) => c.textContent);
const bloco = () => document.querySelector(".metas-do-mes")!.textContent!;

describe("o ritmo no mês", () => {
  it("percentual com ritmo de 2 ou mais, contagem abaixo de 2, e sem conta quando falta o dado", async () => {
    mes(await prontas());
    expect(linha("total")).toEqual(["2", "2", "100%"]);
    expect(linha("tier_2")).toEqual(["1", "2", "50%"]);
    expect(linha("tier_1")).toEqual(["1", "1", "1 de 1"]);
    expect(linha("entrevistas")).toEqual(["1", "0,5", "1 de 0,5"]);
    expect(linha("backlinks")).toEqual([T.mes.sem_dado, "1", M.mes.sem_conta]);
    expect(bloco()).toContain("Meta não cadastrada: Tier 2, especializados; Tier 2, regional premium; Tier 3.");
  });

  it("quem decide entre contagem e percentual é o banco", async () => {
    const c = (await prontas()) as Extract<CargaDasMetas, { tipo: "pronto" }>;
    c.valor.linhas.forEach((l) => (l.em_contagem = !l.em_contagem));
    mes(c);
    expect(linha("total")[2]).toBe("2 de 2");
    expect(linha("tier_1")[2]).toBe("100%");
  });

  it("mês fora do ciclo, cliente sem ciclo e ciclo sem meta: meta não cadastrada, sem 0% nem 100%", async () => {
    mes(await prontas());
    await userEvent.selectOptions(screen.getByLabelText(T.mes.mes), "2026-06");
    expect(bloco()).toContain("Meta não cadastrada para jun/2026.");
    expect(bloco()).not.toContain("%");
    cleanup();
    mes(undefined);
    expect(bloco()).toContain("Meta não cadastrada para nov/2026.");
    cleanup();
    const vazio = metasEmMemoria(false);
    await vazio.definirCiclo("x", "2026-11-01", "2026-12-31");
    mes(pronto(await vazio.lerMetas("x")));
    expect(bloco()).toContain("Meta não cadastrada para nov/2026.");
  });

  it("leitura que não terminou ou falhou não diz que a meta não está cadastrada", () => {
    mes({ tipo: "carregando" });
    expect(within(document.querySelector(".metas-do-mes") as HTMLElement).getByRole("status").textContent).toBe(M.carregando);
    expect(bloco()).not.toContain("não cadastrada");
    cleanup();
    mes({ tipo: "erro" });
    expect(screen.getByRole("alert").textContent).toBe(M.erro);
    expect(bloco()).not.toContain("não cadastrada");
  });

  it("sem os tiers ou o cadastro, a meta aparece e o alcançado diz por quê, sem percentual", async () => {
    mes(await prontas(), { tiers: { tipo: "erro" }, cadastro: { tipo: "carregando" } });
    expect(linha("tier_2")).toEqual([T.mes.nao_lido, "2", M.mes.sem_conta]);
    expect(linha("entrevistas")).toEqual([T.mes.carregando, "0,5", M.mes.sem_conta]);
    expect(linha("total")[2]).toBe("100%");
    cleanup();
    // matéria nova que a leitura dos tiers não trouxe: zero ainda pode mudar
    mes(await prontas(), { tiers: pronto([]) });
    expect(linha("tier_1")[0]).toBe(T.mes.nao_lido);
  });

  it("cadastro que falhou: a linha de entrevistas diz não lido, e não carregando nem zero", async () => {
    mes(await prontas(), { cadastro: { tipo: "erro" } });
    expect(linha("entrevistas")).toEqual([T.mes.nao_lido, "0,5", M.mes.sem_conta]);
  });

  it("Tier 2 sem subtipo no mês: só as metas dos subtipos avisam", async () => {
    const rotas = metasEmMemoria();
    await rotas.definirMeta(1, "tier_2_especializado", 12, null);
    await rotas.definirMeta(1, "tier_2_regional", 12, null);
    const metas = pronto(await rotas.lerMetas("motim"));
    const nome = (i: string) => document.querySelector(`[data-meta="${i}"] th`)!.textContent;
    const aviso = "Tier 2 sem subtipo no mês, fora desta conta: 1.";
    mes(metas, { tiers: pronto(TIERS_DEMO.map((t) => (t.tier === 2 ? { ...t, subtipo_tier2: null } : t))) });
    expect(linha("tier_2_especializado")).toEqual(["0", "2", "0%"]);
    expect([nome("tier_2_especializado"), nome("tier_2_regional")].every((n) => n!.includes(aviso))).toBe(true);
    expect([nome("tier_2"), nome("tier_1"), nome("total")].some((n) => n!.includes("sem subtipo"))).toBe(false);
    cleanup();
    mes(metas);
    expect(bloco()).not.toContain("sem subtipo");
  });

  it("com parte do dado, o número vem com a cobertura", async () => {
    mes(await prontas(), { tiers: pronto(TIERS_DEMO.map((t) => (t.materia_id === 2 ? { ...t, tier: null } : t))) });
    expect(document.querySelector('[data-meta="tier_1"] th')!.textContent).toContain("1 de 2 matérias com o dado");
  });

  it("mês do ciclo sem matéria se escolhe, mas a tela abre no mais novo com matéria", async () => {
    mes(await prontas());
    const s = screen.getByLabelText(T.mes.mes) as HTMLSelectElement;
    expect(s.value).toBe("2026-11");
    await userEvent.selectOptions(s, "2026-12");
    expect(linha("total")).toEqual(["0", "2", "0%"]);
    expect(linha("tier_1")[0]).toBe(T.mes.sem_dado);
    expect(bloco()).toContain(M.mes.em_andamento);
  });
});

function fonte(rotas: ReturnType<typeof metasEmMemoria>, materias: Materia[] = MATERIAS_DEMO, extra: Partial<Fonte> = {}): Fonte {
  return { ...fonteCom(LEITURA_DEMO, undefined, materias), ...rotas, listarTiers: async () => TIERS_DEMO, ...extra };
}
const secao = () => within(document.querySelector(".metas-cliente") as HTMLElement);
const form = () => within(document.querySelector(".metas-cliente form") as HTMLElement);
const botao = (nome: string | RegExp) => secao().getByRole("button", { name: nome });
async function abrir(f: Fonte, espera: string | RegExp = M.cadastrar_ciclo) {
  render(<LinksDePr fonte={f} />);
  await waitFor(() => botao(espera));
}
const CORRIGIR_T1 = "Corrigir a meta de Tier 1 no ciclo de jul/2026 a dez/2026";
const RETIRAR_T1 = "Retirar a meta de Tier 1 do ciclo de jul/2026 a dez/2026";
const CORRIGIR_T2 = "Corrigir a meta de Tier 2, somado no ciclo de jul/2026 a dez/2026";
async function retirarT1() {
  await userEvent.click(botao(RETIRAR_T1));
  await userEvent.type(form().getByLabelText(M.formulario.motivo), "x");
  await userEvent.click(form().getByRole("button", { name: M.formulario.retirar }));
}
// Retira a meta de Tier 1 e abre a correção dela antes de a releitura chegar. Devolve quem solta a releitura.
async function corrigirARetirada(): Promise<() => void> {
  const rotas = metasEmMemoria();
  let soltar = () => {};
  let segurar = false;
  const f = fonte(rotas, MATERIAS_DEMO, {
    lerMetas: async (m) => {
      if (segurar) await new Promise<void>((ok) => (soltar = ok));
      return rotas.lerMetas(m);
    },
  });
  await abrir(f, RETIRAR_T1);
  segurar = true;
  await retirarT1();
  await secao().findByText(M.avisos.meta_retirada);
  await userEvent.click(botao(CORRIGIR_T1));
  segurar = false;
  return () => soltar();
}

describe("cadastrar e corrigir", () => {
  it("cliente sem matéria também cadastra ciclo e meta, e o mês passa a mostrar o ritmo", async () => {
    const rotas = metasEmMemoria(false);
    await abrir(fonte(rotas, []));
    expect(secao().getByText(M.sem_ciclo)).toBeTruthy();
    await userEvent.click(botao(M.cadastrar_ciclo));
    expect(document.activeElement?.textContent).toBe(M.cadastrar_ciclo);
    await userEvent.click(form().getByRole("button", { name: M.formulario.cadastrar }));
    expect(form().getByText(M.problemas.inicio)).toBeTruthy();
    const ano = String(new Date().getFullYear());
    for (const [ponta, m] of [[M.formulario.inicio, "01"], [M.formulario.fim, "12"]] as const) {
      const g = within(form().getByRole("group", { name: ponta }));
      await userEvent.selectOptions(g.getByLabelText(M.formulario.mes), m);
      await userEvent.selectOptions(g.getByLabelText(M.formulario.ano), ano);
    }
    await userEvent.click(form().getByRole("button", { name: M.formulario.cadastrar }));
    const aviso = await secao().findByText(M.avisos.ciclo_cadastrado);
    await waitFor(() => expect(document.activeElement).toBe(aviso));
    expect(await secao().findByText(M.sem_meta)).toBeTruthy();

    await userEvent.click(botao(/^Cadastrar meta no ciclo/));
    await userEvent.selectOptions(form().getByLabelText(M.formulario.indicador), "total");
    await userEvent.click(form().getByRole("button", { name: M.formulario.cadastrar }));
    expect(form().getByText(M.problemas.valor)).toBeTruthy();
    expect((await rotas.lerMetas("motim")).linhas[0]!.indicador).toBeNull();
    await userEvent.type(form().getByLabelText(M.formulario.valor), "24");
    await userEvent.click(form().getByRole("button", { name: M.formulario.cadastrar }));
    await waitFor(() => expect(linha("total")).toEqual(["0", "2", "0%"]));
  });

  it("corrigir pede motivo antes de ir ao banco, grava e mostra quem corrigiu; apagar o número não tira a meta", async () => {
    const rotas = metasEmMemoria();
    const definir = vi.spyOn(rotas, "definirMeta");
    await abrir(fonte(rotas), CORRIGIR_T1);
    await userEvent.click(botao(CORRIGIR_T1));
    const valor = form().getByLabelText(M.formulario.valor);
    await userEvent.clear(valor);
    await userEvent.click(form().getByRole("button", { name: M.formulario.salvar }));
    expect(form().getByText(M.problemas.valor)).toBeTruthy();
    expect(form().getByText(M.problemas.motivo)).toBeTruthy();
    expect(valor.getAttribute("aria-invalid")).toBe("true");
    expect(document.getElementById(valor.getAttribute("aria-describedby")!.split(" ")[1]!)!.textContent).toBe(M.problemas.valor);
    expect(definir).not.toHaveBeenCalled();
    await userEvent.type(valor, "18");
    await userEvent.type(form().getByLabelText(M.formulario.motivo), "Aditivo");
    await userEvent.click(form().getByRole("button", { name: M.formulario.salvar }));
    expect(await secao().findByText(M.avisos.meta_corrigida)).toBeTruthy();
    await waitFor(() => expect(document.querySelector('[data-meta-do-ciclo="tier_1"]')!.textContent).toMatch(/18 no ciclo.*por pessoa@motim\.cc; antes era 6\. Motivo: Aditivo/));
    expect(definir).toHaveBeenCalledWith(1, "tier_1", 18, "Aditivo");
    await waitFor(() => expect(linha("tier_1")).toEqual(["1", "3", "33%"]));
  });

  it("retirar é um pedido à parte, com motivo; cancelar devolve o foco ao botão", async () => {
    const rotas = metasEmMemoria();
    await abrir(fonte(rotas), RETIRAR_T1);
    await userEvent.click(botao(RETIRAR_T1));
    await userEvent.click(form().getByRole("button", { name: M.formulario.retirar }));
    expect(form().getByText(M.problemas.motivo)).toBeTruthy();
    await userEvent.click(form().getByRole("button", { name: M.formulario.cancelar }));
    expect(document.activeElement).toBe(botao(RETIRAR_T1));
    await userEvent.click(botao(RETIRAR_T1));
    await userEvent.type(form().getByLabelText(M.formulario.motivo), "Saiu do contrato");
    await userEvent.click(form().getByRole("button", { name: M.formulario.retirar }));
    await waitFor(() => expect(document.querySelector('[data-meta-do-ciclo="tier_1"]')).toBeNull());
    expect(bloco()).toMatch(/Meta não cadastrada: Tier 1;/);
    expect(document.querySelector(".historico-metas")!.textContent).toContain("meta de Tier 1 do ciclo de jul/2026 a dez/2026 retirada, era 6. Motivo: Saiu do contrato");
  });

  it("mostra a meta retirada e cadastrada de novo, e não inventa autor para a gravada sem conta", async () => {
    await abrir(fonte(metasEmMemoria()), CORRIGIR_T1);
    const de = (i: string) => document.querySelector(`[data-meta-do-ciclo="${i}"]`)!.textContent;
    expect(de("tier_2")).toContain("Antes, tinha sido retirada em 03/08/2026, por outra.pessoa@motim.cc.");
    expect(de("entrevistas")).toContain("Cadastrada em 01/09/2026, sem autor identificado.");
  });

  it("período ocupado: a tela diz qual ciclo, conferido nela ou recusado pelo banco; sem código nem nome de função", async () => {
    const rotas = metasEmMemoria();
    const falha = new ErroDeGravacao("o cliente já tem ciclo", "23505", "ciclo 1");
    await abrir(fonte(rotas, MATERIAS_DEMO, { corrigirCiclo: async () => Promise.reject(falha) }), CORRIGIR_T1);
    await userEvent.click(botao(/^Corrigir período/));
    const fim = within(form().getByRole("group", { name: M.formulario.fim }));
    await userEvent.selectOptions(fim.getByLabelText(M.formulario.mes), "11");
    await userEvent.type(form().getByLabelText(M.formulario.motivo), "x");
    await userEvent.click(form().getByRole("button", { name: M.formulario.salvar }));
    const erro = await form().findByRole("alert");
    expect(erro.textContent).toBe("Este cliente já tem o ciclo de jul/2026 a dez/2026. Dois ciclos não podem ter o mesmo mês.");
    expect((form().getByLabelText(M.formulario.motivo) as HTMLTextAreaElement).value).toBe("x");
  });

  it("enquanto grava, a troca de cliente trava; se a releitura falhar, a meta de antes fica com o aviso", async () => {
    const rotas = metasEmMemoria();
    let soltar = () => {};
    let lidas = 0;
    const f = fonte(rotas, MATERIAS_DEMO, {
      lerMetas: async (m) => (++lidas > 1 ? Promise.reject(new Error("rede")) : rotas.lerMetas(m)),
      retirarMeta: () => new Promise<void>((ok) => (soltar = ok)),
    });
    await abrir(f, RETIRAR_T1);
    await userEvent.click(botao(RETIRAR_T1));
    await userEvent.type(form().getByLabelText(M.formulario.motivo), "x");
    await userEvent.click(form().getByRole("button", { name: M.formulario.retirar }));
    expect((screen.getByLabelText(T.cliente) as HTMLSelectElement).disabled).toBe(true);
    soltar();
    expect(await secao().findByText(`${M.avisos.meta_retirada} ${M.releitura_falhou}`)).toBeTruthy();
    expect((screen.getByLabelText(T.cliente) as HTMLSelectElement).disabled).toBe(false);
    expect(document.querySelector('[data-meta-do-ciclo="tier_1"]')).toBeTruthy();
  });

  it("trocar de cliente relê as metas e fecha o formulário", async () => {
    const rotas = metasEmMemoria();
    await abrir(fonte(rotas), CORRIGIR_T1);
    await userEvent.click(botao(CORRIGIR_T1));
    await userEvent.selectOptions(screen.getByLabelText(T.cliente), "marca-exemplo");
    expect(await screen.findByText(M.sem_ciclo)).toBeTruthy();
    expect(document.querySelector(".metas-cliente form")).toBeNull();
    expect(document.querySelector("[data-meta-do-ciclo]")).toBeNull();
  });

  it("releitura que falhou: o aviso fica ao abrir outro formulário, sem tirar o foco dele, e sai quando a releitura dá certo", async () => {
    const rotas = metasEmMemoria();
    let falhar = false;
    const f = fonte(rotas, MATERIAS_DEMO, { lerMetas: async (m) => (falhar ? Promise.reject(new Error("rede")) : rotas.lerMetas(m)) });
    await abrir(f, RETIRAR_T1);
    falhar = true;
    await retirarT1();
    await secao().findByText(`${M.avisos.meta_retirada} ${M.releitura_falhou}`);
    await userEvent.click(botao(M.cadastrar_ciclo));
    expect(secao().getByRole("status").textContent).toBe(M.releitura_falhou);
    expect(document.activeElement?.textContent).toBe(M.cadastrar_ciclo);
    expect(document.activeElement?.tagName).toBe("H4");
    await userEvent.click(form().getByRole("button", { name: M.formulario.cancelar }));
    expect(secao().getByRole("status").textContent).toBe(M.releitura_falhou);

    falhar = false;
    await userEvent.click(botao(/^Corrigir a meta de Total/));
    await userEvent.clear(form().getByLabelText(M.formulario.valor));
    await userEvent.type(form().getByLabelText(M.formulario.valor), "24");
    await userEvent.type(form().getByLabelText(M.formulario.motivo), "x");
    await userEvent.click(form().getByRole("button", { name: M.formulario.salvar }));
    await waitFor(() => expect(secao().getByRole("status").textContent).toBe(M.avisos.meta_corrigida));
    expect(document.querySelector('[data-meta-do-ciclo="tier_1"]')).toBeNull();
  });

  it("trocar de cliente zera o aviso e a versão: a primeira leitura que falha é erro, sem os valores do outro cliente", async () => {
    const rotas = metasEmMemoria();
    let falhar = false;
    const f = fonte(rotas, MATERIAS_DEMO, { lerMetas: async (m) => (falhar ? Promise.reject(new Error("rede")) : rotas.lerMetas(m)) });
    await abrir(f, RETIRAR_T1);
    falhar = true;
    await retirarT1();
    await secao().findByText(`${M.avisos.meta_retirada} ${M.releitura_falhou}`);
    await userEvent.selectOptions(screen.getByLabelText(T.cliente), "marca-exemplo");
    await waitFor(() => expect(secao().getByRole("alert").textContent).toBe(M.erro));
    expect(document.querySelector("[data-meta-do-ciclo]")).toBeNull();
    falhar = false;
    await userEvent.selectOptions(screen.getByLabelText(T.cliente), "motim");
    await waitFor(() => botao(CORRIGIR_T2));
    expect(secao().queryByRole("status")).toBeNull();
  });

  it("a releitura que tira a linha não apaga o que a pessoa digitou no formulário dela, e a tela diz que a meta saiu", async () => {
    const soltar = await corrigirARetirada();
    const motivo = form().getByLabelText(M.formulario.motivo) as HTMLTextAreaElement;
    await userEvent.type(motivo, "Aditivo assinado");
    soltar();
    expect(await secao().findByText(M.meta_sumiu_corrigir)).toBeTruthy();
    expect(form().getByLabelText(M.formulario.motivo)).toBe(motivo);
    expect(motivo.value).toBe("Aditivo assinado");
    expect(document.activeElement).toBe(motivo);
    expect(document.querySelector('[data-meta-do-ciclo="tier_1"]')!.textContent).not.toContain("6 no ciclo");
    await userEvent.click(form().getByRole("button", { name: M.formulario.cancelar }));
    expect(document.querySelector('[data-meta-do-ciclo="tier_1"]')).toBeNull();
    expect(document.activeElement).toBe(botao(M.cadastrar_ciclo));
  });

  it("com a linha da meta retirada ainda na tela, cadastrar meta já oferece o indicador dela", async () => {
    const soltar = await corrigirARetirada();
    soltar();
    await secao().findByText(M.meta_sumiu_corrigir);
    await userEvent.click(botao(/^Cadastrar meta no ciclo/));
    const opcoes = [...(form().getByLabelText(M.formulario.indicador) as HTMLSelectElement).options].map((o) => o.value);
    expect(opcoes).toContain("tier_1");
    expect(opcoes).not.toContain("total");
  });

  it("meta que já saiu do ciclo volta com o mesmo valor, em vez de ouvir que a meta já é esta", async () => {
    const soltar = await corrigirARetirada();
    soltar();
    await secao().findByText(M.meta_sumiu_corrigir);
    await userEvent.type(form().getByLabelText(M.formulario.motivo), "retirada por engano");
    await userEvent.click(form().getByRole("button", { name: M.formulario.salvar }));
    await waitFor(() => expect(document.querySelector('[data-meta-do-ciclo="tier_1"]')?.textContent).toContain("6 no ciclo"));
  });

  it("enquanto grava, os botões travam sem tirar o foco do salvar; recusado, a pessoa continua no mesmo botão", async () => {
    let recusar = (_: Error) => {};
    const definirMeta = vi.fn(() => new Promise<void>((_, nao) => (recusar = nao)));
    await abrir(fonte(metasEmMemoria(), MATERIAS_DEMO, { definirMeta }), CORRIGIR_T1);
    await userEvent.click(botao(CORRIGIR_T1));
    await userEvent.clear(form().getByLabelText(M.formulario.valor));
    await userEvent.type(form().getByLabelText(M.formulario.valor), "18");
    await userEvent.type(form().getByLabelText(M.formulario.motivo), "x");
    const salvar = form().getByRole("button", { name: M.formulario.salvar }) as HTMLButtonElement;
    await userEvent.click(salvar);
    expect([salvar.textContent, salvar.disabled, salvar.getAttribute("aria-disabled")]).toEqual([M.formulario.gravando, false, "true"]);
    expect((form().getByRole("button", { name: M.formulario.cancelar }) as HTMLButtonElement).disabled).toBe(true);
    for (const nome of [M.cadastrar_ciclo, CORRIGIR_T1, RETIRAR_T1]) expect((botao(nome) as HTMLButtonElement).disabled, nome).toBe(true);
    await userEvent.click(salvar);
    expect(definirMeta).toHaveBeenCalledTimes(1);
    recusar(new ErroDeGravacao("x", "42501"));
    expect((await form().findByRole("alert")).textContent).toBe(M.erros.sem_permissao);
    expect([salvar.textContent, salvar.getAttribute("aria-disabled")]).toEqual([M.formulario.salvar, "false"]);
    expect(document.activeElement).toBe(salvar);
  });

  it("corrigir o período manda o início antes do fim, e o histórico vem do mais novo ao mais velho, com o ciclo de cada meta", async () => {
    const rotas = metasEmMemoria();
    await rotas.definirCiclo("motim", "2027-01-01", "2027-03-31");
    await rotas.definirMeta(2, "tier_1", 3, null);
    const corrigir = vi.spyOn(rotas, "corrigirCiclo");
    await abrir(fonte(rotas), CORRIGIR_T1);
    await userEvent.click(botao("Corrigir período do ciclo de jul/2026 a dez/2026"));
    await userEvent.selectOptions(within(form().getByRole("group", { name: M.formulario.fim })).getByLabelText(M.formulario.mes), "11");
    await userEvent.type(form().getByLabelText(M.formulario.motivo), "x");
    await userEvent.click(form().getByRole("button", { name: M.formulario.salvar }));
    await secao().findByText(M.avisos.ciclo_corrigido);
    expect(corrigir).toHaveBeenCalledWith(1, "2026-07-01", "2026-11-30", "x");
    const frases = () => [...document.querySelectorAll(".historico-metas li")].map((l) => l.textContent!);
    await waitFor(() => expect(frases()[0]).toContain("ciclo de jul/2026 a dez/2026 passou a jul/2026 a nov/2026."));
    expect(frases()[1]).toContain("meta de Tier 1 do ciclo de jan/2027 a mar/2027 cadastrada, 3.");
    expect(frases().some((x) => x.includes("meta de Tier 1 do ciclo de jul/2026 a nov/2026 passou de 9 para 6."))).toBe(true);
    expect(frases().at(-1)).toContain("ciclo de jul/2026 a dez/2026 cadastrado.");
  });
});
