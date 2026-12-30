import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { Cockpit } from "./cockpit/Cockpit";
import { conferirConversa, conferirEdicao, erroDaEdicao, rascunhoDoItem, type DadosDaConversa, type DadosDoRelacionamento } from "./cockpit/edicao";
import { TEXTOS_PADRAO } from "./cockpit/painel";
import { lerRelacionamentos } from "./cockpit/relacionamentos";
import { COCKPIT_DEMO, FILA_DEMO, RELACIONAMENTOS_DEMO } from "./demo/cockpit";
import { LEITURA_DEMO } from "./demo/dados";
import { relacionamentosEmMemoria } from "./demo/relacionamentos";
import { ErroDeGravacao, ErroDeLeitura } from "./fonte";
import { hojeEmSaoPaulo } from "./links/lancamento";
import { fonteCom } from "./testes_apoio";

// Escrever nos Relacionamentos (MOT-510). Pessoas e empresas INVENTADAS (src/demo/cockpit.ts).

const R = TEXTOS_PADRAO.relacionamentos;
const E = R.edicao;
const CINCO = "Pessoa Exemplo Cinco";

beforeEach(() => window.history.replaceState(null, "", "/cockpit"));
afterEach(cleanup);

// A tela com a fonte em memória da demonstração, que imita a versão, as abas e as faixas do banco.
async function abrir(mudar: (f: ReturnType<typeof fonteCom>) => void = () => {}) {
  const fonte = fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO), structuredClone(FILA_DEMO));
  Object.assign(fonte, relacionamentosEmMemoria());
  mudar(fonte);
  render(<Cockpit fonte={fonte} />);
  await within(await screen.findByRole("region", { name: R.titulo })).findByRole("tablist");
  return fonte;
}
const secao = () => within(document.querySelector<HTMLElement>('section[aria-labelledby="t-relacionamentos"]')!);
const botao = (nome: string) => secao().getByRole<HTMLButtonElement>("button", { name: nome });
const escrever = (rotulo: string, valor: string) => fireEvent.change(secao().getByLabelText(rotulo), { target: { value: valor } });
const valor = (rotulo: string) => secao().getByLabelText<HTMLInputElement>(rotulo).value;
const linha = (nome: string) => secao().getByText(nome, { selector: "strong" }).closest("tr")!.textContent!;

