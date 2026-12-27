import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { Estado } from "./acesso";
import { App } from "./App";
import { Cockpit } from "./cockpit/Cockpit";
import { TEXTOS_PADRAO } from "./cockpit/painel";
import { lerRelacionamentos, mesAno, RelacionamentosInvalidos, type Relacionamentos } from "./cockpit/relacionamentos";
import { COCKPIT_DEMO, FILA_DEMO, RELACIONAMENTOS_DEMO } from "./demo/cockpit";
import { LEITURA_DEMO } from "./demo/dados";
import { ErroDeLeitura } from "./fonte";
import { acessoFixo, fonteCom } from "./testes_apoio";

// Relacionamentos do Cockpit, etapa 3 (MOT-496). Pessoas, empresas e contatos INVENTADOS (src/demo/cockpit.ts).

const membro: Estado = { tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" };
const T = TEXTOS_PADRAO;
const R = T.relacionamentos;
const SENTINELA = "SENTINELA-NAO-PODE-SAIR";

beforeEach(() => window.history.replaceState(null, "", "/cockpit"));
afterEach(cleanup);

function copia(): Relacionamentos {
  return structuredClone(RELACIONAMENTOS_DEMO);
}

async function abrir(rel: unknown = copia()) {
  const fonte = fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO), structuredClone(FILA_DEMO), rel);
  render(<Cockpit fonte={fonte} />);
  await screen.findByRole("heading", { name: T.titulo });
  return fonte;
}

function secao(): HTMLElement {
  return document.querySelector<HTMLElement>('section[aria-labelledby="t-relacionamentos"]')!;
}

async function pronto() {
  await within(await screen.findByRole("region", { name: R.titulo })).findByRole("tablist");
}

function linhas(rotulo: string): string[][] {
  const grupo = within(secao()).getByRole("group", { name: rotulo });
  return [...grupo.querySelectorAll("tbody tr")].map((tr) => [...tr.children].map((td) => td.textContent ?? ""));
}

describe("Relacionamentos na casca", () => {
  it("/cockpit mostra Relacionamentos abaixo da Fila, pedidos uma vez para hoje, sem mudar os pedidos da Fila e do Painel", async () => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO), structuredClone(FILA_DEMO), copia());
    render(<App acesso={acessoFixo(membro)} fonte={fonte} />);
    await pronto();
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    expect(fonte.pedidosRelacionamentos).toEqual(["relacionamentos padrão"]);
    expect(fonte.pedidosFila).toEqual(["fila padrão"]);
    expect(fonte.pedidos).toEqual(["cockpit padrão"]);
    const fila = document.querySelector('section[aria-labelledby="t-fila"]')!;
    expect(fila.compareDocumentPosition(secao()) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
  });
});

