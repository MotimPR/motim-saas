import { ErroDeGravacao, type LinhaDeMeta, type MetasDoCliente, type MudancaDeMeta } from "../fonte";
import type { Coberto, IndicadoresDoMes } from "./mes";

// As metas de cada cliente (MOT-515), sem React e sem frase: os ciclos do contrato, o alcançado do mês contra o ritmo, a
// conferência dos formulários e a tradução do erro do banco. As frases vêm de textos.json (bloco "metas").
//
// Decisões do Felipe: a meta é a do ciclo do contrato, e o mês mostra o ritmo, que é a meta ÷ os meses (D8, 18/12/2026); com
// ritmo abaixo de 2, contagem em vez de percentual (D8), e quem diz isso é o banco (em_contagem); ciclo de meses cheios,
// nunca dois no mesmo mês; 8 indicadores; todo membro cadastra e corrige, com motivo e histórico; e-mail de quem cadastrou e
// de quem corrigiu na tela (25/12/2026). O alcançado nunca é gravado: sai das matérias, com as contas de mes.ts.

export const INDICADORES = ["total", "tier_1", "tier_2", "tier_2_especializado", "tier_2_regional", "tier_3", "entrevistas", "backlinks"] as const;
export type Indicador = (typeof INDICADORES)[number];
export const META_MAXIMA = 100_000;
export const MESES_MAXIMOS = 24;
export const ANO_MINIMO = 2020;
export const ANO_MAXIMO = 2100;
export const MOTIVO_MAXIMO = 500;

export interface Meta {
  indicador: Indicador;
  valor: number;
  ritmo: number;
  emContagem: boolean;
  criadoEm: string;
  criadoPor: string | null;
}
export interface Ciclo {
  id: number;
  inicio: string; // AAAA-MM-01
  fim: string; // AAAA-MM-DD, o último dia do mês
  meses: number;
  metas: Meta[]; // na ordem de INDICADORES
}

const eIndicador = (v: string): v is Indicador => (INDICADORES as readonly string[]).includes(v);

// As linhas de clipping.listar_metas em ciclos, do mais novo ao mais antigo. Ciclo sem meta vem numa linha com o indicador nulo.
export function ciclosDe(linhas: LinhaDeMeta[]): Ciclo[] {
  const ciclos = new Map<number, Ciclo>();
  for (const l of linhas) {
    const id = Number(l.ciclo_id);
    const c = ciclos.get(id) ?? { id, inicio: l.inicio, fim: l.fim, meses: l.meses, metas: [] };
    ciclos.set(id, c);
    if (l.indicador !== null && eIndicador(l.indicador) && l.valor !== null) {
      c.metas.push({
        indicador: l.indicador,
        valor: l.valor,
        ritmo: Number(l.ritmo_mensal),
        emContagem: l.em_contagem === true,
        criadoEm: l.criado_em ?? "",
        criadoPor: l.criado_por_email,
      });
    }
  }
  for (const c of ciclos.values()) c.metas.sort(naOrdemDosIndicadores);
  return [...ciclos.values()].sort(doMaisNovo);
}
const naOrdemDosIndicadores = (a: Meta, b: Meta) => INDICADORES.indexOf(a.indicador) - INDICADORES.indexOf(b.indicador);
const doMaisNovo = (a: Ciclo, b: Ciclo) => (a.inicio < b.inicio ? 1 : -1);

// O ciclo e a meta do formulário aberto continuam no lugar deles mesmo que a releitura não os traga mais: sem isso o formulário
// muda de lugar na tela e perde o que a pessoa digitou. cicloSumiu e metaSumiu dizem o que já não existe, para a tela não mostrar valor velho.
export function comOAberto(ciclos: Ciclo[], ciclo: Ciclo | null, meta: Meta | null): { ciclos: Ciclo[]; cicloSumiu: boolean; metaSumiu: boolean } {
  if (!ciclo) return { ciclos, cicloSumiu: false, metaSumiu: false };
  const atual = ciclos.find((c) => c.id === ciclo.id);
  const metas = atual?.metas ?? [];
  const metaSumiu = !!meta && !metas.some((m) => m.indicador === meta.indicador);
  if (atual && !metaSumiu) return { ciclos, cicloSumiu: false, metaSumiu };
  const mantido = { ...(atual ?? ciclo), metas: metaSumiu ? [...metas, meta].sort(naOrdemDosIndicadores) : metas };
  return { ciclos: [...ciclos.filter((c) => c.id !== ciclo.id), mantido].sort(doMaisNovo), cicloSumiu: !atual, metaSumiu };
}

