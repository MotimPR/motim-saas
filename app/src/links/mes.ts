import type { Materia } from "../fonte";
import { situacao, tom } from "./materias";

// O mês pronto dos Links de PR (MOT-485; PRD do SaaS, seção 4, funcionalidade 7): os indicadores do relatório mensal
// calculados por mês a partir do que clipping.listar_materias já devolve. Sem React e sem frase: os textos vêm de
// textos_mes.json.
//
// Regra do módulo: dado que falta é "sem dado" (null), nunca zero. Um indicador só tem número quando ao menos uma
// matéria do período tem o campo preenchido; com parte preenchida, o número vem com a cobertura (x de y matérias).

// Os campos que clipping.listar_materias devolve além dos que a lista usa (Materia, em fonte.ts). Opcionais: a
// tela não pode quebrar se a função deixar de mandar algum, e campo ausente conta como não preenchido.
export interface CamposDoMes {
  tier?: number | null;
  tier_padrao?: number | null;
  alcance?: number | string | null;
  alcance_fonte?: string | null;
  backlink?: boolean | null;
  porta_voz?: string | null;
  pauta?: string | null;
  tipo_presenca?: string | null;
}
export type MateriaDoMes = Materia & CamposDoMes;

// Um indicador com cobertura: valor null = sem dado (nenhuma matéria do período tem o campo).
export interface Coberto<T> {
  valor: T | null;
  preenchidas: number;
  total: number;
}

export interface IndicadoresDoMes {
  mes: string; // AAAA-MM
  insercoes: number;
  porTipo: Array<[string, number]>;
  veiculos: number;
  linksVivos: Coberto<number>; // só conta matéria com checagem conclusiva (selo vivo, aviso ou morto)
  insercoesNoAno: number; // de janeiro até o mês, no mesmo ano
  tier1: Coberto<number>;
  tier2: Coberto<number>;
  backlinks: Coberto<number>;
  impactos: Coberto<number>;
  fontesDoAlcance: string[];
  porPortaVoz: Coberto<Array<[string, number]>>;
  porPauta: Coberto<Array<[string, number]>>;
}

export function mesDe(m: Pick<Materia, "publicado_em">): string {
  return m.publicado_em.slice(0, 7);
}

// Os meses que têm matéria, do mais novo para o mais antigo.
export function mesesComMateria(materias: Materia[]): string[] {
  return [...new Set(materias.map(mesDe))].sort().reverse();
}

function texto(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const t = v.trim();
  return t ? t : null;
}

// O tier da matéria; sem ele, o padrão do veículo. Valor fora de 1 a 3 (o check do banco) não conta.
export function tierEfetivo(m: MateriaDoMes): number | null {
  for (const v of [m.tier, m.tier_padrao]) {
    if (typeof v === "number" && Number.isInteger(v) && v >= 1 && v <= 3) return v;
  }
  return null;
}

function alcanceDe(m: MateriaDoMes): number | null {
  const v = typeof m.alcance === "string" ? (texto(m.alcance) === null ? null : Number(m.alcance)) : m.alcance;
  return typeof v === "number" && Number.isFinite(v) && v >= 0 ? v : null;
}

// A checagem disse algo sobre o link (vivo, aviso ou morto). Nunca checada, não pedida, bloqueada, robots, erro de
// rede e situação desconhecida (selo neutro) não dizem: não contam nem como viva nem como caída (revisão da #128, A1).
export function checadaDeFato(m: MateriaDoMes): boolean {
  return tom(situacao(m)) !== "neutro";
}

function coberto<T>(materias: MateriaDoMes[], preenchido: (m: MateriaDoMes) => boolean, calcular: (ms: MateriaDoMes[]) => T): Coberto<T> {
  const com = materias.filter(preenchido);
  return { valor: com.length ? calcular(com) : null, preenchidas: com.length, total: materias.length };
}

function contar(valores: string[]): Array<[string, number]> {
  const n = new Map<string, number>();
  for (const v of valores) n.set(v, (n.get(v) ?? 0) + 1);
  return [...n.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0], "pt-BR"));
}

export function indicadoresDoMes(materias: MateriaDoMes[], mes: string): IndicadoresDoMes {
  const doMes = materias.filter((m) => mesDe(m) === mes);
  const ano = mes.slice(0, 4);
  const insercoesNoAno = materias.filter((m) => {
    const k = mesDe(m);
    return k.slice(0, 4) === ano && k <= mes;
  }).length;
  const comTier = (m: MateriaDoMes) => tierEfetivo(m) !== null;
  return {
    mes,
    insercoes: doMes.length,
    porTipo: contar(doMes.map((m) => m.tipo_conteudo)),
    veiculos: new Set(doMes.map((m) => m.veiculo)).size,
    linksVivos: coberto(doMes, checadaDeFato, (ms) => ms.filter((m) => situacao(m) === "viva").length),
    insercoesNoAno,
    tier1: coberto(doMes, comTier, (ms) => ms.filter((m) => tierEfetivo(m) === 1).length),
    tier2: coberto(doMes, comTier, (ms) => ms.filter((m) => tierEfetivo(m) === 2).length),
    backlinks: coberto(doMes, (m) => typeof m.backlink === "boolean", (ms) => ms.filter((m) => m.backlink === true).length),
    impactos: coberto(doMes, (m) => alcanceDe(m) !== null, (ms) => ms.reduce((s, m) => s + alcanceDe(m)!, 0)),
    fontesDoAlcance: [...new Set(doMes.map((m) => (alcanceDe(m) !== null ? texto(m.alcance_fonte) : null)).filter((f): f is string => f !== null))].sort(),
    porPortaVoz: coberto(doMes, (m) => texto(m.porta_voz) !== null, (ms) => contar(ms.map((m) => texto(m.porta_voz)!))),
    porPauta: coberto(doMes, (m) => texto(m.pauta) !== null, (ms) => contar(ms.map((m) => texto(m.pauta)!))),
  };
}
