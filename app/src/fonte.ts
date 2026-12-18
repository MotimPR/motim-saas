import { supabase } from "./supabase";

// De onde os módulos leem. Em produção, só as funções do banco: o Presença em IA por geo.listar_rodadas e geo.ler_painel
// (migração saas_geo_3, MOT-422), os Links de PR por clipping.listar_materias (migração saas_clipping_1, MOT-430), o Cockpit
// de pré-vendas por cockpit.ler_painel_do_dia (migração cockpit_1, MOT-455) e cockpit.ler_fila_do_dia (migração cockpit_2,
// MOT-477). A conta logada não tem select direto em
// tabela nenhuma de geo, de clipping nem do banco_central. No modo de demonstração (npm run dev:demo), um
// arquivo local inventado.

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

// Uma matéria do cadastro, com o veículo e a última checagem de link vivo (os quatro últimos campos, nulos se a matéria
// nunca foi checada). São as colunas de clipping.listar_materias que a tela usa; a função devolve outras, ignoradas aqui.
export interface Materia {
  id: number;
  veiculo: string;
  url_original: string;
  titulo: string | null;
  publicado_em: string;
  tipo_conteudo: string;
  checada_em: string | null;
  resultado: string | null;
  status_http: number | null;
  url_final: string | null;
}

export interface Fonte {
  listarRodadas(): Promise<Rodada[]>;
  lerPainel(marca: string, rodada: string): Promise<Painel | null>;
  listarMaterias(marca: string): Promise<Materia[]>;
  // O JSON do Cockpit para o dia (AAAA-MM-DD), ou para ontem em São Paulo com null; null se a função não devolveu linha
  // (quem não é membro). O formato se confere na tela (cockpit/painel.ts).
  lerCockpit(dia: string | null): Promise<unknown | null>;
  // O JSON da Fila de hoje do Cockpit para o dia (AAAA-MM-DD), ou para hoje em São Paulo com null; null se a função não
  // devolveu linha (quem não é membro). Traz nome e contato, só para membro (decisão do Felipe, 17/12/2026, MOT-477). O
  // formato se confere na tela (cockpit/fila.ts).
  lerFila(dia: string | null): Promise<unknown | null>;
  // O JSON de Relacionamentos do Cockpit (MOT-496) para o dia (AAAA-MM-DD), ou para hoje em São Paulo com null; null se
  // a função não devolver linha (quem não é membro). O formato se confere na tela (cockpit/relacionamentos.ts).
  lerRelacionamentos(dia: string | null): Promise<unknown | null>;
}

export class ErroDeLeitura extends Error {
  // O código do PostgREST, quando veio (PGRST106 = esquema fora dos "Exposed schemas"; PGRST202 = função que não existe).
  constructor(
    message: string,
    readonly codigo?: string,
  ) {
    super(message);
  }
}

// A API do Supabase corta toda resposta no max_rows do projeto (1000 por padrão), sem erro nem aviso (MOT-468). Por isso
// a leitura de uma lista que pode crescer vai em páginas até vir uma página vazia. O próximo pedido começa depois das
// linhas que de fato chegaram, não depois do tamanho pedido: se o teto do projeto for menor que a página, nenhuma linha
// se perde. A ordem tem de ser estável na função do banco (clipping.listar_materias ordena por publicado_em e id). O teto
// de páginas só existe para não girar para sempre se o servidor ignorar o intervalo: estourou, é erro, nunca lista
// cortada em silêncio.
export const TAMANHO_DA_PAGINA = 1000;
export const TETO_DE_PAGINAS = 200;

type Pagina = PromiseLike<{ data: unknown; error: { message: string; code?: string } | null }>;

export async function lerEmPaginas<T>(nome: string, pedir: (de: number, ate: number) => Pagina): Promise<T[]> {
  const linhas: T[] = [];
  for (let pagina = 0; pagina < TETO_DE_PAGINAS; pagina++) {
    const { data, error } = await pedir(linhas.length, linhas.length + TAMANHO_DA_PAGINA - 1);
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (data !== null && !Array.isArray(data)) throw new ErroDeLeitura(`${nome} não devolveu uma lista`);
    const lote = (data ?? []) as T[];
    if (!lote.length) return linhas;
    linhas.push(...lote);
  }
  throw new ErroDeLeitura(`${nome} passou de ${TETO_DE_PAGINAS} páginas de leitura`);
}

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
  async listarMaterias(marca) {
    return lerEmPaginas<Materia>("clipping.listar_materias", (de, ate) =>
      supabase().schema("clipping").rpc("listar_materias", { p_marca: marca }).range(de, ate),
    );
  },
  async lerCockpit(dia) {
    const { data, error } = await supabase().schema("cockpit").rpc("ler_painel_do_dia", { p_dia: dia });
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (data !== null && !Array.isArray(data)) throw new ErroDeLeitura("cockpit.ler_painel_do_dia não devolveu uma lista");
    const linhas = (data ?? []) as Array<{ painel: unknown }>;
    return linhas[0]?.painel ?? null;
  },
  async lerFila(dia) {
    const { data, error } = await supabase().schema("cockpit").rpc("ler_fila_do_dia", { p_dia: dia });
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (data !== null && !Array.isArray(data)) throw new ErroDeLeitura("cockpit.ler_fila_do_dia não devolveu uma lista");
    const linhas = (data ?? []) as Array<{ fila: unknown }>;
    return linhas[0]?.fila ?? null;
  },
  async lerRelacionamentos(dia) {
    const { data, error } = await supabase().schema("cockpit").rpc("ler_relacionamentos", { p_dia: dia });
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (data !== null && !Array.isArray(data)) throw new ErroDeLeitura("cockpit.ler_relacionamentos não devolveu uma lista");
    const linhas = (data ?? []) as Array<{ relacionamentos: unknown }>;
    return linhas[0]?.relacionamentos ?? null;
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