describe("editar um relacionamento", () => {
  it("o formulário abre com o que está gravado, com o foco nele, e os outros botões esperam", async () => {
    await abrir();
    fireEvent.click(botao(`Editar ${CINCO}`));
    expect([E.situacao, E.proximo_passo, E.prometido, E.dono, E.retomada, E.dia].map(valor)).toEqual([
      "retomar", "Mandar o material de exemplo.", "Material de exemplo até sexta.", "Pessoa do time", "dia", "2026-12-12",
    ]);
    expect(document.activeElement?.textContent).toBe(`Editar: ${CINCO}`);
    expect(botao("Editar Pessoa Exemplo Seis").disabled).toBe(true);
    fireEvent.click(botao(E.cancelar));
    expect(secao().queryByRole("form")).toBeNull();
    expect(document.activeElement).toBe(botao(`Editar ${CINCO}`));
  });

  it("grava a promessa, o dono e a retomada por mês, e a lista mostra; em branco vira nulo", async () => {
    let gravado: unknown;
    await abrir((f) => {
      const gravar = f.gravarRelacionamento;
      f.gravarRelacionamento = (id, versao, dados) => ((gravado = [id, versao, dados]), gravar(id, versao, dados));
    });
    fireEvent.click(botao(`Editar ${CINCO}`));
    escrever(E.proximo_passo, "   ");
    escrever(E.prometido, " Proposta nova até terça. ");
    escrever(E.dono, "Outra pessoa do time");
    escrever(E.retomada, "mes");
    expect(secao().queryByLabelText(E.dia)).toBeNull();
    escrever(E.mes, "2027-02");
    fireEvent.click(botao(E.gravar));
    const aviso = await secao().findByText(`Gravado: ${CINCO}, em ${R.aba_retomar}.`);
    expect(aviso.getAttribute("role")).toBe("status");
    await waitFor(() => expect(document.activeElement).toBe(aviso));
    expect(gravado).toEqual([8001, 0, { situacao: "retomar", proximo_passo: null, prometido: "Proposta nova até terça.", responsavel: "Outra pessoa do time", retomar_em: null, retomar_mes: "2027-02-01" }]);
    await secao().findByText("em 02/2027");
    expect(linha(CINCO)).toContain("Prometemos: Proposta nova até terça.");
    expect(linha(CINCO)).toContain("Dono: Outra pessoa do time");
    expect(linha(CINCO)).toContain(R.falta_proximo_passo);
    // a segunda edição usa a versão nova
    fireEvent.click(botao(`Editar ${CINCO}`));
    fireEvent.click(botao(E.gravar));
    await secao().findByText(`Gravado: ${CINCO}, em ${R.aba_retomar}.`);
    expect((gravado as unknown[])[1]).toBe(1);
  });

  it("mudar a situação troca de aba, e o aviso diz em qual está", async () => {
    await abrir();
    fireEvent.click(botao(`Editar ${CINCO}`));
    escrever(E.situacao, "concluido");
    fireEvent.click(botao(E.gravar));
    await secao().findByText(`Gravado: ${CINCO}, em ${R.aba_historico}.`);
    fireEvent.click(await secao().findByRole("tab", { name: "Histórico (1)" }));
    expect(linha(CINCO)).toContain(R.situacao_concluido);
  });

  it("o registro mudou depois de aberto: avisa, não sobrescreve, guarda o que foi escrito e recarrega a lista", async () => {
    const fonte = await abrir();
    fireEvent.click(botao(`Editar ${CINCO}`));
    await fonte.gravarRelacionamento(8001, 0, { situacao: "retomar", proximo_passo: "Passo da outra pessoa", prometido: null, responsavel: null, retomar_em: null, retomar_mes: null });
    escrever(E.proximo_passo, "Meu passo");
    fireEvent.click(botao(E.gravar));
    expect((await secao().findByRole("alert")).textContent).toBe(E.erros.conflito);
    await waitFor(() => expect(document.activeElement).toBe(secao().getByRole("alert")));
    expect(valor(E.proximo_passo)).toBe("Meu passo");
    expect(secao().queryByRole("button", { name: E.gravar })).toBeNull();
    fireEvent.click(botao(E.recarregar));
    await secao().findByText("Passo da outra pessoa");
    expect(secao().queryByRole("form")).toBeNull();
    expect(secao().queryByText("Meu passo")).toBeNull();
    await waitFor(() => expect(document.activeElement).toBe(botao(`Editar ${CINCO}`)));
  });

  it("enquanto a lista recarrega, os botões esperam e o foco fica no título; depois, volta para o botão", async () => {
    let soltar = () => {};
    const fonte = await abrir();
    fireEvent.click(botao(`Editar ${CINCO}`));
    await fonte.gravarRelacionamento(8001, 0, { situacao: "retomar", proximo_passo: "Passo novo", prometido: null, responsavel: null, retomar_em: null, retomar_mes: null });
    fireEvent.click(botao(E.gravar));
    await secao().findByRole("alert");
    const ler = fonte.lerRelacionamentos;
    fonte.lerRelacionamentos = async (dia) => (await new Promise<void>((ok) => (soltar = ok)), ler(dia));
    fireEvent.click(botao(E.recarregar));
    expect(botao(`Editar ${CINCO}`).disabled).toBe(true);
    expect(botao(`Registrar conversa com ${CINCO}`).disabled).toBe(true);
    expect(document.activeElement?.id).toBe("t-relacionamentos");
    await act(async () => soltar());
    await secao().findByText("Passo novo");
    expect(botao(`Editar ${CINCO}`).disabled).toBe(false);
    await waitFor(() => expect(document.activeElement).toBe(botao(`Editar ${CINCO}`)));
  });

  it("retomada sem dia ou mês não vai ao banco", async () => {
    let foi = 0;
    await abrir((f) => (f.gravarRelacionamento = async () => ++foi));
    fireEvent.click(botao("Editar Pessoa Exemplo Sete"));
    escrever(E.retomada, "dia");
    fireEvent.click(botao(E.gravar));
    expect(secao().getByText(E.problemas.dia)).toBeTruthy();
    expect(secao().getByLabelText(E.dia).getAttribute("aria-invalid")).toBe("true");
    escrever(E.retomada, "mes");
    fireEvent.click(botao(E.gravar));
    expect(secao().getByText(E.problemas.mes)).toBeTruthy();
    expect(foi).toBe(0);
  });

  it("enquanto grava, o botão espera e o segundo envio não vai", async () => {
    let foi = 0;
    let soltar = (_: number) => {};
    await abrir((f) => (f.gravarRelacionamento = () => (foi++, new Promise<number>((ok) => (soltar = ok)))));
    fireEvent.click(botao(`Editar ${CINCO}`));
    fireEvent.click(botao(E.gravar));
    expect(botao(E.gravando).disabled).toBe(true);
    expect(botao(E.cancelar).disabled).toBe(true);
    fireEvent.submit(secao().getByRole("form"));
    expect(foi).toBe(1);
    await act(async () => soltar(1));
    expect(secao().queryByRole("form")).toBeNull();
  });
});

