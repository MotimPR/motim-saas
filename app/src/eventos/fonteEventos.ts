import { ErroDeGravacao, ErroDeLeitura, lerEmPaginas } from "../fonte";
import { supabase } from "../supabase";

// De onde o módulo Porta-vozes lê e onde grava: só as sete rotas do esquema eventos (migração saas_eventos_1, P-MOT-28).
// Tudo vale só para membro, e as regras são do banco. A lista chega sem conferência: quem confere o formato é o regras.ts.

// Os campos que a pessoa grava, todos em texto. Chave ausente não muda nada; null limpa o campo.
export interface DadosDoEvento {
  nome: string;
  link: string;
  inicio: string | null;
  fim: string | null;
  previsto: string | null;
  cidade: string | null;
  uf: string | null;
  local: string | null;
  modalidade: string | null;
  segmento: string | null;
  outros_segmentos: string[];
  formato: string | null;
  perfil: string;
  organizador: string | null;
  data_origem: string | null;
  observacao: string | null;
  porta: string | null;
  porta_situacao: string | null;
  porta_link: string | null;
  prazo: string | null;
  porta_conferida_em: string | null;
}

export interface FonteDeEventos {
  listar(excluidos: boolean): Promise<unknown[]>;
  historico(id: number): Promise<unknown[]>;
  // As gravações devolvem o id do evento. O erro é ErroDeGravacao, com o código do banco (a lista está em regras.ts).
  incluir(dados: Partial<DadosDoEvento>): Promise<number>;
  corrigir(id: number, dados: Partial<DadosDoEvento>): Promise<number>;
  acompanhar(id: number, sim: boolean): Promise<number>;
  excluir(id: number, motivo: string): Promise<number>;
  restaurar(id: number): Promise<number>;
}

const rota = (nome: string, args: object) => supabase().schema("eventos").rpc(nome, args);

async function gravar(nome: string, args: object): Promise<number> {
  const { data, error } = await rota(nome, args);
  if (error) throw new ErroDeGravacao(error.message, error.code, error.details ?? undefined);
  if (typeof data !== "number") throw new ErroDeGravacao(`${nome} não devolveu o id`);
  return data;
}

export const eventosSupabase: FonteDeEventos = {
  // A base tem perto de 1.850 eventos, e a API corta a resposta em 1.000 linhas sem avisar: a leitura vai em páginas.
  listar: (excluidos) => lerEmPaginas<unknown>("listar_eventos", (de, ate) => rota("listar_eventos", { p_excluidos: excluidos }).range(de, ate)),
  async historico(id) {
    const { data, error } = await rota("listar_mudancas", { p_evento: id });
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (!Array.isArray(data)) throw new ErroDeLeitura("listar_mudancas não devolveu uma lista");
    return data;
  },
  incluir: (dados) => gravar("incluir_evento", { p_dados: dados }),
  corrigir: (id, dados) => gravar("corrigir_evento", { p_id: id, p_dados: dados }),
  acompanhar: (id, sim) => gravar("acompanhar_evento", { p_id: id, p_acompanhar: sim }),
  excluir: (id, motivo) => gravar("excluir_evento", { p_id: id, p_motivo: motivo }),
  restaurar: (id) => gravar("restaurar_evento", { p_id: id }),
};
