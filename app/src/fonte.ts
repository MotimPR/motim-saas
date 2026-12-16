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

// A ordem das rodadas, a mesma do Python (leitura.ultima_rodada) e de geo.listar_rodadas: dia mais novo primeiro; no
// mesmo dia, a sem sufixo (AAAA-MM-DD, a oficial) antes das de sufixo (conferência); entre as de sufixo, o texto em
// ordem decrescente, como o max do Python. A primeira da lista é a que o app abre.
export function compararRodadas(a: string, b: string): number {
  const da = a.slice(0, 10);
  const db = b.slice(0, 10);
  if (da !== db) return da < db ? 1 : -1;
  const oa = a.length === 10;
  const ob = b.length === 10;
  if (oa !== ob) return oa ? -1 : 1;
  return a < b ? 1 : a > b ? -1 : 0;
}

// As rodadas que têm painel, agrupadas por marca, cada lista na ordem de compararRodadas.
export function rodadasComPainel(rodadas: Rodada[]): Map<string, Rodada[]> {
  const porMarca = new Map<string, Rodada[]>();
  for (const r of rodadas) {
    if (!r.painel_gerado_em) continue;
    const lista = porMarca.get(r.marca) ?? [];
    lista.push(r);
    porMarca.set(r.marca, lista);
  }
  for (const lista of porMarca.values()) lista.sort((a, b) => compararRodadas(a.rodada, b.rodada));
  return porMarca;
}
