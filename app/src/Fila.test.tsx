import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { Estado } from "./acesso";
import { App } from "./App";
import { Cockpit } from "./cockpit/Cockpit";
import { FilaInvalida, lerFilaDoDia, linkDoEmail, linkDoLinkedin, linkDoTelefone, type FilaDoDia } from "./cockpit/fila";
import { TEXTOS_PADRAO } from "./cockpit/painel";
import { COCKPIT_DEMO, FILA_DEMO } from "./demo/cockpit";
import { LEITURA_DEMO } from "./demo/dados";
import { ErroDeLeitura } from "./fonte";
import { acessoFixo, fonteCom } from "./testes_apoio";

// A Fila de hoje do Cockpit, etapa 2 (MOT-477). Pessoas, empresas e contatos INVENTADOS (src/demo/cockpit.ts).

const membro: Estado = { tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" };
const T = TEXTOS_PADRAO;
const F = T.fila;
const SENTINELA = "SENTINELA-NAO-PODE-SAIR";

beforeEach(() => window.history.replaceState(null, "", "/cockpit"));
afterEach(cleanup);

function copia(): FilaDoDia {
  return structuredClone(FILA_DEMO);
}

async function abrir(fila: unknown = copia(), painel: unknown = structuredClone(COCKPIT_DEMO)) {
  const fonte = fonteCom(LEITURA_DEMO, undefined, [], painel, fila);
  render(<Cockpit fonte={fonte} />);
  await screen.findByRole("heading", { name: T.titulo });
  return fonte;
}

function secaoFila(): HTMLElement {
  return document.querySelector<HTMLElement>('section[aria-labelledby="t-fila"]')!;
}

function linhas(rotulo: string): string[][] {
  const grupo = within(secaoFila()).getByRole("group", { name: rotulo });
  return [...grupo.querySelectorAll("tbody tr")].map((tr) => [...tr.children].map((td) => td.textContent ?? ""));
}

describe("Fila na casca", () => {
  it("/cockpit mostra a Fila de hoje, pedida uma vez para hoje (o padrão da função), sem mudar o pedido do Painel", async () => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO), copia());
    render(<App acesso={acessoFixo(membro)} fonte={fonte} />);
    expect(await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" })).toBeTruthy();
    await screen.findByRole("heading", { name: "Atividades de 15/12/2026" });
    expect(fonte.pedidosFila).toEqual(["fila padrão"]);
    expect(fonte.pedidos).toEqual(["cockpit padrão"]);
  });

  it("trocar o dia do Painel não pede a Fila de novo", async () => {
    const fonte = await abrir();
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    fireEvent.change(screen.getByLabelText(T.dia), { target: { value: "2026-12-10" } });
    await screen.findByRole("heading", { name: T.titulo });
    expect(fonte.pedidos).toEqual(["cockpit padrão", "cockpit 2026-12-10"]);
    expect(fonte.pedidosFila).toEqual(["fila padrão"]);
  });
});

