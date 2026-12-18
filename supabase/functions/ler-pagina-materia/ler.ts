// A leitura de uma página de matéria (MOT-482), sem HTTP de verdade: o pedido entra como "pedir" (transporteDeno em
// produção, um falso nos testes). A conduta é a da checagem de link vivo (checagem.py):
// - robots.txt de cada origem lido antes do primeiro pedido e obedecido, também na origem para onde um
//   redirecionamento leva; o pedido do robots.txt segue até 5 redirecionamentos, cada salto pelas mesmas regras;
//   robots.txt ilegível (erro de rede, 5xx, salto demais ou barrado) conta como proibido; 401 nele proíbe tudo;
// - 403 ou 429 (também no robots.txt) param a leitura, sem nova tentativa e sem troca de User-Agent;
// - só http e https, só as portas 80 e 443 (mais estrito que a checagem: a leitura é chamada por gente, na hora);
// - host que é localhost ou IP que não é público não é pedido; nome de host é conferido na conexão (http.ts);
// - redirecionamento seguido aqui, um salto por vez (até 5), cada salto pelas mesmas regras;
// - prazo da leitura inteira (20 s) e teto de bytes por página e por robots.txt.

import { hostInterno } from "./endereco.ts";
import { EnderecoNaoPublico, FalhaRede, PrazoEsgotado, type Pedir, type Resposta } from "./http.ts";
import { metadados, textoDaPagina, type Metadados } from "./pagina.ts";
import { lerRobots, type Robots } from "./robots.ts";

export const ROBO = "MotimNews";
export const VERSAO = "0.1.0";
export const CONTATO = "ola@motim.cc"; // o mesmo de config/s10.toml
// A mesma finalidade da checagem (MOT-470): a frase antiga levava 406 de firewall em alguns sites.
export const FINALIDADE = "checagem de materias publicadas da Motim";
export const USER_AGENT = `${ROBO}/${VERSAO} (+${CONTATO}; ${FINALIDADE}; respeita robots.txt)`;

export const PRAZO_MS = 20_000;
export const TETO_BYTES_PAGINA = 2_000_000;
export const TETO_BYTES_ROBOTS = 500_000;
export const MAX_REDIRECIONAMENTOS = 5;
// Teto de pedidos de uma leitura, somando robots.txt e páginas (pré-revisão do MOT-482): sem ele, uma leitura com
// redirecionamentos entre origens chegava a 42 pedidos.
export const TETO_PEDIDOS = 12;

// Por que não deu para ler. A tela tem uma frase para cada um (textos.json, formulario.leitura).
export type Motivo =
  | "url"
  | "nao_pedida"
  | "robots_proibe"
  | "robots_ilegivel"
  | "bloqueada"
  | "nao_encontrada"
  | "erro_http"
  | "erro_rede"
  | "prazo"
  | "redirecionamentos_demais"
  | "nao_e_pagina"
  | "sem_dados";

export type Leitura =
  | ({ ok: true; url_final: string } & Metadados)
  | { ok: false; motivo: Motivo; status?: number };

function origem(u: URL): string {
  return `${u.protocol}//${u.host}`;
}

// Endereço que nem chega a ser pedido: esquema, porta ou host fora da regra.
export function barrado(u: URL): Motivo | null {
  if (u.protocol !== "http:" && u.protocol !== "https:") return "nao_pedida";
  if (u.username || u.password) return "nao_pedida";
  if (u.port && u.port !== "80" && u.port !== "443") return "nao_pedida";
  if (hostInterno(u.hostname)) return "nao_pedida";
  return null;
}

class Parada extends Error {
  constructor(public motivo: Motivo, public status?: number) {
    super(motivo);
  }
}

function motivoDaFalha(e: unknown): Motivo {
  if (e instanceof Parada) return e.motivo;
  if (e instanceof PrazoEsgotado) return "prazo";
  if (e instanceof EnderecoNaoPublico) return "nao_pedida";
  return "erro_rede";
}

// O corpo sem compressão, até "max" bytes; null se a compressão não for gzip nem deflate, ou se não abrir (o pedido
// diz Accept-Encoding: identity, mas o site pode mandar comprimido assim mesmo).
async function corpoLegivel(r: Resposta, max: number): Promise<Uint8Array | null> {
  const codificacao = (r.cabecalhos.get("content-encoding") ?? "identity").toLowerCase().trim();
  if (codificacao === "identity" || codificacao === "") return r.corpo;
  if (codificacao !== "gzip" && codificacao !== "deflate") return null;
  try {
    const fluxo = new Blob([new Uint8Array(r.corpo)]).stream().pipeThrough(new DecompressionStream(codificacao));
    const leitor = fluxo.getReader();
    const partes: Uint8Array[] = [];
    let total = 0;
    while (total < max) {
      const { done, value } = await leitor.read();
      if (done) break;
      partes.push(value);
      total += value.length;
    }
    await leitor.cancel().catch(() => {});
    const junto = new Uint8Array(Math.min(total, max));
    let pos = 0;
    for (const p of partes) {
      const cabe = Math.min(p.length, junto.length - pos);
      junto.set(p.subarray(0, cabe), pos);
      pos += cabe;
    }
    return junto;
  } catch {
    // corpo cortado no teto ou compressão quebrada
    return null;
  }
}

