import { linkDoLinkedin } from "../cockpit/fila";
import { ddmmaaaa, doDicionario, preencher } from "../painel/numeros";
import TEXTOS_PADRAO from "./textos.json";

// A lógica do módulo Sinais (MOT-558), sem React: a conferência do JSON de cockpit.ler_sinais (migração saas_sinais_1,
// MOT-556), os filtros, a busca, o resumo do topo e os links. Frase nenhuma é escrita aqui: os textos vêm de textos.json.
// O JSON traz nome, cargo e perfil de pessoa: nada daqui vai para o endereço, o console ou o armazenamento do navegador.

export type Textos = typeof TEXTOS_PADRAO;
export { TEXTOS_PADRAO };

export interface PessoaDoSinal {
  nome: string | null;
  cargo: string | null;
  linkedin: string | null;
}

export interface Sinal {
  codigo: string;
  subtipo: string | null;
  data: string;
  valido_ate: string;
  evidencia: string | null;
  pessoa: PessoaDoSinal | null; // nula: o sinal é só da empresa
}

export interface EmpresaMonitorada {
  nome: string | null;
  setor: string | null;
  porte: string | null;
  grupo: string;
  sinais: Sinal[]; // só os válidos, do mais novo para o mais antigo
}

export interface SinaisDoDia {
  versao: "sinais_1";
  dia: string;
  contagens: {
    por_grupo: Array<{ grupo: string; empresas: number; com_sinal: number; sem_sinal: number }>;
    por_sinal: Array<{ codigo: string; sinais: number; empresas: number }>;
  };
  empresas: EmpresaMonitorada[]; // as com sinal primeiro, na ordem do banco
}

export class SinaisInvalidos extends Error {}

const eObjeto = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const eContagem = (v: unknown): v is number => typeof v === "number" && Number.isInteger(v) && v >= 0;
const eTexto = (v: unknown): v is string => typeof v === "string" && v.trim() !== "";
const textoOuNulo = (v: unknown) => v === null || typeof v === "string";

