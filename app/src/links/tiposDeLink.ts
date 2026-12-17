import REGRA from "../../../src/motim_crawler/clipping/tipos_de_link.json";

// Que tipo de link é este (MOT-483; PRD do SaaS, funcionalidade 6). A regra é a mesma da carga: o arquivo
// src/motim_crawler/clipping/tipos_de_link.json, lido também por motim_crawler.clipping.tipos_de_link. O host casa sem
// "www.", igual ao domínio da lista ou como subdomínio dele. Drive e encurtador não servem para cruzar com as IAs (a
// carga recusa como matéria); post de rede social entra, com a marca na tela.

export const TIPOS_DE_LINK = ["drive", "encurtador", "rede_social"] as const;
export type TipoDeLink = (typeof TIPOS_DE_LINK)[number] | "materia";
export const RECUSADOS: readonly TipoDeLink[] = ["drive", "encurtador"];

// O mesmo que motim_crawler.geo.mencao.dominio_de: o host em minúsculas, sem ponto no fim e sem "www.".
export function dominioDe(url: string): string {
  let host: string;
  try {
    host = new URL(url.trim()).hostname;
  } catch {
    return "";
  }
  host = host.toLowerCase().replace(/\.+$/, "");
  return host.startsWith("www.") ? host.slice(4) : host;
}

export function tipoDeLink(url: string): TipoDeLink {
  const host = dominioDe(url);
  if (!host) return "materia";
  for (const tipo of TIPOS_DE_LINK) {
    if (REGRA[tipo].some((d) => host === d || host.endsWith("." + d))) return tipo;
  }
  return "materia";
}

export function recusado(url: string): boolean {
  return RECUSADOS.includes(tipoDeLink(url));
}