describe("registrar uma conversa", () => {
  it("a conversa registrada aparece no item; o dia começa em hoje", async () => {
    await abrir();
    fireEvent.click(botao(`Registrar conversa com ${CINCO}`));
    expect(valor(E.conversa_dia)).toBe(hojeEmSaoPaulo());
    escrever(E.conversa_dia, "2026-12-14");
    escrever(E.canal, "telefone");
    escrever(E.resumo, " Ligou e pediu a proposta. ");
    fireEvent.click(botao(E.gravar));
    await secao().findByText(`Conversa registrada: ${CINCO}.`);
    await secao().findByText("Conversa (3)");
    expect(linha(CINCO)).toContain("14/12/2026 · telefone: Ligou e pediu a proposta.");
  });

  it.each(["2099-01-01", ""])("sem canal, sem resumo e com o dia %j, mostra o que falta e não grava", async (dia) => {
    let foi = 0;
    await abrir((f) => (f.registrarInteracao = async () => ++foi));
    fireEvent.click(botao(`Registrar conversa com ${CINCO}`));
    escrever(E.conversa_dia, dia);
    fireEvent.click(botao(E.gravar));
    for (const t of [E.problemas.conversa_dia, E.problemas.canal, E.problemas.resumo]) expect(secao().getByText(t)).toBeTruthy();
    expect(foi).toBe(0);
  });
});

describe("recusas e leitura", () => {
  it.each([
    ["P0002", E.erros.indisponivel, true],
    ["42501", E.erros.sem_permissao, false],
    ["22023", E.erros.recusado, false],
    ["PGRST202", E.erros.nao_liberado, false],
    ["PGRST301", E.erros.sem_login, false],
    ["PGRST303", E.erros.sem_login, false],
    [undefined, E.erros.outro, false],
  ])("erro %s nas duas escritas: a frase é da tela, nunca a do banco", async (codigo, frase, recarrega) => {
    const falhar = async () => {
      throw new ErroDeGravacao("MENSAGEM-DO-BANCO", codigo, "DETALHE-DO-BANCO");
    };
    await abrir((f) => Object.assign(f, { gravarRelacionamento: falhar, registrarInteracao: falhar }));
    for (const nome of [`Editar ${CINCO}`, `Registrar conversa com ${CINCO}`]) {
      fireEvent.click(botao(nome));
      if (nome.startsWith("Registrar")) {
        escrever(E.canal, "email");
        escrever(E.resumo, "Resumo");
      }
      fireEvent.click(botao(E.gravar));
      expect((await secao().findByRole("alert")).textContent).toBe(frase);
      expect(document.body.innerHTML).not.toContain("DO-BANCO");
      expect(secao().queryByRole("button", { name: E.recarregar }) !== null).toBe(recarrega);
      fireEvent.click(botao(E.cancelar));
    }
  });

  it("sem versao_do_registro (banco sem a cockpit_8): lê, avisa que não está liberado e não oferece os botões", async () => {
    const antigo = structuredClone(RELACIONAMENTOS_DEMO);
    for (const x of [...antigo.retomar, ...antigo.com_vendas]) delete x.versao_do_registro;
    await abrir((f) => (f.lerRelacionamentos = async () => antigo));
    expect(secao().getByText(E.nao_liberado)).toBeTruthy();
    expect(linha(CINCO)).toContain("Prometemos: Material de exemplo até sexta.");
    expect(secao().queryAllByRole("button")).toHaveLength(0);
    cleanup();
    await abrir(); // controle: com a versão, os botões aparecem e o aviso não
    expect(secao().queryByText(E.nao_liberado)).toBeNull();
    expect(secao().getAllByRole("button")).toHaveLength(7); // Editar e Registrar conversa nos três, e a reunião marcada (MOT-569)
  });

  it("o aviso de escrita não liberada sai com um item só sem a versão, e não sai com a lista vazia", async () => {
    const misto = structuredClone(RELACIONAMENTOS_DEMO);
    delete misto.retomar[0]!.versao_do_registro;
    await abrir((f) => (f.lerRelacionamentos = async () => misto));
    expect(secao().getByText(E.nao_liberado)).toBeTruthy();
    cleanup();
    const vazia = { ...structuredClone(RELACIONAMENTOS_DEMO), retomar: [], com_vendas: [], historico: [] };
    for (const k of Object.keys(vazia.contagens) as Array<keyof typeof vazia.contagens>) vazia.contagens[k] = 0;
    await abrir((f) => (f.lerRelacionamentos = async () => vazia));
    expect(secao().queryByText(E.nao_liberado)).toBeNull();
  });

  it("gravou, mas a releitura falhou: a lista de antes fica, com o aviso e sem deixar editar", async () => {
    let leituras = 0;
    await abrir((f) => {
      const ler = f.lerRelacionamentos;
      f.lerRelacionamentos = async (dia) => {
        if (++leituras > 1) throw new ErroDeLeitura("caiu");
        return ler(dia);
      };
    });
    fireEvent.click(botao(`Editar ${CINCO}`));
    fireEvent.click(botao(E.gravar));
    expect((await secao().findByRole("alert")).textContent).toBe(E.releitura_falhou);
    expect(secao().getByText(`Gravado: ${CINCO}, em ${R.aba_retomar}.`)).toBeTruthy();
    expect(linha(CINCO)).toContain(CINCO);
    for (const b of [`Editar ${CINCO}`, `Registrar conversa com ${CINCO}`]) expect(botao(b).disabled).toBe(true);
  });
});

