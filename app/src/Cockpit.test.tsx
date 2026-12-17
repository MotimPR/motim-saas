import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { Estado } from "./acesso";
import { App } from "./App";
import { Cockpit } from "./cockpit/Cockpit";
import { canaisEmOrdem, lerPainelDoCockpit, PainelInvalido, TEXTOS_PADRAO, type PainelDoCockpit } from "./cockpit/painel";
import { LEITURA_DEMO } from "./demo/dados";
import { COCKPIT_DEMO } from "./demo/cockpit";
import { ErroDeLeitura } from "./fonte";
import { acessoFixo, fonteCom } from "./testes_apoio";

// O módulo Cockpit de pré-vendas, etapa 1 (MOT-455). Números inventados (src/demo/cockpit.ts).

const membro: Estado = { tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" };
const T = TEXTOS_PADRAO;
const SENTINELA = "SENTINELA-NAO-PODE-SAIR";

beforeEach(() => window.history.replaceState(null, "", "/cockpit"));
afterEach(cleanup);

function copia(): PainelDoCockpit {
  return structuredClone(COCKPIT_DEMO);
}

async function abrir(painel: unknown = copia()) {
  const fonte = fonteCom(LEITURA_DEMO, undefined, [], painel);
  render(<Cockpit fonte={fonte} />);
  await screen.findByRole("heading", { name: T.titulo });
  return fonte;
}

function secao(id: string): HTMLElement {
  return document.querySelector<HTMLElement>(`section[aria-labelledby="${id}"]`)!;
}

describe("Cockpit na casca", () => {
  it("/cockpit abre a tela (não o 'em breve') e pede o dia padrão uma vez só", async () => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, [], copia());
    render(<App acesso={acessoFixo(membro)} fonte={fonte} />);
    expect(await screen.findByRole("heading", { name: T.titulo })).toBeTruthy();
    await screen.findByRole("heading", { name: "Atividades de 15/12/2026" });
    expect(window.location.pathname).toBe("/cockpit");
    expect(fonte.pedidos).toEqual(["cockpit padrão"]);
    expect(screen.queryByText("em breve", { selector: "main .selo" })).toBeNull();
    const item = screen.getByRole("link", { name: /Cockpit de pré-vendas/ });
    expect(item.getAttribute("aria-current")).toBe("page");
    expect(within(item).queryByText("em breve")).toBeNull();
  });
});

