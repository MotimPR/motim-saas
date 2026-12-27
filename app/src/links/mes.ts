import type { Audiencia, CadastroDoCliente, Materia, TierDaMateria } from "../fonte";
import { situacao, tom } from "./materias";

// O mês pronto dos Links de PR (MOT-485; PRD do SaaS, seção 4, funcionalidade 7): os indicadores do relatório mensal
// calculados por mês a partir do que clipping.listar_materias já devolve. Sem React e sem frase: os textos vêm de
// textos_mes.json.
//
// Regra do módulo: dado que falta é "sem dado" (null), nunca zero. Um indicador só tem número quando ao menos uma
// matéria do período tem o campo preenchido; com parte preenchida, o número vem com a cobertura (x de y matérias).
//
// A audiência é do veículo, não da matéria (MOT-514, D7 do Felipe em 18/12/2026): vem do histórico de medições
// (clipping.listar_audiencias), cada site conta uma vez no mês e nunca vira valor em reais. O alcance gravado na
// matéria (planilha, sem medição) não entra mais em conta nenhuma.
//
// O tier é o efetivo do banco (clipping.listar_tiers, MOT-519): a regra das camadas mora lá, e aqui nada a recalcula. Em
// Tier 1 e Tier 2 só conta o tipo matéria (DECIDIDO pelo Felipe em 24/12/2026, MOT-519).
//
// Entrevista, porta-voz e pauta vêm do cadastro (MOT-512; D5, D10 e D11 do Felipe em 18/12/2026), nunca do texto livre que
// a matéria ainda guarda.

// Os campos que clipping.listar_materias devolve além dos que a lista usa (Materia, em fonte.ts). Opcionais: a
// tela não pode quebrar se a função deixar de mandar algum, e campo ausente conta como não preenchido.
export interface CamposDoMes {
  tier?: number | null; // o gravado na matéria; só o formulário usa, para devolvê-lo na correção
  alcance?: number | string | null; // só o formulário usa (lancamento.ts); não é audiência medida
  alcance_fonte?: string | null;
  backlink?: boolean | null;
  tipo_presenca?: string | null;
}
export type MateriaDoMes = Materia & CamposDoMes;

// Um indicador com cobertura: valor null = sem dado (nenhuma matéria do período tem o campo).
export interface Coberto<T> {
  valor: T | null;
  preenchidas: number;
  total: number;
}

// As duas regras do Felipe em 23/12/2026 (DECIDIDO no MOT-514): só o tráfego de busca estimado pelo Semrush entra na soma,
// porque métricas e fontes diferentes não se somam; e, sem medição no próprio mês, vale a última de até 3 meses antes.
// Medição posterior ao mês nunca entra; uma do próprio mês ou dos 3 anteriores que chegue depois
// muda o número só se for a mais nova do veículo até o mês.
// E as do MOT-541, do mesmo dia: cada site conta uma vez, mesmo com matéria em dois veículos dele; site que é parte de outro
// (folha.uol.com.br e uol.com.br) não soma quando o portal já está na conta; zero medido é "sem dado", e não volta para a
// medição mais velha. Só vale a base do Brasil: números de bases diferentes não se somam.
export const METRICA_DA_AUDIENCIA = "trafego_de_busca";
export const FONTE_DA_AUDIENCIA = "semrush";
export const BASE_DA_AUDIENCIA = "br";
export const MESES_DE_VIGENCIA = 3;

export interface AudienciaDoMes {
  valor: number | null; // a soma, um valor por site; null = nenhum veículo do mês tem medição vigente
  veiculos: number;
  semDado: number; // sem medição vigente da métrica, da fonte e da base da regra, ou com zero medido
  soOutraMedida: number; // dos sem dado, os que têm medição vigente só de outra métrica, fonte ou base
  meses: string[]; // os meses (AAAA-MM) das medições somadas, do mais antigo ao mais novo, sem repetir
}

export const TIPO_MATERIA = "materia"; // o único tipo que conta em tier e em entrevista
export const CAMADAS = ["materia", "cliente", "setor", "veiculo"] as const;

