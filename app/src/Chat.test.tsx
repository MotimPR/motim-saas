import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  diaDeHoje,
  FormatoInvalido,
  leitorDeEventos,
  lerConversas,
  lerMensagens,
  perguntar,
  PRAZO_DA_RESPOSTA_MS,
  tamanho,
  trocasDe,
  type Evento,
  type FonteDoChat,
  type Volta,
} from "./cockpit/chat";
import { Cockpit } from "./cockpit/Cockpit";
import { TEXTOS_PADRAO } from "./cockpit/painel";
import { LEITURA_DEMO } from "./demo/dados";
import { COCKPIT_DEMO, CONVERSAS_DEMO, MENSAGENS_DEMO } from "./demo/cockpit";
import { ErroDeLeitura } from "./fonte";
import { fonteCom, marcarTodos } from "./testes_apoio";

// O chat do Cockpit (MOT-552): o contrato da cockpit-chat, as recusas e a tela. Tudo inventado (src/demo/cockpit.ts).

const T = TEXTOS_PADRAO;
const C = T.chat;
const EU = "00000000-0000-4000-8000-000000000001";

const sse = (nome: string, dado: unknown) => `event: ${nome}\ndata: ${JSON.stringify(dado)}\n\n`;
const INICIO = sse("inicio", { conversa: 7, pergunta: 71 });
const FIM = sse("fim", { resposta: 72 });
const bytes = (s: string) => new TextEncoder().encode(s);

// Um fluxo na mão do teste: manda pedaço, fecha ou quebra quando quiser.
function fluxo() {
  let c!: ReadableStreamDefaultController<Uint8Array>;
  const f = { cancelado: false };
  const corpo = new ReadableStream<Uint8Array>({
    start: (x) => void (c = x),
    cancel: () => void (f.cancelado = true),
  });
  return Object.assign(f, {
    corpo,
    mandar: (s: string) => act(async () => c.enqueue(bytes(s))),
    fechar: () => act(async () => c.close()),
    quebrar: () => act(async () => c.error(new TypeError("network error"))),
  });
}

type Pedido = { texto: string; conversa: number | null; sinal: AbortSignal };

function chatCom(volta: (p: Pedido) => Volta | Promise<Volta>) {
  const pedidos: Pedido[] = [];
  const chat: FonteDoChat = {
    async perguntar(texto, conversa, sinal) {
      const p = { texto, conversa, sinal };
      pedidos.push(p);
      return volta(p);
    },
    listarConversas: async (antesDe) => (antesDe === null ? CONVERSAS_DEMO : []),
    listarMensagens: async (id) => MENSAGENS_DEMO[id] ?? [],
    minhaConta: async () => EU,
  };
  return { chat, pedidos };
}

const recusa = (status: number, corpo: unknown = { erro: "aviso da função" }) => (): Volta => ({ tipo: "recusa", status, corpo });

async function abrir(chat: FonteDoChat) {
  const fonte = Object.assign(fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO)), { chat });
  render(<Cockpit fonte={fonte} />);
  await userEvent.click(screen.getByRole("button", { name: C.titulo }));
}
const campo = () => screen.getByLabelText<HTMLTextAreaElement>(C.campo);
const painel = () => screen.getByRole("region", { name: C.titulo });
async function enviar(texto: string) {
  fireEvent.change(campo(), { target: { value: texto } });
  await act(async () => void fireEvent.click(screen.getByRole("button", { name: C.enviar })));
}

beforeEach(() => window.history.replaceState(null, "", "/cockpit"));
afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.restoreAllMocks();
});

describe("os eventos da função", () => {
  const TUDO = INICIO + ": pulso\n\n" + sse("ferramenta", { nome: "painel_do_dia" }) + sse("texto", { texto: "Ação às 9h 👍\n\nfim" }) + FIM;
  const ESPERADO: Evento[] = [
    { tipo: "inicio", conversa: 7, pergunta: 71 },
    { tipo: "ferramenta", nome: "painel_do_dia" },
    { tipo: "texto", texto: "Ação às 9h 👍\n\nfim" },
    { tipo: "fim" },
  ];

  it("o corte da rede em qualquer byte, até no meio de um acento, dá os mesmos eventos", () => {
    const b = bytes(TUDO);
    for (let i = 0; i <= b.length; i++) {
      const ler = leitorDeEventos();
      expect([...ler(b.slice(0, i)), ...ler(b.slice(i))], `corte em ${i}`).toEqual(ESPERADO);
    }
    const ler = leitorDeEventos();
    expect([...b].flatMap((x) => [...ler(new Uint8Array([x]))])).toEqual(ESPERADO);
  });

  it("aceita CRLF, ignora o pulso e o evento que não conhece, e não entrega evento incompleto", () => {
    expect([...leitorDeEventos()(bytes(TUDO.replaceAll("\n", "\r\n")))]).toEqual(ESPERADO);
    expect([...leitorDeEventos()(bytes(": pulso\n\n" + sse("novidade", { x: 1 })))]).toEqual([]);
    expect([...leitorDeEventos()(bytes(FIM.slice(0, -1)))]).toEqual([]);
  });

  it.each([
    ["inicio sem número", sse("inicio", { conversa: "7", pergunta: 71 })],
    ["texto que não é texto", sse("texto", { texto: 1 })],
    ["JSON quebrado", "event: texto\ndata: {\n\n"],
  ])("%s: é erro de formato, não texto perdido em silêncio", (_nome, bloco) => {
    expect(() => [...leitorDeEventos()(bytes(bloco))]).toThrow(FormatoInvalido);
  });
});

