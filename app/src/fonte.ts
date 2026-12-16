import { supabase } from "./supabase";

// De onde o módulo Presença em IA lê. Em produção, só as funções do banco (migração saas_geo_3, MOT-422): a conta logada não
// tem select direto em tabela nenhuma de geo. No modo de demonstração (npm run dev:demo), um arquivo local inventado.

export interface Rodada {
  marca: string;
  rodada: string;
  gravada_em: string;
  painel_gerado_em: string | null;
}

export interface Painel {
  marca: string;
  rodada: string;
  versao_calculo: string;
  gerado_em: string;
  leitura: unknown;
}

export interface Fonte {
  listarRodadas(): Promise<Rodada[]>;
  lerPainel(marca: string, rodada: string): Promise<Painel | null>;
}

export class ErroDeLeitura extends Error {}

export const fonteSupabase: Fonte = {
  async listarRodadas() {
    const { data, error } = await supabase().schema("geo").rpc("listar_rodadas");
    if (error) throw new ErroDeLeitura(error.message);
    return (data ?? []) as Rodada[];
  },
  async lerPainel(marca, rodada) {
    const { data, error } = await supabase().schema("geo").rpc("ler_painel", { p_marca: marca, p_rodada: rodada });
    if (error) throw new ErroDeLeitura(error.message);
    const linhas = (data ?? []) as Painel[];
    return linhas[0] ?? null;
  },
};

// As rodadas que têm painel, agrupadas por marca, cada lista da mais nova para a mais velha. O banco já devolve nessa
// ordem; a ordenação aqui só garante, caso a ordem mude.
export function rodadasComPainel(rodadas: Rodada[]): Map<string, Rodada[]> {
  const porMarca = new Map<string, Rodada[]>();
  for (const r of rodadas) {
    if (!r.painel_gerado_em) continue;
    const lista = porMarca.get(r.marca) ?? [];
    lista.push(r);
    porMarca.set(r.marca, lista);
  }
  for (const lista of porMarca.values()) lista.sort((a, b) => (a.rodada < b.rodada ? 1 : a.rodada > b.rodada ? -1 : 0));
  return porMarca;
}