export async function lerPagina(endereco: string, pedirSemTeto: Pedir, agora: () => number = Date.now): Promise<Leitura> {
  let pedidos = 0;
  const pedir: Pedir = (u, max, prazo) => {
    if (++pedidos > TETO_PEDIDOS) return Promise.reject(new Parada("redirecionamentos_demais"));
    return pedirSemTeto(u, max, prazo);
  };
  let url: URL;
  try {
    url = new URL(endereco.trim());
  } catch {
    return { ok: false, motivo: "url" };
  }
  if (endereco.length > 2000) return { ok: false, motivo: "url" };
  url.hash = "";
  const prazo = agora() + PRAZO_MS;
  const robotsPorOrigem = new Map<string, Robots>();

  async function robotsDe(u: URL): Promise<Robots> {
    const chave = origem(u);
    const guardado = robotsPorOrigem.get(chave);
    if (guardado) return guardado;
    let alvo = new URL("/robots.txt", chave);
    for (let salto = 0; salto <= MAX_REDIRECIONAMENTOS; salto++) {
      if (barrado(alvo)) throw new Parada("robots_ilegivel");
      const r = await pedir(alvo, TETO_BYTES_ROBOTS, prazo);
      if (r.status === 403 || r.status === 429) throw new Parada("bloqueada", r.status);
      if (r.status >= 300 && r.status < 400) {
        const destino = r.cabecalhos.get("location");
        if (!destino) throw new Parada("robots_ilegivel");
        alvo = new URL(destino, alvo);
        continue;
      }
      let robots: Robots;
      if (r.status === 401) robots = { permite: () => false };
      else if (r.status >= 200 && r.status < 300) {
        const corpo = await corpoLegivel(r, TETO_BYTES_ROBOTS);
        if (corpo === null) throw new Parada("robots_ilegivel"); // comprimido de um jeito que não abre: não dá para obedecer
        robots = lerRobots(new TextDecoder().decode(corpo), ROBO);
      }
      else if (r.status >= 400 && r.status < 500) robots = { permite: () => true }; // sem robots.txt: liberado
      else throw new Parada("robots_ilegivel"); // 5xx ou status estranho: ilegível conta como proibido
      robotsPorOrigem.set(chave, robots);
      return robots;
    }
    throw new Parada("robots_ilegivel"); // salto demais no robots.txt
  }

  try {
    let atual = url;
    for (let salto = 0; salto <= MAX_REDIRECIONAMENTOS; salto++) {
      const barra = barrado(atual);
      if (barra) return { ok: false, motivo: barra };
      const robots = await robotsDe(atual);
      if (!robots.permite(atual.pathname + atual.search)) return { ok: false, motivo: "robots_proibe" };
      const r = await pedir(atual, TETO_BYTES_PAGINA, prazo);
      if (r.status === 403 || r.status === 429) return { ok: false, motivo: "bloqueada", status: r.status };
      if (r.status === 404 || r.status === 410) return { ok: false, motivo: "nao_encontrada", status: r.status };
      if (r.status >= 300 && r.status < 400) {
        const destino = r.cabecalhos.get("location");
        if (!destino) return { ok: false, motivo: "erro_http", status: r.status };
        try {
          atual = new URL(destino, atual);
        } catch {
          return { ok: false, motivo: "erro_http", status: r.status };
        }
        atual.hash = "";
        continue;
      }
      if (r.status !== 200) return { ok: false, motivo: "erro_http", status: r.status };
      const tipo = r.cabecalhos.get("content-type") ?? "";
      const essencial = tipo.split(";")[0].trim().toLowerCase();
      if (essencial !== "" && essencial !== "text/html" && essencial !== "application/xhtml+xml") {
        return { ok: false, motivo: "nao_e_pagina" };
      }
      const corpo = await corpoLegivel(r, TETO_BYTES_PAGINA);
      if (corpo === null) return { ok: false, motivo: "sem_dados" };
      const lido = metadados(textoDaPagina(corpo, tipo), new Date(agora()));
      if (!lido.titulo && !lido.site && !lido.publicado_em) return { ok: false, motivo: "sem_dados" };
      return { ok: true, url_final: atual.toString(), ...lido };
    }
    return { ok: false, motivo: "redirecionamentos_demais" };
  } catch (e) {
    const motivo = motivoDaFalha(e);
    return e instanceof Parada && e.status ? { ok: false, motivo, status: e.status } : { ok: false, motivo };
  }
}

export { FalhaRede };