export function cicloDoMes(ciclos: Ciclo[], mes: string): Ciclo | null {
  return ciclos.find((c) => c.inicio.slice(0, 7) <= mes && mes <= c.fim.slice(0, 7)) ?? null;
}

const mesDoIndice = (i: number) => `${Math.floor(i / 12)}-${String((i % 12) + 1).padStart(2, "0")}`;
const indiceDoMes = (mes: string) => Number(mes.slice(0, 4)) * 12 + Number(mes.slice(5, 7)) - 1;

// Os meses dos ciclos que já começaram, até o mês de hoje: o mês com meta e sem matéria também se escolhe na tela.
export function mesesDosCiclos(ciclos: Ciclo[], hoje: string): string[] {
  const teto = indiceDoMes(hoje);
  return ciclos.flatMap((c) => {
    const de = indiceDoMes(c.inicio);
    const n = Math.min(indiceDoMes(c.fim), teto) - de + 1;
    return Array.from({ length: Math.max(0, n) }, (_, i) => mesDoIndice(de + i));
  });
}

// O alcançado de cada indicador, com as contas que o mês pronto já faz.
export function alcancado(ind: IndicadoresDoMes, indicador: Indicador): Coberto<number> {
  switch (indicador) {
    case "total":
      return { valor: ind.insercoes, preenchidas: ind.insercoes, total: ind.insercoes };
    case "tier_1":
      return ind.tiers.tier1;
    case "tier_2":
      return ind.tiers.tier2;
    case "tier_2_especializado":
      return ind.tiers.especializado;
    case "tier_2_regional":
      return ind.tiers.regional;
    case "tier_3":
      return ind.tiers.tier3;
    case "entrevistas":
      return ind.entrevistas;
    case "backlinks":
      return ind.backlinks;
  }
}

// O alcançado ÷ o ritmo, pela conta sem arredondar (alcançado × meses ÷ meta), em pontos inteiros. Quem não chegou ao ritmo
// nunca lê 100%, nem quem fez alguma coisa lê 0%.
export function percentualDoRitmo(n: number, meta: Meta, meses: number): number {
  const x = (n * meses * 100) / meta.valor;
  if (x > 0 && x < 1) return 1;
  return x < 100 ? Math.min(99, Math.round(x)) : Math.floor(x);
}

// ---------------------------------------------------------------------------------------------------------------------
// Quem cadastrou e quem corrigiu

export interface Autoria {
  cadastro: { em: string; por: string | null } | null; // null = o histórico lido não traz o cadastro
  retiradaAntes: { em: string; por: string | null } | null; // a meta já tinha sido tirada deste ciclo
  correcao: MudancaDeMeta | null; // a última depois do cadastro
}

// O período de hoje do ciclo, para o histórico dizer de qual ciclo é cada meta; de ciclo que não existe mais, o último que teve.
export function periodoDoCiclo(ciclos: Ciclo[], historico: MudancaDeMeta[], id: number): Pick<Ciclo, "inicio" | "fim"> | null {
  const atual = ciclos.find((c) => c.id === id);
  if (atual) return atual;
  const h = historico.filter((m) => m.objeto === "ciclo" && Number(m.ciclo_id) === id).at(-1);
  const [inicio, fim] = [h?.inicio_depois ?? h?.inicio_antes, h?.fim_depois ?? h?.fim_antes];
  return inicio && fim ? { inicio, fim } : null;
}

export function autoriaDoCiclo(historico: MudancaDeMeta[], ciclo: number): Autoria {
  const h = historico.filter((m) => m.objeto === "ciclo" && Number(m.ciclo_id) === ciclo);
  const cadastro = h.find((m) => m.inicio_antes === null);
  return {
    cadastro: cadastro ? { em: cadastro.mudado_em, por: cadastro.mudado_por_email } : null,
    retiradaAntes: null,
    correcao: h.filter((m) => m.inicio_antes !== null && m.inicio_depois !== null).at(-1) ?? null,
  };
}