// Uma linha de tier: quantas matérias, com a cobertura, e quantas cada camada decidiu (só as que decidiram alguma, na
// ordem em que uma vale por cima da outra).
export interface ContagemDeTier extends Coberto<number> {
  camadas: Array<[string, number]>;
}

export interface TiersDoMes {
  tier1: ContagemDeTier;
  especializado: ContagemDeTier;
  regional: ContagemDeTier;
  tier2: ContagemDeTier; // os dois subtipos e o sem subtipo, somados: é o que a meta de Tier 2 conta (MOT-515)
  tier3: ContagemDeTier;
  semSubtipo: ContagemDeTier; // tier 2 sem subtipo: o tier veio da matéria, e a camada logo abaixo dela não dá 2
  naoLidas: number; // matérias que a leitura dos tiers não trouxe (as duas listas são lidas em momentos diferentes): não é "sem tier"
  outrosTipos: Array<[string, number]>; // as inserções do mês que ficam fora do tier, por tipo de conteúdo
}

// Entrevista é a matéria publicada em que o porta-voz falou com o jornalista (D5). O banco aceita a marca em outros tipos de
// conteúdo; esses ficam fora da conta, com a quantidade.
export interface EntrevistasDoMes extends Coberto<number> {
  outrosTipos: Array<[string, number]>;
}

// Quem teve fala na matéria ou a assinou (D10). Com vários na mesma matéria, ela conta uma vez para cada um. Mencionado sem
// fala sai à parte. Nome null = porta-voz que o cadastro lido não tem.
export interface PorPortaVoz extends Coberto<Array<[string | null, number]>> {
  semPortaVoz: number; // matéria classificada e sem porta-voz nenhum, que não é o mesmo que não preenchida
  mencionados: Array<[string | null, number]>;
  comVarios: boolean; // alguma matéria contou para mais de um: a soma passa do total
}

export interface PautaDoMes {
  nome: string | null; // null = pauta que o cadastro lido não tem
  origem: string | null;
  materias: number;
  entrevistas: Coberto<number>; // o total conta só o tipo matéria, e pode ser menor que materias
  backlinks: Coberto<number>;
}

export interface IndicadoresDoMes {
  mes: string; // AAAA-MM
  insercoes: number;
  porTipo: Array<[string, number]>;
  veiculos: number;
  linksVivos: Coberto<number>; // só conta matéria com checagem conclusiva (selo vivo, aviso ou morto)
  insercoesNoAno: number; // de janeiro até o mês, no mesmo ano
  tiers: TiersDoMes;
  backlinks: Coberto<number>;
  audiencia: AudienciaDoMes;
  entrevistas: EntrevistasDoMes;
  porPortaVoz: PorPortaVoz;
  porPauta: Coberto<PautaDoMes[]>;
}

export function mesDe(m: Pick<Materia, "publicado_em">): string {
  return m.publicado_em.slice(0, 7);
}

// Os meses que têm matéria, do mais novo para o mais antigo.
export function mesesComMateria(materias: Materia[]): string[] {
  return [...new Set(materias.map(mesDe))].sort().reverse();
}

// O número da medição, zero incluído; negativo ou ilegível não é medição.
function valorMedido(a: Audiencia): number | null {
  const v = typeof a.valor === "string" && a.valor.trim() ? Number(a.valor) : a.valor;
  return typeof v === "number" && Number.isFinite(v) && v >= 0 ? v : null;
}

// AAAA-MM (ou AAAA-MM-DD) em número de meses, para a conta da vigência atravessar o ano.
function emMeses(mes: string): number {
  return Number(mes.slice(0, 4)) * 12 + Number(mes.slice(5, 7));
}

// O site é parte do portal: um subdomínio dele, ou uma seção dele ou de um subdomínio.
function parteDe(site: string, portal: string): boolean {
  if (site === portal || portal.includes("/")) return false;
  const host = site.split("/")[0]!;
  return host === portal || host.endsWith("." + portal);
}