describe("as três abas", () => {
  it("cada aba tem o nome e a contagem; Retomar contato abre primeiro", async () => {
    await abrir();
    await pronto();
    const abas = within(secao()).getAllByRole("tab");
    expect(abas.map((a) => a.textContent)).toEqual(["Retomar contato (3)", "Com Vendas (1)", "Histórico (0)", R.aberturas.aba]);
    expect(abas.map((a) => a.getAttribute("aria-selected"))).toEqual(["true", "false", "false", "false"]);
    expect(within(secao()).getByRole("tabpanel").getAttribute("aria-labelledby")).toBe(abas[0]!.id);
  });

  it("Retomar contato mostra os 3 grupos, na ordem da função, com pessoa, empresa, contato, retomada, passo, dono e reunião", async () => {
    await abrir();
    await pronto();
    expect(linhas(R.grupo_ate_hoje)).toEqual([
      [
        "Pessoa Exemplo CincoCargo de exemploexemplo_alfa · pediu materialEditarRegistrar conversaReunião não realizada",
        "Empresa Exemplo Alfa",
        "pessoa.cinco@exemplo.test+55 11 0000-0005LinkedIn",
        "12/12/20263 dias de atrasoatualizado em 10/12/2026",
        "Mandar o material de exemplo.Contexto: Pediu o material de exemplo depois do segundo toque.",
        "Dono: Pessoa do timePrometemos: Material de exemplo até sexta.",
        "Reunião marcada em 20/12/2026, segundo a Centralfalta: reunião realizada no HubSpotConversa (2)" +
          "11/12/2026 · e-mail: Conversa de exemplo, pediu o material.08/12/2026 · LinkedIn: Conversa de exemplo, respondeu ao convite.",
      ],
    ]);
    expect(linhas(R.grupo_agendado)).toEqual([
      [
        "Pessoa Exemplo Seisfalta: cargoexemplo_alfa · mais para frenteEditarRegistrar conversa",
        "Empresa Exemplo Beta",
        "falta: e-mailfalta: telefonefalta: LinkedIn",
        "em 01/2027atualizado em 10/12/2026",
        "Retomar no começo do ano.falta: contexto",
        "falta: donofalta: o que prometemos",
        "sem reunião na Centralfalta: reunião realizada no HubSpotfalta: histórico da conversa",
      ],
    ]);
    expect(linhas(R.grupo_sem_data)).toEqual([
      [
        "Pessoa Exemplo Setefalta: cargosem estratégia · indicouEditarRegistrar conversa",
        "falta: empresa",
        "falta: e-mailfalta: telefonefalta: LinkedIn",
        "falta: data de retomadaatualizado em 10/12/2026",
        "falta: próximo passofalta: contexto",
        "falta: donofalta: o que prometemos",
        "sem reunião na Centralfalta: reunião realizada no HubSpotfalta: histórico da conversa",
      ],
    ]);
  });

  it("clicar em Com Vendas mostra só essa aba; Histórico vazio diz que não há ninguém", async () => {
    await abrir();
    await pronto();
    fireEvent.click(within(secao()).getByRole("tab", { name: "Com Vendas (1)" }));
    expect(within(secao()).getByRole("tab", { name: "Com Vendas (1)" }).getAttribute("aria-selected")).toBe("true");
    expect(linhas(R.aba_com_vendas)).toHaveLength(1);
    expect(linhas(R.aba_com_vendas)[0]![6]).toContain("Reunião realizada em 09/12/2026, segundo a Central");
    expect(within(secao()).queryByRole("group", { name: R.grupo_ate_hoje })).toBeNull();
    fireEvent.click(within(secao()).getByRole("tab", { name: "Histórico (0)" }));
    expect(within(secao()).getByText(R.ninguem_historico)).toBeTruthy();
    expect(secao().querySelector("table")).toBeNull();
  });

  it("as setas trocam de aba e levam o foco", async () => {
    await abrir();
    await pronto();
    const [retomar, vendas, historico, aberturas] = within(secao()).getAllByRole("tab");
    fireEvent.keyDown(retomar!, { key: "ArrowRight" });
    expect(vendas!.getAttribute("aria-selected")).toBe("true");
    expect(document.activeElement).toBe(vendas);
    fireEvent.keyDown(vendas!, { key: "ArrowLeft" });
    fireEvent.keyDown(retomar!, { key: "ArrowLeft" });
    expect(aberturas!.getAttribute("aria-selected")).toBe("true");
    expect([retomar, vendas, historico, aberturas].map((a) => a!.tabIndex)).toEqual([-1, -1, -1, 0]);
  });

  it("nenhuma célula fica em branco: campo vazio vira 'falta: …'", async () => {
    await abrir();
    await pronto();
    for (const rotulo of [R.grupo_ate_hoje, R.grupo_agendado, R.grupo_sem_data])
      for (const linha of linhas(rotulo)) for (const celula of linha) expect(celula.trim()).not.toBe("");
  });

  it("grupos vazios dizem que não há ninguém; situação concluída aparece no histórico", async () => {
    const d = copia();
    const concluido = { ...d.com_vendas[0]!, relacionamento: 8009, situacao: "concluido" };
    d.retomar = [];
    d.historico = [concluido];
    d.contagens = { ...d.contagens, retomar: 0, retomar_ate_hoje: 0, retomar_agendados: 0, retomar_sem_data: 0, historico: 1 };
    await abrir(d);
    await pronto();
    for (const t of [R.ninguem_ate_hoje, R.ninguem_agendado, R.ninguem_sem_data]) expect(within(secao()).getByText(t)).toBeTruthy();
    fireEvent.click(within(secao()).getByRole("tab", { name: "Histórico (1)" }));
    expect(linhas(R.aba_historico)[0]![0]).toContain(`· ${R.situacao_concluido}`);
  });
});

