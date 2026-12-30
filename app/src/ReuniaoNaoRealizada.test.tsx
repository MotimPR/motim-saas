import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { Cockpit } from "./cockpit/Cockpit";
import { conferirReuniao, reuniaoParaMarcar, type DadosDaReuniao } from "./cockpit/edicao";
import { lerFilaDoDia, type FilaDoDia } from "./cockpit/fila";
import { TEXTOS_PADRAO } from "./cockpit/painel";
import { lerRelacionamentos, type ItemDeRelacionamento } from "./cockpit/relacionamentos";
import { COCKPIT_DEMO, FILA_DEMO, RELACIONAMENTOS_DEMO, TAXAS_DEMO } from "./demo/cockpit";
import { LEITURA_DEMO } from "./demo/dados";
import { relacionamentosEmMemoria } from "./demo/relacionamentos";
import { ErroDeGravacao, ErroDeLeitura } from "./fonte";
import { hojeEmSaoPaulo } from "./links/lancamento";
import { fonteCom } from "./testes_apoio";

// A reunião que não aconteceu (MOT-569): marcar em Relacionamentos, com o próximo passo e o dia, e ver a pessoa na Fila.
// Pessoas e empresas INVENTADAS (src/demo/cockpit.ts).

const R = TEXTOS_PADRAO.relacionamentos;
const E = R.edicao;
const N = R.reuniao_nao;
const F = TEXTOS_PADRAO.fila;
const OITO = "Pessoa Exemplo Oito";
const amanha = () => new Date(Date.parse(hojeEmSaoPaulo()) + 86_400_000).toISOString().slice(0, 10);
const brasileiro = (dia: string) => dia.split("-").reverse().join("/");

beforeEach(() => window.history.replaceState(null, "", "/cockpit"));
afterEach(cleanup);

type FonteDeTeste = ReturnType<typeof fonteCom>;
async function abrir(mudar: (f: FonteDeTeste) => void = () => {}) {
  const fonte = fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO), structuredClone(FILA_DEMO));
  const memoria = relacionamentosEmMemoria();
  Object.assign(fonte, memoria);
  fonte.lerTaxas = async (dia) => (fonte.pedidosTaxas.push(`taxas ${dia ?? "padrão"}`), structuredClone(TAXAS_DEMO));
  mudar(fonte);
  render(<Cockpit fonte={fonte} />);
  await within(await screen.findByRole("region", { name: R.titulo })).findByRole("tablist");
  return { fonte, memoria };
}
const bloco = (id: string) => within(document.querySelector<HTMLElement>(`section[aria-labelledby="${id}"]`)!);
const secao = () => bloco("t-relacionamentos");
const botao = (nome: string) => secao().getByRole<HTMLButtonElement>("button", { name: nome });
const escrever = (rotulo: string, valor: string) => fireEvent.change(secao().getByLabelText(rotulo), { target: { value: valor } });
const aba = (nome: RegExp) => fireEvent.click(secao().getByRole("tab", { name: nome }));
const doOito = `Reunião não realizada com ${OITO}`;
const preencherTudo = () => {
  escrever(N.motivo, "nao_compareceu");
  escrever(E.dia, amanha());
  escrever(E.proximo_passo, "  Ligar para remarcar.  ");
};

