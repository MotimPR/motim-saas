// As regras da escrita nos Relacionamentos (MOT-510): o que a tela manda para cockpit.gravar_relacionamento e
// cockpit.registrar_interacao (migração cockpit_8), o que ela confere antes e como traduz a recusa do banco. Quem decide é
// sempre o banco: membro, versão, LGPD e limites são conferidos lá de novo. O autor sai do login, nunca daqui.
import { ErroDeGravacao } from "../fonte";
import type { ItemDeRelacionamento } from "./relacionamentos";

export interface DadosDoRelacionamento {
  situacao: string;
  proximo_passo: string | null;
  prometido: string | null;
  responsavel: string | null;
  retomar_em: string | null; // AAAA-MM-DD
  retomar_mes: string | null; // o dia 1 do mês
}

export interface DadosDaConversa {
  dia: string; // AAAA-MM-DD
  canal: string;
  resumo: string;
}

export const LIMITES = { proximo_passo: 2000, prometido: 2000, responsavel: 200, resumo: 4000 } as const;

export interface RascunhoDaEdicao {
  situacao: string;
  proximo_passo: string;
  prometido: string;
  responsavel: string;
  retomada: string; // sem, dia ou mes
  dia: string;
  mes: string; // AAAA-MM
}

export function rascunhoDoItem(x: ItemDeRelacionamento): RascunhoDaEdicao {
  return {
    situacao: x.situacao,
    proximo_passo: x.proximo_passo ?? "",
    prometido: x.prometido ?? "",
    responsavel: x.responsavel ?? "",
    retomada: x.retomar_em ? "dia" : x.retomar_mes ? "mes" : "sem",
    dia: x.retomar_em ?? "",
    mes: x.retomar_mes?.slice(0, 7) ?? "",
  };
}

type Problemas<K extends string> = Partial<Record<K, "dia" | "mes" | "conversa_dia" | "canal" | "resumo" | "longo">>;
export type Conferido<D, K extends string> = { ok: true; dados: D } | { ok: false; problemas: Problemas<K> };

const textoOuNulo = (t: string) => t.trim() || null;

// Um dia que existe no calendário, entre os limites do banco.
function eDia(dia: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(dia) || dia < "2020-01-01" || dia > "2099-12-31") return false;
  const d = new Date(dia + "T12:00:00Z");
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === dia;
}

export function conferirEdicao(r: RascunhoDaEdicao): Conferido<DadosDoRelacionamento, keyof RascunhoDaEdicao> {
  const problemas: Problemas<keyof RascunhoDaEdicao> = {};
  for (const k of ["proximo_passo", "prometido", "responsavel"] as const) if (r[k].trim().length > LIMITES[k]) problemas[k] = "longo";
  const mes = `${r.mes.trim()}-01`;
  if (r.retomada === "dia" && !eDia(r.dia)) problemas.dia = "dia";
  if (r.retomada === "mes" && !eDia(mes)) problemas.mes = "mes";
  if (Object.keys(problemas).length) return { ok: false, problemas };
  return {
    ok: true,
    dados: {
      situacao: r.situacao,
      proximo_passo: textoOuNulo(r.proximo_passo),
      prometido: textoOuNulo(r.prometido),
      responsavel: textoOuNulo(r.responsavel),
      retomar_em: r.retomada === "dia" ? r.dia : null,
      retomar_mes: r.retomada === "mes" ? mes : null,
    },
  };
}

export function conferirConversa(c: DadosDaConversa, hoje: string): Conferido<DadosDaConversa, keyof DadosDaConversa> {
  const problemas: Problemas<keyof DadosDaConversa> = {};
  const resumo = c.resumo.trim();
  if (!eDia(c.dia) || c.dia > hoje) problemas.dia = "conversa_dia";
  if (!c.canal) problemas.canal = "canal";
  if (!resumo) problemas.resumo = "resumo";
  else if (resumo.length > LIMITES.resumo) problemas.resumo = "longo";
  return Object.keys(problemas).length ? { ok: false, problemas } : { ok: true, dados: { ...c, resumo } };
}

export type ErroDaEdicao = "conflito" | "indisponivel" | "sem_permissao" | "recusado" | "nao_liberado" | "sem_login" | "outro";

// A frase é sempre da tela: a mensagem do banco não aparece.
export function erroDaEdicao(e: unknown): ErroDaEdicao {
  switch (e instanceof ErroDeGravacao ? e.codigo : undefined) {
    case "PT409":
      return "conflito"; // o registro mudou depois que esta tela leu: outra pessoa, ou a própria gravação cuja resposta se perdeu
    case "P0002":
      return "indisponivel"; // excluído, ou a pessoa pediu para sair: a mesma recusa, de propósito
    case "42501":
      return "sem_permissao";
    case "22023":
      return "recusado";
    case "PGRST106":
    case "PGRST202":
      return "nao_liberado";
    case "PGRST301":
    case "PGRST303":
      return "sem_login"; // o login venceu ou não vale mais: a API recusa antes de chegar ao banco
    default:
      return "outro";
  }
}
