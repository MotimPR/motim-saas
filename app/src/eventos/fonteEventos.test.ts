import { beforeEach, describe, expect, it, vi } from "vitest";
import { ErroDeGravacao, ErroDeLeitura } from "../fonte";

// As sete rotas do esquema eventos com o cliente do Supabase simulado: o que a tela pede e o que ela faz com a resposta (P-MOT-28).
type Resposta = { data: unknown; error: { message: string; code: string; details?: string } | null };
const banco = vi.hoisted(() => ({ pedidos: [] as unknown[][], responder: (() => ({ data: null, error: null })) as (de?: number, ate?: number) => unknown }));

vi.mock("../supabase", () => ({
  supabase: () => ({
    schema: (esquema: string) => ({
      rpc(nome: string, args: unknown) {
        const pedido = [esquema, nome, args];
        banco.pedidos.push(pedido);
        const resposta = Promise.resolve().then(() => banco.responder()) as Promise<Resposta> & { range?: unknown };
        resposta.range = (de: number, ate: number) => (pedido.push([de, ate]), Promise.resolve(banco.responder(de, ate)));
        return resposta;
      },
    }),
  }),
}));

const { eventosSupabase: fonte } = await import("./fonteEventos");
const erro = (code: string, details?: string): Resposta => ({ data: null, error: { message: "TEXTO DO BANCO", code, details } });

beforeEach(() => {
  banco.pedidos = [];
  banco.responder = () => ({ data: null, error: null });
});

describe("a leitura", () => {
  it("lê a lista inteira, além das 1.000 linhas que a API entrega por vez", async () => {
    const linhas = Array.from({ length: 1850 }, (_, id) => ({ id }));
    banco.responder = (de = 0, ate = 0) => ({ data: linhas.slice(de, Math.min(ate + 1, de + 1000)), error: null });
    expect(await fonte.listar(false)).toEqual(linhas);
    expect(banco.pedidos[0]!.slice(0, 3)).toEqual(["eventos", "listar_eventos", { p_excluidos: false }]);
    expect(banco.pedidos.map((p) => (p[3] as number[])[0])).toEqual([0, 1000, 1850]);
  });

  it("erro numa página derruba a leitura inteira, com o código do banco", async () => {
    banco.responder = (de = 0) => (de ? erro("57014") : { data: [{ id: 1 }], error: null });
    await expect(fonte.listar(true)).rejects.toMatchObject({ codigo: "57014" });
    await expect(fonte.listar(true)).rejects.toBeInstanceOf(ErroDeLeitura);
  });

  it("o histórico que não é lista é erro, e não histórico vazio", async () => {
    await expect(fonte.historico(7)).rejects.toBeInstanceOf(ErroDeLeitura);
    expect(banco.pedidos).toEqual([["eventos", "listar_mudancas", { p_evento: 7 }]]);
    banco.responder = () => erro("42501");
    await expect(fonte.historico(7)).rejects.toMatchObject({ codigo: "42501" });
    banco.responder = () => ({ data: [], error: null });
    expect(await fonte.historico(7)).toEqual([]);
  });
});

describe("a gravação", () => {
  it("cada ação chama a sua rota, com os nomes de argumento do banco, e devolve o id", async () => {
    banco.responder = () => ({ data: 7, error: null });
    const dados = { cidade: null };
    const ids = [await fonte.incluir(dados), await fonte.corrigir(7, dados), await fonte.acompanhar(7, true), await fonte.excluir(7, "Repetido"), await fonte.restaurar(7)];
    expect(ids).toEqual([7, 7, 7, 7, 7]);
    expect(banco.pedidos).toEqual([
      ["eventos", "incluir_evento", { p_dados: dados }],
      ["eventos", "corrigir_evento", { p_id: 7, p_dados: dados }],
      ["eventos", "acompanhar_evento", { p_id: 7, p_acompanhar: true }],
      ["eventos", "excluir_evento", { p_id: 7, p_motivo: "Repetido" }],
      ["eventos", "restaurar_evento", { p_id: 7 }],
    ]);
  });

  it("a recusa leva o código e o detalhe; resposta sem id não conta como gravado", async () => {
    banco.responder = () => erro("23505", "id 812");
    await expect(fonte.incluir({})).rejects.toMatchObject({ codigo: "23505", detalhe: "id 812" });
    banco.responder = () => ({ data: null, error: null });
    await expect(fonte.restaurar(7)).rejects.toBeInstanceOf(ErroDeGravacao);
  });
});