describe("regras da edição", () => {
  const base = rascunhoDoItem(RELACIONAMENTOS_DEMO.retomar[0]!);
  const conversa: DadosDaConversa = { dia: "2026-12-15", canal: "email", resumo: "x" };

  it("a retomada vai num campo só: dia, mês ou nenhum", () => {
    const datas = (r: Partial<typeof base>) => {
      const c = conferirEdicao({ ...base, mes: "2027-03", ...r }) as { ok: true; dados: DadosDoRelacionamento };
      return [c.dados.retomar_em, c.dados.retomar_mes];
    };
    expect(datas({ retomada: "dia" })).toEqual(["2026-12-12", null]);
    expect(datas({ retomada: "mes" })).toEqual([null, "2027-03-01"]);
    expect(datas({ retomada: "sem" })).toEqual([null, null]);
    expect(rascunhoDoItem(RELACIONAMENTOS_DEMO.retomar[1]!)).toMatchObject({ retomada: "mes", mes: "2027-01", dia: "" });
  });

  it("dia e mês que não existem ou passam dos limites do banco são recusados", () => {
    for (const dia of ["", "2026-02-30", "2019-12-31", "2100-01-01", "12/12/2026"])
      expect(conferirEdicao({ ...base, retomada: "dia", dia })).toEqual({ ok: false, problemas: { dia: "dia" } });
    for (const mes of ["", "2027-13", "2019-12", "2100-01", "janeiro"])
      expect(conferirEdicao({ ...base, retomada: "mes", mes })).toEqual({ ok: false, problemas: { mes: "mes" } });
  });

  it("o texto no limite passa; um a mais, não", () => {
    const n = (k: string, t: number) => conferirEdicao({ ...base, [k]: "x".repeat(t) }).ok;
    expect([n("proximo_passo", 2000), n("proximo_passo", 2001), n("prometido", 2000), n("prometido", 2001), n("responsavel", 200), n("responsavel", 201)]).toEqual([true, false, true, false, true, false]);
    expect(conferirConversa({ ...conversa, resumo: "x".repeat(4000) }, "2026-12-15").ok).toBe(true);
    expect(conferirConversa({ ...conversa, resumo: "x".repeat(4001) }, "2026-12-15")).toEqual({ ok: false, problemas: { resumo: "longo" } });
    expect(conferirConversa(conversa, "2026-12-14")).toEqual({ ok: false, problemas: { dia: "conversa_dia" } });
  });

  it("as situações e os canais da tela são os que o banco aceita", () => {
    expect(E.situacoes.map((s) => s[0])).toEqual(["retomar", "com_vendas", "historico", "concluido"]);
    expect(R.canais.map((c) => c[0])).toEqual(["linkedin", "email", "whatsapp", "reuniao", "telefone"]);
  });

  it("erro que não veio do banco é 'outro'; versão que não é inteiro invalida a leitura", () => {
    expect(erroDaEdicao(new Error("PT409"))).toBe("outro");
    const d = structuredClone(RELACIONAMENTOS_DEMO) as unknown as Record<string, any>;
    for (const v of ["0", null, 1.5]) {
      d.retomar[0].versao_do_registro = v;
      expect(() => lerRelacionamentos(d)).toThrow();
    }
  });
});
