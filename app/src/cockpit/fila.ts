// O JSON de cockpit.ler_fila_do_dia (migração cockpit_2, MOT-477): a Fila de hoje do qualificador, com nome, empresa e
// contato. Decisão do Felipe em 17/12/2026: a Fila mostra nome, empresa e contato, só para membro logado; é a única tela
// do Cockpit com dado de pessoa. A tela lê só os campos abaixo; campo a mais no JSON não aparece.

export interface ItemDaFila {
  inscricao: number;
  cadencia: number;
  estrategia: string | null;
  passo: number | null;
  canal: string;
  vence_em: string;
  dias_de_atraso: number;
  respondeu: boolean;
  ultimo_toque_em: string | null;
  nome: string | null;
  cargo: string | null;
  empresa: string | null;
  email: string | null;
  telefone: string | null;
  linkedin: string | null;
  // Só em quem volta porque a reunião não aconteceu (migração cockpit_12, MOT-569): o motivo e o que ficou combinado fazer.
  reuniao_nao_realizada?: string;
  proximo_passo?: string | null;
}

export interface FilaDoDia {
  versao: "cockpit_2";
  dia: string;
  escopo: string;
  contagens: { ativas: number; vence_hoje: number; atrasadas: number; sem_data: number; depois_do_dia: number };
  // Por que uma ativa está sem data (cockpit_6, MOT-478). Ausente enquanto a cockpit_6 não estiver no banco.
  sem_data_por_motivo?: { nenhum_toque: number; cadencia_terminada: number };
  vence_hoje: ItemDaFila[];
  atrasadas: ItemDaFila[];
  sem_dado: { data_do_proximo_toque: string; tarefas_hubspot: string };
}

export class FilaInvalida extends Error {}

const eObjeto = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const eInteiro = (v: unknown): v is number => typeof v === "number" && Number.isInteger(v);
const eDia = (v: unknown): v is string => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v);
const eTexto = (v: unknown): v is string => typeof v === "string";
const textoOuNulo = (v: unknown) => v === null || eTexto(v);

function exigir(ok: boolean, onde: string): void {
  if (!ok) throw new FilaInvalida(`${onde} fora do formato`);
}

function item(v: unknown, onde: string): ItemDaFila {
  exigir(eObjeto(v), onde);
  const x = v as Record<string, unknown>;
  exigir(eInteiro(x.inscricao) && eInteiro(x.cadencia), `${onde}: inscricao e cadencia`);
  exigir(x.passo === null || eInteiro(x.passo), `${onde}: passo`);
  exigir(eTexto(x.canal) && eDia(x.vence_em) && eInteiro(x.dias_de_atraso), `${onde}: canal, vence_em e dias_de_atraso`);
  exigir(typeof x.respondeu === "boolean", `${onde}: respondeu`);
  exigir(x.ultimo_toque_em === null || eDia(x.ultimo_toque_em), `${onde}: ultimo_toque_em`);
  for (const k of ["estrategia", "nome", "cargo", "empresa", "email", "telefone", "linkedin"]) exigir(textoOuNulo(x[k]), `${onde}: ${k}`);
  exigir(x.reuniao_nao_realizada === undefined || eTexto(x.reuniao_nao_realizada), `${onde}: reuniao_nao_realizada`);
  exigir(x.proximo_passo === undefined || textoOuNulo(x.proximo_passo), `${onde}: proximo_passo`);
  return x as unknown as ItemDaFila;
}

// Confere o formato antes de mostrar: um campo que falta ou muda de tipo vira o aviso de erro, nunca um zero na tela.
export function lerFilaDoDia(bruto: unknown): FilaDoDia {
  exigir(eObjeto(bruto), "fila");
  const f = bruto as Record<string, unknown>;
  exigir(f.versao === "cockpit_2", "versao");
  exigir(eDia(f.dia), "dia");
  const c = f.contagens;
  exigir(eObjeto(c), "contagens");
  for (const k of ["ativas", "vence_hoje", "atrasadas", "sem_data", "depois_do_dia"]) exigir(eInteiro((c as Record<string, unknown>)[k]), k);
  const m = f.sem_data_por_motivo;
  exigir(m === undefined || (eObjeto(m) && eInteiro(m.nenhum_toque) && eInteiro(m.cadencia_terminada)), "sem_data_por_motivo");
  for (const lista of ["vence_hoje", "atrasadas"]) {
    exigir(Array.isArray(f[lista]), lista);
    (f[lista] as unknown[]).forEach((x, i) => item(x, `${lista}[${i}]`));
  }
  const sd = f.sem_dado;
  exigir(eObjeto(sd) && eTexto(sd.data_do_proximo_toque) && eTexto(sd.tarefas_hubspot), "sem_dado");
  return bruto as FilaDoDia;
}

// Decisão do Felipe em 24/12/2026 (MOT-478): o toque vencido há mais de 30 dias sai das atrasadas e vai para uma lista
// fechada. O banco manda uma lista só, com as paradas depois das recentes de mesma resposta; a divisão é daqui.
export const DIAS_ATE_PARADA = 30;

export function separarParadas(atrasadas: ItemDaFila[]): { recentes: ItemDaFila[]; paradas: ItemDaFila[] } {
  return {
    recentes: atrasadas.filter((x) => x.dias_de_atraso <= DIAS_ATE_PARADA),
    paradas: atrasadas.filter((x) => x.dias_de_atraso > DIAS_ATE_PARADA),
  };
}

// Só vira link o endereço que a tela sabe abrir com segurança: o perfil do LinkedIn por https, o e-mail com um @ e sem
// espaço, o telefone com dígitos. Fora disso o texto aparece, sem link (nunca javascript: nem outro esquema).
export function linkDoLinkedin(url: string): string | null {
  try {
    const u = new URL(url);
    return u.protocol === "https:" && /(^|\.)linkedin\.com$/i.test(u.hostname) ? u.href : null;
  } catch {
    return null;
  }
}

export function linkDoEmail(email: string): string | null {
  // Sem ?, &, #, / nem : no endereço: o mailto não pode levar cópia, assunto ou outro destino escondido. Sem , nem ;
  // (mais de um destinatário) e sem % (um destinatário ou um ? codificado, que o cliente de e-mail decodifica) (MOT-499).
  return /^[^\s@<>"?&#/:,;%]+@[^\s@<>"?&#/:,;%]+\.[^\s@<>"?&#/:,;%]+$/.test(email) ? `mailto:${email}` : null;
}

export function linkDoTelefone(telefone: string): string | null {
  const digitos = telefone.replace(/[^\d+]/g, "");
  return /^\+?\d{8,15}$/.test(digitos) ? `tel:${digitos}` : null;
}
