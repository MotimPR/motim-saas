import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { AberturasInvalidas, lerAberturas, relacionamentoCriado, type Aberturas } from "./cockpit/aberturas";
import { Cockpit } from "./cockpit/Cockpit";
import { TEXTOS_PADRAO } from "./cockpit/painel";
import { ABERTURAS_DEMO, COCKPIT_DEMO, FILA_DEMO } from "./demo/cockpit";
import { LEITURA_DEMO } from "./demo/dados";
import { relacionamentosEmMemoria } from "./demo/relacionamentos";
import { ErroDeGravacao, ErroDeLeitura } from "./fonte";
import { fonteCom } from "./testes_apoio";

// Escolher as aberturas que viram relacionamento (MOT-561). Pessoas e empresas INVENTADAS (src/demo/cockpit.ts).

const R = TEXTOS_PADRAO.relacionamentos;
const A = R.aberturas;
const E = R.edicao;
const NOVE = "Pessoa Exemplo Nove";
const DEZ = "Pessoa Exemplo Dez";
const SENTINELA = "SENTINELA-FORA-DA-LISTA";

beforeEach(() => window.history.replaceState(null, "", "/cockpit"));
afterEach(cleanup);

const copia = () => structuredClone(ABERTURAS_DEMO);

// A tela com a fonte em memória da demonstração, já na aba das aberturas.
async function abrir(mudar: (f: ReturnType<typeof fonteCom>) => void = () => {}, aba = `${A.aba} (3)`) {
  const fonte = fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO), structuredClone(FILA_DEMO));
  Object.assign(fonte, relacionamentosEmMemoria());
  mudar(fonte);
  render(<Cockpit fonte={fonte} />);
  await within(await screen.findByRole("region", { name: R.titulo })).findByRole("tablist");
  fireEvent.click(await secao().findByRole("tab", { name: aba }));
  return fonte;
}
const secao = () => within(document.querySelector<HTMLElement>('section[aria-labelledby="t-relacionamentos"]')!);
const botao = (nome: string) => secao().getByRole<HTMLButtonElement>("button", { name: nome });
const motivo = () => secao().getByLabelText<HTMLSelectElement>(A.motivo);
const linhas = () => [...secao().getByRole("group", { name: A.aba }).querySelectorAll("tbody tr")].map((tr) => [...tr.children].map((td) => td.textContent ?? ""));
const abas = () => secao().getAllByRole("tab").map((a) => a.textContent);