describe("o que a Fila mostra", () => {
  it("contagens, a linha das ativas sem data e a das tarefas do HubSpot", async () => {
    await abrir();
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    const s = secaoFila();
    expect(s.querySelector(".cifras")!.textContent).toBe("2 vencem hoje2 atrasadas1 parada há mais de 30 dias12 inscrições ativas");
    expect([...s.querySelectorAll(".linha-sem-dado")].map((p) => p.textContent)).toEqual([
      "falta: data do próximo toque: 2 inscrições ativas sem nenhum toque enviado",
      "Fora da lista: 4 inscrições ativas já passaram do último toque da cadência",
      "Tarefas do HubSpot: falta: HubSpot",
    ]);
  });

  it("vence hoje e atrasadas em listas separadas, na ordem da função, com pessoa, empresa, contato, toque, data e resposta", async () => {
    await abrir();
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    expect(linhas(F.lista_hoje)).toEqual([
      [
        "Pessoa Exemplo UmCargo de exemplo",
        "Empresa Exemplo Alfa",
        "pessoa.um@exemplo.test+55 11 0000-0001LinkedIn",
        "exemplo_alfa · cad. 10 · toque 3Telefone",
        "15/12/2026",
        "respondeuúltimo toque em 12/12/2026",
      ],
      [
        "Pessoa Exemplo Doisfalta: cargo",
        "Empresa Exemplo Beta",
        "falta: e-mailfalta: telefoneLinkedIn",
        "exemplo_alfa · cad. 10 · toque 1sem canal",
        "15/12/2026",
        "sem respostanenhum toque enviado",
      ],
    ]);
    expect(linhas(F.lista_atrasadas)).toEqual([
      [
        "Pessoa Exemplo TrêsOutro cargo de exemplo",
        "falta: empresa",
        "pessoa.tres@exemplo.testfalta: telefonefalta: LinkedIn",
        "exemplo_beta · cad. 102 · toque 2LinkedIn",
        "14/12/20261 dia de atraso",
        "respondeuúltimo toque em 09/12/2026",
      ],
      [
        "falta: nomefalta: cargo",
        "Empresa Exemplo Gama",
        "falta: e-mail+55 11 0000-0004LinkedIn",
        "exemplo_beta · cad. 102 · toque 2WhatsApp",
        "10/12/20265 dias de atraso",
        "sem respostaúltimo toque em 08/12/2026",
      ],
    ]);
  });

  it("nenhuma célula da Fila fica em branco: campo vazio vira 'falta: …'", async () => {
    await abrir();
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    for (const rotulo of [F.lista_hoje, F.lista_atrasadas])
      for (const linha of linhas(rotulo)) for (const celula of linha) expect(celula.trim()).not.toBe("");
  });

  it("toque sem número usa o texto sem_passo, e canal em branco vira 'sem canal' (MOT-499)", async () => {
    const f = copia();
    f.vence_hoje[0]!.passo = null;
    f.vence_hoje[1]!.canal = "   ";
    await abrir(f);
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    const [um, dois] = linhas(F.lista_hoje);
    expect(um![3]).toBe("exemplo_alfa · cad. 10 · toque sem númeroTelefone");
    expect(um![3]).not.toContain("?");
    expect(dois![3]).toBe("exemplo_alfa · cad. 10 · toque 1sem canal");
  });

  it("listas vazias dizem que não há ninguém, e zero não some", async () => {
    const f = copia();
    f.vence_hoje = [];
    f.atrasadas = [];
    f.contagens = { ativas: 3, vence_hoje: 0, atrasadas: 0, sem_data: 1, depois_do_dia: 2 };
    await abrir(f);
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    const s = secaoFila();
    expect(within(s).getByText(F.ninguem_hoje)).toBeTruthy();
    expect(within(s).getByText(F.nenhuma_atrasada)).toBeTruthy();
    expect(s.querySelector(".cifras")!.textContent).toBe("0 vencem hoje0 atrasadas0 paradas há mais de 30 dias3 inscrições ativas");
    expect(s.querySelector("details")).toBeNull();
  });

  it("singular nas duas linhas de quem está sem data", async () => {
    const f = copia();
    f.sem_data_por_motivo = { nenhum_toque: 1, cadencia_terminada: 1 };
    await abrir(f);
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    expect(secaoFila().textContent).toContain("falta: data do próximo toque: 1 inscrição ativa sem nenhum toque enviado");
    expect(secaoFila().textContent).toContain("Fora da lista: 1 inscrição ativa já passou do último toque da cadência");
    expect(secaoFila().textContent).toContain("5 dias úteis depois do último toque enviado");
    expect(secaoFila().textContent).not.toContain("aba de cadência");
  });

  it.each([
    [7, "falta: data do próximo toque: 7 inscrições ativas sem data"],
    [1, "falta: data do próximo toque: 1 inscrição ativa sem data"],
  ])("sem a cockpit_6 no banco, o JSON antigo segue valendo, com a linha antiga (%i)", async (n, texto) => {
    const f = copia();
    delete f.sem_data_por_motivo;
    f.contagens.sem_data = n;
    await abrir(f);
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    expect([...secaoFila().querySelectorAll(".linha-sem-dado")].map((p) => p.textContent)).toEqual([
      texto,
      "Tarefas do HubSpot: falta: HubSpot",
    ]);
    expect(secaoFila().textContent).toContain("pela data anotada na aba de cadência da Central.");
    expect(secaoFila().textContent).not.toContain("5 dias úteis");
  });

  it("vencida há mais de 30 dias sai das atrasadas e fica numa lista fechada, com a contagem (MOT-478)", async () => {
    const f = copia();
    f.atrasadas[0]!.dias_de_atraso = 31;
    f.atrasadas[1]!.dias_de_atraso = 30;
    await abrir(f);
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    const s = secaoFila();
    expect(s.querySelector(".cifras")!.textContent).toBe(
      "2 vencem hoje1 atrasada2 paradas há mais de 30 dias12 inscrições ativas",
    );
    expect(linhas(F.lista_atrasadas).map((l) => l[4])).toEqual(["10/12/202630 dias de atraso"]);
    const fechada = s.querySelector("details")!;
    expect(fechada.open).toBe(false);
    expect(fechada.querySelector("summary")!.textContent).toBe("Paradas há mais de 30 dias (2)");
    fechada.open = true;
    expect(linhas(F.lista_paradas).map((l) => l[4])).toEqual(["14/12/202631 dias de atraso", "09/11/202636 dias de atraso"]);
  });
});