describe("do envio ao desfecho", () => {
  const chamar = (f: FonteDoChat, sinal = new AbortController().signal, silencio?: number) => {
    const vistos: Evento[] = [];
    return { vistos, d: perguntar(f, "oi", null, (e) => vistos.push(e), sinal, silencio) };
  };

  it("fim, erro, fluxo que acaba sem fim e fluxo que quebra", async () => {
    for (const [resto, fecho, esperado] of [
      [FIM, "nada", { tipo: "fim" }],
      [sse("erro", { erro: "ocupado", motivo: "modelo_ocupado" }), "nada", { tipo: "erro", erro: "ocupado" }],
      ["", "fechar", { tipo: "queda" }],
      ["", "quebrar", { tipo: "queda" }],
      ["event: texto\ndata: {\n\n", "nada", { tipo: "queda" }],
    ] as const) {
      const f = fluxo();
      const { d, vistos } = chamar(chatCom(() => ({ tipo: "fluxo", corpo: f.corpo })).chat);
      await f.mandar(INICIO + sse("texto", { texto: "a" }) + resto);
      if (fecho !== "nada") await f[fecho]();
      expect(await d).toEqual(esperado);
      expect(vistos.map((e) => e.tipo)).toEqual(["inicio", "texto"]);
    }
  });

  it("a rede que se cala vira queda; o pulso segura a conexão", async () => {
    vi.useFakeTimers();
    const f = fluxo();
    const { chat, pedidos } = chatCom(() => ({ tipo: "fluxo", corpo: f.corpo }));
    const { d } = chamar(chat, undefined, 45_000);
    let desfecho: unknown;
    void d.then((x) => (desfecho = x));
    await f.mandar(INICIO);
    for (let i = 0; i < 6; i++) {
      await vi.advanceTimersByTimeAsync(15_000);
      await f.mandar(": pulso\n\n");
    }
    expect(desfecho).toBeUndefined();
    await vi.advanceTimersByTimeAsync(45_001);
    expect(desfecho).toEqual({ tipo: "queda" });
    expect(pedidos[0]!.sinal.aborted).toBe(true);
    expect(f.cancelado).toBe(true);
  });

  it("a função que nunca responde, ou que lança, vira sem conexão", async () => {
    vi.useFakeTimers();
    const mudo = chamar(chatCom(() => new Promise<Volta>(() => {})).chat, undefined, 45_000).d;
    await vi.advanceTimersByTimeAsync(45_001);
    expect(await mudo).toEqual({ tipo: "sem_conexao" });
    expect(await chamar(chatCom(() => Promise.reject(new Error("x"))).chat).d).toEqual({ tipo: "sem_conexao" });
  });

  it("quem sai no meio larga a leitura, e nenhum evento chega depois", async () => {
    const f = fluxo();
    const controle = new AbortController();
    const { d, vistos } = chamar(chatCom(() => ({ tipo: "fluxo", corpo: f.corpo })).chat, controle.signal);
    await f.mandar(INICIO);
    controle.abort();
    expect(await d).toEqual({ tipo: "largada" });
    expect(vistos).toHaveLength(1);
    expect(f.cancelado).toBe(true);
  });
});