describe("os números do JSON", () => {
  it("atividades do dia: toques, respostas, cadências, por canal em ordem e por estratégia", async () => {
    await abrir();
    const a = secao("t-atividades");
    expect(a.querySelector(".cifras")!.textContent).toBe("21 toques3 respostas humanas2 cadências com toque");
    const porCanal = within(a).getByRole("group", { name: T.atividades.por_canal });
    const linhas = [...porCanal.querySelectorAll("tbody tr")].map((tr) => [...tr.children].map((td) => td.textContent));
    expect(linhas).toEqual([
      ["WhatsApp", "12"],
      ["E-mail", "7"],
      ["sem canal", "2"],
      ["E-mail de sequência", "falta: HubSpot"],
      ["Ligação", "falta: HubSpot"],
      ["Meta diária por canal", "sem meta definida"],
    ]);
    const porEstrategia = within(a).getByRole("group", { name: T.atividades.por_estrategia });
    expect([...porEstrategia.querySelectorAll("tbody tr")].map((tr) => tr.textContent)).toEqual([
      "exemplo_alfacad. 10114WhatsApp 12 · sem canal 2",
      "exemplo_betacad. 1027E-mail 7",
    ]);
  });

  it("a série de 7 dias, com o dia escolhido marcado e os dias sem toque com 0", async () => {
    await abrir();
    const serie = screen.getByRole("group", { name: "Toques por dia, de 09/12 a 15/12" });
    const linhas = [...serie.querySelectorAll("tbody tr")];
    expect(linhas.map((tr) => tr.children[0]!.textContent + "=" + tr.children[1]!.textContent)).toEqual([
      "09/12/2026=18",
      "10/12/2026=25",
      "11/12/2026=9",
      "12/12/2026=0",
      "13/12/2026=0",
      "14/12/2026=30",
      "15/12/2026=21",
    ]);
    expect(linhas.filter((tr) => tr.classList.contains("dia-escolhido")).map((tr) => tr.children[0]!.textContent)).toEqual([
      "15/12/2026",
    ]);
  });

  it("na série, dia depois do último envio no banco mostra a falta, nunca 0", async () => {
    const p = copia();
    p.estado_do_dia.ultimo_dia_com_envio = "2026-12-13";
    p.estado_do_dia.ultimo_dia_com_envio_ate_o_dia = "2026-12-13";
    p.atividades.serie_7_dias[5]!.toques = 0;
    p.atividades.serie_7_dias[5]!.por_canal = {};
    p.atividades.serie_7_dias[6]!.toques = 0;
    p.atividades.serie_7_dias[6]!.por_canal = {};
    await abrir(p);
    const serie = screen.getByRole("group", { name: "Toques por dia, de 09/12 a 15/12" });
    const linhas = [...serie.querySelectorAll("tbody tr")];
    expect(linhas.map((tr) => [...tr.children].slice(0, 2).map((td) => td.textContent).join("="))).toEqual([
      "09/12/2026=18",
      "10/12/2026=25",
      "11/12/2026=9",
      "12/12/2026=0",
      "13/12/2026=0",
      "14/12/2026=" + T.atividades.sem_envio_ainda,
      "15/12/2026=" + T.atividades.sem_envio_ainda,
    ]);
  });

  it("na série, sem nenhum envio no banco, nenhuma linha mostra 0", async () => {
    const p = copia();
    p.estado_do_dia.ultimo_dia_com_envio = null;
    p.estado_do_dia.ultimo_dia_com_envio_ate_o_dia = null;
    await abrir(p);
    const serie = screen.getByRole("group", { name: "Toques por dia, de 09/12 a 15/12" });
    const celulas = [...serie.querySelectorAll("tbody tr")].map((tr) => tr.children[1]!.textContent);
    expect(celulas).toEqual(Array(7).fill(T.atividades.sem_envio_ainda));
  });

  it("funil e meta do mês: meta fixa, realizadas no mês e sem data, oficial do HubSpot, estratégia encerrada marcada", async () => {
    await abrir();
    const p = secao("t-painel");
    expect(p.textContent).toContain("Meta: 10 reuniões realizadas no mês");
    expect(p.textContent).toContain("No banco: 3 realizadas com data de 01/12 a 15/12 · 1 realizada sem data");
    expect(p.textContent).toContain("Realizada oficial: falta: HubSpot");
    const funil = within(p).getByRole("group", { name: T.painel.funil });
    expect([...funil.querySelectorAll("tbody tr")].map((tr) => [...tr.children].map((td) => td.textContent))).toEqual([
      ["exemplo_alfa", "85", "12", "6", "4", "3", "40"],
      ["exemplo_beta · estratégia encerrada, cadência ainda ativa", "30", "4", "2", "1", "0", "22"],
    ]);
  });

  it("estado do dia: a cópia com divergência avisa", async () => {
    await abrir();
    const e = secao("t-estado");
    expect(e.textContent).toContain("Última cópia da Central: 16/12/2026 06:30 (com divergência, 2 divergências)");
    expect(e.textContent).toContain("Último dia com envio no banco: 15/12/2026");
    expect(e.textContent).toContain(T.estado.aviso_divergencia);
  });
});

describe("linha sem dado não vira zero", () => {
  it("o texto da função aparece como veio, mesmo outro, e nenhuma linha sem dado mostra 0", async () => {
    const p = copia();
    p.atividades.sem_dado = { email_de_sequencia: "falta: X", ligacao: "falta: Y", meta_diaria_por_canal: "falta: Z" };
    p.painel.meta_do_mes.realizada_oficial = "falta: W";
    await abrir(p);
    const semDado = [...document.querySelectorAll(".linha-sem-dado")].map((el) => el.textContent);
    expect(semDado).toEqual(["E-mail de sequênciafalta: X", "Ligaçãofalta: Y", "Meta diária por canalfalta: Z", "Realizada oficial: falta: W"]);
    for (const t of semDado) expect(t).not.toMatch(/\b0\b/);
  });

  it("dia zerado com o banco atrasado: avisa que zero não quer dizer que ninguém trabalhou", async () => {
    const p = copia();
    p.dia = "2026-12-16";
    p.atividades.toques_do_dia = 0;
    p.atividades.cadencias_com_toque = 0;
    p.atividades.toques_do_dia_por_canal = {};
    p.atividades.toques_do_dia_por_estrategia = [];
    p.estado_do_dia.ultimo_dia_com_envio_ate_o_dia = "2026-12-15";
    await abrir(p);
    expect(secao("t-estado").textContent).toContain(
      "Zero em 16/12/2026 não quer dizer que ninguém trabalhou: o banco só tem envios até 15/12/2026.",
    );
    expect(screen.getByText(T.atividades.nenhum_toque)).toBeTruthy();
    expect(screen.queryByRole("group", { name: T.atividades.por_estrategia })).toBeNull();
  });

  it("dia com toque não tem o aviso do zero", async () => {
    await abrir();
    expect(secao("t-estado").textContent).not.toContain("Zero em");
  });
});