describe("contato vira link só quando é seguro", () => {
  it("e-mail em mailto, telefone em tel, LinkedIn em https numa aba nova", async () => {
    await abrir();
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    const s = secaoFila();
    expect(within(s).getByRole("link", { name: "pessoa.um@exemplo.test" }).getAttribute("href")).toBe("mailto:pessoa.um@exemplo.test");
    expect(within(s).getByRole("link", { name: "+55 11 0000-0001" }).getAttribute("href")).toBe("tel:+551100000001");
    const perfil = within(s).getAllByRole("link", { name: "LinkedIn" })[0]!;
    expect(perfil.getAttribute("href")).toBe("https://www.linkedin.com/in/perfil-de-exemplo-0001");
    expect(perfil.getAttribute("target")).toBe("_blank");
    expect(perfil.getAttribute("rel")).toBe("noopener noreferrer");
  });

  it("javascript:, http e outro site no LinkedIn aparecem como texto, nunca como link", async () => {
    const f = copia();
    f.vence_hoje[0]!.linkedin = "javascript:alert(1)";
    f.vence_hoje[1]!.linkedin = "http://www.linkedin.com/in/perfil-de-exemplo-0002";
    f.atrasadas[1]!.linkedin = "https://linkedin.com.exemplo.test/in/x";
    await abrir(f);
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    const s = secaoFila();
    expect(within(s).queryAllByRole("link", { name: "LinkedIn" })).toHaveLength(0);
    expect(within(s).getByText("javascript:alert(1)").tagName).toBe("SPAN");
    expect(s.querySelector('a[href^="javascript"]')).toBeNull();
  });

  it("as regras dos links", () => {
    expect(linkDoLinkedin("https://br.linkedin.com/in/x")).toBe("https://br.linkedin.com/in/x");
    expect(linkDoLinkedin("https://evil-linkedin.com/in/x")).toBeNull();
    expect(linkDoLinkedin("não é url")).toBeNull();
    expect(linkDoEmail("a@b.test")).toBe("mailto:a@b.test");
    expect(linkDoEmail("a b@c.test")).toBeNull();
    expect(linkDoEmail("a@b.test?bcc=x@y.test")).toBeNull();
    expect(linkDoEmail("a@b.test?bcc=x")).toBeNull();
    // MOT-499: mais de um destinatário e escape codificado também não viram link
    expect(linkDoEmail("a@b.test,c@d.test")).toBeNull();
    expect(linkDoEmail("a@b.test;c@d.test")).toBeNull();
    expect(linkDoEmail("a@b.test%2Cc@d.test")).toBeNull();
    expect(linkDoEmail("a%40b@c.test")).toBeNull();
    expect(linkDoEmail("a@b.test%3Fcc=x@y.test")).toBeNull();
    expect(linkDoTelefone("(11) 0000-0001")).toBe("tel:1100000001");
    expect(linkDoTelefone("ramal 12")).toBeNull();
  });
});