describe("a tela, do começo ao fim", () => {
  it("só abre com o botão, não lê nada antes, e sem o chat na fonte não há botão", async () => {
    const { chat } = chatCom(recusa(500));
    const listar = vi.spyOn(chat, "listarConversas");
    await abrir(chat);
    expect(document.activeElement).toBe(campo());
    expect(listar).not.toHaveBeenCalled();
    cleanup();
    render(<Cockpit fonte={fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO))} />);
    expect(screen.queryByRole("button", { name: C.titulo })).toBeNull();
  });

  it("a resposta aparece aos poucos, com a consulta à vista, e a segunda pergunta continua a conversa", async () => {
    const fs = [fluxo(), fluxo()];
    let n = 0;
    const { chat, pedidos } = chatCom(() => ({ tipo: "fluxo", corpo: fs[n++]!.corpo }));
    await abrir(chat);
    await enviar("  Como foi ontem?  ");
    expect(pedidos[0]).toMatchObject({ texto: "Como foi ontem?", conversa: null });
    expect(campo().value).toBe("");
    expect(within(painel()).getByText("Como foi ontem?")).toBeTruthy();
    expect(document.querySelector(".chat-andamento")!.textContent).toBe(C.pensando);

    await fs[0]!.mandar(INICIO + sse("ferramenta", { nome: "fila_do_dia" }));
    expect(document.querySelector(".chat-andamento")!.textContent).toBe(C.ferramentas.fila_do_dia);
    await fs[0]!.mandar(sse("ferramenta", { nome: "constructor" }));
    expect(document.querySelector(".chat-andamento")!.textContent).toBe(C.ferramenta_outra);
    await fs[0]!.mandar(sse("texto", { texto: "Foram 21" }));
    expect(within(painel()).getByText("Foram 21")).toBeTruthy();
    expect(screen.queryByText(C.interrompida)).toBeNull(); // ainda chegando: a marca é só do que foi cortado
    // uma pergunta de cada vez, mas dá para ir escrevendo a próxima
    fireEvent.change(campo(), { target: { value: "E hoje?" } });
    expect(screen.getByRole<HTMLButtonElement>("button", { name: C.enviar }).disabled).toBe(true);
    await fs[0]!.mandar(sse("texto", { texto: " toques." }) + FIM);
    expect(within(painel()).getByText("Foram 21 toques.")).toBeTruthy();
    expect(document.querySelector(".chat-andamento")).toBeNull();

    await userEvent.click(screen.getByRole("button", { name: C.enviar }));
    expect(pedidos[1]).toMatchObject({ texto: "E hoje?", conversa: 7 });
  });

  it("leitor de tela: a resposta é anunciada uma vez, inteira, no fim, e o anúncio sai depois", async () => {
    const f = fluxo();
    await abrir(chatCom(() => ({ tipo: "fluxo", corpo: f.corpo })).chat);
    const regiao = screen.getByRole("status");
    const ditos: string[] = [];
    const olho = new MutationObserver(() => ditos.push(regiao.textContent!));
    olho.observe(regiao, { childList: true, characterData: true, subtree: true });
    await enviar("oi");
    await f.mandar(INICIO);
    for (const p of ["um ", "dois ", "três"]) await f.mandar(sse("texto", { texto: p }));
    vi.useFakeTimers();
    await f.mandar(FIM);
    expect(ditos).toEqual([C.pensando, "Resposta do chat: um dois três"]);
    // o texto que cresce não está dentro de nenhuma região viva
    expect(document.querySelector(".chat-resposta")!.closest("[aria-live], [role=status], [role=alert], [role=log]")).toBeNull();
    await act(async () => void vi.advanceTimersByTime(7001));
    expect(regiao.textContent).toBe("");
  });

  it("teclado: Enter envia, Shift+Enter e a composição de acento não, Esc fecha e devolve o foco, e o texto fica", async () => {
    const { chat, pedidos } = chatCom(() => new Promise<Volta>(() => {}));
    await abrir(chat);
    await userEvent.type(campo(), "a{Shift>}{Enter}{/Shift}b");
    expect(campo().value).toBe("a\nb");
    fireEvent.keyDown(campo(), { key: "Enter", isComposing: true });
    expect(pedidos).toHaveLength(0);
    await userEvent.keyboard("{Escape}");
    const botao = screen.getByRole("button", { name: C.titulo });
    expect(document.activeElement).toBe(botao);
    expect(botao.getAttribute("aria-expanded")).toBe("false");
    expect(screen.queryByRole("region", { name: C.titulo })).toBeNull();
    await userEvent.click(botao);
    expect(campo().value).toBe("a\nb");
    await userEvent.keyboard("{Enter}");
    expect(pedidos.map((p) => p.texto)).toEqual(["a\nb"]);
  });

  it("vazia ou acima de 4.000 caracteres, contados como o banco conta, não sai", async () => {
    const { chat, pedidos } = chatCom(recusa(500));
    await abrir(chat);
    const botao = screen.getByRole<HTMLButtonElement>("button", { name: C.enviar });
    fireEvent.change(campo(), { target: { value: " \n " } });
    expect(botao.disabled).toBe(true);
    fireEvent.change(campo(), { target: { value: "👍".repeat(4000) } });
    expect(botao.disabled).toBe(false);
    fireEvent.change(campo(), { target: { value: "a".repeat(4001) } });
    expect(botao.disabled).toBe(true);
    expect(screen.getByText("A pergunta tem 4.001 caracteres. O máximo é 4.000.")).toBeTruthy();
    fireEvent.keyDown(campo(), { key: "Enter" });
    expect(pedidos).toHaveLength(0);
    expect(tamanho(" 👍 ")).toBe(1);
  });
});

