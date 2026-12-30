import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import { supabase } from "../supabase";

// De onde a parte das contas do Porta-vozes lê e onde grava (MOT-588 e MOT-589): as rotas do perfil, no esquema eventos (migração
// saas_eventos_3, MOT-587), e as duas de porta-voz que o clipping já tinha (saas_clipping_5, MOT-512). A correção de porta-voz vai pela
// rota do esquema eventos, que guarda a história. As listas chegam sem conferência: quem confere o formato é o regras.ts.

// Os campos que a pessoa corrige. Chave ausente não muda nada; null limpa o campo.
export interface DadosDoPerfil {
  quem_atende: string | null;
  setores: string[] | null;
  setores_de_quem_compra: string[] | null; // lista vazia: nenhum setor em particular
  cidades: string[] | null; // como Recife/PE
  concorrentes: string[] | null;
  escopo: string | null;
  renovacao: string | null; // AAAA-MM-DD
}

export interface FonteDeContas {
  listar(): Promise<unknown[]>;
  historico(marca: string, depoisDe?: number): Promise<unknown[]>;
  // As duas recusam com PT409 se o perfil mudou depois da versão lida. Devolvem a versão nova.
  conferir(marca: string, versao: number): Promise<number>;
  corrigir(marca: string, versao: number, dados: Partial<DadosDoPerfil>): Promise<number>;
  portaVozes(marca: string): Promise<unknown[]>; // inativos incluídos
  // Devolvem o id. O nome repetido é o 23505; na inclusão, com "id N" no detalhe.
  incluirPortaVoz(marca: string, nome: string, cargo: string | null): Promise<number>;
  corrigirPortaVoz(id: number, nome: string, cargo: string | null, ativo: boolean): Promise<number>;
}

const rota = (esquema: "eventos" | "clipping", nome: string, args: object) => supabase().schema(esquema).rpc(nome, args);

async function ler(esquema: "eventos" | "clipping", nome: string, args: object): Promise<unknown[]> {
  const { data, error } = await rota(esquema, nome, args);
  if (error) throw new ErroDeLeitura(error.message, error.code);
  if (!Array.isArray(data)) throw new ErroDeLeitura(`${nome} não devolveu uma lista`);
  return data;
}

async function gravar(esquema: "eventos" | "clipping", nome: string, args: object): Promise<number> {
  const { data, error } = await rota(esquema, nome, args);
  if (error) throw new ErroDeGravacao(error.message, error.code, error.details ?? undefined);
  if (typeof data !== "number") throw new ErroDeGravacao(`${nome} não devolveu um número`);
  return data;
}

export const contasSupabase: FonteDeContas = {
  listar: () => ler("eventos", "listar_contas", {}),
  historico: (marca, depoisDe = 0) => ler("eventos", "listar_mudancas_da_conta", { p_marca: marca, p_depois_de: depoisDe }),
  conferir: (marca, versao) => gravar("eventos", "conferir_conta", { p_marca: marca, p_versao: versao }),
  corrigir: (marca, versao, dados) => gravar("eventos", "corrigir_conta", { p_marca: marca, p_versao: versao, p_dados: dados }),
  portaVozes: (marca) => ler("clipping", "listar_porta_vozes", { p_marca: marca }),
  incluirPortaVoz: (marca, nome, cargo) => gravar("clipping", "incluir_porta_voz", { p_marca: marca, p_nome: nome, p_cargo: cargo }),
  corrigirPortaVoz: (id, nome, cargo, ativo) => gravar("eventos", "corrigir_porta_voz", { p_id: id, p_nome: nome, p_cargo: cargo, p_ativo: ativo }),
};