describe("a lista de aberturas", () => {
  it("é a quarta aba, com a contagem; mostra pessoa, empresa, resposta e análise na ordem da função, e diz o que falta", async () => {
    await abrir();
    expect(abas()).toEqual(["Retomar contato (3)", "Com Vendas (1)", "Histórico (0)", "Aberturas para escolher (3)"]);
    const acoes = A.criar + A.guardar;
    expect(linhas()).toEqual([
      [`${NOVE}Cargo de exemploexemplo_alfa${acoes}`, "Empresa Exemplo Alfa", "Interessado14/12/2026LinkedIn", "Quer ver um caso do setor de exemplo antes de marcar conversa."],
      [`${DEZ}falta: cargoexemplo_beta${acoes}`, "Empresa Exemplo Beta", "Indicou alguém11/12/2026telefone", "Indicou outra pessoa do time de exemplo."],
      [`falta: nomefalta: cargosem estratégia${acoes}`, "falta: empresa", "Interessadofalta: dia da respostasem canal", "falta: análise"],
    ]);
    expect(secao().getByText(A.sem_pessoa_uma)).toBeTruthy();
  });

  it("lista vazia diz que não há abertura; sem ninguém sem pessoa, o aviso não aparece", async () => {
    await abrir((f) => (f.lerAberturas = async () => ({ ...copia(), contagens: { aberturas: 0, sem_pessoa: 0 }, aberturas: [] })), `${A.aba} (0)`);
    expect(secao().getByText(A.ninguem)).toBeTruthy();
    expect(secao().queryByRole("table")).toBeNull();
    expect(secao().queryByText(/sem pessoa ligada/)).toBeNull();
    cleanup();
    await abrir((f) => (f.lerAberturas = async () => ({ ...copia(), contagens: { aberturas: 3, sem_pessoa: 2 } })));
    expect(secao().getByText("2 aberturas estão sem pessoa ligada no banco e não entram na lista. Avise o growth.")).toBeTruthy();
  });

  it.each([
    ["PGRST106", A.nao_liberado],
    ["PGRST202", A.nao_liberado],
    ["42501", A.erro],
    [undefined, A.erro],
  ])("erro %s ao ler: a aba avisa, sem número inventado, e as outras três seguem", async (codigo, frase) => {
    const falhar = async () => {
      throw new ErroDeLeitura("MENSAGEM-DO-BANCO", codigo);
    };
    await abrir((f) => (f.lerAberturas = falhar), A.aba);
    expect((await secao().findByRole("alert")).textContent).toBe(frase);
    expect(document.body.innerHTML).not.toContain("DO-BANCO");
    fireEvent.click(secao().getByRole("tab", { name: "Retomar contato (3)" }));
    expect(secao().getByText("Pessoa Exemplo Cinco")).toBeTruthy();
    expect(botao("Editar Pessoa Exemplo Cinco").disabled).toBe(false);
  });

  it("carregando, sem resposta do banco e formato diferente têm cada um a sua frase", async () => {
    await abrir((f) => (f.lerAberturas = () => new Promise(() => {})), A.aba);
    expect(secao().getByText(A.carregando)).toBeTruthy();
    cleanup();
    await abrir((f) => (f.lerAberturas = async () => null), A.aba);
    expect(await secao().findByText(A.sem_resposta)).toBeTruthy();
    cleanup();
    await abrir((f) => (f.lerAberturas = async () => ({ ...copia(), versao: "aberturas_0" })), A.aba);
    expect((await secao().findByRole("alert")).textContent).toBe(A.formato_invalido);
    expect(secao().queryByRole("table")).toBeNull();
  });

  it("campo que a tela não conhece, como o resumo da resposta, não aparece mesmo que o JSON traga", async () => {
    const d = copia() as unknown as Record<string, any>;
    d.aberturas[0].resumo = SENTINELA;
    d.contagens.outra = SENTINELA;
    await abrir((f) => (f.lerAberturas = async () => d));
    expect(document.body.innerHTML).not.toContain(SENTINELA);
    cleanup();
    d.aberturas[0].analise = SENTINELA; // controle: num campo que a tela mostra, aparece
    await abrir((f) => (f.lerAberturas = async () => d));
    expect(document.body.innerHTML).toContain(SENTINELA);
  });
});

