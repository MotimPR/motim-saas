// O JSON de cockpit.ler_relacionamentos (migração cockpit_3, MOT-496): quem deu abertura, em 3 abas (retomar contato,
// com Vendas e histórico), com nome, empresa e contato. Decisões do Felipe em 17/12/2026 e 18/12/2026: a tela mostra
// nome, empresa e contato, só para membro logado, com o filtro de LGPD e sem quem disse "não quero". A tela lê só os
// campos abaixo; campo a mais no JSON não aparece.

export type Faixa = "ate_hoje" | "agendado" | "sem_data";

export interface InteracaoDoRelacionamento {
  em: string;
  canal: string | null;
  resumo: string;
}

export interface ItemDeRelacionamento {
  relacionamento: number;
  // A versão da linha no banco, que a gravação devolve para provar que ninguém gravou no meio. Vem da migração cockpit_8
  // (MOT-510); sem ela, a tela só lê.
  versao_do_registro?: number;
  situacao: string;
  motivo_abertura: string | null;
  canal: string | null;
  contexto: string | null;
  proximo_passo: string | null;
  prometido: string | null;
  responsavel: string | null;
  retomar_em: string | null;
  retomar_mes: string | null;
  faixa: Faixa | null;
  dias_de_atraso: number | null;
  atualizado_em: string | null;
  estrategia: string | null;
  inscricao: number | null;
  // A última reunião da inscrição, que a tela devolve para marcar que ela não aconteceu. Vem da migração cockpit_12
  // (MOT-569); sem ela, o botão não aparece.
  reuniao?: number | null;
  reuniao_situacao: string | null;
  reuniao_em: string | null;
  historico: InteracaoDoRelacionamento[];
  nome: string | null;
  cargo: string | null;
  empresa: string | null;
  email: string | null;
  telefone: string | null;
  linkedin: string | null;
}

export interface Relacionamentos {
  versao: "cockpit_3";
  dia: string;
  escopo: string;
  contagens: {
    retomar: number;
    retomar_ate_hoje: number;
    retomar_agendados: number;
    retomar_sem_data: number;
    com_vendas: number;
    historico: number;
  };
  retomar: ItemDeRelacionamento[];
  com_vendas: ItemDeRelacionamento[];
  historico: ItemDeRelacionamento[];
  sem_dado: { historico_da_conversa: string; prometido: string; responsavel: string; reuniao_hubspot: string };
}

export class RelacionamentosInvalidos extends Error {}

const eObjeto = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const eInteiro = (v: unknown): v is number => typeof v === "number" && Number.isInteger(v);
const eDia = (v: unknown): v is string => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v);
const eTexto = (v: unknown): v is string => typeof v === "string";
const textoOuNulo = (v: unknown) => v === null || eTexto(v);
const diaOuNulo = (v: unknown) => v === null || eDia(v);

function exigir(ok: boolean, onde: string): void {
  if (!ok) throw new RelacionamentosInvalidos(`${onde} fora do formato`);
}

function item(v: unknown, onde: string, aba: "retomar" | "com_vendas" | "historico"): void {
  exigir(eObjeto(v), onde);
  const x = v as Record<string, unknown>;
  exigir(eInteiro(x.relacionamento) && eTexto(x.situacao), `${onde}: relacionamento e situacao`);
  exigir(x.versao_do_registro === undefined || eInteiro(x.versao_do_registro), `${onde}: versao_do_registro`);
  exigir(x.inscricao === null || eInteiro(x.inscricao), `${onde}: inscricao`);
  exigir(x.reuniao === undefined || x.reuniao === null || eInteiro(x.reuniao), `${onde}: reuniao`);
  exigir(x.dias_de_atraso === null || eInteiro(x.dias_de_atraso), `${onde}: dias_de_atraso`);
  for (const k of ["retomar_em", "retomar_mes", "atualizado_em", "reuniao_em"]) exigir(diaOuNulo(x[k]), `${onde}: ${k}`);
  for (const k of ["motivo_abertura", "canal", "contexto", "proximo_passo", "prometido", "responsavel", "estrategia",
    "reuniao_situacao", "nome", "cargo", "empresa", "email", "telefone", "linkedin"])
    exigir(textoOuNulo(x[k]), `${onde}: ${k}`);
  // A faixa só existe na aba Retomar contato; nas outras vem nula.
  if (aba === "retomar") exigir(x.faixa === "ate_hoje" || x.faixa === "agendado" || x.faixa === "sem_data", `${onde}: faixa`);
  else exigir(x.faixa === null, `${onde}: faixa`);
  exigir(Array.isArray(x.historico), `${onde}: historico`);
  (x.historico as unknown[]).forEach((h, i) => {
    exigir(eObjeto(h), `${onde}: historico[${i}]`);
    const y = h as Record<string, unknown>;
    exigir(eDia(y.em) && textoOuNulo(y.canal) && eTexto(y.resumo), `${onde}: historico[${i}]`);
  });
}

// Confere o formato antes de mostrar: um campo que falta ou muda de tipo vira o aviso de erro, nunca um zero na tela.
export function lerRelacionamentos(bruto: unknown): Relacionamentos {
  exigir(eObjeto(bruto), "relacionamentos");
  const f = bruto as Record<string, unknown>;
  exigir(f.versao === "cockpit_3", "versao");
  exigir(eDia(f.dia), "dia");
  const c = f.contagens;
  exigir(eObjeto(c), "contagens");
  for (const k of ["retomar", "retomar_ate_hoje", "retomar_agendados", "retomar_sem_data", "com_vendas", "historico"])
    exigir(eInteiro((c as Record<string, unknown>)[k]), k);
  for (const aba of ["retomar", "com_vendas", "historico"] as const) {
    exigir(Array.isArray(f[aba]), aba);
    (f[aba] as unknown[]).forEach((x, i) => item(x, `${aba}[${i}]`, aba));
  }
  const sd = f.sem_dado;
  exigir(
    eObjeto(sd) && eTexto(sd.historico_da_conversa) && eTexto(sd.prometido) && eTexto(sd.responsavel) &&
      eTexto(sd.reuniao_hubspot),
    "sem_dado",
  );
  return bruto as Relacionamentos;
}

// O mês de retomada, de AAAA-MM-01 para MM/AAAA.
export function mesAno(dia: string): string {
  return `${dia.slice(5, 7)}/${dia.slice(0, 4)}`;
}
