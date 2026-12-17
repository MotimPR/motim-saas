import type { Materia } from "../fonte";
import TEXTOS_PADRAO from "./textos.json";

// A lógica da tela dos Links de PR (MOT-465), sem React: a situação do link de cada matéria, os filtros, a busca e o
// resumo do topo. Frase nenhuma é escrita aqui: os textos vêm de textos.json.

export type Textos = typeof TEXTOS_PADRAO;
export { TEXTOS_PADRAO };

// Os valores de clipping.checagens.resultado (check da migração saas_clipping_1), mais "nunca" (matéria sem checagem)
// e "desconhecida" (valor que a migração não lista: selo neutro, nunca erro).
export const SITUACOES = [
  "viva",
  "redirecionada",
  "inicio",
  "nao_encontrada",
  "erro_http",
  "bloqueada",
  "robots_proibe",
  "nao_pedida",
  "erro_rede",
  "redirecionamentos_demais",
  "nunca",
  "desconhecida",
] as const;
export type Situacao = (typeof SITUACOES)[number];

// O tom do selo: vivo, aviso (abriu, mas não onde devia), morto (a página não existe mais) e neutro (não deu para saber).
export type Tom = "vivo" | "aviso" | "morto" | "neutro";

const TOM: Record<Situacao, Tom> = {
  viva: "vivo",
  redirecionada: "aviso",
  inicio: "aviso",
  nao_encontrada: "morto",
  erro_http: "morto",
  bloqueada: "neutro",
  robots_proibe: "neutro",
  nao_pedida: "neutro",
  erro_rede: "neutro",
  redirecionamentos_demais: "neutro",
  nunca: "neutro",
  desconhecida: "neutro",
};

export function situacao(m: Pick<Materia, "resultado">): Situacao {
  if (m.resultado === null || m.resultado === undefined) return "nunca";
  return (SITUACOES as readonly string[]).includes(m.resultado) && m.resultado !== "nunca" && m.resultado !== "desconhecida"
    ? (m.resultado as Situacao)
    : "desconhecida";
}

export function tom(s: Situacao): Tom {
  return TOM[s];
}

// Título que é só espaço (ou vazio) não vira link invisível: a tela cai para o veículo e a data (regra do MOT-457 e do
// MOT-462).
export function tituloUtil(titulo: string | null | undefined): string | null {
  const t = (titulo ?? "").trim();
  return t ? t : null;
}

// Para a busca: minúsculas e sem acento ("Gestão" acha "gestao").
export function normalizar(t: string): string {
  return t.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase();
}

export interface Filtros {
  busca: string;
  veiculo: string; // "" = todos
  tipo: string; // "" = todos
  situacao: string; // "" = todas
  de: string; // AAAA-MM-DD, "" = sem limite
  ate: string; // AAAA-MM-DD, "" = sem limite
}

export const SEM_FILTRO: Filtros = { busca: "", veiculo: "", tipo: "", situacao: "", de: "", ate: "" };

export function temFiltro(f: Filtros): boolean {
  return Object.values(f).some((v) => v.trim() !== "");
}

export function filtrar(materias: Materia[], f: Filtros): Materia[] {
  const termos = normalizar(f.busca).split(/\s+/).filter(Boolean);
  return materias.filter((m) => {
    if (f.veiculo && m.veiculo !== f.veiculo) return false;
    if (f.tipo && m.tipo_conteudo !== f.tipo) return false;
    if (f.situacao && situacao(m) !== f.situacao) return false;
    const dia = m.publicado_em.slice(0, 10);
    if (f.de && dia < f.de) return false;
    if (f.ate && dia > f.ate) return false;
    if (termos.length) {
      const onde = normalizar((m.titulo ?? "") + " " + m.veiculo);
      if (!termos.every((t) => onde.includes(t))) return false;
    }
    return true;
  });
}

// Quantas matérias em cada situação, na ordem de SITUACOES, só as que aparecem.
export function contarSituacoes(materias: Materia[]): Array<[Situacao, number]> {
  const n = new Map<Situacao, number>();
  for (const m of materias) {
    const s = situacao(m);
    n.set(s, (n.get(s) ?? 0) + 1);
  }
  return SITUACOES.filter((s) => n.has(s)).map((s) => [s, n.get(s)!]);
}

// Os valores de um campo com a contagem de cada um, para as opções dos filtros. Veículos em ordem alfabética.
export function contarPor(materias: Materia[], campo: (m: Materia) => string): Array<[string, number]> {
  const n = new Map<string, number>();
  for (const m of materias) {
    const v = campo(m);
    n.set(v, (n.get(v) ?? 0) + 1);
  }
  return [...n.entries()].sort((a, b) => a[0].localeCompare(b[0], "pt-BR"));
}
