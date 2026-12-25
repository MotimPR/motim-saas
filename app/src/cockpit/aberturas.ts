// O JSON de cockpit.ler_aberturas (migração cockpit_9, MOT-561): quem respondeu "interessado" ou "indicou" e ainda não
// virou relacionamento. O qualificador escolhe, uma a uma (decisão do Felipe). Mostra a análise do time, nunca o resumo da
// resposta, que traz o que a pessoa escreveu. A tela lê só os campos abaixo; campo a mais no JSON não aparece.
import { ErroDeGravacao } from "../fonte";

export interface Abertura {
  inscricao: number;
  respondeu_em: string | null; // AAAA-MM-DD, em São Paulo
  interesse: "interessado" | "indicou";
  canal: string | null;
  analise: string | null;
  estrategia: string | null;
  nome: string | null;
  cargo: string | null;
  empresa: string | null;
}

export interface Aberturas {
  versao: "aberturas_1";
  // sem_pessoa: as que estão sem pessoa ligada no banco. Não entram na lista, porque não podem virar relacionamento.
  contagens: { aberturas: number; sem_pessoa: number };
  aberturas: Abertura[];
}

export class AberturasInvalidas extends Error {}

const eObjeto = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const eInteiro = (v: unknown): v is number => typeof v === "number" && Number.isInteger(v);

function exigir(ok: boolean, onde: string): void {
  if (!ok) throw new AberturasInvalidas(`${onde} fora do formato`);
}

// Confere o formato antes de mostrar: um campo que falta ou muda de tipo vira o aviso de erro, nunca uma lista pela metade.
export function lerAberturas(bruto: unknown): Aberturas {
  exigir(eObjeto(bruto), "aberturas");
  const f = bruto as Record<string, unknown>;
  exigir(f.versao === "aberturas_1", "versao");
  const c = f.contagens;
  exigir(eObjeto(c) && eInteiro(c.aberturas) && eInteiro(c.sem_pessoa), "contagens");
  exigir(Array.isArray(f.aberturas), "aberturas");
  (f.aberturas as unknown[]).forEach((v, i) => {
    exigir(eObjeto(v), `aberturas[${i}]`);
    const x = v as Record<string, unknown>;
    exigir(eInteiro(x.inscricao), `aberturas[${i}]: inscricao`);
    exigir(x.interesse === "interessado" || x.interesse === "indicou", `aberturas[${i}]: interesse`);
    exigir(x.respondeu_em === null || (typeof x.respondeu_em === "string" && /^\d{4}-\d{2}-\d{2}$/.test(x.respondeu_em)), `aberturas[${i}]: respondeu_em`);
    for (const k of ["canal", "analise", "estrategia", "nome", "cargo", "empresa"]) exigir(x[k] === null || typeof x[k] === "string", `aberturas[${i}]: ${k}`);
  });
  return bruto as Aberturas;
}

// O que vai para cockpit.criar_relacionamento, além da inscrição: em "retomar", ou direto em "historico" quando não é para
// retomar. O resto (pessoa, empresa, estratégia, canal e contexto) o banco tira da própria abertura.
export interface DadosDaAbertura {
  situacao: "retomar" | "historico";
  motivo: string | null;
}

// criado = false: já existia um relacionamento dessa abertura, ou da mesma pessoa na mesma estratégia, e nada mudou.
export interface RelacionamentoCriado {
  relacionamento: number;
  situacao: string;
  criado: boolean;
}

export function relacionamentoCriado(data: unknown): RelacionamentoCriado {
  if (!eObjeto(data) || !eInteiro(data.relacionamento) || typeof data.situacao !== "string" || typeof data.criado !== "boolean")
    throw new ErroDeGravacao("cockpit.criar_relacionamento não devolveu o relacionamento");
  return { relacionamento: data.relacionamento, situacao: data.situacao, criado: data.criado };
}