// Uma fonte com um fluxo por pergunta, na mão do teste.
function comFluxos() {
  const fs: Array<ReturnType<typeof fluxo>> = [];
  const { chat, pedidos } = chatCom(() => {
    const f = fluxo();
    fs.push(f);
    return { tipo: "fluxo", corpo: f.corpo };
  });
  return { chat, pedidos, fs };
}
const clicar = (nome: string | RegExp) => act(async () => void fireEvent.click(screen.getAllByRole("button", { name: nome })[0]!));
const textosDoFio = () => [...document.querySelectorAll(".chat-texto")].map((p) => p.textContent);

describe("o foco do teclado fica no chat", () => {
  it("ao enviar pelo botão, vai para a conversa, e o Esc ainda fecha; pelo Enter, continua no campo", async () => {
    await abrir(comFluxos().chat);
    fireEvent.change(campo(), { target: { value: "oi" } });
    screen.getByRole("button", { name: C.enviar }).focus();
    await userEvent.keyboard("{Enter}");
    expect(document.activeElement).toBe(document.querySelector(".chat-fio"));
    await userEvent.keyboard("{Escape}");
    expect(screen.queryByRole("region", { name: C.titulo })).toBeNull();
    cleanup();
    await abrir(comFluxos().chat);
    await userEvent.type(campo(), "oi{Enter}");
    expect(document.activeElement).toBe(campo());
  });

  it("ao atualizar, o botão some e o foco fica na conversa", async () => {
    const { chat, fs } = comFluxos();
    chat.listarMensagens = async () => MENSAGENS_DEMO[2]!;
    await abrir(chat);
    await enviar("um");
    await fs[0]!.mandar(INICIO);
    await fs[0]!.quebrar();
    screen.getByRole("button", { name: C.atualizar }).focus();
    await userEvent.keyboard("{Enter}");
    expect(screen.queryByRole("button", { name: C.atualizar })).toBeNull();
    expect(document.activeElement).toBe(document.querySelector(".chat-fio"));
  });
});