describe("leitura de Relacionamentos", () => {
  it.each(["PGRST106", "PGRST202"])("função ausente (%s): Relacionamentos diz que não está liberado, e a Fila e o Painel seguem", async (codigo) => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO), structuredClone(FILA_DEMO));
    fonte.lerRelacionamentos = async () => {
      throw new ErroDeLeitura("ausente", codigo);
    };
    render(<Cockpit fonte={fonte} />);
    expect((await within(await screen.findByRole("region", { name: R.titulo })).findByRole("alert")).textContent).toBe(R.nao_liberado);
    expect(await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" })).toBeTruthy();
    expect(await screen.findByRole("heading", { name: "Atividades de 15/12/2026" })).toBeTruthy();
  });

  it("a Fila não liberada não derruba Relacionamentos", async () => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO), null, copia());
    fonte.lerFila = async () => {
      throw new ErroDeLeitura("ausente", "PGRST202");
    };
    render(<Cockpit fonte={fonte} />);
    await pronto();
    expect(screen.getByText(T.fila.nao_liberado)).toBeTruthy();
  });

  it("outro erro mostra o aviso de tentar de novo; sem linha, o aviso de sem resposta", async () => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO), structuredClone(FILA_DEMO));
    fonte.lerRelacionamentos = async () => {
      throw new ErroDeLeitura("permissão", "42501");
    };
    render(<Cockpit fonte={fonte} />);
    expect(await screen.findByText(R.erro)).toBeTruthy();
    cleanup();
    await abrir(null);
    expect(await screen.findByText(R.sem_resposta)).toBeTruthy();
    expect(secao().querySelector("table")).toBeNull();
  });

  it("formato diferente vira o aviso de formato, nunca uma lista pela metade", async () => {
    const d = copia() as unknown as Record<string, any>;
    delete d.retomar[0].historico;
    await abrir(d);
    expect(await screen.findByText(R.formato_invalido)).toBeTruthy();
    expect(secao().querySelector("table")).toBeNull();
  });

  it("lerRelacionamentos recusa versão, dia, contagem, faixa, item e histórico fora do formato", () => {
    expect(lerRelacionamentos(copia()).dia).toBe("2026-12-15");
    for (const estragar of [
      (d: Record<string, any>) => (d.versao = "cockpit_2"),
      (d: Record<string, any>) => (d.dia = "15/12/2026"),
      (d: Record<string, any>) => (d.contagens.retomar = "3"),
      (d: Record<string, any>) => delete d.contagens.historico,
      (d: Record<string, any>) => (d.com_vendas = null),
      (d: Record<string, any>) => (d.retomar[0].relacionamento = "8001"),
      (d: Record<string, any>) => (d.retomar[0].faixa = "atrasado"),
      (d: Record<string, any>) => (d.retomar[0].faixa = null),
      (d: Record<string, any>) => (d.com_vendas[0].faixa = "ate_hoje"),
      (d: Record<string, any>) => (d.retomar[0].retomar_em = "12/12/2026"),
      (d: Record<string, any>) => (d.retomar[0].dias_de_atraso = 1.5),
      (d: Record<string, any>) => (d.retomar[0].email = 0),
      (d: Record<string, any>) => (d.retomar[0].historico[0].resumo = null),
      (d: Record<string, any>) => (d.retomar[0].historico[0].em = "ontem"),
      (d: Record<string, any>) => (d.sem_dado.prometido = 0),
    ]) {
      const d = copia() as unknown as Record<string, any>;
      estragar(d);
      expect(() => lerRelacionamentos(d)).toThrow(RelacionamentosInvalidos);
    }
  });

  it("mesAno escreve o mês da retomada", () => {
    expect(mesAno("2027-01-01")).toBe("01/2027");
  });
});

describe("sem dado além da lista", () => {
  it("campo que a tela não conhece não aparece, mesmo que o JSON traga", async () => {
    const d = copia() as unknown as Record<string, any>;
    d.observacao = SENTINELA;
    d.contagens.pessoas = [SENTINELA];
    d.retomar[0].hubspot_deal_id = SENTINELA;
    d.retomar[0].fonte = SENTINELA;
    d.retomar[0].historico[0].quem = SENTINELA;
    d.com_vendas[0].versao = SENTINELA;
    d.sem_dado.resumo = SENTINELA;
    await abrir(d);
    await pronto();
    for (const aba of within(secao()).getAllByRole("tab")) {
      fireEvent.click(aba);
      expect(document.body.innerHTML).not.toContain(SENTINELA);
    }
  });

  it("controle do teste anterior: a sentinela num campo que a tela mostra aparece", async () => {
    const d = copia();
    d.retomar[0]!.proximo_passo = SENTINELA;
    await abrir(d);
    expect(await screen.findByText(SENTINELA)).toBeTruthy();
  });

  it("texto do banco entra como texto, nunca como HTML; LinkedIn fora de https não vira link", async () => {
    const d = copia();
    d.retomar[0]!.contexto = '<img src=x onerror="alert(1)">';
    d.retomar[0]!.linkedin = "javascript:alert(1)";
    await abrir(d);
    await pronto();
    expect(within(secao()).getByText('Contexto: <img src=x onerror="alert(1)">')).toBeTruthy();
    expect(document.querySelector("img[onerror]")).toBeNull();
    expect(secao().querySelector('a[href^="javascript"]')).toBeNull();
  });
});