describe("marcar a reunião que não aconteceu", () => {
  it("o formulário abre vazio, com o foco nele, mostra o próximo passo que vai trocar, e cancelar devolve o foco", async () => {
    await abrir();
    aba(/Com Vendas/);
    fireEvent.click(botao(doOito));
    expect(document.activeElement?.textContent).toBe(`Reunião não realizada: ${OITO}`);
    expect([N.motivo, E.dia, E.proximo_passo].map((r) => secao().getByLabelText<HTMLInputElement>(r).value)).toEqual(["", "", ""]);
    expect(secao().getByLabelText(E.proximo_passo).getAttribute("aria-describedby")).toBeTruthy();
    expect(secao().getByText("Troca o de agora: Vendas manda a proposta de exemplo.")).toBeTruthy();
    expect(botao(`Editar ${OITO}`).disabled).toBe(true);
    fireEvent.click(botao(E.cancelar));
    expect(secao().queryByRole("form")).toBeNull();
    expect(document.activeElement).toBe(botao(doOito));
  });

  it("sem os três campos, cada um diz o que falta, e nada é gravado; ontem não vale", async () => {
    let foi = 0;
    await abrir((f) => (f.marcarReuniaoNaoRealizada = async () => (foi++, true)));
    aba(/Com Vendas/);
    fireEvent.click(botao(doOito));
    fireEvent.click(botao(E.gravar));
    for (const p of [E.problemas.motivo_reuniao, E.problemas.passo, E.problemas.dia_retomada]) expect(secao().getByText(p)).toBeTruthy();
    escrever(N.motivo, "cancelada");
    escrever(E.proximo_passo, "Passo");
    escrever(E.dia, "2026-12-01");
    fireEvent.click(botao(E.gravar));
    expect(secao().getByText(E.problemas.dia_retomada)).toBeTruthy();
    expect(secao().queryByText(E.problemas.passo)).toBeNull();
    expect(foi).toBe(0);
  });

  // a reunião de Oito em outro dia, ou sem data
  const comReuniaoEm = (dia: string | null, gravados: string[] = []) => (f: FonteDeTeste) => {
    f.lerRelacionamentos = async () => {
      const d = structuredClone(RELACIONAMENTOS_DEMO);
      d.com_vendas[0]!.reuniao_em = dia;
      return d;
    };
    f.marcarReuniaoNaoRealizada = async (_id, _versao, dados) => (gravados.push(dados.motivo), true);
  };

  it("numa reunião que ainda não aconteceu, \"não compareceu\" é recusado no campo e nada é gravado; \"cancelada\" grava", async () => {
    const gravados: string[] = [];
    await abrir(comReuniaoEm(amanha(), gravados));
    aba(/Com Vendas/);
    fireEvent.click(botao(doOito));
    expect(secao().getByText(`Dia da reunião: ${brasileiro(amanha())}.`)).toBeTruthy();
    preencherTudo();
    fireEvent.click(botao(E.gravar));
    const motivo = secao().getByLabelText(N.motivo);
    const problema = secao().getByText(E.problemas.reuniao_futura);
    expect(motivo.getAttribute("aria-invalid")).toBe("true");
    expect(motivo.getAttribute("aria-describedby")).toContain(problema.id);
    expect(gravados).toEqual([]);
    escrever(N.motivo, "cancelada");
    fireEvent.click(botao(E.gravar));
    await secao().findByText(/^Gravado:/);
    expect(gravados).toEqual(["cancelada"]);
  });

  it.each([
    ["de hoje", () => hojeEmSaoPaulo(), () => `Dia da reunião: ${brasileiro(hojeEmSaoPaulo())}.`],
    ["sem data", () => null, () => N.reuniao_sem_data],
  ])("na reunião %s, \"não compareceu\" grava", async (_, dia, texto) => {
    const gravados: string[] = [];
    await abrir(comReuniaoEm(dia(), gravados));
    aba(/Com Vendas/);
    fireEvent.click(botao(doOito));
    expect(secao().getByText(texto())).toBeTruthy();
    preencherTudo();
    fireEvent.click(botao(E.gravar));
    await secao().findByText(/^Gravado:/);
    expect(gravados).toEqual(["nao_compareceu"]);
  });

  it("a gravação entrou e a resposta se perdeu: a segunda tentativa dá conflito, e recarregar relê a lista, a Fila, o Painel e as taxas", async () => {
    let perdeu = false;
    const { fonte } = await abrir((f) => {
      const marcar = f.marcarReuniaoNaoRealizada;
      f.marcarReuniaoNaoRealizada = async (id, versao, dados) => {
        const voltou = await marcar(id, versao, dados);
        if (!perdeu) {
          perdeu = true;
          throw new ErroDeGravacao("a rede caiu");
        }
        return voltou;
      };
    });
    const pedidos = () => [fonte.pedidosFila.length, fonte.pedidos.filter((p) => p.startsWith("cockpit")).length, fonte.pedidosTaxas.length];
    const antes = pedidos();
    aba(/Com Vendas/);
    fireEvent.click(botao(doOito));
    preencherTudo();
    fireEvent.click(botao(E.gravar));
    expect((await secao().findByRole("alert")).textContent).toBe(E.erros.outro);
    fireEvent.click(botao(E.gravar));
    await waitFor(() => expect(secao().getByRole("alert").textContent).toBe(E.erros.conflito));
    expect(pedidos()).toEqual(antes);
    fireEvent.click(botao(E.recarregar));
    await secao().findByText(R.ninguem_com_vendas);
    await waitFor(() => expect(pedidos()).toEqual(antes.map((n) => n + 1)));
    expect(secao().queryByRole("form")).toBeNull();
    expect(secao().queryByText(/^Gravado:/)).toBeNull();
  });

  it("grava o que a tela leu e o que foi escrito, avisa, muda a aba, e relê a Fila, o Painel e as taxas", async () => {
    let gravado: unknown;
    const { fonte } = await abrir((f) => {
      const marcar = f.marcarReuniaoNaoRealizada;
      f.marcarReuniaoNaoRealizada = (id, versao, dados) => ((gravado = [id, versao, dados]), marcar(id, versao, dados));
    });
    const antes = [fonte.pedidosFila.length, fonte.pedidos.filter((p) => p.startsWith("cockpit")).length, fonte.pedidosTaxas.length];
    aba(/Com Vendas/);
    fireEvent.click(botao(doOito));
    preencherTudo();
    fireEvent.click(botao(E.gravar));
    const aviso = await secao().findByText(`Gravado: ${OITO} volta à Fila em ${brasileiro(amanha())}, ou no dia útil seguinte.`);
    await waitFor(() => expect(document.activeElement).toBe(aviso));
    expect(gravado).toEqual([8004, 0, { reuniao: 6004, situacao_lida: "realizada", motivo: "nao_compareceu", proximo_passo: "Ligar para remarcar.", retomar_em: amanha() }]);
    await secao().findByText(R.ninguem_com_vendas);
    aba(/Retomar contato/);
    const linha = secao().getByText(OITO, { selector: "strong" }).closest("tr")!.textContent!;
    expect(linha).toContain("Reunião sem comparecimento em 09/12/2026");
    expect(linha).not.toContain("segundo a Central");
    expect(linha).toContain("Ligar para remarcar.");
    // já marcada: não há o que marcar de novo
    expect(secao().queryByRole("button", { name: doOito })).toBeNull();
    expect([fonte.pedidosFila.length, fonte.pedidos.filter((p) => p.startsWith("cockpit")).length, fonte.pedidosTaxas.length]).toEqual(antes.map((n) => n + 1));
  });

  it("enquanto os números novos não chegam, os de antes ficam na tela; se a leitura falhar, a Fila mostra o erro", async () => {
    let soltar: (() => void) | undefined;
    let soltarTaxas: (() => void) | undefined;
    const { fonte } = await abrir();
    const taxas = () => bloco("t-taxas").queryByText(TEXTOS_PADRAO.taxas.carregando);
    await waitFor(() => expect(taxas()).toBeNull());
    aba(/Com Vendas/);
    fireEvent.click(botao(doOito));
    preencherTudo();
    fonte.lerCockpit = () => new Promise((ok) => (soltar = () => ok(structuredClone(COCKPIT_DEMO))));
    fonte.lerTaxas = () => new Promise((ok) => (soltarTaxas = () => ok(structuredClone(TAXAS_DEMO))));
    fonte.lerFila = async () => {
      throw new ErroDeLeitura("caiu");
    };
    fireEvent.click(botao(E.gravar));
    // só depois de as duas releituras começarem: o texto do formulário também fala em voltar à Fila
    await waitFor(() => expect([typeof soltar, typeof soltarTaxas]).toEqual(["function", "function"]));
    expect(screen.getByRole("heading", { name: TEXTOS_PADRAO.estado.titulo })).toBeTruthy();
    expect(screen.queryByText(TEXTOS_PADRAO.carregando)).toBeNull();
    expect(taxas()).toBeNull();
    expect((await bloco("t-fila").findByRole("alert")).textContent).toBe(F.erro);
    await act(async () => (soltar!(), soltarTaxas!()));
  });

  it("quando o banco só marcou a reunião, a tela diz que o próximo passo não foi gravado, sem dizer por quê", async () => {
    await abrir((f) => (f.marcarReuniaoNaoRealizada = async () => false));
    aba(/Com Vendas/);
    fireEvent.click(botao(doOito));
    preencherTudo();
    fireEvent.click(botao(E.gravar));
    const aviso = await secao().findByText(/O próximo passo não foi gravado/);
    expect(aviso.textContent).toBe(N.gravada_sem_passo.replace("{nome}", OITO));
    expect(aviso.textContent).not.toMatch(/bloque|LGPD|opt|não quer/i);
  });

  it.each([
    ["PT409", E.erros.conflito, true],
    ["P0002", N.indisponivel, true],
    ["22023", E.erros.recusado, false],
    ["42501", E.erros.sem_permissao, false],
    ["PGRST202", E.erros.nao_liberado, false],
    ["PGRST301", E.erros.sem_login, false],
    [undefined, E.erros.outro, false],
  ])("a recusa %s fica no formulário com a frase da tela, e o texto escrito não se perde", async (codigo, frase, recarrega) => {
    const { fonte } = await abrir((f) => {
      f.marcarReuniaoNaoRealizada = async () => {
        throw new ErroDeGravacao("SEGREDO do banco", codigo);
      };
    });
    const antes = fonte.pedidosFila.length;
    aba(/Com Vendas/);
    fireEvent.click(botao(doOito));
    preencherTudo();
    fireEvent.click(botao(E.gravar));
    const erro = await secao().findByRole("alert");
    expect(erro.textContent).toBe(frase);
    expect(secao().getByLabelText<HTMLTextAreaElement>(E.proximo_passo).value).toContain("Ligar para remarcar.");
    expect(!!secao().queryByRole("button", { name: E.recarregar })).toBe(recarrega);
    expect(fonte.pedidosFila.length).toBe(antes);
  });

  it("sem a migração (item sem o id da reunião) ou sem reunião a marcar, o botão não aparece", async () => {
    await abrir((f) => {
      f.lerRelacionamentos = async () => {
        const d = structuredClone(RELACIONAMENTOS_DEMO);
        delete d.com_vendas[0]!.reuniao;
        return d;
      };
    });
    expect(botao("Reunião não realizada com Pessoa Exemplo Cinco")).toBeTruthy();
    expect(secao().queryByRole("button", { name: "Reunião não realizada com Pessoa Exemplo Seis" })).toBeNull();
    aba(/Com Vendas/);
    expect(botao(`Editar ${OITO}`)).toBeTruthy();
    expect(secao().queryByRole("button", { name: doOito })).toBeNull();
  });
});