describe("leitura da Fila", () => {
  it.each(["PGRST106", "PGRST202"])("função ausente (%s): a Fila diz que não está liberada, e o Painel segue", async (codigo) => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO));
    fonte.lerFila = async () => {
      throw new ErroDeLeitura("ausente", codigo);
    };
    render(<Cockpit fonte={fonte} />);
    expect((await within(await screen.findByRole("region", { name: F.titulo_curto })).findByRole("alert")).textContent).toBe(
      F.nao_liberado,
    );
    expect(await screen.findByRole("heading", { name: "Atividades de 15/12/2026" })).toBeTruthy();
  });

  it("o Painel não liberado não derruba a Fila", async () => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, [], null, copia());
    fonte.lerCockpit = async () => {
      throw new ErroDeLeitura("ausente", "PGRST202");
    };
    render(<Cockpit fonte={fonte} />);
    expect(await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" })).toBeTruthy();
    expect(screen.getByText(T.nao_liberado)).toBeTruthy();
  });

  it("outro erro mostra o aviso de tentar de novo; sem linha, o aviso de sem resposta", async () => {
    const fonte = fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO));
    fonte.lerFila = async () => {
      throw new ErroDeLeitura("permissão", "42501");
    };
    render(<Cockpit fonte={fonte} />);
    expect(await screen.findByText(F.erro)).toBeTruthy();
    cleanup();
    await abrir(null);
    expect(await screen.findByText(F.sem_resposta)).toBeTruthy();
    expect(secaoFila().querySelector("table")).toBeNull();
  });

  it("formato diferente vira o aviso de formato, nunca uma lista pela metade", async () => {
    const f = copia() as unknown as Record<string, any>;
    delete f.vence_hoje[0].respondeu;
    await abrir(f);
    expect(await screen.findByText(F.formato_invalido)).toBeTruthy();
    expect(secaoFila().querySelector("table")).toBeNull();
  });

  it("lerFilaDoDia recusa versão, dia, contagem e item fora do formato", () => {
    expect(lerFilaDoDia(copia()).dia).toBe("2026-12-15");
    for (const estragar of [
      (f: Record<string, any>) => (f.versao = "cockpit_1"),
      (f: Record<string, any>) => (f.dia = "15/12/2026"),
      (f: Record<string, any>) => (f.contagens.sem_data = "7"),
      (f: Record<string, any>) => delete f.contagens.depois_do_dia,
      (f: Record<string, any>) => (f.sem_data_por_motivo = null),
      (f: Record<string, any>) => (f.sem_data_por_motivo.nenhum_toque = "2"),
      (f: Record<string, any>) => delete f.sem_data_por_motivo.cadencia_terminada,
      (f: Record<string, any>) => (f.atrasadas = null),
      (f: Record<string, any>) => (f.vence_hoje[0].inscricao = "9001"),
      (f: Record<string, any>) => (f.vence_hoje[0].vence_em = null),
      (f: Record<string, any>) => (f.vence_hoje[0].respondeu = "sim"),
      (f: Record<string, any>) => (f.vence_hoje[0].email = 0),
      (f: Record<string, any>) => (f.atrasadas[0].dias_de_atraso = 1.5),
      (f: Record<string, any>) => (f.sem_dado.data_do_proximo_toque = 0),
    ]) {
      const f = copia() as unknown as Record<string, any>;
      estragar(f);
      expect(() => lerFilaDoDia(f)).toThrow(FilaInvalida);
    }
  });
});

describe("sem dado além da lista", () => {
  it("campo que a tela não conhece não aparece, mesmo que o JSON traga", async () => {
    const f = copia() as unknown as Record<string, any>;
    f.observacao = SENTINELA;
    f.contagens.pessoas = [SENTINELA];
    f.vence_hoje[0].chave = SENTINELA;
    f.vence_hoje[0].hubspot_id = SENTINELA;
    f.atrasadas[0].email_pessoal = SENTINELA;
    f.sem_dado.resumo = SENTINELA;
    await abrir(f);
    await screen.findByRole("heading", { name: "Fila de hoje · 15/12/2026" });
    expect(document.body.innerHTML).not.toContain(SENTINELA);
  });

  it("controle do teste anterior: a sentinela num campo que a tela mostra aparece", async () => {
    const f = copia();
    f.atrasadas[0]!.empresa = SENTINELA;
    await abrir(f);
    expect(await screen.findByText(SENTINELA)).toBeTruthy();
  });

  it("texto do banco entra como texto, nunca como HTML", async () => {
    const f = copia();
    f.vence_hoje[0]!.nome = '<img src=x onerror="alert(1)">';
    await abrir(f);
    expect(await screen.findByText('<img src=x onerror="alert(1)">')).toBeTruthy();
    expect(document.querySelector("img[onerror]")).toBeNull();
  });
});