describe("recusas e falhas: aviso claro, e o texto volta para o campo", () => {
  it.each([
    [400, C.recusas.formato],
    [401, C.recusas.sem_login],
    [403, C.recusas.sem_acesso],
    [413, C.recusas.grande],
    [422, "aviso da função"],
    [503, C.recusas.fora_do_ar],
    [546, C.recusas.fora_do_ar],
  ])("%i", async (status, aviso) => {
    await abrir(chatCom(recusa(status)).chat);
    await enviar("minha pergunta");
    expect((await screen.findByRole("alert")).textContent).toBe(aviso);
    expect(campo().value).toBe("minha pergunta");
    expect(campo().disabled).toBe(false);
    expect(document.querySelector(".chat-troca")).toBeNull();
  });

  it("422 sem corpo legível ainda explica", async () => {
    await abrir(chatCom(recusa(422, null)).chat);
    await enviar("x");
    expect((await screen.findByRole("alert")).textContent).toBe(C.recusas.mascarada);
  });

  it("função fora do ar ou não publicada (erro de rede): avisa e guarda o texto, junto do que foi digitado depois", async () => {
    let responder!: (v: Volta) => void;
    await abrir(chatCom(() => new Promise<Volta>((r) => (responder = r))).chat);
    await enviar("primeira");
    fireEvent.change(campo(), { target: { value: "segunda" } });
    await act(async () => responder({ tipo: "sem_conexao" }));
    expect(screen.getByRole("alert").textContent).toBe(C.sem_conexao);
    expect(campo().value).toBe("primeira\n\nsegunda");
  });

  it("403 ao continuar uma conversa: diz que é de outra pessoa", async () => {
    await abrir(chatCom(recusa(403)).chat);
    await userEvent.click(screen.getByRole("button", { name: C.conversas }));
    await userEvent.click(await screen.findByRole("button", { name: /Como foi a semana/ }));
    await screen.findByText(/De 09\/12 a 15\/12/);
    await enviar("e agora?");
    expect((await screen.findByRole("alert")).textContent).toBe(C.recusas.de_outra_pessoa);
    expect(campo().value).toBe("e agora?");
  });

  it("limite do dia (429): mostra a mensagem da função, trava o campo, e o resto da página e as conversas seguem", async () => {
    const erro = "Você chegou ao limite de hoje do chat (US$ 2,00). Ele volta à meia-noite. O painel e a Fila continuam funcionando.";
    await abrir(chatCom(recusa(429, { erro, limite_usd: 2, gasto_hoje_usd: 1.95 })).chat);
    await enviar("mais uma");
    const alerta = await screen.findByRole("alert");
    expect(alerta.textContent).toBe(erro);
    expect(document.activeElement).toBe(alerta);
    expect(campo().disabled).toBe(true);
    expect(campo().value).toBe("mais uma");
    expect(screen.getByRole("heading", { name: "Atividades de 15/12/2026" })).toBeTruthy();
    await userEvent.click(screen.getByRole("button", { name: C.conversas }));
    await userEvent.click(await screen.findByRole("button", { name: /Quem está atrasado/ }));
    expect(await screen.findByText(/Uma pessoa está atrasada/)).toBeTruthy();
  });

  it("o campo volta à meia-noite de São Paulo, não à de Londres", async () => {
    vi.useFakeTimers({ now: Date.parse("2026-12-15T23:58:00-03:00") });
    const fonte = Object.assign(fonteCom(LEITURA_DEMO), { chat: chatCom(recusa(429, {})).chat });
    render(<Cockpit fonte={fonte} />);
    fireEvent.click(screen.getByRole("button", { name: C.titulo }));
    await enviar("oi");
    expect(screen.getByText(C.limite)).toBeTruthy();
    await act(async () => void vi.advanceTimersByTime(60_000));
    expect(campo().disabled).toBe(true);
    await act(async () => void vi.advanceTimersByTime(90_000));
    expect(campo().disabled).toBe(false);
    expect(diaDeHoje(Date.parse("2026-12-16T02:59:00Z"))).toBe("2026-12-15");
  });

  it("a recusa que chega depois da meia-noite vale para o dia em que a pergunta saiu", async () => {
    vi.useFakeTimers({ now: Date.parse("2026-12-15T23:59:59.500-03:00") });
    const { chat } = chatCom(() => new Promise<Volta>((r) => setTimeout(() => r(recusa(429, {})()), 1000)));
    render(<Cockpit fonte={Object.assign(fonteCom(LEITURA_DEMO), { chat })} />);
    fireEvent.click(screen.getByRole("button", { name: C.titulo }));
    await enviar("oi");
    await act(async () => void (await vi.advanceTimersByTimeAsync(1100)));
    expect(campo().disabled).toBe(true);
    await act(async () => void (await vi.advanceTimersByTimeAsync(31_000)));
    expect(campo().disabled).toBe(false);
  });

  it("o pedaço cortado pela queda segue marcado depois da pergunta seguinte", async () => {
    const { chat, fs } = comFluxos();
    await abrir(chat);
    await enviar("quantos ontem?");
    await fs[0]!.mandar(INICIO + sse("texto", { texto: "Foram 2" }));
    await fs[0]!.quebrar();
    await enviar("e hoje?");
    await fs[1]!.mandar(INICIO + sse("texto", { texto: "Foram 5." }) + FIM);
    const [ontem, hoje] = [...document.querySelectorAll(".chat-troca")].map((t) => t.textContent);
    expect(ontem).toContain(C.interrompida);
    expect(hoje).not.toContain(C.interrompida);
  });

  it("atualizar que falha avisa e deixa tentar de novo", async () => {
    const { chat, fs } = comFluxos();
    chat.listarMensagens = () => Promise.reject(new Error("rede"));
    await abrir(chat);
    await enviar("um");
    await fs[0]!.mandar(INICIO);
    await fs[0]!.quebrar();
    await clicar(C.atualizar);
    expect(screen.getByRole("alert").textContent).toContain(C.erro_conversa);
    expect(screen.getByRole("button", { name: C.atualizar })).toBeTruthy();
  });

  it("erro depois de texto parcial: o pedaço fica, marcado, o aviso é o da função e a pergunta volta para o campo", async () => {
    const f = fluxo();
    await abrir(chatCom(() => ({ tipo: "fluxo", corpo: f.corpo })).chat);
    await enviar("como foi?");
    await f.mandar(INICIO + sse("texto", { texto: "Foram 2" }) + sse("erro", { erro: "O modelo está ocupado agora.", motivo: "modelo_ocupado" }));
    expect(within(painel()).getByText("Foram 2")).toBeTruthy();
    expect(screen.getByText(C.interrompida)).toBeTruthy();
    expect(screen.getByRole("alert").textContent).toBe("O modelo está ocupado agora.");
    expect(campo().value).toBe("como foi?");
  });

  it("queda no meio: avisa que a resposta pode aparecer, e atualizar traz a do banco", async () => {
    const f = fluxo();
    const { chat } = chatCom(() => ({ tipo: "fluxo", corpo: f.corpo }));
    let situacao = "aberta";
    chat.listarMensagens = async (id) => {
      expect(id).toBe(7);
      const agora = new Date().toISOString();
      const p = { id: 71, papel: "pergunta", pergunta_id: null, autor_email: "a@exemplo.test", texto: "como foi?", criada_em: agora, mascarada_em: null, chat_uso: { situacao } };
      const r = { id: 72, papel: "resposta", pergunta_id: 71, autor_email: null, texto: "Foram 21 toques.", criada_em: agora, mascarada_em: null, chat_uso: null };
      return situacao === "aberta" ? [p] : [p, r];
    };
    await abrir(chat);
    await enviar("como foi?");
    await f.mandar(INICIO + sse("texto", { texto: "Foram 2" }));
    await f.quebrar();
    expect(screen.getByRole("alert").textContent).toContain(C.queda);
    expect(campo().value).toBe("");
    await userEvent.click(screen.getByRole("button", { name: C.atualizar }));
    expect(screen.getByRole("alert").textContent).toContain(C.ainda_andando);
    situacao = "respondida";
    await userEvent.click(screen.getByRole("button", { name: C.atualizar }));
    expect(within(painel()).getByText("Foram 21 toques.")).toBeTruthy();
    expect(screen.queryByRole("alert")).toBeNull();
  });
});