describe("criar o relacionamento", () => {
  it("cria em Retomar contato: vai com a inscrição e sem motivo, sai da lista e aparece na aba", async () => {
    let foi: unknown;
    await abrir((f) => {
      const criar = f.criarRelacionamento;
      f.criarRelacionamento = (i, d) => ((foi = [i, d]), criar(i, d));
    });
    fireEvent.click(botao(`Criar relacionamento com ${NOVE}`));
    expect(document.activeElement?.textContent).toBe(`Criar relacionamento: ${NOVE}`);
    expect(motivo().value).toBe("");
    expect(botao(`Guardar no Histórico: ${DEZ}`).disabled).toBe(true);
    fireEvent.click(botao(E.gravar));
    const aviso = await secao().findByText(`Criado: ${NOVE}, em ${R.aba_retomar}.`);
    await waitFor(() => expect(document.activeElement).toBe(aviso));
    expect(foi).toEqual([7001, { situacao: "retomar", motivo: null }]);
    await waitFor(() => expect(abas()).toEqual(["Retomar contato (4)", "Com Vendas (1)", "Histórico (0)", "Aberturas para escolher (2)"]));
    expect(secao().queryByText(NOVE)).toBeNull();
    fireEvent.click(secao().getByRole("tab", { name: "Retomar contato (4)" }));
    const linha = secao().getByText(NOVE).closest("tr")!.textContent!;
    expect(linha).toContain("Contexto: Quer ver um caso do setor de exemplo antes de marcar conversa.");
    expect(linha).toContain(R.sem_motivo);
    expect(botao(`Editar ${NOVE}`).disabled).toBe(false);
  });

  it("guarda direto no Histórico; quem indicou já vem com o motivo, que dá para trocar ou tirar", async () => {
    let foi: unknown;
    await abrir((f) => {
      const criar = f.criarRelacionamento;
      f.criarRelacionamento = (i, d) => ((foi = [i, d]), criar(i, d));
    });
    fireEvent.click(botao(`Guardar no Histórico: ${DEZ}`));
    expect(document.activeElement?.textContent).toBe(`Guardar no Histórico: ${DEZ}`);
    expect(motivo().value).toBe("indicou");
    expect([...motivo().options].map((o) => o.value)).toEqual(["", ...R.motivos.map((m) => m[0])]);
    fireEvent.change(motivo(), { target: { value: "mais_para_frente" } });
    fireEvent.click(botao(E.gravar));
    await secao().findByText(`Criado: ${DEZ}, em ${R.aba_historico}.`);
    expect(foi).toEqual([7002, { situacao: "historico", motivo: "mais_para_frente" }]);
    fireEvent.click(await secao().findByRole("tab", { name: "Histórico (1)" }));
    expect(secao().getByText(DEZ).closest("tr")!.textContent).toContain("mais para frente");
  });

  it.each([`Criar relacionamento com ${NOVE}`, `Guardar no Histórico: ${NOVE}`])("cancelar não grava e devolve o foco ao botão que abriu: %s", async (nome) => {
    let foi = 0;
    await abrir((f) => (f.criarRelacionamento = async () => (foi++, { relacionamento: 1, situacao: "retomar", criado: true })));
    fireEvent.click(botao(nome));
    fireEvent.click(botao(E.cancelar));
    expect(secao().queryByRole("form")).toBeNull();
    expect(document.activeElement).toBe(botao(nome));
    expect(foi).toBe(0);
  });

  it("o nome de cada botão começa pelo texto que ele mostra, para o comando de voz", async () => {
    await abrir();
    const botoes = [...secao().getByRole("group", { name: A.aba }).querySelectorAll("button")];
    expect(botoes).toHaveLength(6);
    for (const b of botoes) expect(b.getAttribute("aria-label")!.startsWith(b.textContent!)).toBe(true);
  });

  it("abertura sem nome: os botões, o título e o aviso dizem pessoa sem nome", async () => {
    await abrir();
    expect(botao(`Guardar no Histórico: ${E.sem_nome}`)).toBeTruthy();
    fireEvent.click(botao(`Criar relacionamento com ${E.sem_nome}`));
    expect(document.activeElement?.textContent).toBe(`Criar relacionamento: ${E.sem_nome}`);
    fireEvent.click(botao(E.gravar));
    expect(await secao().findByText(`Criado: ${E.sem_nome}, em ${R.aba_retomar}.`)).toBeTruthy();
  });

  it("outra pessoa já tinha criado: diz que já existia e em qual aba, e a abertura sai da lista", async () => {
    const fonte = await abrir();
    fireEvent.click(botao(`Criar relacionamento com ${NOVE}`));
    await fonte.criarRelacionamento(7001, { situacao: "historico", motivo: null });
    fireEvent.click(botao(E.gravar));
    await secao().findByText(`${NOVE} já está em ${R.aba_historico}. Esta gravação não mudou nada.`);
    await waitFor(() => expect(abas()).toEqual(["Retomar contato (3)", "Com Vendas (1)", "Histórico (1)", "Aberturas para escolher (2)"]));
  });

  it("a resposta se perdeu depois de gravar: tentar de novo diz onde a pessoa está, sem negar que foi criada", async () => {
    let foi = 0;
    await abrir((f) => {
      const criar = f.criarRelacionamento;
      f.criarRelacionamento = async (i, d) => {
        const r = await criar(i, d);
        if (foi++ === 0) throw new ErroDeGravacao("a rede caiu");
        return r;
      };
    });
    fireEvent.click(botao(`Criar relacionamento com ${NOVE}`));
    fireEvent.click(botao(E.gravar));
    expect((await secao().findByRole("alert")).textContent).toBe(E.erros.outro);
    fireEvent.click(botao(E.gravar));
    expect(await secao().findByText(`${NOVE} já está em ${R.aba_retomar}. Esta gravação não mudou nada.`)).toBeTruthy();
    expect(foi).toBe(2);
  });

  it("a releitura das aberturas falha depois de criar: a lista de antes fica, com o aviso e os botões parados", async () => {
    const falhar = async () => {
      throw new ErroDeLeitura("MENSAGEM-DO-BANCO", "PGRST202");
    };
    const fonte = await abrir();
    fonte.lerAberturas = falhar;
    fireEvent.click(botao(`Criar relacionamento com ${NOVE}`));
    fireEvent.click(botao(E.gravar));
    expect((await secao().findByRole("alert")).textContent).toBe(A.releitura_falhou);
    expect(linhas()).toHaveLength(3);
    expect(botao(`Criar relacionamento com ${DEZ}`).disabled).toBe(true);
    expect(abas()[0]).toBe("Retomar contato (4)");
    fireEvent.click(secao().getByRole("tab", { name: "Retomar contato (4)" }));
    expect(secao().queryByRole("alert")).toBeNull();
    expect(botao("Editar Pessoa Exemplo Cinco").disabled).toBe(false);
    cleanup();
    const outra = await abrir(); // as duas leituras falham: um aviso só
    outra.lerAberturas = outra.lerRelacionamentos = falhar;
    fireEvent.click(botao(`Criar relacionamento com ${NOVE}`));
    fireEvent.click(botao(E.gravar));
    expect((await secao().findByRole("alert")).textContent).toBe(E.releitura_falhou);
    expect(linhas()).toHaveLength(3);
  });

  it("a leitura velha que chega depois da nova não volta para a tela", async () => {
    const fonte = await abrir();
    const nova: Aberturas = { ...copia(), contagens: { aberturas: 1, sem_pessoa: 0 }, aberturas: copia().aberturas.slice(1, 2) };
    let soltar = () => {};
    const respostas = [async () => (await new Promise<void>((ok) => (soltar = ok)), copia()), async () => nova];
    fonte.lerAberturas = () => respostas.shift()!();
    fireEvent.click(secao().getByRole("tab", { name: "Retomar contato (3)" }));
    for (let i = 0; i < 2; i++) {
      fireEvent.click(botao("Editar Pessoa Exemplo Cinco"));
      fireEvent.click(botao(E.gravar));
      await waitFor(() => expect(botao("Editar Pessoa Exemplo Cinco").disabled).toBe(false));
    }
    await waitFor(() => expect(abas()[3]).toBe("Aberturas para escolher (1)"));
    await act(async () => soltar());
    expect(abas()[3]).toBe("Aberturas para escolher (1)");
  });

  it("clicar duas vezes em gravar manda uma vez só", async () => {
    let foi = 0;
    let soltar = () => {};
    await abrir((f) => (f.criarRelacionamento = async () => (foi++, await new Promise<void>((ok) => (soltar = ok)), { relacionamento: 1, situacao: "retomar", criado: true })));
    fireEvent.click(botao(`Criar relacionamento com ${NOVE}`));
    fireEvent.click(botao(E.gravar));
    expect(botao(E.gravando).disabled).toBe(true);
    fireEvent.submit(secao().getByRole("form"));
    expect(foi).toBe(1);
    await act(async () => soltar());
    expect(secao().queryByRole("form")).toBeNull();
  });

  it.each([
    ["P0002", A.indisponivel, true],
    ["42501", E.erros.sem_permissao, false],
    ["22023", E.erros.recusado, false],
    ["PGRST202", E.erros.nao_liberado, false],
    ["PGRST301", E.erros.sem_login, false],
    [undefined, E.erros.outro, false],
  ])("recusa %s: a frase é da tela, nunca a do banco, e só a abertura indisponível pede para recarregar", async (codigo, frase, recarrega) => {
    await abrir((f) => {
      f.criarRelacionamento = async () => {
        throw new ErroDeGravacao("MENSAGEM-DO-BANCO", codigo, "DETALHE-DO-BANCO");
      };
    });
    fireEvent.click(botao(`Criar relacionamento com ${NOVE}`));
    fireEvent.click(botao(E.gravar));
    expect((await secao().findByRole("alert")).textContent).toBe(frase);
    expect(document.body.innerHTML).not.toContain("DO-BANCO");
    expect(secao().queryByRole("button", { name: E.recarregar }) !== null).toBe(recarrega);
    expect(secao().queryByRole("button", { name: E.gravar }) === null).toBe(recarrega);
  });

  it("recarregar depois da recusa lê as aberturas de novo, com os botões esperando enquanto relê", async () => {
    let soltar = () => {};
    const fonte = await abrir((f) => {
      f.criarRelacionamento = async () => {
        throw new ErroDeGravacao("indisponível", "P0002");
      };
    });
    fireEvent.click(botao(`Criar relacionamento com ${NOVE}`));
    fireEvent.click(botao(E.gravar));
    await secao().findByRole("alert");
    const novo: Aberturas = { ...copia(), contagens: { aberturas: 2, sem_pessoa: 0 }, aberturas: copia().aberturas.slice(1) };
    fonte.lerAberturas = async () => (await new Promise<void>((ok) => (soltar = ok)), novo);
    fireEvent.click(botao(E.recarregar));
    await act(async () => {}); // os relacionamentos já voltaram; as aberturas ainda não
    expect(botao(`Criar relacionamento com ${DEZ}`).disabled).toBe(true);
    await act(async () => soltar());
    expect(secao().queryByText(NOVE)).toBeNull();
    expect(botao(`Criar relacionamento com ${DEZ}`).disabled).toBe(false);
  });
});

