// O bloco `relatorio` do painel (MOT-429, painel_relatorio.py): o que pode ir ao cliente no PDF, já no recorte fixo
// (últimas 4 semanas, perguntas que não citam a marca). A tela do relatório lê SÓ este bloco: nada do resto do
// painel (respostas, fontes, saúde da coleta, custo) chega a ela, nem por engano.
import type { Metrica } from "./tipos";

export interface IntervaloRelatorio {
  est: number | null;
  baixo: number | null;
  alto: number | null;
  x: number | null;
  n: number | null;
}

export interface ComparacaoRelatorio {
  est: number | null;
  baixo: number | null;
  alto: number | null;
  significativa: boolean;
  direcao: string | null;
  anterior: number | null;
}

export interface PresencaDaIa {
  respostas: number;
  recusadas: number;
  sem_medida: Metrica[];
  metricas: Partial<Record<Metrica, IntervaloRelatorio>>;
  comparacao: Partial<Record<Metrica, ComparacaoRelatorio | null>>;
}

// valor: [x, est, baixo, alto] do dia; media: [est, baixo, alto, x, n] da média de 5 dias.
export interface ValorDoDia {
  valor: [number, number, number, number] | null;
  media: [number, number, number, number, number] | null;
}

export type PontoDoRelatorio = { dia: string; n: number } & Partial<Record<Metrica, ValorDoDia>>;

export interface MarcaDoRelatorio {
  nome: string;
  papel: "marca" | "concorrente";
  aparicoes: number;
  fatia_de_mencoes: IntervaloRelatorio | null;
}

export interface UsoDeMateria {
  materia: number;
  respostas: number;
  citada: boolean;
  ias: string[];
}

export interface MateriaDoRelatorio {
  veiculo: string | null;
  tipo: string | null;
  publicado: string | null;
  titulo: string | null;
  url: string | null;
}

export interface Sinal {
  nivel: string;
  rotulo: string;
  barras: number;
  texto: string;
}

export interface SecaoDoRelatorio {
  titulo: string;
  resposta: string;
  sinal: Sinal;
  apoio?: string;
  por_ia?: Record<string, { resposta: string; sinal: Sinal; apoio?: string }>;
}

export const SECOES_DO_RELATORIO = ["presenca", "evolucao", "concorrentes", "materias", "confianca"] as const;
export type SecaoId = (typeof SECOES_DO_RELATORIO)[number];

const ROTULOS = [
  "ia", "faixa", "mudanca", "sem_medida", "marca", "presenca", "fatia", "veiculo", "materia", "publicado",
  "lida_em", "citada", "ias", "sim", "nao", "nenhuma_materia", "grafico", "sinal", "por_ia", "como_ler", "limites",
  "glossario",
] as const;
const ROTULOS_DA_COLETA = ["esperadas", "recebidas", "faltas", "rodadas"] as const;

export interface Rotulos extends Record<(typeof ROTULOS)[number], string> {
  coleta: Record<(typeof ROTULOS_DA_COLETA)[number], string>;
  unidades: { ponto: [string, string] };
  moldes: { faixa: string; oscilacao: string };
}

export interface TextosDoRelatorio {
  titulo: string;
  marca: string;
  periodo: string;
  rodada: string;
  recorte: string;
  metodo: string;
  por_que_o_recorte: string;
  incerteza: string;
  ias: Record<string, string>;
  metricas: Partial<Record<Metrica, { nome: string; definicao: string }>>;
  secoes: Record<SecaoId, SecaoDoRelatorio>;
  limites: string[];
  glossario: Array<{ termo: string; definicao: string }>;
  rotulos: Rotulos;
  rodape: string;
}