describe("a resposta é só texto", () => {
  it("HTML, imagem, link e Markdown saem como vieram, sem elemento, sem pedido de rede e sem rastro no navegador", async () => {
    const MALDOSA = [
      '<img src="https://fora.invalid/x.png?d=segredo" onerror="alert(1)">',
      "![x](https://fora.invalid/y.png?d=segredo)",
      "[clique](https://fora.invalid/?d=segredo) https://fora.invalid/z",
      '<a href="javascript:alert(1)">a</a><script>alert(1)</script><iframe src="https://fora.invalid"></iframe><style>@import "https://fora.invalid/a.css"</style>',
    ].join("\n");
    const rede = vi.spyOn(globalThis, "fetch").mockRejectedValue(new Error("rede"));
    const guardar = vi.spyOn(Storage.prototype, "setItem");
    const falas = (["log", "info", "warn", "error", "debug"] as const).map((m) => vi.spyOn(console, m));
    const f = fluxo();
    await abrir(chatCom(() => ({ tipo: "fluxo", corpo: f.corpo })).chat);
    await enviar(MALDOSA);
    await f.mandar(INICIO);
    for (const p of MALDOSA.match(/[\s\S]{1,7}/g)!) await f.mandar(sse("texto", { texto: p }));
    await f.mandar(FIM);
    expect([...document.querySelectorAll(".chat-texto")].map((p) => p.textContent)).toEqual([MALDOSA, MALDOSA]);
    expect(painel().querySelectorAll("img, a, script, iframe, style, link, object, embed, video, audio, svg, [src], [href], [style]")).toHaveLength(0);
    expect(document.querySelectorAll('[src*="fora.invalid"], [href*="fora.invalid"]')).toHaveLength(0);
    expect(rede).not.toHaveBeenCalled();
    expect(guardar).not.toHaveBeenCalled();
    for (const fala of falas) expect(fala).not.toHaveBeenCalled();
    expect(window.location.href).toBe("http://localhost:3000/cockpit");
    expect(document.title).not.toContain("fora.invalid");
    expect(campo().autocomplete).toBe("off");
  });
});