// listar_metas mostra como nunca corrigida a meta tirada e cadastrada de novo: a linha é outra. O histórico conta o resto.
export function autoriaDaMeta(historico: MudancaDeMeta[], ciclo: number, meta: Meta): Autoria {
  const h = historico.filter((m) => m.objeto === "meta" && Number(m.ciclo_id) === ciclo && m.indicador === meta.indicador);
  const inicio = h.map((m) => m.valor_antes === null).lastIndexOf(true);
  const retirada = h.slice(0, Math.max(0, inicio)).filter((m) => m.valor_depois === null).at(-1);
  return {
    cadastro: { em: meta.criadoEm, por: meta.criadoPor },
    retiradaAntes: retirada ? { em: retirada.mudado_em, por: retirada.mudado_por_email } : null,
    correcao: h.slice(inicio + 1).filter((m) => m.valor_antes !== null && m.valor_depois !== null).at(-1) ?? null,
  };
}

// ---------------------------------------------------------------------------------------------------------------------
// Os formulários

// O período como está nos campos: mês "01" a "12" e ano "AAAA"; "" = não escolhido.
export interface RascunhoDeCiclo {
  mesInicio: string;
  anoInicio: string;
  mesFim: string;
  anoFim: string;
  motivo: string;
}
export const CICLO_VAZIO: RascunhoDeCiclo = { mesInicio: "", anoInicio: "", mesFim: "", anoFim: "", motivo: "" };

export function rascunhoDoCiclo(c: Ciclo): RascunhoDeCiclo {
  return { mesInicio: c.inicio.slice(5, 7), anoInicio: c.inicio.slice(0, 4), mesFim: c.fim.slice(5, 7), anoFim: c.fim.slice(0, 4), motivo: "" };
}

// Os anos da escolha: de 2 antes a 3 depois de hoje, mais os que o ciclo já tem.
export function anosParaEscolher(hoje: string, ciclo: Ciclo | null): string[] {
  const ano = Number(hoje.slice(0, 4));
  const anos = new Set(Array.from({ length: 6 }, (_, i) => ano - 2 + i).filter((a) => a >= ANO_MINIMO && a <= ANO_MAXIMO));
  if (ciclo) [ciclo.inicio, ciclo.fim].forEach((d) => anos.add(Number(d.slice(0, 4))));
  return [...anos].sort((a, b) => a - b).map(String);
}

export type ProblemaDaMeta = "inicio" | "fim" | "ordem" | "duracao" | "ocupado" | "mesmo_periodo" | "motivo" | "motivo_longo" | "indicador" | "valor" | "mesmo_valor";
type Problemas<C extends string> = Partial<Record<C, ProblemaDaMeta>>;

// O motivo sem espaço nem marca invisível nas pontas, que o banco também não conta.
export function motivoLimpo(texto: string): string {
  return texto.replace(/^[\s\p{Cc}\p{Cf}]+|[\s\p{Cc}\p{Cf}]+$/gu, "");
}

function problemaDoMotivo(motivo: string): ProblemaDaMeta | undefined {
  if (!motivo) return "motivo";
  return [...motivo].length > MOTIVO_MAXIMO ? "motivo_longo" : undefined;
}

function ultimoDia(mes: string): string {
  return new Date(Date.UTC(Number(mes.slice(0, 4)), Number(mes.slice(5, 7)), 0)).toISOString().slice(0, 10);
}

export type ConferenciaDoCiclo =
  | { ok: true; inicio: string; fim: string; motivo: string }
  | { ok: false; problemas: Problemas<"inicio" | "fim" | "motivo">; outro?: Ciclo };

