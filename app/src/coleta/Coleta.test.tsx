import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeAll, beforeEach, expect, it, vi } from "vitest";
import { App } from "../App";
import { bancoDaColeta, type OpcoesDaColeta } from "../demo/coleta";
import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import { acessoFixo, fonteCom } from "../testes_apoio";
import { Coleta } from "./Coleta";
import { lerResposta, type Estudo, type FonteDaColeta } from "./fonteColeta";
import T from "./textos.json";

beforeAll(() => {
  // O jsdom não abre <dialog>.
  HTMLDialogElement.prototype.showModal ??= function (this: HTMLDialogElement) {
    this.open = true;
  };
  window.scrollTo = () => {};
});
beforeEach(() => window.history.replaceState(null, "", "/coleta"));
afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.restoreAllMocks();
});

const abrir = (opcoes: OpcoesDaColeta = {}, trocar: Partial<FonteDaColeta> = {}, caminho = "/coleta") => {
  window.history.replaceState(null, "", caminho);
  const fonte = { ...bancoDaColeta(opcoes), ...trocar };
  render(<Coleta fonte={fonte} />);
  return fonte;
};
/** A lista com um estudo mudado, para os estados que a demonstração não tem. */
const comEstudo = (id: number, parte: Partial<Estudo>): Partial<FonteDaColeta> => ({ listarEstudos: async () => (await bancoDaColeta().listarEstudos()).map((e) => (e.id === id ? { ...e, ...parte } : e)) });
const falha = (codigo?: string) => async () => Promise.reject(new ErroDeLeitura("falhou", codigo));
const botao = (nome: string | RegExp) => screen.getByRole("button", { name: nome });
const semBotao = (nome: string | RegExp) => expect(screen.queryByRole("button", { name: nome })).toBeNull();
const clicar = async (nome: string | RegExp) => act(async () => void fireEvent.click(botao(nome)));
const abrirDetalhe = (nome: string) => {
  const d = screen.getByText(nome, { selector: "summary" }).parentElement as HTMLDetailsElement;
  d.open = true;
  fireEvent(d, new Event("toggle"));
};

// Estados que não podem se confundir ----------------------------------------------------------------------------------

it.each([
  ["sem acesso", { nivel: 0 as const }, {}, T.portas.sem_acesso.titulo],
  ["esquema fechado", {}, { nivel: falha("PGRST106") }, T.portas.nao_liberado.titulo],
  ["função das leituras ausente", {}, { listarEstudos: falha("PGRST202") }, T.portas.nao_liberado.titulo],
  ["acesso não conferido", {}, { nivel: falha() }, T.portas.falha_acesso.titulo],
  ["lista não lida", {}, { listarEstudos: falha() }, T.portas.falha.titulo],
  ["prontidão não lida", {}, { prontidao: falha() }, T.portas.falha.titulo],
  ["lista vazia", {}, { listarEstudos: async () => [] }, T.portas.vazio.titulo],
])("%s tem aviso próprio", async (_nome, opcoes, trocar, titulo) => {
  abrir(opcoes, trocar);
  await screen.findByRole("heading", { name: titulo });
  const outros = Object.values(T.portas).map((p) => p.titulo).filter((t) => t !== titulo);
  for (const t of outros) expect(screen.queryByText(t)).toBeNull();
});

it("sem acesso, nada além do nível é lido", async () => {
  const listar = vi.fn();
  const gasto = vi.fn();
  abrir({ nivel: 0 }, { listarEstudos: listar, gastoDoMes: gasto });
  await screen.findByText(T.portas.sem_acesso.titulo);
  expect(listar).not.toHaveBeenCalled();
  expect(gasto).not.toHaveBeenCalled();
});

it("sem fornecedor não se pede; sem robô se pede, com o aviso", async () => {
  abrir({ prontidao: { fornecedor_pronto: false, robo_ligado: false } });
  await screen.findByText(T.portas.sem_fornecedor.titulo);
  expect(screen.queryByRole("link", { name: T.lista.pedir })).toBeNull();
  cleanup();
  abrir({ prontidao: { robo_ligado: false } });
  await screen.findByText(T.portas.sem_robo_lista.titulo);
  expect(screen.getByRole("link", { name: T.lista.pedir })).toBeTruthy();
  expect(screen.getByText(T.selos.sem_robo)).toBeTruthy();
});