describe("histórico do time", () => {
  async function lista(chat = chatCom(recusa(500)).chat) {
    await abrir(chat);
    await userEvent.click(screen.getByRole("button", { name: C.conversas }));
    return chat;
  }

  it("lista todas, com o autor e a hora de São Paulo, e a dos outros é só para ler", async () => {
    await lista();
    await screen.findByText("Quem está atrasado na Fila?");
    expect([...document.querySelectorAll(".chat-lista button")].map((b) => b.textContent)).toEqual([
      "Quem está atrasado na Fila?pessoa.dois@exemplo.test · 15/12/2026 15:40",
      "Como foi a semana por canal?Você · 15/12/2026 10:05",
      "[removido por pedido de exclusão]pessoa.dois@exemplo.test · 14/12/2026 09:00",
    ]);
    await userEvent.click(screen.getByRole("button", { name: /Quem está atrasado/ }));
    await screen.findByText(/Uma pessoa está atrasada/);
    const trocas = [...document.querySelectorAll(".chat-troca")];
    expect(trocas).toHaveLength(2);
    for (const t of trocas) expect(t.textContent).toContain("pessoa.dois@exemplo.test");
    expect(trocas[1]!.textContent).toContain(C.sem_resposta);
    expect(screen.queryByLabelText(C.campo)).toBeNull();
    expect(screen.getByText("Esta conversa é de pessoa.dois@exemplo.test, e só quem começou pode continuar.")).toBeTruthy();
  });

  it("a minha continua de onde parou", async () => {
    const { chat, pedidos } = chatCom(recusa(503));
    await lista(chat);
    await userEvent.click(await screen.findByRole("button", { name: /Como foi a semana/ }));
    await screen.findByText(/De 09\/12 a 15\/12/);
    await enviar("e a anterior?");
    expect(pedidos[0]).toMatchObject({ texto: "e a anterior?", conversa: 2 });
  });

  it("mensagem mascarada pela LGPD aparece com o texto do banco", async () => {
    await lista();
    await userEvent.click(await screen.findByRole("button", { name: /removido por pedido/ }));
    await waitFor(() => expect(document.querySelectorAll(".chat-texto")).toHaveLength(2));
    for (const p of document.querySelectorAll(".chat-texto")) {
      expect(p.textContent).toBe("[removido por pedido de exclusão]");
      expect(p.className).toContain("sem-dado-celula");
    }
  });

  it("pede as mais antigas a partir da última, e o botão some no fim", async () => {
    const cheia = Array.from({ length: 30 }, (_, i) => ({ ...CONVERSAS_DEMO[0]!, id: 100 - i, titulo: `c${100 - i}` }));
    const { chat } = chatCom(recusa(500));
    const pedidos: Array<number | null> = [];
    chat.listarConversas = async (antesDe) => {
      pedidos.push(antesDe);
      return antesDe === null ? cheia : [{ ...CONVERSAS_DEMO[1]!, id: 5, titulo: "c5" }];
    };
    await lista(chat);
    await userEvent.click(await screen.findByRole("button", { name: C.mais_antigas }));
    expect(await screen.findByText("c5")).toBeTruthy();
    expect(pedidos).toEqual([null, 71]);
    expect(document.querySelectorAll(".chat-lista li")).toHaveLength(31);
    expect(screen.queryByRole("button", { name: C.mais_antigas })).toBeNull();
  });

  it.each([
    [new Error("rede"), C.erro_conversas],
    [new ErroDeLeitura("ausente", "PGRST205"), C.nao_liberado],
    [new ErroDeLeitura("ausente", "PGRST106"), C.nao_liberado],
  ])("a leitura que falha avisa (%s)", async (erro, aviso) => {
    const { chat } = chatCom(recusa(500));
    chat.listarConversas = () => Promise.reject(erro);
    await lista(chat);
    expect((await screen.findByRole("alert")).textContent).toBe(aviso);
  });

  it("formato diferente avisa, na lista e na conversa", async () => {
    const { chat } = chatCom(recusa(500));
    chat.listarMensagens = async () => [{ id: 1 }];
    await lista(chat);
    await userEvent.click(await screen.findByRole("button", { name: /Quem está atrasado/ }));
    expect((await screen.findByRole("alert")).textContent).toBe(C.formato_invalido);
    expect(() => lerConversas([{ ...CONVERSAS_DEMO[0], id: "3" }])).toThrow(FormatoInvalido);
    expect(() => lerMensagens([{ ...(MENSAGENS_DEMO[3]![1] as object), pergunta_id: null }])).toThrow(FormatoInvalido);
  });

  it("sair da conversa no meio da resposta: a de lá não invade a de cá, e a função não é cancelada pela tela", async () => {
    const f = fluxo();
    const { chat, pedidos } = chatCom(() => ({ tipo: "fluxo", corpo: f.corpo }));
    await abrir(chat);
    await enviar("como foi?");
    await f.mandar(INICIO + sse("texto", { texto: "Foram" }));
    await userEvent.click(screen.getByRole("button", { name: C.nova }));
    expect(pedidos[0]!.sinal.aborted).toBe(true);
    expect(document.querySelector(".chat-troca")).toBeNull();
    expect(screen.getByText(C.vazio)).toBeTruthy();
    expect(screen.queryByRole("alert")).toBeNull();
    await enviar("outra");
    expect(pedidos[1]).toMatchObject({ texto: "outra", conversa: null });
  });

  it("a conversa que chega atrasada não troca a que está na tela", async () => {
    const { chat } = chatCom(recusa(500));
    let soltar!: (v: unknown) => void;
    chat.listarMensagens = (id) => (id === 3 ? new Promise((r) => (soltar = r)) : Promise.resolve(MENSAGENS_DEMO[id]!));
    await lista(chat);
    await userEvent.click(await screen.findByRole("button", { name: /Quem está atrasado/ }));
    await userEvent.click(screen.getByRole("button", { name: C.conversas }));
    await userEvent.click(await screen.findByRole("button", { name: /Como foi a semana/ }));
    await screen.findByText(/De 09\/12 a 15\/12/);
    await act(async () => soltar(MENSAGENS_DEMO[3]));
    expect(screen.queryByText(/Uma pessoa está atrasada/)).toBeNull();
    expect(screen.getByText(/De 09\/12 a 15\/12/)).toBeTruthy();
  });

  it("a leitura pendente não apaga a pergunta nova nem invade a conversa nova", async () => {
    const { chat, fs } = comFluxos();
    let soltar!: (v: unknown) => void;
    chat.listarMensagens = () => new Promise((r) => (soltar = r));
    await abrir(chat);
    await enviar("um");
    await fs[0]!.mandar(INICIO);
    await fs[0]!.quebrar();
    await clicar(C.atualizar);
    await enviar("dois");
    await act(async () => soltar(MENSAGENS_DEMO[2]));
    expect(textosDoFio()).toEqual(["um", "dois"]);

    await clicar(C.conversas);
    await clicar(/Como foi a semana/);
    await clicar(C.nova);
    await act(async () => soltar(MENSAGENS_DEMO[2]));
    expect(textosDoFio()).toEqual([]);
  });

  it("abrir outra conversa ou sair do módulo larga a resposta em curso", async () => {
    const { chat, pedidos, fs } = comFluxos();
    await abrir(chat);
    await enviar("um");
    await fs[0]!.mandar(INICIO);
    await clicar(C.conversas);
    await clicar(/Quem está atrasado/);
    expect(pedidos[0]!.sinal.aborted).toBe(true);
    expect(document.querySelector(".chat-andamento")).toBeNull();
    await clicar(C.nova);
    await enviar("dois");
    expect(pedidos[1]!.sinal.aborted).toBe(false);
    cleanup();
    expect(pedidos[1]!.sinal.aborted).toBe(true);
  });

  it("pergunta aberta: andando dentro do prazo da função, sem resposta depois dele", () => {
    const criada = "2026-12-15T12:00:00Z";
    const m = lerMensagens([{ id: 1, papel: "pergunta", pergunta_id: null, autor_email: "a@exemplo.test", texto: "x", criada_em: criada, mascarada_em: null, chat_uso: { situacao: "aberta" } }]);
    const em = (ms: number) => trocasDe(m, Date.parse(criada) + ms)[0]!.situacao;
    expect(em(PRAZO_DA_RESPOSTA_MS - 1)).toBe("andando");
    expect(em(PRAZO_DA_RESPOSTA_MS)).toBe("parada");
  });
});