describe("a pessoa na Fila de hoje", () => {
  const comVolta = (mais: Partial<FilaDoDia["vence_hoje"][number]>): FilaDoDia => {
    const f = structuredClone(FILA_DEMO);
    Object.assign(f.vence_hoje[0]!, { passo: null, reuniao_nao_realizada: "nao_compareceu", proximo_passo: "Ligar para remarcar." }, mais);
    return f;
  };
  const linhaDaFila = async (f: FilaDoDia) => {
    await abrir((x) => (x.lerFila = async () => f));
    return (await bloco("t-fila").findByText("Pessoa Exemplo Um", { selector: "strong" })).closest("tr")!.textContent!;
  };

  it("mostra que a reunião não aconteceu e o próximo passo, no lugar do toque", async () => {
    const linha = await linhaDaFila(comVolta({}));
    expect(linha).toContain("não compareceu à reunião");
    expect(linha).toContain("Próximo passo: Ligar para remarcar.");
    expect(linha).not.toContain(F.sem_passo);
    expect(bloco("t-fila").getByText(F.explica_reuniao)).toBeTruthy();
  });

  it("cancelada e sem próximo passo: diz cancelada e o que falta", async () => {
    const linha = await linhaDaFila(comVolta({ reuniao_nao_realizada: "cancelada", proximo_passo: null }));
    expect(linha).toContain("reunião cancelada");
    expect(linha).toContain(R.falta_proximo_passo);
  });

  it("sem ninguém nessa situação, a Fila é a de antes", async () => {
    const linha = await linhaDaFila(structuredClone(FILA_DEMO));
    expect(linha).toContain("toque 3");
    expect(bloco("t-fila").queryByText(F.explica_reuniao)).toBeNull();
    expect(linha).not.toContain("Próximo passo");
  });

  it("na demonstração, quem é marcado para hoje aparece na Fila; para amanhã, não", async () => {
    const { fonteDemo } = await import("./demo/demo");
    const passo = (dia: string, versao: number, id: number, reuniao: number, lida: string): [number, number, DadosDaReuniao] => [
      id, versao, { reuniao, situacao_lida: lida, motivo: "cancelada", proximo_passo: "Passo", retomar_em: dia },
    ];
    await fonteDemo.marcarReuniaoNaoRealizada(...passo(amanha(), 0, 8001, 6001, "marcada"));
    await fonteDemo.marcarReuniaoNaoRealizada(...passo(hojeEmSaoPaulo(), 0, 8004, 6004, "realizada"));
    const f = lerFilaDoDia(await fonteDemo.lerFila(null));
    expect(f.vence_hoje.map((x) => x.nome)).toEqual([OITO, ...FILA_DEMO.vence_hoje.map((x) => x.nome)]);
    expect(f.contagens.vence_hoje).toBe(FILA_DEMO.contagens.vence_hoje + 1);
    await expect(fonteDemo.marcarReuniaoNaoRealizada(...passo(amanha(), 0, 8004, 6004, "realizada"))).rejects.toMatchObject({ codigo: "PT409" });
  });
});