// original: o ciclo em correção, que pede motivo e não conta como ocupado; null no cadastro.
export function conferirCiclo(r: RascunhoDeCiclo, ciclos: Ciclo[], original: Ciclo | null): ConferenciaDoCiclo {
  const problemas: Problemas<"inicio" | "fim" | "motivo"> = {};
  const motivo = motivoLimpo(r.motivo);
  if (!r.mesInicio || !r.anoInicio) problemas.inicio = "inicio";
  if (!r.mesFim || !r.anoFim) problemas.fim = "fim";
  const de = `${r.anoInicio}-${r.mesInicio}`;
  const ate = `${r.anoFim}-${r.mesFim}`;
  let outro: Ciclo | undefined;
  if (!problemas.inicio && !problemas.fim) {
    if (ate < de) problemas.fim = "ordem";
    else if (indiceDoMes(ate) - indiceDoMes(de) + 1 > MESES_MAXIMOS) problemas.fim = "duracao";
    else if (original && de === original.inicio.slice(0, 7) && ate === original.fim.slice(0, 7)) problemas.fim = "mesmo_periodo";
    else {
      outro = ciclos.find((c) => c.id !== original?.id && c.inicio.slice(0, 7) <= ate && de <= c.fim.slice(0, 7));
      if (outro) problemas.fim = "ocupado";
    }
  }
  if (original) {
    const p = problemaDoMotivo(motivo);
    if (p) problemas.motivo = p;
  }
  if (Object.keys(problemas).length) return { ok: false, problemas, outro };
  return { ok: true, inicio: de + "-01", fim: ultimoDia(ate), motivo };
}

export type ConferenciaDaMeta =
  | { ok: true; indicador: Indicador; valor: number; motivo: string | null }
  | { ok: false; problemas: Problemas<"indicador" | "valor" | "motivo"> };

// O valor é sempre um número: campo vazio é problema, nunca nulo, porque para o banco nulo tira a meta (retirar tem botão
// próprio). original: a meta em correção; null no cadastro, que não pede motivo.
export function conferirMeta(r: { indicador: string; valor: string; motivo: string }, original: Meta | null): ConferenciaDaMeta {
  const problemas: Problemas<"indicador" | "valor" | "motivo"> = {};
  const bruto = r.valor.trim();
  // Ponto e espaço só como separador de milhar, como no alcance (lancamento.ts): "1,5" e "1.5" não viram 15.
  const digitos = /^\d{1,3}([.\s]\d{3})+$/.test(bruto) ? bruto.replace(/[.\s]/g, "") : bruto;
  const valor = /^\d{1,9}$/.test(digitos) ? Number(digitos) : 0;
  if (!eIndicador(r.indicador)) problemas.indicador = "indicador";
  if (valor < 1 || valor > META_MAXIMA) problemas.valor = "valor";
  else if (original && valor === original.valor) problemas.valor = "mesmo_valor";
  const motivo = motivoLimpo(r.motivo);
  if (original) {
    const p = problemaDoMotivo(motivo);
    if (p) problemas.motivo = p;
  }
  if (Object.keys(problemas).length) return { ok: false, problemas };
  return { ok: true, indicador: r.indicador as Indicador, valor, motivo: original ? motivo : null };
}

export function conferirRetirada(texto: string): { ok: true; motivo: string } | { ok: false; problema: ProblemaDaMeta } {
  const motivo = motivoLimpo(texto);
  const problema = problemaDoMotivo(motivo);
  return problema ? { ok: false, problema } : { ok: true, motivo };
}

// O erro do banco na chave de textos.json (metas.erros), com o ciclo que já ocupa o período quando ele está na lista lida.
export type ErroDaMeta = {
  chave: "ocupado" | "sem_permissao" | "sem_cliente" | "sumiu" | "recusado" | "outro";
  ciclo?: Ciclo;
  texto?: string; // a frase que o próprio erro traz (fonte que não grava)
};

export function erroDaMeta(e: unknown, ciclos: Ciclo[]): ErroDaMeta {
  if (!(e instanceof ErroDeGravacao)) {
    const texto = e instanceof Error ? (e as { textoDaTela?: unknown }).textoDaTela : undefined;
    return typeof texto === "string" && texto ? { chave: "outro", texto } : { chave: "outro" };
  }
  switch (e.codigo) {
    case "23505": {
      const id = Number(/\bciclo (\d+)\b/.exec(e.detalhe ?? "")?.[1]);
      return { chave: "ocupado", ciclo: ciclos.find((c) => c.id === id) };
    }
    case "42501":
      return { chave: "sem_permissao" };
    case "23503":
      return { chave: "sem_cliente" };
    case "P0002":
      return { chave: "sumiu" };
    // A tela já conferiu os campos: se o banco recusou, o mais provável é outra pessoa ter mudado o ciclo ou a meta antes.
    case "23514":
    case "23502":
    case "22003":
    case "22P02":
      return { chave: "recusado" };
    default:
      return { chave: "outro" };
  }
}

export type { MetasDoCliente };