it("leitura que falha depois não apaga a tela e não deixa autorizar", async () => {
  const banco = bancoDaColeta();
  let cair = false;
  abrir({}, { nivel: async () => (cair ? Promise.reject(new Error("rede")) : banco.nivel()) }, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  cair = true;
  await act(async () => void window.dispatchEvent(new PopStateEvent("popstate")));
  await screen.findByText(/Não deu para atualizar/);
  expect(screen.getByRole("heading", { name: "Marca Exemplo e 2 concorrentes" })).toBeTruthy();
  semBotao(/^Autorizar/);
  expect(screen.getByText(T.mes.falha.titulo)).toBeTruthy();
});

it("leitura antiga que chega depois não volta a tela atrás", async () => {
  const banco = bancoDaColeta();
  const soltar: Array<(v: Estudo[]) => void> = [];
  abrir({}, { listarEstudos: () => new Promise((ok) => soltar.push(ok)) });
  await waitFor(() => expect(soltar).toHaveLength(1));
  await act(async () => void window.dispatchEvent(new PopStateEvent("popstate")));
  await waitFor(() => expect(soltar).toHaveLength(2));
  const todos = await banco.listarEstudos();
  await act(async () => soltar[1]!(todos));
  await act(async () => soltar[0]!([]));
  expect(screen.queryByText(T.portas.vazio.titulo)).toBeNull();
  expect(screen.getByText("Marca Exemplo e 2 concorrentes")).toBeTruthy();
});

// Lista ----------------------------------------------------------------------------------------------------------------

it("lista: o que espera decisão vem primeiro, e falha não vira número", async () => {
  abrir();
  await screen.findByText(T.lista.titulo);
  const linhas = screen.getAllByRole("listitem").map((l) => l.textContent!);
  expect(screen.getAllByRole("link", { name: /^Marca/ }).slice(0, 3).map((l) => l.textContent)).toEqual(["Marca Exemplo e 2 concorrentes", "Marca Exemplo Três", "Marca Exemplo Cinco"]);
  expect(linhas.find((l) => l.includes("Exemplo Sete"))).toContain(T.lista.incompleta);
  expect(linhas.find((l) => l.includes("Exemplo Seis"))).toContain("3 matérias");
  expect(linhas.join()).not.toContain("Exemplo Oito");
  fireEvent.click(botao(/^Cancelados/));
  expect(screen.getAllByRole("listitem")).toHaveLength(1);
  expect(botao(/^Esperando OK/).textContent).toContain("(3)");
});

// Autorizar ------------------------------------------------------------------------------------------------------------

it("autoriza e começa: aprovar com a conta da tela e o dobro do provável, depois iniciar", async () => {
  const banco = bancoDaColeta();
  const aprovar = vi.fn(banco.aprovar);
  const iniciar = vi.fn(banco.iniciar);
  abrir({}, { ...banco, aprovar, iniciar }, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  const campo = screen.getByLabelText<HTMLInputElement>(T.ok.campo);
  expect(campo.value).toBe("0,71");
  await clicar(/^Autorizar até US\$ 0,71 e começar$/);
  expect(aprovar.mock.calls).toEqual([[33, 330, 0.71]]);
  expect(iniciar.mock.calls).toEqual([[33]]);
  expect(await screen.findByText(`Autorizado: até US$ 0,71. ${T.recibos.comecou}`)).toBeTruthy();
  semBotao(/^Autorizar/);
  expect(botao(T.acoes.parar)).toBeTruthy();
});

it("só autorizar não começa", async () => {
  const banco = bancoDaColeta();
  const iniciar = vi.fn(banco.iniciar);
  abrir({}, { ...banco, iniciar }, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  await clicar(T.ok.so_autorizar);
  expect(iniciar).not.toHaveBeenCalled();
  expect(await screen.findByRole("button", { name: T.acoes.comecar })).toBeTruthy();
});

it("dois cliques seguidos autorizam uma vez", async () => {
  const banco = bancoDaColeta();
  const aprovar = vi.fn(banco.aprovar);
  abrir({}, { ...banco, aprovar }, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  const b = botao(/e começar$/);
  await act(async () => (b.click(), b.click()));
  expect(aprovar).toHaveBeenCalledTimes(1);
});

it("teto inválido ou acima do que resta no mês não passa", async () => {
  abrir({ gasto: { gasto_usd: 148.8, comprometido_usd: 1 } }, {}, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  expect(screen.getByText(T.ok.limite.titulo)).toBeTruthy();
  expect(botao(/^Autorizar/).hasAttribute("disabled")).toBe(true);
  const campo = screen.getByLabelText(T.ok.campo);
  fireEvent.change(campo, { target: { value: "0,10" } });
  expect(botao(/^Autorizar/).hasAttribute("disabled")).toBe(false);
  for (const v of ["", "0", "99", "abc"]) {
    fireEvent.change(campo, { target: { value: v } });
    expect(botao(T.ok.sem_valor).hasAttribute("disabled")).toBe(true);
    expect(campo.getAttribute("aria-invalid")).toBe("true");
  }
});

it.each([
  ["limite_mensal", T.recusas.limite_mensal.titulo],
  ["preco_mudou", T.recusas.preco_mudou.titulo],
  ["estimativa_antiga", T.recusas.estimativa_antiga.titulo],
  ["motivo_que_a_tela_nao_conhece", T.recusas.outro.titulo],
])("recusa do banco ao aprovar (%s): diz o motivo e não começa", async (motivo, titulo) => {
  const iniciar = vi.fn();
  abrir({}, { aprovar: async () => ({ ok: false, motivo, livre_usd: 0.1, teto_usd: 0.71 }), iniciar }, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  await clicar(/e começar$/);
  expect(await screen.findByText(titulo)).toBeTruthy();
  expect(iniciar).not.toHaveBeenCalled();
});

it("OK dado e começo sem confirmação: não diz que nada aconteceu", async () => {
  abrir({}, { iniciar: async () => Promise.reject(new Error("rede")) }, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  await clicar(/e começar$/);
  expect(await screen.findByText(T.erros.aprovado_sem_comecar)).toBeTruthy();
  expect(screen.getByText("Autorizado: até US$ 0,71.")).toBeTruthy();
});

it("sem o gasto do mês não se autoriza", async () => {
  abrir({}, { gastoDoMes: falha() }, "/coleta/33");
  await screen.findByText(T.mes.falha.titulo);
  semBotao(/^Autorizar/);
});

it("conta sem custo que ainda pede OK: autoriza com teto zero", async () => {
  const aprovar = vi.fn(async () => ({ ok: true as const }));
  const conta = { estimativa: 9, esperado_usd: 0, maximo_usd: 0, buscas: 1, chamadas_max: 0 };
  abrir({}, { ...comEstudo(30, { parada_motivo: "custo_acima_da_reserva", conta, conta_aprovada: false, precisa_de_ok: true, proxima_reserva_usd: 0 }), aprovar }, "/coleta/30");
  await screen.findByText(T.ok.titulo);
  semBotao(T.acoes.retomar);
  await clicar(/e retomar$/);
  expect(aprovar).toHaveBeenCalledExactlyOnceWith(30, 9, 0);
});

// Papéis ---------------------------------------------------------------------------------------------------------------

it("leitor não age; solicitante não autoriza nem cancela o de outro", async () => {
  abrir({ nivel: 1 }, {}, "/coleta/32");
  await screen.findByText(T.andamento.titulo);
  for (const b of [T.acoes.parar, T.acoes.cancelar]) semBotao(b);
  cleanup();
  abrir({ nivel: 2 }, {}, "/coleta/33");
  await screen.findByText(T.avisos.espera_aprovador.titulo);
  semBotao(/^Autorizar/);
  expect(botao(T.acoes.cancelar)).toBeTruthy();
  cleanup();
  abrir({ nivel: 2 }, {}, "/coleta/31");
  await screen.findByText(T.paradas.preco_mudou.titulo);
  semBotao(T.acoes.cancelar);
  cleanup();
  abrir({ nivel: 1 }, {}, "/coleta/novo");
  await screen.findByText(T.pedido.sem_permissao.titulo);
});

// Parar, retomar e cancelar --------------------------------------------------------------------------------------------

it.each([...Object.keys(T.paradas).filter((m) => m !== "outro"), "motivo_novo"])("parado por %s: diz por quê", async (motivo) => {
  abrir({}, comEstudo(30, { parada_motivo: motivo }), "/coleta/30");
  const texto = (T.paradas as Record<string, { titulo: string }>)[motivo] ?? T.paradas.outro;
  expect(await screen.findByRole("heading", { name: texto.titulo })).toBeTruthy();
});

it("preço subiu: refaz a conta, autoriza e retoma, sem oferecer OK solto", async () => {
  abrir({}, {}, "/coleta/31");
  await screen.findByText(T.paradas.preco_mudou.titulo);
  semBotao(T.acoes.retomar);
  await clicar(T.acoes.refazer);
  await screen.findByText(T.ok.titulo);
  semBotao(T.ok.so_autorizar);
  await clicar(/e retomar$/);
  expect(await screen.findByRole("button", { name: T.acoes.parar })).toBeTruthy();
});

it.each([
  ["aprovado", { situacao: "aprovado" as const, parada_motivo: null }],
  ["parado a pedido", { parada_motivo: "pedido" }],
  ["parado pelo mês", { parada_motivo: "limite_mensal" }],
])("conta vencida em estudo %s: diz os três motivos e só oferece refazer", async (_, parte) => {
  abrir({}, comEstudo(30, { ...parte, precisa_de_conta_nova: true }), "/coleta/30");
  expect(await screen.findByText(T.avisos.conta_vencida.texto, { exact: false })).toBeTruthy();
  for (const m of ["o preço da busca subiu", "custou mais do que o previsto", "não paga a próxima busca"]) expect(T.avisos.conta_vencida.texto).toContain(m);
  expect(botao(T.acoes.refazer)).toBeTruthy();
  semBotao(T.acoes.retomar);
});

// O mês chegou ao limite: esperar ou refazer a conta com valor menor ---------------------------------------------------
// O estudo 30 tem OK de 0,90 e gastou 0,20: faltam 0,70. A próxima busca reserva 0,003.

const mesCom = (livre: number) => ({ gasto_usd: 150 - livre, fixos_usd: 20, comprometido_usd: 0 });
const PAROU_PELO_MES = { 30: { parada_motivo: "limite_mensal" } };
const MENOR = /Refazer a conta com um valor menor, de até US\$ 0,4567, que é o que resta em dezembro\. O OK de agora deixa de valer/;

it.each([
  ["parou sozinho pelo limite", PAROU_PELO_MES, false],
  ["parado a pedido, com a retomada recusada", {}, true],
])("mês no limite, %s: oferece as duas saídas, e o valor menor cabe", async (_, estudos, retomar) => {
  const banco = bancoDaColeta({ gasto: mesCom(0.45678), estudos });
  const aprovar = vi.fn(banco.aprovar);
  const planejar = vi.fn(banco.planejar);
  abrir({}, { ...banco, aprovar, planejar }, "/coleta/30");
  await screen.findByText(retomar ? T.paradas.pedido.titulo : T.paradas.limite_mensal.titulo);
  if (retomar) {
    semBotao(T.acoes.refazer_menor);
    await clicar(T.acoes.retomar);
    expect(await screen.findByText(T.recusas.limite_ao_comecar.titulo)).toBeTruthy();
    expect(screen.getByText(/Agora restam US\$ 0,45 no mês, e este estudo pede US\$ 0,70\./)).toBeTruthy();
  }
  expect(screen.getByText(/Esperar 01\/01\/2027.*O OK de agora continua valendo\./)).toBeTruthy();
  expect(screen.getByText(MENOR).textContent).toMatch(/OK novo do aprovador.*pode parar antes do fim, e o que já foi achado fica guardado/);
  expect(botao(T.acoes.retomar)).toBeTruthy();
  expect(planejar).not.toHaveBeenCalled();
  await clicar(T.acoes.refazer_menor);
  await screen.findByText(T.ok.titulo);
  expect((screen.getByLabelText(T.ok.campo) as HTMLInputElement).value).toBe("0,4567");
  expect(screen.getByText(/o valor sugerido é o que resta em dezembro/)).toBeTruthy();
  expect(aprovar).not.toHaveBeenCalled();
  await clicar(/e retomar$/);
  expect(aprovar).toHaveBeenCalledExactlyOnceWith(30, 301, 0.4567);
  expect(await screen.findByRole("button", { name: T.acoes.parar })).toBeTruthy();
});

it("a retomada recusada de quem já tinha parado pelo limite não repete as saídas", async () => {
  abrir({ gasto: mesCom(0.45), estudos: PAROU_PELO_MES }, {}, "/coleta/30");
  await screen.findByText(T.paradas.limite_mensal.titulo);
  await clicar(T.acoes.retomar);
  await screen.findByText(T.recusas.limite_ao_comecar.titulo);
  expect(screen.getAllByRole("button", { name: T.acoes.refazer_menor })).toHaveLength(1);
});

it.each([
  ["não paga a próxima busca", 0.0029, /a próxima busca precisa de pelo menos US\$ 0,003, e restam US\$ 0,0029 em dezembro/],
  ["acabou", 0, /restam US\$ 0,00 em dezembro/],
])("mês no limite, e o resto %s: só esperar", async (_, livre, frase) => {
  for (const estudos of [PAROU_PELO_MES, {}]) {
    abrir({ gasto: mesCom(livre), estudos }, {}, "/coleta/30");
    await screen.findByRole("button", { name: T.acoes.retomar });
    await clicar(T.acoes.retomar);
    expect(await screen.findByText(frase)).toBeTruthy();
    expect(screen.getByText(/Esperar 01\/01\/2027/)).toBeTruthy();
    semBotao(T.acoes.refazer_menor);
    cleanup();
  }
});

it("outro estudo com parte do mês reservada: o valor menor desconta a reserva dele", async () => {
  // Do limite de 150: 148,66 gastos e 0,89 reservados pelo estudo 32, que está rodando. Restam 0,45, e não 1,34.
  const banco = bancoDaColeta({ gasto: { gasto_usd: 148.66, comprometido_usd: 0.89 }, estudos: PAROU_PELO_MES });
  const iniciar = vi.fn(banco.iniciar);
  abrir({}, { ...banco, iniciar }, "/coleta/30");
  expect(await screen.findByText(/de até US\$ 0,45, que é o que resta/)).toBeTruthy();
  await clicar(T.acoes.refazer_menor);
  await screen.findByText(T.ok.titulo);
  expect((screen.getByLabelText(T.ok.campo) as HTMLInputElement).value).toBe("0,45");
  await clicar(/e retomar$/);
  expect(await iniciar.mock.results[0]!.value).toEqual({ ok: true });
});

it.each([
  ["não veio ou é nula", { proxima_reserva_usd: null }, 0.45, false],
  ["é zero e resta valor", { proxima_reserva_usd: 0 }, 0.45, true],
  ["é zero e não resta nada", { proxima_reserva_usd: 0 }, 0, false],
])("mês no limite, e a reserva da próxima busca %s", async (_, parte, livre, oferece) => {
  abrir({ gasto: mesCom(livre), estudos: { 30: { parada_motivo: "limite_mensal", ...parte } } }, {}, "/coleta/30");
  expect(await screen.findByText(/Esperar 01\/01\/2027/)).toBeTruthy();
  expect(screen.queryAllByRole("button", { name: T.acoes.refazer_menor })).toHaveLength(oferece ? 1 : 0);
  expect(screen.queryByText(/Um valor menor não resolve/)).toBeNull(); // sem o número, ou com zero, a frase não teria o que dizer
});

it("parado pelo limite sem nada por buscar: retomar só conclui, e não há o que esperar", async () => {
  abrir({ gasto: mesCom(0), estudos: { 30: { parada_motivo: "limite_mensal", buscas_encerradas: 49, proxima_reserva_usd: null } } }, {}, "/coleta/30");
  await screen.findByRole("button", { name: T.acoes.retomar });
  expect(screen.queryByText(/Esperar 01/)).toBeNull();
});

it("o mês abriu espaço, ou não deu para ler o gasto: só retomar", async () => {
  abrir({ gasto: mesCom(0.7), estudos: PAROU_PELO_MES }, {}, "/coleta/30");
  await screen.findByText(T.paradas.limite_mensal.titulo);
  semBotao(T.acoes.refazer_menor);
  expect(screen.queryByText(/Esperar 01/)).toBeNull();
  await clicar(T.acoes.retomar);
  expect(await screen.findByText(T.recibos.comecou)).toBeTruthy();
  cleanup();
  abrir({ estudos: PAROU_PELO_MES }, { gastoDoMes: falha() }, "/coleta/30");
  await screen.findByText(T.paradas.limite_mensal.titulo);
  semBotao(T.acoes.refazer_menor);
});

it("quem só lê não vê as saídas; o solicitante refaz a conta e espera o OK", async () => {
  abrir({ nivel: 1, gasto: mesCom(0.45), estudos: PAROU_PELO_MES }, {}, "/coleta/30");
  await screen.findByText(T.paradas.limite_mensal.titulo);
  semBotao(T.acoes.refazer_menor);
  cleanup();
  abrir({ nivel: 2, gasto: mesCom(0.45), estudos: PAROU_PELO_MES }, {}, "/coleta/30");
  await screen.findByText(T.paradas.limite_mensal.titulo);
  await clicar(T.acoes.refazer_menor);
  expect(await screen.findByText(T.avisos.espera_aprovador.titulo)).toBeTruthy();
  semBotao(/^Autorizar/);
});

it("estudo autorizado que o mês barra ao começar: usa o que resta sem a reserva dele", async () => {
  // Autorizado com 0,70 reservados; um custo fixo lançado depois deixou 0,45 para ele.
  const iniciar = async () => ({ ok: false as const, motivo: "limite_mensal", livre_usd: 0.45, teto_usd: 0.7 });
  const banco = bancoDaColeta({ gasto: { gasto_usd: 149.55, comprometido_usd: 0.7 }, estudos: { 30: { situacao: "aprovado", parada_motivo: null } } });
  abrir({}, { ...banco, iniciar }, "/coleta/30");
  await screen.findByRole("button", { name: T.acoes.comecar });
  await clicar(T.acoes.comecar);
  expect(await screen.findByText(/de até US\$ 0,45, que é o que resta/)).toBeTruthy();
  await clicar(T.acoes.refazer_menor);
  await screen.findByText(T.ok.titulo);
  expect((screen.getByLabelText(T.ok.campo) as HTMLInputElement).value).toBe("0,45");
});

it("não autoriza valor que não paga a próxima busca", async () => {
  abrir({}, {}, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  fireEvent.change(screen.getByLabelText(T.ok.campo), { target: { value: "0,0029" } });
  expect(screen.getByText(/não paga a próxima busca, que precisa de pelo menos US\$ 0,003:/)).toBeTruthy();
  expect(botao(/^Autorizar/).hasAttribute("disabled")).toBe(true);
  fireEvent.change(screen.getByLabelText(T.ok.campo), { target: { value: "0,003" } });
  expect(botao(/^Autorizar/).hasAttribute("disabled")).toBe(false);
  cleanup();
  abrir({ gasto: mesCom(0.0029) }, {}, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  expect(screen.getByText(/Baixar o teto não resolve: espere 01\/01\/2027/)).toBeTruthy();
});

it("para e retoma", async () => {
  abrir({}, {}, "/coleta/32");
  await screen.findByText(T.andamento.titulo);
  abrirDetalhe(T.historia.titulo);
  await screen.findByText(T.historia.eventos.iniciado);
  await clicar(T.acoes.parar);
  expect(await screen.findByText(T.recibos.parou)).toBeTruthy();
  expect(await screen.findByText("Parou: alguém mandou parar")).toBeTruthy();
  await clicar(T.acoes.retomar);
  expect(await screen.findByText(T.recibos.comecou)).toBeTruthy();
});

it("cancelar pede confirmação, com o foco no botão que não cancela", async () => {
  const banco = bancoDaColeta();
  const cancelar = vi.fn(banco.cancelar);
  abrir({}, { ...banco, cancelar }, "/coleta/32");
  await screen.findByText(T.andamento.titulo);
  await clicar(T.acoes.cancelar);
  const caixa = screen.getByRole("dialog");
  expect(document.activeElement).toBe(within(caixa).getByRole("button", { name: T.dialogo.manter }));
  fireEvent.click(within(caixa).getByRole("button", { name: T.dialogo.manter }));
  expect(screen.queryByRole("dialog")).toBeNull();
  expect(cancelar).not.toHaveBeenCalled();
  await clicar(T.acoes.cancelar);
  await act(async () => void fireEvent.click(within(screen.getByRole("dialog")).getByRole("button", { name: T.dialogo.cancelar })));
  expect(cancelar).toHaveBeenCalledExactlyOnceWith(32);
  expect(await screen.findByText(T.avisos.cancelado.titulo)).toBeTruthy();
});

it("erro do banco vira frase da tela, nunca o texto dele", async () => {
  abrir({}, { parar: async () => Promise.reject(new ErroDeGravacao("detalhe interno do banco", "55000")) }, "/coleta/32");
  await screen.findByText(T.andamento.titulo);
  await clicar(T.acoes.parar);
  expect(await screen.findByText(T.erros["55000"])).toBeTruthy();
  expect(document.body.textContent).not.toContain("detalhe interno");
});

it("relê sozinha só o estudo que está rodando com o robô ligado", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: true });
  const banco = bancoDaColeta();
  const listarEstudos = vi.fn(banco.listarEstudos);
  abrir({}, { ...banco, listarEstudos }, "/coleta/32");
  await screen.findByText(T.andamento.titulo);
  await act(async () => void (await vi.advanceTimersByTimeAsync(31_000)));
  expect(listarEstudos).toHaveBeenCalledTimes(2);
  cleanup();
  listarEstudos.mockClear();
  abrir({}, { ...banco, listarEstudos }, "/coleta/30");
  await screen.findByText(T.paradas.pedido.titulo);
  await act(async () => void (await vi.advanceTimersByTimeAsync(61_000)));
  expect(listarEstudos).toHaveBeenCalledTimes(1);
});

// A tela velha, a resposta lenta e o foco -----------------------------------------------------------------------------

const noBanco = async (banco: FonteDaColeta, id: number) => (await banco.listarEstudos()).find((e) => e.id === id)!;
const recibo = () => document.querySelector(".coleta-recibo")!.textContent;

it("refazer a conta com a tela velha não derruba o que outra pessoa já resolveu", async () => {
  const banco = bancoDaColeta({ estudos: { 30: { situacao: "aprovado", parada_motivo: null, precisa_de_conta_nova: true } } });
  abrir({}, banco, "/coleta/30");
  await screen.findByRole("button", { name: T.acoes.refazer });
  await banco.parar(30);
  await banco.planejar(30);
  await banco.aprovar(30, 301, 0.5);
  await banco.iniciar(30);
  await clicar(T.acoes.refazer);
  expect(await noBanco(banco, 30)).toMatchObject({ situacao: "rodando", conta_aprovada: true });
  expect(screen.getByText(T.erros.mudou)).toBeTruthy();
  expect(botao(T.acoes.parar)).toBeTruthy(); // a tela já mostra o estudo como ele está
  cleanup();
  // Parado, com a conta refeita e o OK novo dados por outra pessoa: a situação é a mesma, a conta não.
  const outro = bancoDaColeta();
  abrir({}, outro, "/coleta/31");
  await screen.findByRole("button", { name: T.acoes.refazer });
  await outro.planejar(31);
  await outro.aprovar(31, 311, 0.5);
  await clicar(T.acoes.refazer);
  expect((await noBanco(outro, 31)).conta_aprovada).toBe(true);
});

it("refazer com valor menor, depois da recusa do mês, não derruba o estudo que outra pessoa já pôs para rodar", async () => {
  const banco = bancoDaColeta({ estudos: { 30: { situacao: "aprovado", parada_motivo: null } } });
  abrir({}, { ...banco, iniciar: async () => ({ ok: false, motivo: "limite_mensal", livre_usd: 0.45, teto_usd: 0.7 }) }, "/coleta/30");
  await screen.findByRole("button", { name: T.acoes.comecar });
  await clicar(T.acoes.comecar);
  await banco.iniciar(30);
  await clicar(T.acoes.refazer_menor);
  expect(await noBanco(banco, 30)).toMatchObject({ situacao: "rodando", conta_aprovada: true });
});

it("dois aprovadores: a tela velha do segundo não grava outro OK nem muda o teto", async () => {
  const banco = bancoDaColeta();
  abrir({}, banco, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  await banco.aprovar(33, 330, 0.5);
  await banco.iniciar(33);
  await clicar(/e começar$/);
  expect(await noBanco(banco, 33)).toMatchObject({ situacao: "rodando", autorizado_usd: 0.5 });
  expect(screen.getByText(T.erros["55000"])).toBeTruthy();
});

it("dois cliques no mesmo instante em refazer e em corrigir valem um", async () => {
  const banco = bancoDaColeta();
  const [planejar, pedir, cancelar] = [vi.fn(banco.planejar), vi.fn(banco.pedir), vi.fn(banco.cancelar)];
  const duasVezes = async (b: HTMLElement) => act(async () => (b.click(), b.click()));
  abrir({}, { ...banco, planejar }, "/coleta/31");
  await duasVezes(await screen.findByRole("button", { name: T.acoes.refazer }));
  expect(planejar).toHaveBeenCalledTimes(1);
  cleanup();
  abrir({}, { ...banco, pedir, cancelar }, "/coleta/corrigir/33");
  await duasVezes(await screen.findByRole("button", { name: T.pedido.calcular }));
  expect([pedir.mock.calls.length, cancelar.mock.calls.length]).toEqual([1, 1]);
});

it("parar sem resposta do banco não diz que nada foi feito", async () => {
  abrir({}, { parar: async () => Promise.reject(new ErroDeGravacao("fetch failed")) }, "/coleta/32");
  await screen.findByText(T.andamento.titulo);
  await clicar(T.acoes.parar);
  expect(screen.getByText(T.erros.sem_confirmacao)).toBeTruthy();
  expect(recibo()).toBe("");
});

it("refazer sem conseguir reler o estudo não faz nada, e diz isso", async () => {
  const banco = bancoDaColeta();
  const planejar = vi.fn(banco.planejar);
  let cair = false;
  abrir({}, { ...banco, planejar, listarEstudos: async () => (cair ? falha()() : banco.listarEstudos()) }, "/coleta/31");
  await screen.findByRole("button", { name: T.acoes.refazer });
  cair = true;
  await clicar(T.acoes.refazer);
  expect(screen.getByText(T.erros.nao_conferido)).toBeTruthy();
  expect(planejar).not.toHaveBeenCalled();
});

it("a conta que falha depois da parada não diz que nada foi feito", async () => {
  const banco = bancoDaColeta({ estudos: { 30: { situacao: "aprovado", parada_motivo: null, precisa_de_conta_nova: true } } });
  abrir({}, { ...banco, planejar: async () => Promise.reject(new ErroDeGravacao("ocupado", "55P03")) }, "/coleta/30");
  await screen.findByRole("button", { name: T.acoes.refazer });
  await clicar(T.acoes.refazer);
  expect((await noBanco(banco, 30)).situacao).toBe("parado");
  expect(screen.getByText(T.erros.parado_sem_conta)).toBeTruthy();
  expect(document.body.textContent).not.toContain("Nada foi feito");
});

it.each<[string, Partial<Estudo>, string]>([
  ["já tinha terminado", { situacao: "concluido", materias: 41 }, T.recibos.parar_concluido],
  ["já tinha sido cancelado", { situacao: "cancelado" }, T.recibos.parar_cancelado],
  ["já tinha parado pelo limite", { situacao: "parado", parada_motivo: "limite_mensal" }, T.recibos.parar_ja_parado],
  ["voltou a buscar", {}, T.recibos.parar_a_conferir],
])("parar um estudo que %s não diz que ele parou agora", async (_, depois, frase) => {
  // No banco, parar o que não anda não muda nada e não dá erro.
  const banco = bancoDaColeta();
  let mudado = false;
  const listarEstudos = async () => (await banco.listarEstudos()).map((e) => (e.id === 32 && mudado ? { ...e, ...depois } : e));
  abrir({}, { ...banco, listarEstudos, parar: async () => void (mudado = true) }, "/coleta/32");
  await screen.findByText(T.andamento.titulo);
  await clicar(T.acoes.parar);
  await waitFor(() => expect(recibo()).toBe(frase));
});

it("na demonstração, como no banco, parar o que não anda não muda nada nem dá erro", async () => {
  const banco = bancoDaColeta();
  const antes = await banco.listarEstudos();
  for (const id of [33, 31, 28, 26]) await banco.parar(id);
  expect(await banco.listarEstudos()).toEqual(antes);
});

it("retomar o que só faltava concluir diz que concluiu, com o robô ligado ou não", async () => {
  const opcoes = { estudos: { 30: { parada_motivo: "limite_mensal", buscas_encerradas: 49, proxima_reserva_usd: null } } };
  const banco = bancoDaColeta();
  for (const robo_ligado of [true, false]) {
    abrir({ ...opcoes, prontidao: { robo_ligado } }, {}, "/coleta/30");
    await screen.findByRole("button", { name: T.acoes.retomar });
    await clicar(T.acoes.retomar);
    expect(await screen.findByText(T.resultado.por_marca)).toBeTruthy();
    expect(recibo()).toBe(T.recibos.concluiu);
    cleanup();
  }
  abrir({}, { ...banco, iniciar: async () => lerResposta({ ok: true, concluido: true }) }, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  await clicar(/e começar$/);
  await waitFor(() => expect(recibo()).toBe(`Autorizado: até US$ 0,71. ${T.recibos.concluiu}`));
});

it("parado no próprio teto, com resto do OK: retoma com o resto ou refaz a conta para pedir mais", async () => {
  const estudos = { 30: { parada_motivo: "teto_do_estudo", autorizado_usd: 0.21, gasto_usd: 0.2 } };
  abrir({ estudos }, {}, "/coleta/30");
  expect(await screen.findByText(/Restam US\$ 0,01 do valor autorizado\..*o OK de agora deixa de valer/)).toBeTruthy();
  expect(botao(T.acoes.retomar)).toBeTruthy();
  expect(screen.queryByText(T.passos[0]!, { exact: false })).toBeNull(); // nenhum passo de OK novo foi feito
  await clicar(T.acoes.refazer);
  expect(await screen.findByText(T.ok.titulo)).toBeTruthy();
  cleanup();
  abrir({ nivel: 1, estudos }, {}, "/coleta/30");
  await screen.findByText(T.paradas.teto_do_estudo.titulo);
  semBotao(T.acoes.refazer);
});

it("a história diz por que a conta antiga foi recusada", async () => {
  abrir({}, { listarEventos: async () => [{ quando: "2026-12-20T13:00:00Z", tipo: "recusado", detalhe: { motivo: "estimativa_antiga" }, por_email: null }] }, "/coleta/30");
  await screen.findByRole("button", { name: T.acoes.retomar });
  abrirDetalhe(T.historia.titulo);
  expect((await screen.findByText(/O banco recusou:/)).textContent).toContain(T.motivos.estimativa_antiga);
});

it("depois de agir, o foco fica na tela: no título se o botão sumiu, no botão se ele ficou, e onde a pessoa estiver", async () => {
  // Quem age pode estar no botão ou, com o mouse, ainda no campo do valor. Os dois somem.
  for (const onde of [() => botao(T.ok.so_autorizar), () => screen.getByLabelText(T.ok.campo)]) {
    abrir({}, {}, "/coleta/33");
    await screen.findByText(T.ok.titulo);
    onde().focus();
    await clicar(T.ok.so_autorizar);
    await screen.findByRole("button", { name: T.acoes.comecar });
    expect(document.activeElement).toBe(screen.getByRole("heading", { name: "Marca Exemplo e 2 concorrentes" }));
    cleanup();
  }
  // O navegador larga o foco do botão que desliga; o jsdom não, e por isso o teste larga por ele.
  let soltar!: () => void;
  abrir({}, { parar: () => new Promise<void>((_, nao) => (soltar = () => nao(new Error("rede")))) }, "/coleta/32");
  await screen.findByText(T.andamento.titulo);
  botao(T.acoes.parar).focus();
  await clicar(T.acoes.parar);
  (document.activeElement as HTMLElement).blur();
  await act(async () => soltar());
  expect(document.activeElement).toBe(botao(T.acoes.parar));
  await clicar(T.acoes.parar);
  const detalhe = screen.getByText(T.historia.titulo, { selector: "summary" });
  detalhe.tabIndex = 0;
  detalhe.focus();
  await act(async () => soltar());
  expect(document.activeElement).toBe(detalhe);
});

it("o erro do valor está ligado ao campo", async () => {
  abrir({}, {}, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  const campo = screen.getByLabelText(T.ok.campo);
  const descricao = () => campo.getAttribute("aria-describedby")!.split(" ").map((id) => document.getElementById(id)!.textContent).join(" ");
  expect(descricao()).toBe(T.ok.ajuda);
  for (const [v, frase] of [["abc", /Escreva um valor maior que zero/], ["0,0029", /não paga a próxima busca/]] as const) {
    fireEvent.change(campo, { target: { value: v } });
    expect(descricao()).toMatch(frase);
    expect(campo.getAttribute("aria-invalid")).toBe("true");
  }
});

it("resposta que chega depois que a pessoa saiu não fala nem navega por cima da outra tela", async () => {
  const banco = bancoDaColeta();
  let soltar!: () => void;
  const espera = () => new Promise<void>((ok) => (soltar = ok));
  abrir({}, { ...banco, parar: async (id) => (await espera(), banco.parar(id)) }, "/coleta/32");
  await screen.findByText(T.andamento.titulo);
  await clicar(T.acoes.parar);
  await act(async () => void fireEvent.click(screen.getByRole("link", { name: new RegExp(T.voltar) })));
  await screen.findByText(T.lista.titulo);
  await act(async () => soltar());
  expect(recibo()).toBe("");
  cleanup();
  abrir({}, { ...banco, pedir: async (p) => (await espera(), banco.pedir(p)) }, "/coleta/novo");
  fireEvent.change(await screen.findByLabelText(T.pedido.nome), { target: { value: "Marca Exemplo Nove" } });
  await clicar(T.pedido.calcular);
  await act(async () => void fireEvent.click(screen.getByRole("link", { name: new RegExp(T.voltar) })));
  await act(async () => soltar());
  expect(window.location.pathname).toBe("/coleta");
  expect(await screen.findByRole("link", { name: "Marca Exemplo Nove" })).toBeTruthy(); // mas o pedido feito aparece
});

it("o que resta no mês não aparece maior do que é", async () => {
  abrir({ gasto: mesCom(0.4567) }, {}, "/coleta/33");
  await screen.findByText(T.ok.titulo);
  const campo = screen.getByLabelText(T.ok.campo);
  fireEvent.change(campo, { target: { value: "0,46" } });
  expect(screen.getByText(/Restam US\$ 0,45 em dezembro, e o teto pedido é US\$ 0,46\./)).toBeTruthy();
  fireEvent.change(campo, { target: { value: "0,4567" } });
  expect(botao("Autorizar até US$ 0,4567 e começar").hasAttribute("disabled")).toBe(false);
  expect([...document.querySelectorAll(".antes-depois dd")].map((d) => d.textContent)).toEqual(["US$ 0,4567", "US$ 0,4567", "US$ 0,00"]);
});

// Resultado ------------------------------------------------------------------------------------------------------------

it("resultado: incompleto não vira número, e zero só aparece confirmado", async () => {
  abrir({}, {}, "/coleta/27");
  const linha = (await screen.findByText(T.resultado.incompleto)).closest("tr")!;
  expect(linha.textContent).toContain("1 matéria até agora");
  expect(linha.textContent).toContain("2 buscas falharam, 1 busca foi cortada antes do fim");
  expect(screen.queryByText(T.resultado.zero)).toBeNull();
  abrirDetalhe(T.resultado.ver_problemas);
  const tabela = await screen.findByRole("region", { name: T.resultado.ver_problemas });
  expect(within(tabela).getAllByRole("row")).toHaveLength(4);
  expect(within(tabela).getByText(T.resultado.desfechos.cortada)).toBeTruthy();
  cleanup();
  abrir({}, {}, "/coleta/28");
  expect(await screen.findByText(T.resultado.zero)).toBeTruthy();
  expect(screen.queryByText(T.resultado.incompleto)).toBeNull();
});

it("nada achado com busca não lida não vira 'nenhuma matéria', nem no filtro por marca", async () => {
  abrir({}, { listarAchados: async () => [] }, "/coleta/27");
  expect(await screen.findByText(T.materias.nenhuma_incompleto)).toBeTruthy();
  expect(screen.queryByText(T.materias.nenhuma)).toBeNull();
  cleanup();
  // No estudo 27, só o concorrente ficou incompleto. Os achados de exemplo são todos da marca do estudo.
  abrir({}, {}, "/coleta/27");
  const filtro = await screen.findByLabelText(T.materias.marca);
  await screen.findByText(T.resultado.incompleto);
  expect(screen.getByText(/3 de 3 matérias no período/).textContent).toMatch(/^Até agora, .*há buscas não lidas/);
  fireEvent.change(filtro, { target: { value: "1" } });
  expect(screen.getByText(T.materias.nenhuma_filtro_incompleto)).toBeTruthy();
  expect(screen.getByText(/0 de 3 matérias no período/).textContent).toMatch(/^Até agora, .*há buscas não lidas/);
  fireEvent.change(filtro, { target: { value: "0" } });
  expect(screen.getByText(/3 de 3 matérias no período/).textContent).toMatch(/^3 de 3/);
  cleanup();
  // Sem a contagem por marca, vale a resposta do estudo inteiro.
  abrir({}, { resultado: falha() }, "/coleta/27");
  fireEvent.change(await screen.findByLabelText(T.materias.marca), { target: { value: "0" } });
  expect(screen.getByText(/3 de 3 matérias no período/).textContent).toMatch(/^Até agora, .*há buscas não lidas/);
  cleanup();
  // Tudo lido e nada achado: aí sim é zero.
  abrir({}, { listarAchados: async () => [] }, "/coleta/28");
  expect(await screen.findByText(T.materias.nenhuma)).toBeTruthy();
});

it("na lista, estudo com busca não lida e nada achado não mostra zero", async () => {
  abrir({ estudos: { 27: { buscas_com_problema: 49, materias: null, materias_parciais: 0 } } });
  const linha = (await screen.findByRole("link", { name: /^Marca Exemplo Sete/ })).closest("li")!;
  expect(linha.textContent).toContain(`${T.resultado.incompleto} ${T.resultado.nada_ainda}`);
  expect(linha.textContent).not.toMatch(/\b0\b(?! de)(?!,)/);
});

it("resultado que não foi lido não vira zero", async () => {
  abrir({}, { resultado: falha("PGRST202"), listarAchados: falha() }, "/coleta/28");
  expect(await screen.findByText(T.resultado.nao_ligado.titulo)).toBeTruthy();
  expect(await screen.findByText(T.resultado.falha.titulo)).toBeTruthy();
  expect(screen.queryByText(T.resultado.zero)).toBeNull();
  expect(screen.queryByText(T.materias.nenhuma)).toBeNull();
});

it("matérias: link seguro, link a completar, fora do período à parte e filtros", async () => {
  const banco = bancoDaColeta();
  abrir({}, { listarAchados: async (id) => [...(await banco.listarAchados(id)), { ...(await banco.listarAchados(id))[0]!, id: 9, titulo: "Endereço estranho", url: "javascript:alert(1)" }] }, "/coleta/28");
  const link = await screen.findByRole("link", { name: /abre unidade nova/ });
  expect([link.getAttribute("rel"), link.getAttribute("target")]).toEqual(["noopener noreferrer", "_blank"]);
  expect(screen.queryByRole("link", { name: "Endereço estranho" })).toBeNull();
  expect(screen.getByText(/4 de 4 matérias no período\. Fora do período, sem entrar na conta: 1 matéria\./)).toBeTruthy();
  fireEvent.change(screen.getByLabelText(T.materias.link), { target: { value: "sem" } });
  expect(screen.getAllByText(T.materias.completar)).toHaveLength(2);
  fireEvent.change(screen.getByLabelText(T.materias.marca), { target: { value: "1" } });
  expect(screen.getByText(T.materias.nenhuma_filtro)).toBeTruthy();
});

// Pedido ---------------------------------------------------------------------------------------------------------------

it("pede um estudo: guarda, calcula e abre a tela dele", async () => {
  const banco = bancoDaColeta();
  const pedir = vi.fn(banco.pedir);
  abrir({}, { ...banco, pedir }, "/coleta/novo");
  await screen.findByRole("heading", { name: T.pedido.titulo });
  await clicar(T.pedido.calcular);
  expect(screen.getByText(T.pedido.problemas.nome)).toBeTruthy();
  expect(document.activeElement).toBe(screen.getByLabelText(T.pedido.nome));
  expect(pedir).not.toHaveBeenCalled();
  fireEvent.change(screen.getByLabelText(T.pedido.nome), { target: { value: "Marca Exemplo Nove" } });
  await clicar(T.pedido.calcular);
  expect(pedir).toHaveBeenCalledTimes(1);
  expect(pedir.mock.calls[0]![0]).toMatchObject({ titulo: "Marca Exemplo Nove", marcas: ["Marca Exemplo Nove"] });
  expect(await screen.findByText(T.recibos.calculado)).toBeTruthy();
  expect(window.location.pathname).toBe("/coleta/34");
  expect(screen.getByText(T.ok.titulo)).toBeTruthy();
});

it("a conta falhou: o pedido não se perde nem se repete", async () => {
  abrir({}, { planejar: async () => Promise.reject(new Error("rede")) }, "/coleta/novo");
  fireEvent.change(await screen.findByLabelText(T.pedido.nome), { target: { value: "Marca Exemplo Nove" } });
  await clicar(T.pedido.calcular);
  expect(await screen.findByText(T.recibos.sem_custo)).toBeTruthy();
  expect(botao(T.acoes.calcular)).toBeTruthy();
});

it("o pedido que o banco recusa não fala de estudo que mudou", async () => {
  abrir({}, { pedir: async () => Promise.reject(new ErroDeGravacao("sem fornecedor", "55000")) }, "/coleta/novo");
  fireEvent.change(await screen.findByLabelText(T.pedido.nome), { target: { value: "Marca Exemplo Nove" } });
  await clicar(T.pedido.calcular);
  expect(await screen.findByText(T.erros_do_pedido["55000"])).toBeTruthy();
});

it("até 10 concorrentes; tirar um não mexe nos outros", async () => {
  abrir({}, {}, "/coleta/novo");
  await screen.findByRole("heading", { name: T.pedido.titulo });
  for (let i = 0; i < 9; i++) await clicar(T.pedido.acrescentar);
  expect(screen.getByText(T.pedido.maximo)).toBeTruthy();
  semBotao(T.pedido.acrescentar);
  fireEvent.change(screen.getByLabelText("Concorrente 2"), { target: { value: "Segundo" } });
  await clicar("Tirar o concorrente 1");
  expect(screen.getByLabelText<HTMLInputElement>("Concorrente 1").value).toBe("Segundo");
});

it("corrigir cria outro e cancela o antigo; igual não cancela nada", async () => {
  const banco = bancoDaColeta();
  const cancelar = vi.fn(banco.cancelar);
  abrir({}, { ...banco, cancelar }, "/coleta/corrigir/33");
  await screen.findByRole("heading", { name: T.pedido.titulo_corrigir });
  expect(screen.getByLabelText<HTMLInputElement>(T.pedido.nome).value).toBe("Marca Exemplo");
  await clicar(T.pedido.calcular);
  expect(cancelar).toHaveBeenCalledExactlyOnceWith(33);
  expect(await screen.findByText(`${T.recibos.corrigido} ${T.recibos.calculado}`)).toBeTruthy();
  cleanup();
  cancelar.mockClear();
  abrir({}, { ...banco, cancelar }, "/coleta/novo/26");
  await screen.findByRole("heading", { name: T.pedido.titulo });
  await clicar(T.pedido.calcular);
  expect(cancelar).not.toHaveBeenCalled();
});

it("o endereço de corrigir não cancela estudo que já começou", async () => {
  const banco = bancoDaColeta();
  const cancelar = vi.fn(banco.cancelar);
  abrir({}, { ...banco, cancelar }, "/coleta/corrigir/32");
  await screen.findByRole("heading", { name: T.pedido.titulo });
  await clicar(T.pedido.calcular);
  cleanup();
  // E o que alguém autorizou enquanto a pessoa corrigia também fica.
  abrir({}, { ...banco, cancelar }, "/coleta/corrigir/33");
  await screen.findByRole("heading", { name: T.pedido.titulo_corrigir });
  await banco.aprovar(33, 330, 0.5);
  await clicar(T.pedido.calcular);
  expect(await screen.findByText(new RegExp(T.recibos.antigo_ficou))).toBeTruthy();
  expect(cancelar).not.toHaveBeenCalled();
});

// No app ---------------------------------------------------------------------------------------------------------------

it("abre pelo menu e volta à lista quando se clica nele de novo; o nome da marca não vai para o endereço", async () => {
  const fonte = Object.assign(fonteCom(null), { coleta: bancoDaColeta() });
  window.history.replaceState(null, "", "/coleta/33");
  render(<App acesso={acessoFixo({ tipo: "membro", nome: "Pessoa Exemplo", email: "voce@exemplo.test" })} fonte={fonte} />);
  await screen.findByText(T.ok.titulo);
  expect(window.location.pathname).toBe("/coleta/33");
  await act(async () => void fireEvent.click(screen.getByRole("link", { name: T.titulo })));
  await screen.findByText(T.lista.titulo);
  expect(window.location.pathname).toBe("/coleta");
  await act(async () => void fireEvent.click(screen.getByRole("link", { name: "Marca Exemplo Três" })));
  await screen.findByText(T.paradas.preco_mudou.titulo);
  expect(decodeURIComponent(window.location.href)).not.toMatch(/marca/i);
  expect(document.title).not.toMatch(/Marca Exemplo/);
});

it("estudo que não existe diz isso", async () => {
  abrir({}, {}, "/coleta/999");
  expect(await screen.findByText(T.sem_estudo.titulo)).toBeTruthy();
});