describe("as regras da tela", () => {
  const item = (mais: Partial<ItemDeRelacionamento>): ItemDeRelacionamento => ({ ...structuredClone(RELACIONAMENTOS_DEMO.com_vendas[0]!), ...mais });

  it("reuniaoParaMarcar: só as três situações, com id e versão", () => {
    for (const s of ["em_agendamento", "marcada", "realizada"]) expect(reuniaoParaMarcar(item({ reuniao_situacao: s }))).toEqual({ reuniao: 6004, situacao_lida: s });
    for (const s of ["nao_compareceu", "cancelada", "outra", null]) expect(reuniaoParaMarcar(item({ reuniao_situacao: s }))).toBeNull();
    for (const x of [{ reuniao: null }, { reuniao: undefined }, { versao_do_registro: undefined }]) expect(reuniaoParaMarcar(item(x))).toBeNull();
  });

  it("conferirReuniao: hoje vale, ontem não; dia que não existe, texto longo e em branco são recusados", () => {
    const r: DadosDaReuniao = { reuniao: 1, situacao_lida: "marcada", motivo: "cancelada", proximo_passo: " x ", retomar_em: "2026-12-26" };
    expect(conferirReuniao(r, "2026-12-26", null)).toEqual({ ok: true, dados: { ...r, proximo_passo: "x" } });
    expect(conferirReuniao({ ...r, proximo_passo: "x".repeat(2000), retomar_em: "2099-12-31" }, "2026-12-26", null).ok).toBe(true);
    const problemas = (x: Partial<DadosDaReuniao>, reuniaoEm: string | null = null) => {
      const c = conferirReuniao({ ...r, ...x }, "2026-12-26", reuniaoEm);
      return c.ok ? {} : c.problemas;
    };
    for (const dia of ["", "2026-12-25", "2027-02-30", "2100-01-01", "amanhã"]) expect(problemas({ retomar_em: dia })).toEqual({ retomar_em: "dia_retomada" });
    expect(problemas({ motivo: "", proximo_passo: " \n " })).toEqual({ motivo: "motivo_reuniao", proximo_passo: "passo" });
    expect(problemas({ proximo_passo: "x".repeat(2001) })).toEqual({ proximo_passo: "longo" });
    // quem não apareceu: só na reunião de hoje, de antes ou sem data; a cancelada, em qualquer dia
    for (const dia of ["2026-12-27", "2027-01-05"]) {
      expect(problemas({ motivo: "nao_compareceu" }, dia)).toEqual({ motivo: "reuniao_futura" });
      expect(problemas({ motivo: "cancelada" }, dia)).toEqual({});
      expect(problemas({ motivo: "" }, dia)).toEqual({ motivo: "motivo_reuniao" });
    }
    for (const dia of ["2026-12-26", "2026-12-25", null]) expect(problemas({ motivo: "nao_compareceu" }, dia)).toEqual({});
  });

  it("os campos novos fora do formato derrubam a leitura; ausentes, passam", () => {
    const f = structuredClone(FILA_DEMO) as unknown as { vence_hoje: Record<string, unknown>[] };
    expect(() => lerFilaDoDia(f)).not.toThrow();
    for (const mais of [{ reuniao_nao_realizada: null }, { reuniao_nao_realizada: 1 }, { proximo_passo: 1 }]) {
      const ruim = structuredClone(f);
      Object.assign(ruim.vence_hoje[0]!, mais);
      expect(() => lerFilaDoDia(ruim)).toThrow();
    }
    for (const reuniao of ["6001", 1.5, {}]) {
      const ruim = structuredClone(RELACIONAMENTOS_DEMO) as unknown as { retomar: Record<string, unknown>[] };
      ruim.retomar[0]!.reuniao = reuniao;
      expect(() => lerRelacionamentos(ruim)).toThrow();
    }
  });
});