// Só AAAA-MM-DD que existe no calendário.
function eDia(v: unknown): v is string {
  if (typeof v !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return false;
  const d = new Date(v + "T12:00:00Z");
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v;
}

// A mensagem diz só onde o formato quebrou, nunca o valor: ela pode acabar num log.
function exigir(ok: boolean, onde: string): asserts ok {
  if (!ok) throw new SinaisInvalidos(`${onde} fora do formato`);
}

function conferirSinal(v: unknown, onde: string): void {
  exigir(eObjeto(v), onde);
  exigir(eTexto(v.codigo) && textoOuNulo(v.subtipo), `${onde}: codigo e subtipo`);
  exigir(eDia(v.data) && eDia(v.valido_ate), `${onde}: data e valido_ate`);
  exigir(textoOuNulo(v.evidencia), `${onde}: evidencia`);
  const p = v.pessoa;
  exigir(p === null || (eObjeto(p) && textoOuNulo(p.nome) && textoOuNulo(p.cargo) && textoOuNulo(p.linkedin)), `${onde}: pessoa`);
}

const soma = (ns: number[]) => ns.reduce((a, b) => a + b, 0);

// Confere o formato antes de mostrar: um campo que falta ou muda de tipo vira o aviso de erro, nunca um zero na tela. As
// contagens do banco têm de bater com a lista: se não batem, ela veio cortada ou o formato mudou.
export function lerSinaisDoDia(bruto: unknown): SinaisDoDia {
  exigir(eObjeto(bruto), "sinais");
  exigir(bruto.versao === "sinais_1", "versao");
  exigir(eDia(bruto.dia), "dia");
  const c = bruto.contagens;
  exigir(eObjeto(c) && Array.isArray(c.por_grupo) && Array.isArray(c.por_sinal), "contagens");
  for (const g of c.por_grupo as unknown[])
    exigir(eObjeto(g) && eTexto(g.grupo) && eContagem(g.empresas) && eContagem(g.com_sinal) && eContagem(g.sem_sinal), "por_grupo");
  for (const s of c.por_sinal as unknown[])
    exigir(eObjeto(s) && eTexto(s.codigo) && eContagem(s.sinais) && eContagem(s.empresas), "por_sinal");
  exigir(Array.isArray(bruto.empresas), "empresas");
  bruto.empresas.forEach((e: unknown, i) => {
    exigir(eObjeto(e), `empresas[${i}]`);
    exigir(textoOuNulo(e.nome) && textoOuNulo(e.setor) && textoOuNulo(e.porte), `empresas[${i}]: nome, setor e porte`);
    exigir(eTexto(e.grupo) && Array.isArray(e.sinais), `empresas[${i}]: grupo e sinais`);
    e.sinais.forEach((s: unknown, k) => conferirSinal(s, `empresas[${i}].sinais[${k}]`));
  });
  const lido = bruto as unknown as SinaisDoDia;
  const { por_grupo, por_sinal } = lido.contagens;
  exigir(soma(por_grupo.map((g) => g.empresas)) === lido.empresas.length, "por_grupo: empresas");
  exigir(soma(por_grupo.map((g) => g.com_sinal)) === lido.empresas.filter((e) => e.sinais.length).length, "por_grupo: com_sinal");
  exigir(soma(por_sinal.map((s) => s.sinais)) === soma(lido.empresas.map((e) => e.sinais.length)), "por_sinal: sinais");
  return lido;
}

// O código interno (S01, S16) nunca aparece: sem nome no dicionário, "Outro sinal". O mesmo vale para o grupo, que é um
// texto aberto no banco.
export function nomeDoSinal(T: Textos, codigo: string): string {
  return doDicionario<string>(T.sinais, codigo) ?? T.outro_sinal;
}

export function nomeDoGrupo(T: Textos, grupo: string): string {
  return doDicionario<string>(T.grupos, grupo) ?? T.outro_grupo;
}

// O detalhe do sinal em português; subtipo que a tela não conhece não aparece.
export function detalheDoSinal(T: Textos, s: Sinal): string | null {
  const doSinal = doDicionario<Record<string, string>>(T.subtipos, s.codigo);
  return (doSinal && s.subtipo !== null && doDicionario(doSinal, s.subtipo)) || null;
}

// A nova liderança tem precisão de mês (o banco guarda o dia 1 do mês de início no cargo): "out/2026". Os outros, o dia.
export const temPrecisaoDeMes = (s: Sinal) => s.codigo === "S01";

export function quando(T: Textos, s: Sinal): string {
  return temPrecisaoDeMes(s) ? `${T.meses[Number(s.data.slice(5, 7)) - 1]}/${s.data.slice(0, 4)}` : ddmmaaaa(s.data);
}

export const DIAS_PARA_VENCER = 7;

export function diasAteVencer(dia: string, s: Sinal): number {
  return Math.round((Date.parse(s.valido_ate + "T12:00:00Z") - Date.parse(dia + "T12:00:00Z")) / 86_400_000);
}

export function venceLogo(dia: string, s: Sinal): boolean {
  const n = diasAteVencer(dia, s);
  return n >= 0 && n <= DIAS_PARA_VENCER;
}

// "vence amanhã", "vence em 5 dias"; com mais de um sinal no mesmo dia, "vencem amanhã".
export function textoDoVencimento(T: Textos, dias: number, sinais = 1): string {
  const um = sinais === 1;
  if (dias === 0) return um ? T.vence_hoje : T.vencem_hoje;
  if (dias === 1) return um ? T.vence_amanha : T.vencem_amanha;
  return preencher(um ? T.vence_em : T.vencem_em, { n: String(dias) });
}

// O aviso dos sinais da empresa que a linha não mostra. Diz todo vencimento próximo entre eles, do mais perto para o mais
// longe: assim, cada sinal que o topo conta como "vence nos próximos 7 dias" aparece em alguma linha (MOT-578).
export function avisoDosOutros(T: Textos, dia: string, outros: Sinal[]): { texto: string; venceLogo: boolean } | null {
  if (!outros.length) return null;
  const mais = outros.length === 1 ? T.mais_um : preencher(T.mais, { n: String(outros.length) });
  const porPrazo = new Map<number, number>(); // dias até vencer, e quantos sinais vencem nesse dia
  for (const s of outros.filter((x) => venceLogo(dia, x))) {
    const dias = diasAteVencer(dia, s);
    porPrazo.set(dias, (porPrazo.get(dias) ?? 0) + 1);
  }
  if (!porPrazo.size) return { texto: mais, venceLogo: false };
  const prazos = [...porPrazo].sort((a, b) => a[0] - b[0]);
  const texto =
    outros.length === 1
      ? preencher(T.mais_um_vence, { mais, vence: textoDoVencimento(T, prazos[0]![0]) })
      : preencher(T.mais_vencem, {
          mais,
          lista: prazos.map(([dias, n]) => preencher(T.mais_item, { n: String(n), vence: textoDoVencimento(T, dias, n) })).join(", "),
        });
  return { texto, venceLogo: true };
}

export interface Resumo {
  monitoradas: number;
  comSinal: number;
  vencem: number; // sinais que vencem de hoje até daqui a 7 dias
}

export function resumir(d: SinaisDoDia): Resumo {
  return {
    monitoradas: d.empresas.length,
    comSinal: d.empresas.filter((e) => e.sinais.length).length,
    vencem: d.empresas.flatMap((e) => e.sinais).filter((s) => venceLogo(d.dia, s)).length,
  };
}

// Os filtros vivem só na memória da página. Grupo e tipo guardam o nome mostrado, não o código do banco.
export interface Filtros {
  busca: string;
  grupo: string;
  tipo: string;
  sinal: "" | "com" | "sem";
}

export const SEM_FILTRO: Filtros = { busca: "", grupo: "", tipo: "", sinal: "" };

export const temFiltro = (f: Filtros) => f.busca.trim() !== "" || f.grupo !== "" || f.tipo !== "" || f.sinal !== "";

const semAcento = (t: string) => t.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();

export const nomeDaEmpresa = (T: Textos, e: EmpresaMonitorada) => e.nome?.trim() || T.falta_empresa;

// O que separa as empresas de mesmo nome (MOT-578): o setor e, se ele também se repete entre elas, o porte. Não liga para
// acento, caixa ou espaço a mais, e conta a lista inteira, e não só a filtrada: o setor não some quando o filtro esconde a
// outra. Empresa de nome único fica fora.
export interface Distincao {
  texto: string;
  falta: boolean; // o banco não tem o dado
}

const chave = (t: string | null) => semAcento(t?.trim() ?? "").replace(/\s+/g, " ");

function seRepete(empresas: EmpresaMonitorada[], de: (e: EmpresaMonitorada) => string): (e: EmpresaMonitorada) => boolean {
  const vezes = new Map<string, number>();
  for (const e of empresas) vezes.set(de(e), (vezes.get(de(e)) ?? 0) + 1);
  return (e) => vezes.get(de(e))! > 1;
}

export function distinguir(T: Textos, empresas: EmpresaMonitorada[]): Map<EmpresaMonitorada, Distincao[]> {
  const nome = (e: EmpresaMonitorada) => chave(nomeDaEmpresa(T, e));
  const mesmoNome = seRepete(empresas, nome);
  const mesmoSetor = seRepete(empresas, (e) => nome(e) + "\n" + chave(e.setor));
  return new Map(
    empresas.filter(mesmoNome).map((e) => {
      const setor = e.setor?.trim();
      const porte = e.porte?.trim();
      const doSetor = { texto: setor || T.falta_setor, falta: !setor };
      const doPorte = { texto: porte ? preencher(T.porte, { porte }) : T.falta_porte, falta: !porte };
      return [e, mesmoSetor(e) ? [doSetor, doPorte] : [doSetor]];
    }),
  );
}

// Os sinais da empresa que passam no filtro de tipo, na ordem do banco (o primeiro é o último sinal).
export function sinaisDoTipo(T: Textos, e: EmpresaMonitorada, tipo: string): Sinal[] {
  return tipo ? e.sinais.filter((s) => nomeDoSinal(T, s.codigo) === tipo) : e.sinais;
}

export function filtrar(T: Textos, empresas: EmpresaMonitorada[], f: Filtros): EmpresaMonitorada[] {
  const busca = semAcento(f.busca.trim());
  return empresas.filter(
    (e) =>
      (!busca || semAcento(e.nome ?? "").includes(busca)) &&
      (!f.grupo || nomeDoGrupo(T, e.grupo) === f.grupo) &&
      (!f.tipo || sinaisDoTipo(T, e, f.tipo).length > 0) &&
      (!f.sinal || (f.sinal === "com") === e.sinais.length > 0),
  );
}

// As opções de um filtro, com quantas empresas cada uma tem, em ordem alfabética.
export function opcoes(nomes: Array<Set<string>>): Array<[string, number]> {
  const n = new Map<string, number>();
  for (const daEmpresa of nomes) for (const nome of daEmpresa) n.set(nome, (n.get(nome) ?? 0) + 1);
  return [...n].sort((a, b) => a[0].localeCompare(b[0], "pt-BR"));
}

// Só vira link o endereço https, sem usuário nem senha (o que vem antes do @ engana). O LinkedIn em http, que uma das
// fontes grava, sobe para https: é o mesmo endereço.
export function linkHttps(url: string): string | null {
  let u: URL;
  try {
    u = new URL(url.trim());
  } catch {
    return null;
  }
  if (u.protocol === "http:" && /(^|\.)linkedin\.com$/i.test(u.hostname)) u.protocol = "https:";
  return u.protocol === "https:" && !u.username && !u.password ? u.href : null;
}

export function linkDoPerfil(url: string): string | null {
  const seguro = linkHttps(url);
  return seguro && linkDoLinkedin(seguro);
}
