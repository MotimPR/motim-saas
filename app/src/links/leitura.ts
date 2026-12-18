import type { LeituraDaPagina } from "../fonte";
import type { Rascunho } from "./lancamento";

// Colar o link e preencher a matéria (MOT-482), sem React: o domínio do link, o veículo achado pelas matérias já
// lançadas e o que a leitura da página preenche no rascunho. A página é lida pela Edge Function ler-pagina-materia; o
// veículo sai daqui, pelo domínio, nas matérias de todos os clientes (decisão do Felipe, 18/12/2026). As frases vêm de
// textos.json (formulario.leitura).

// O domínio do link, em minúscula e sem "www." no começo; null se não for link http(s).
export function dominio(url: string): string | null {
  try {
    const u = new URL(url.trim());
    if (u.protocol !== "http:" && u.protocol !== "https:") return null;
    return u.hostname.toLowerCase().replace(/\.$/, "").replace(/^www\./, "") || null;
  } catch {
    return null;
  }
}

// O veículo mais usado nas matérias já lançadas com o mesmo domínio. Empate: o nome que vem primeiro em ordem
// alfabética, para o resultado não depender da ordem da lista. Nenhuma matéria do domínio: null.
export function veiculoDoDominio(materias: ReadonlyArray<{ url_original: string; veiculo: string }>, alvo: string): string | null {
  const contagem = new Map<string, number>();
  for (const m of materias) {
    if (dominio(m.url_original) !== alvo) continue;
    const v = m.veiculo.trim();
    if (v) contagem.set(v, (contagem.get(v) ?? 0) + 1);
  }
  let melhor: string | null = null;
  let maior = 0;
  for (const [v, n] of contagem) {
    if (n > maior || (n === maior && melhor !== null && v.localeCompare(melhor, "pt-BR") < 0)) {
      melhor = v;
      maior = n;
    }
  }
  return melhor;
}

export type CampoLido = "titulo" | "veiculo" | "publicado_em";

// O que a leitura preenche: só os campos ainda vazios no rascunho (o que a pessoa já escreveu fica). O veículo vem das
// matérias já lançadas pelo domínio do endereço final e, se não achar, do original; sem nenhum, o nome do site que a
// página traz (a tela já avisa quando o veículo é novo).
export function preencherComLeitura(
  r: Rascunho,
  leitura: Extract<LeituraDaPagina, { ok: true }>,
  materias: ReadonlyArray<{ url_original: string; veiculo: string }>,
): { rascunho: Rascunho; campos: CampoLido[] } {
  const campos: CampoLido[] = [];
  const novo = { ...r };
  if (!r.titulo.trim() && leitura.titulo) {
    novo.titulo = leitura.titulo.slice(0, 1000);
    campos.push("titulo");
  }
  if (!r.veiculo.trim()) {
    const dominios = [dominio(leitura.url_final), dominio(r.url)].filter((d): d is string => d !== null);
    const achado = dominios.map((d) => veiculoDoDominio(materias, d)).find((v) => v !== null) ?? null;
    const veiculo = achado ?? leitura.site;
    if (veiculo) {
      novo.veiculo = veiculo.slice(0, 200);
      campos.push("veiculo");
    }
  }
  if (!r.publicado_em.trim() && leitura.publicado_em) {
    novo.publicado_em = leitura.publicado_em;
    campos.push("publicado_em");
  }
  return { rascunho: novo, campos };
}

// Sem leitura da página (bloqueio, robots.txt, erro), o veículo ainda sai do domínio do link, se o campo estiver vazio.
export function veiculoPeloLink(
  r: Rascunho,
  materias: ReadonlyArray<{ url_original: string; veiculo: string }>,
): { rascunho: Rascunho; campos: CampoLido[] } {
  const d = dominio(r.url);
  const veiculo = !r.veiculo.trim() && d ? veiculoDoDominio(materias, d) : null;
  return veiculo ? { rascunho: { ...r, veiculo: veiculo.slice(0, 200) }, campos: ["veiculo"] } : { rascunho: r, campos: [] };
}

// Os motivos que a função devolve, mais os da própria tela. Motivo que a tela não conhece cai em "indisponivel".
export const MOTIVOS = [
  "url",
  "nao_pedida",
  "robots_proibe",
  "robots_ilegivel",
  "bloqueada",
  "nao_encontrada",
  "erro_http",
  "erro_rede",
  "prazo",
  "redirecionamentos_demais",
  "nao_e_pagina",
  "sem_dados",
  "sem_acesso",
  "indisponivel",
] as const;
export type MotivoDaLeitura = (typeof MOTIVOS)[number];

export function motivoDaLeitura(m: string): MotivoDaLeitura {
  return (MOTIVOS as readonly string[]).includes(m) ? (m as MotivoDaLeitura) : "indisponivel";
}