export function audienciaDoMes(veiculos: Iterable<string>, audiencias: Audiencia[], mes: string): AudienciaDoMes {
  const distintos = new Set(veiculos);
  // a medição mais nova de cada site, e o site de cada veículo; medição sem site conta como um site só daquele veículo
  const porSite = new Map<string, Audiencia>();
  const siteDe = new Map<string, string>();
  const comOutra = new Set<string>();
  for (const a of audiencias) {
    const idade = emMeses(mes) - emMeses(a.mes_referencia);
    const valor = valorMedido(a);
    if (!distintos.has(a.veiculo) || valor === null || !(idade >= 0 && idade <= MESES_DE_VIGENCIA)) continue;
    if (a.metrica !== METRICA_DA_AUDIENCIA || a.fonte !== FONTE_DA_AUDIENCIA || (a.base ?? BASE_DA_AUDIENCIA) !== BASE_DA_AUDIENCIA) {
      if (valor > 0) comOutra.add(a.veiculo);
      continue;
    }
    const site = a.site ?? "veículo: " + a.veiculo;
    siteDe.set(a.veiculo, site);
    const atual = porSite.get(site);
    if (!atual || a.mes_referencia > atual.mes_referencia) porSite.set(site, a);
  }
  const comValor = [...porSite].filter(([, a]) => valorMedido(a)! > 0);
  const sites = comValor.map(([site]) => site);
  const usadas = comValor.filter(([site]) => !sites.some((outro) => parteDe(site, outro))).map(([, a]) => a);
  const comDado = [...siteDe.values()].filter((site) => sites.includes(site)).length;
  return {
    valor: usadas.length ? usadas.reduce((s, a) => s + valorMedido(a)!, 0) : null,
    veiculos: distintos.size,
    semDado: distintos.size - comDado,
    soOutraMedida: [...comOutra].filter((v) => !siteDe.has(v)).length,
    meses: [...new Set(usadas.map((a) => a.mes_referencia.slice(0, 7)))].sort(),
  };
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

function contar<T extends string | null>(valores: T[]): Array<[T, number]> {
  const n = new Map<T, number>();
  for (const v of valores) n.set(v, (n.get(v) ?? 0) + 1);
  return [...n.entries()].sort((a, b) => b[1] - a[1] || (a[0] ?? "").localeCompare(b[0] ?? "", "pt-BR"));
}

function tiposForaDaConta(ms: MateriaDoMes[]): Array<[string, number]> {
  return contar(ms.filter((m) => m.tipo_conteudo !== TIPO_MATERIA).map((m) => m.tipo_conteudo));
}

// Os tiers das matérias do mês. Tier fora de 1 a 3 conta como sem tier; matéria que a leitura não trouxe vai para naoLidas.
function tiersDoMes(doMes: MateriaDoMes[], tiers: TierDaMateria[]): TiersDoMes {
  const porId = new Map(tiers.map((t) => [t.materia_id, t]));
  const contam = doMes.filter((m) => m.tipo_conteudo === TIPO_MATERIA);
  const comTier = contam.flatMap((m) => {
    const t = porId.get(m.id);
    return t && (t.tier === 1 || t.tier === 2 || t.tier === 3) ? [t] : [];
  });
  const linha = (conta: (t: TierDaMateria) => boolean): ContagemDeTier => {
    const contadas = comTier.filter(conta);
    return {
      valor: comTier.length ? contadas.length : null,
      preenchidas: comTier.length,
      total: contam.length,
      camadas: CAMADAS.map((c): [string, number] => [c, contadas.filter((t) => t.camada === c).length]).filter(([, n]) => n > 0),
    };
  };
  const subtipo = (t: TierDaMateria) => (t.subtipo_tier2 === "especializado" || t.subtipo_tier2 === "regional_premium" ? t.subtipo_tier2 : null);
  return {
    tier1: linha((t) => t.tier === 1),
    especializado: linha((t) => t.tier === 2 && subtipo(t) === "especializado"),
    regional: linha((t) => t.tier === 2 && subtipo(t) === "regional_premium"),
    tier2: linha((t) => t.tier === 2),
    tier3: linha((t) => t.tier === 3),
    semSubtipo: linha((t) => t.tier === 2 && subtipo(t) === null),
    naoLidas: contam.filter((m) => !porId.has(m.id)).length,
    outrosTipos: tiposForaDaConta(doMes),
  };
}

const CADASTRO_VAZIO: CadastroDoCliente = { participacoes: [], portaVozes: [], pautas: [] };

function cadastroDoMes(doMes: MateriaDoMes[], cadastro: CadastroDoCliente): Pick<IndicadoresDoMes, "entrevistas" | "porPortaVoz" | "porPauta"> {
  const porId = new Map(cadastro.participacoes.map((p) => [p.materia_id, p]));
  const classificada = (m: MateriaDoMes) => (porId.get(m.id)?.participacao ?? null) !== null;
  const entrevista = (m: MateriaDoMes) => porId.get(m.id)?.participacao === "entrevista";
  const eMateria = (m: MateriaDoMes) => m.tipo_conteudo === TIPO_MATERIA;
  const contarEntrevistas = (ms: MateriaDoMes[]) => coberto(ms.filter(eMateria), classificada, (com) => com.filter(entrevista).length);

  const nomeDe = new Map(cadastro.portaVozes.map((p) => [p.id, p.nome]));
  const vozes = (m: MateriaDoMes) => porId.get(m.id)?.porta_vozes ?? [];
  const comFala = (m: MateriaDoMes) => vozes(m).filter((v) => v.papel !== "mencionado");
  const nomes = (vs: Array<{ id: number }>) => vs.map((v) => nomeDe.get(v.id) ?? null);

  const pautaDe = new Map(cadastro.pautas.map((p) => [p.id, p]));
  const idDaPauta = (m: MateriaDoMes) => porId.get(m.id)?.pauta_id ?? null;
  const porPauta = (com: MateriaDoMes[]): PautaDoMes[] =>
    [...new Set(com.map((m) => idDaPauta(m)!))]
      .map((id) => {
        const ms = com.filter((m) => idDaPauta(m) === id);
        const p = pautaDe.get(id);
        return { nome: p?.nome ?? null, origem: p?.origem ?? null, materias: ms.length, entrevistas: contarEntrevistas(ms), backlinks: contarBacklinks(ms) };
      })
      .sort((a, b) => b.materias - a.materias || (a.nome ?? "").localeCompare(b.nome ?? "", "pt-BR"));

  return {
    entrevistas: { ...contarEntrevistas(doMes), outrosTipos: tiposForaDaConta(doMes.filter(entrevista)) },
    porPortaVoz: {
      ...coberto(doMes, (m) => classificada(m) || vozes(m).length > 0, (com) => contar(com.flatMap((m) => nomes(comFala(m))))),
      semPortaVoz: doMes.filter((m) => classificada(m) && vozes(m).length === 0).length,
      mencionados: contar(doMes.flatMap((m) => nomes(vozes(m).filter((v) => v.papel === "mencionado")))),
      comVarios: doMes.some((m) => comFala(m).length > 1),
    },
    porPauta: coberto(doMes, (m) => idDaPauta(m) !== null, porPauta),
  };
}

function contarBacklinks(ms: MateriaDoMes[]): Coberto<number> {
  return coberto(ms, (m) => typeof m.backlink === "boolean", (com) => com.filter((m) => m.backlink === true).length);
}

export function indicadoresDoMes(
  materias: MateriaDoMes[],
  mes: string,
  audiencias: Audiencia[] = [],
  tiers: TierDaMateria[] = [],
  cadastro: CadastroDoCliente = CADASTRO_VAZIO,
): IndicadoresDoMes {
  const doMes = materias.filter((m) => mesDe(m) === mes);
  const ano = mes.slice(0, 4);
  const insercoesNoAno = materias.filter((m) => {
    const k = mesDe(m);
    return k.slice(0, 4) === ano && k <= mes;
  }).length;
  return {
    mes,
    insercoes: doMes.length,
    porTipo: contar(doMes.map((m) => m.tipo_conteudo)),
    veiculos: new Set(doMes.map((m) => m.veiculo)).size,
    linksVivos: coberto(doMes, checadaDeFato, (ms) => ms.filter((m) => situacao(m) === "viva").length),
    insercoesNoAno,
    tiers: tiersDoMes(doMes, tiers),
    backlinks: contarBacklinks(doMes),
    audiencia: audienciaDoMes(doMes.map((m) => m.veiculo), audiencias, mes),
    ...cadastroDoMes(doMes, cadastro),
  };
}