export interface Relatorio {
  versao: number;
  recorte: { janela: string; filtro: string };
  marca: string;
  motores: string[];
  dias: string[];
  presenca: Record<string, PresencaDaIa>;
  evolucao: {
    metricas: Metrica[];
    inicio_do_periodo: string | null;
    ias: Record<string, PontoDoRelatorio[]>;
    trocas_de_modelo: Record<string, string[]>;
  };
  concorrentes: Record<string, { respostas: number; aparicoes_total: number; marcas: MarcaDoRelatorio[] }>;
  materias: {
    cadastradas: number;
    lista: MateriaDoRelatorio[];
    por_ia: Record<string, { sem_medida: true } | { respostas: number; lidas: number; citadas: number; usos: UsoDeMateria[] }>;
  };
  confianca: { esperadas: number; recebidas: number; faltas: number; rodadas: number };
  textos: TextosDoRelatorio;
}

// A versão do bloco que esta tela sabe desenhar. A 1 (PR 1 do MOT-429) não tinha os rótulos da tela.
export const VERSAO_DO_RELATORIO = 2;

export type ConferenciaDoRelatorio = { ok: true; relatorio: Relatorio } | { ok: false; motivo: string };

function objeto(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function texto(raiz: Record<string, unknown>, caminho: string[]): boolean {
  let v: unknown = raiz;
  for (const c of caminho) {
    if (!objeto(v) || !Object.hasOwn(v, c)) return false;
    v = v[c];
  }
  return typeof v === "string";
}

// Confere o que a tela lê. Falta vira aviso no lugar do relatório, com o caminho que faltou, em vez de PDF pela metade.
export function conferirRelatorio(leitura: unknown): ConferenciaDoRelatorio {
  if (!objeto(leitura) || !objeto(leitura.relatorio)) {
    return { ok: false, motivo: "Esta rodada foi gravada antes do relatório para o cliente. Ele aparece a partir da próxima rodada gravada." };
  }
  const r = leitura.relatorio;
  if (r.versao !== VERSAO_DO_RELATORIO) {
    return { ok: false, motivo: `O relatório desta rodada está na versão ${String(r.versao)}, que esta tela não sabe mostrar. Ele aparece certo a partir da próxima rodada gravada.` };
  }
  const faltas: string[] = [];
  const exigir = (caminho: string[]) => {
    if (!texto(r, caminho)) faltas.push(caminho.join("."));
  };
  for (const c of ["titulo", "marca", "periodo", "rodada", "recorte", "metodo", "por_que_o_recorte", "incerteza", "rodape"]) {
    exigir(["textos", c]);
  }
  for (const c of ROTULOS) exigir(["textos", "rotulos", c]);
  for (const c of ROTULOS_DA_COLETA) exigir(["textos", "rotulos", "coleta", c]);
  for (const c of ["faixa", "oscilacao"]) exigir(["textos", "rotulos", "moldes", c]);
  for (const s of SECOES_DO_RELATORIO) {
    for (const c of ["titulo", "resposta"]) exigir(["textos", "secoes", s, c]);
    exigir(["textos", "secoes", s, "sinal", "texto"]);
  }
  const motores = Array.isArray(r.motores) ? (r.motores as unknown[]).filter((m): m is string => typeof m === "string") : [];
  if (!motores.length) faltas.push("motores");
  for (const m of [...motores, "soma"]) {
    exigir(["textos", "ias", m]);
    if (!objeto(r.presenca) || !objeto(r.presenca[m])) faltas.push(`presenca.${m}`);
    if (!objeto(r.concorrentes) || !objeto(r.concorrentes[m])) faltas.push(`concorrentes.${m}`);
  }
  if (!objeto(r.evolucao) || !objeto(r.evolucao.ias)) faltas.push("evolucao.ias");
  else if (!objeto(r.evolucao.trocas_de_modelo)) faltas.push("evolucao.trocas_de_modelo");
  if (!objeto(r.materias) || !Array.isArray(r.materias.lista) || !objeto(r.materias.por_ia)) faltas.push("materias");
  if (!objeto(r.confianca)) faltas.push("confianca");
  if (faltas.length) {
    return { ok: false, motivo: `O relatório gravado veio num formato que esta tela não sabe mostrar (falta "${faltas[0]}").` };
  }
  return { ok: true, relatorio: r as unknown as Relatorio };
}