describe("o formato", () => {
  it("lerAberturas recusa versão, contagem e item fora do formato", () => {
    expect(lerAberturas(copia()).aberturas).toHaveLength(3);
    for (const estragar of [
      (d: Record<string, any>) => (d.versao = "cockpit_9"),
      (d: Record<string, any>) => (d.contagens = null),
      (d: Record<string, any>) => (d.contagens.aberturas = "3"),
      (d: Record<string, any>) => delete d.contagens.sem_pessoa,
      (d: Record<string, any>) => (d.aberturas = {}),
      (d: Record<string, any>) => (d.aberturas[0] = null),
      (d: Record<string, any>) => (d.aberturas[0].inscricao = "7001"),
      (d: Record<string, any>) => (d.aberturas[0].interesse = "neutro"),
      (d: Record<string, any>) => (d.aberturas[0].respondeu_em = "14/12/2026"),
      (d: Record<string, any>) => delete d.aberturas[0].respondeu_em,
      ...["canal", "analise", "estrategia", "nome", "cargo", "empresa"].map((k) => (d: Record<string, any>) => delete d.aberturas[1][k]),
    ]) {
      const d = copia() as unknown as Record<string, any>;
      estragar(d);
      expect(() => lerAberturas(d)).toThrow(AberturasInvalidas);
    }
    for (const v of [null, [], "x"]) expect(() => lerAberturas(v)).toThrow(AberturasInvalidas);
  });

  it("relacionamentoCriado só aceita a resposta inteira da função", () => {
    const certo = { relacionamento: 12, situacao: "retomar", criado: false };
    expect(relacionamentoCriado({ ...certo, outro: 1 })).toEqual(certo);
    for (const v of [null, 12, [certo], { ...certo, relacionamento: "12" }, { ...certo, situacao: null }, { ...certo, criado: "false" }])
      expect(() => relacionamentoCriado(v)).toThrow(ErroDeGravacao);
  });
});