describe("leitura", () => {
  it("trocar o dia pede de novo, com a data escolhida", async () => {
    const fonte = await abrir();
    await screen.findByRole("heading", { name: "Atividades de 15/12/2026" });
    fireEvent.change(screen.getByLabelText(T.dia), { target: { value: "2026-12-10" } });
    await screen.findByRole("heading", { name: T.titulo });
    expect(fonte.pedidos).toEqual(["cockpit padrão", "cockpit 2026-12-10"]);
  });

  it("sem linha (quem não é membro) mostra o aviso, não números", async () => {
    await abrir(null);
    expect(await screen.findByText(T.sem_resposta)).toBeTruthy();
    expect(document.querySelector(".cockpit")).toBeNull();
  });

  it("formato diferente vira o aviso de erro, nunca zero", async () => {
    const p = copia() as unknown as { atividades: Record<string, unknown> };
    delete p.atividades.toques_do_dia;
    await abrir(p);
    expect((await screen.findByRole("alert")).textContent).toBe(T.formato_invalido);
    expect(document.querySelector(".cockpit")).toBeNull();
  });

  it("a leitura que falha mostra o aviso de erro", async () => {
    const fonte = fonteCom(LEITURA_DEMO);
    fonte.lerCockpit = async () => {
      throw new Error("rede");
    };
    render(<Cockpit fonte={fonte} />);
    expect((await screen.findByRole("alert")).textContent).toBe(T.erro);
  });

  it.each(["PGRST106", "PGRST202"])("esquema ou função ausente (%s): diz que o Cockpit não está liberado, não 'tente de novo'", async (codigo) => {
    const fonte = fonteCom(LEITURA_DEMO);
    fonte.lerCockpit = async () => {
      throw new ErroDeLeitura("ausente", codigo);
    };
    render(<Cockpit fonte={fonte} />);
    expect((await screen.findByRole("alert")).textContent).toBe(T.nao_liberado);
  });

  it("outro erro do banco segue com o aviso de tentar de novo", async () => {
    const fonte = fonteCom(LEITURA_DEMO);
    fonte.lerCockpit = async () => {
      throw new ErroDeLeitura("permissão", "42501");
    };
    render(<Cockpit fonte={fonte} />);
    expect((await screen.findByRole("alert")).textContent).toBe(T.erro);
  });

  it("lerPainelDoCockpit recusa versão, dia e contagem fora do formato", () => {
    expect(lerPainelDoCockpit(copia()).dia).toBe("2026-12-15");
    for (const estragar of [
      (p: Record<string, any>) => (p.versao = "cockpit_2"),
      (p: Record<string, any>) => (p.dia = "15/12/2026"),
      (p: Record<string, any>) => (p.atividades.toques_do_dia_por_canal = { WhatsApp: "12" }),
      (p: Record<string, any>) => (p.atividades.sem_dado.ligacao = 0),
      (p: Record<string, any>) => (p.painel.funil_acumulado_por_estrategia[0].reunioes_realizadas = null),
      (p: Record<string, any>) => (p.painel.meta_do_mes.realizada_oficial = 0),
    ]) {
      const p = copia() as unknown as Record<string, any>;
      estragar(p);
      expect(() => lerPainelDoCockpit(p)).toThrow(PainelInvalido);
    }
  });

  it("canais em ordem: maior primeiro, empate em ordem alfabética", () => {
    expect(canaisEmOrdem({ b: 2, a: 2, c: 5 })).toEqual([["c", 5], ["a", 2], ["b", 2]]);
  });
});

describe("sem dado de pessoa", () => {
  it("campo que a tela não conhece não aparece, mesmo que o JSON traga", async () => {
    const p = copia() as unknown as Record<string, any>;
    p.nome = SENTINELA;
    p.estado_do_dia.responsavel = SENTINELA;
    p.atividades.contatos = [SENTINELA];
    p.atividades.toques_do_dia_por_estrategia[0].quem_envia = SENTINELA;
    p.painel.funil_acumulado_por_estrategia[0].nome = SENTINELA;
    p.painel.meta_do_mes.comentario = SENTINELA;
    await abrir(p);
    await screen.findByRole("heading", { name: "Atividades de 15/12/2026" });
    expect(document.body.textContent).not.toContain(SENTINELA);
    expect(document.body.innerHTML).not.toContain(SENTINELA);
  });

  it("controle do teste anterior: a sentinela num campo que a tela mostra aparece", async () => {
    const p = copia();
    p.painel.funil_acumulado_por_estrategia[0]!.estrategia = SENTINELA;
    await abrir(p);
    expect(await screen.findByText(SENTINELA)).toBeTruthy();
  });

  it("texto do banco entra como texto, nunca como HTML", async () => {
    const p = copia();
    p.painel.funil_acumulado_por_estrategia[0]!.estrategia = '<img src=x onerror="alert(1)">';
    await abrir(p);
    expect(await screen.findByText('<img src=x onerror="alert(1)">')).toBeTruthy();
    expect(document.querySelector("img[onerror]")).toBeNull();
  });
});
