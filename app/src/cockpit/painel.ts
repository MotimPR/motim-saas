import TEXTOS_PADRAO from "./textos.json";

// O JSON de cockpit.ler_painel_do_dia (migração cockpit_1, MOT-455). Só contagens, datas, situações, canais, números de
// cadência e códigos de estratégia: a função não devolve dado de pessoa, e a tela só lê os campos abaixo.

export type Textos = typeof TEXTOS_PADRAO;
export { TEXTOS_PADRAO };

export type Contagem = Record<string, number>;

export interface PainelDoCockpit {
  versao: "cockpit_1";
  dia: string;
  escopo: string;
  estado_do_dia: {
    ultima_copia_situacao: string | null;
    ultima_copia_em_sp: string | null;
    ultima_copia_divergencias: number | null;
    ultimo_dia_com_envio: string | null;
    ultimo_dia_com_envio_ate_o_dia: string | null;
  };
  atividades: {
    toques_do_dia: number;
    cadencias_com_toque: number;
    respostas_humanas_do_dia: number;
    toques_do_dia_por_canal: Contagem;
    toques_do_dia_por_estrategia: Array<{ estrategia: string | null; cadencia: number; toques: number; por_canal: Contagem }>;
    serie_7_dias: Array<{ dia: string; toques: number; por_canal: Contagem }>;
    sem_dado: { email_de_sequencia: string; ligacao: string; meta_diaria_por_canal: string };
  };
  painel: {
    meta_do_mes: {
      mes_de: string;
      meta_realizadas_mes: number;
      realizadas_com_data_no_mes_ate_o_dia: number;
      realizadas_sem_data: number;
      realizada_oficial: string;
    };
    funil_acumulado_por_estrategia: Array<{
      estrategia: string | null;
      situacao_estrategia: string | null;
      empresas_trabalhadas: number;
      contatos_trabalhados: number;
      contatos_responderam: number;
      reunioes_pedidas: number;
      reunioes_marcadas: number;
      reunioes_realizadas: number;
    }>;
  };
}

export class PainelInvalido extends Error {}

const eObjeto = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const eNumero = (v: unknown): v is number => typeof v === "number" && Number.isFinite(v);
const eDia = (v: unknown): v is string => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v);
const eTexto = (v: unknown): v is string => typeof v === "string";

function contagem(v: unknown, onde: string): Contagem {
  if (!eObjeto(v) || !Object.values(v).every(eNumero)) throw new PainelInvalido(`${onde} não é uma contagem`);
  return v as Contagem;
}

function exigir(ok: boolean, onde: string): void {
  if (!ok) throw new PainelInvalido(`${onde} fora do formato`);
}

// Confere o formato antes de mostrar: um campo que falta ou muda de tipo vira o aviso de erro, nunca um zero na tela.
export function lerPainelDoCockpit(bruto: unknown): PainelDoCockpit {
  exigir(eObjeto(bruto), "painel");
  const p = bruto as Record<string, unknown>;
  exigir(p.versao === "cockpit_1", "versao");
  exigir(eDia(p.dia), "dia");
  const e = p.estado_do_dia;
  exigir(eObjeto(e), "estado_do_dia");
  const est = e as Record<string, unknown>;
  for (const k of ["ultimo_dia_com_envio", "ultimo_dia_com_envio_ate_o_dia"]) exigir(est[k] === null || eDia(est[k]), k);
  exigir(est.ultima_copia_divergencias === null || eNumero(est.ultima_copia_divergencias), "ultima_copia_divergencias");

  const a = p.atividades;
  exigir(eObjeto(a), "atividades");
  const at = a as Record<string, unknown>;
  for (const k of ["toques_do_dia", "cadencias_com_toque", "respostas_humanas_do_dia"]) exigir(eNumero(at[k]), k);
  contagem(at.toques_do_dia_por_canal, "toques_do_dia_por_canal");
  exigir(Array.isArray(at.toques_do_dia_por_estrategia), "toques_do_dia_por_estrategia");
  for (const x of at.toques_do_dia_por_estrategia as unknown[]) {
    exigir(eObjeto(x) && eNumero(x.cadencia) && eNumero(x.toques), "toques_do_dia_por_estrategia");
    contagem((x as Record<string, unknown>).por_canal, "por_canal");
  }
  exigir(Array.isArray(at.serie_7_dias), "serie_7_dias");
  for (const x of at.serie_7_dias as unknown[]) {
    exigir(eObjeto(x) && eDia(x.dia) && eNumero(x.toques), "serie_7_dias");
    contagem((x as Record<string, unknown>).por_canal, "por_canal");
  }
  const sd = at.sem_dado;
  exigir(eObjeto(sd) && eTexto(sd.email_de_sequencia) && eTexto(sd.ligacao) && eTexto(sd.meta_diaria_por_canal), "sem_dado");

  const pn = p.painel;
  exigir(eObjeto(pn), "painel");
  const m = (pn as Record<string, unknown>).meta_do_mes;
  exigir(
    eObjeto(m) &&
      eDia(m.mes_de) &&
      eNumero(m.meta_realizadas_mes) &&
      eNumero(m.realizadas_com_data_no_mes_ate_o_dia) &&
      eNumero(m.realizadas_sem_data) &&
      eTexto(m.realizada_oficial),
    "meta_do_mes",
  );
  const f = (pn as Record<string, unknown>).funil_acumulado_por_estrategia;
  exigir(Array.isArray(f), "funil_acumulado_por_estrategia");
  const numeros = [
    "empresas_trabalhadas",
    "contatos_trabalhados",
    "contatos_responderam",
    "reunioes_pedidas",
    "reunioes_marcadas",
    "reunioes_realizadas",
  ];
  for (const x of f as unknown[]) exigir(eObjeto(x) && numeros.every((k) => eNumero(x[k])), "funil_acumulado_por_estrategia");
  return bruto as PainelDoCockpit;
}

// Canais do maior para o menor, e em ordem alfabética no empate, para a tabela não mudar de ordem entre recargas.
export function canaisEmOrdem(c: Contagem): Array<[string, number]> {
  return Object.entries(c).sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0], "pt-BR"));
}

export function somar(c: Contagem): number {
  return Object.values(c).reduce((s, n) => s + n, 0);
}

export function numero(n: number): string {
  return n.toLocaleString("pt-BR");
}

// Estratégia em andamento ou em pausa não ganha marca; a encerrada, com cadência ainda ativa, ganha (passo 18).
export function estrategiaFechada(situacao: string | null): boolean {
  return situacao !== null && situacao !== "em_andamento" && situacao !== "em_pausa";
}