describe("textos", () => {
  it("o chat que quebra ao desenhar não leva o resto do Cockpit junto", async () => {
    vi.spyOn(console, "error").mockImplementation(() => {});
    const textos = structuredClone(T);
    delete (textos.chat as { passou?: string }).passou;
    render(<Cockpit fonte={Object.assign(fonteCom(LEITURA_DEMO, undefined, [], structuredClone(COCKPIT_DEMO)), { chat: chatCom(recusa(500)).chat })} textos={textos} />);
    fireEvent.click(screen.getByRole("button", { name: C.titulo }));
    fireEvent.change(campo(), { target: { value: "a".repeat(4001) } });
    expect(screen.getByText(C.quebrou)).toBeTruthy();
    expect(await screen.findByRole("heading", { name: "Atividades de 15/12/2026" })).toBeTruthy();
  });

  it("nenhuma frase do chat está escrita no código", async () => {
    const textos = structuredClone(T);
    const originais = marcarTodos(textos.chat);
    const { chat } = chatCom(recusa(422, null));
    const fonte = Object.assign(fonteCom(LEITURA_DEMO), { chat });
    render(<Cockpit fonte={fonte} textos={textos} />);
    fireEvent.click(document.querySelector(".chat-abrir")!);
    fireEvent.change(document.querySelector("textarea")!, { target: { value: "x" } });
    await act(async () => void fireEvent.submit(document.querySelector("form")!));
    const visto = () => {
      const el = document.querySelector(".chat-cockpit")!;
      return el.textContent + [...el.querySelectorAll("[aria-label]")].map((e) => e.getAttribute("aria-label")).join(" ");
    };
    let tudo = visto();
    fireEvent.click(document.querySelectorAll(".chat-acoes button")[1]!);
    await waitFor(() => expect(document.querySelector(".chat-lista button")).not.toBeNull());
    tudo += visto();
    fireEvent.click(document.querySelector(".chat-lista button")!);
    await waitFor(() => expect(document.querySelector(".chat-resposta")).not.toBeNull());
    tudo += visto();
    expect(tudo).toContain("⟦so_o_dono⟧");
    expect(originais.filter((o) => tudo.includes(o))).toEqual([]);
  });
});
