// O pedido HTTP da leitura de página (MOT-482), com a conduta da checagem de link vivo (checagem.py):
// - só endereço público: o nome é resolvido uma vez (A e AAAA), todo endereço devolvido é conferido, e a conexão vai a
//   um endereço conferido, sem nova resolução no meio (o DNS não troca o endereço entre a conferência e a conexão).
//   O TLS abre depois, sobre essa conexão, com o nome do host (SNI e certificado conferidos contra o nome). O endereço
//   da conexão aberta é conferido de novo antes de qualquer byte sair;
// - só GET, sem cookie, sem Referer, sem disfarce de navegador; sem proxy;
// - não segue redirecionamento: o 3xx volta para ler.ts, que segue um salto por vez com as mesmas regras;
// - prazo do pedido inteiro (conexão, envio e leitura) e teto de bytes do corpo.
// O corpo lido não vai para log.

import { enderecoPublico, eIp } from "./endereco.ts";

export interface Resposta {
  status: number;
  cabecalhos: Map<string, string>; // nome em minúscula
  corpo: Uint8Array;
}

// Pede a URL e devolve a resposta; "prazo" é o instante (Date.now) em que tudo tem de ter acabado.
export type Pedir = (url: URL, maxBytes: number, prazo: number) => Promise<Resposta>;

export class FalhaRede extends Error {}
export class EnderecoNaoPublico extends FalhaRede {}
export class PrazoEsgotado extends FalhaRede {}

const TETO_CABECALHO = 64 * 1024;

function comPrazo<T>(p: Promise<T>, prazo: number, aoEsgotar?: (valorTardio: T) => void): Promise<T> {
  const resta = prazo - Date.now();
  if (resta <= 0) {
    p.then((v) => aoEsgotar?.(v), () => {});
    return Promise.reject(new PrazoEsgotado("prazo"));
  }
  let relogio: ReturnType<typeof setTimeout> | undefined;
  let esgotou = false;
  return Promise.race([
    p.then((v) => {
      if (esgotou) aoEsgotar?.(v);
      return v;
    }),
    new Promise<never>((_, rejeitar) => {
      relogio = setTimeout(() => {
        esgotou = true;
        rejeitar(new PrazoEsgotado("prazo"));
      }, resta);
    }),
  ]).finally(() => clearTimeout(relogio));
}

// O que o transporte usa do Deno, trocável nos testes.
export interface Rede {
  resolveDns(host: string, tipo: "A" | "AAAA"): Promise<string[]>;
  connect(o: { hostname: string; port: number; transport: "tcp" }): Promise<Deno.Conn>;
  startTls(c: Deno.TcpConn, o: { hostname: string }): Promise<Deno.Conn>;
}

const REDE_DENO: Rede = {
  resolveDns: (host, tipo) => Deno.resolveDns(host, tipo),
  connect: (o) => Deno.connect(o),
  startTls: (c, o) => Deno.startTls(c, o),
};

async function resolver(rede: Rede, host: string, prazo: number): Promise<string[]> {
  if (eIp(host)) return [host.replace(/^\[|\]$/g, "")];
  const busca = async (tipo: "A" | "AAAA") => {
    try {
      return await rede.resolveDns(host, tipo);
    } catch (e) {
      if (e instanceof Deno.errors.NotFound) return [];
      throw e;
    }
  };
  const [v4, v6] = await comPrazo(Promise.all([busca("A"), busca("AAAA")]), prazo);
  return [...v4, ...v6];
}

function hostDoCabecalho(url: URL): string {
  return url.host; // já vem com a porta quando ela não é a padrão, e com colchetes no IPv6
}

export function pedidoGet(url: URL, userAgent: string): Uint8Array {
  const caminho = (url.pathname || "/") + url.search;
  const linhas = [
    `GET ${caminho} HTTP/1.1`,
    `Host: ${hostDoCabecalho(url)}`,
    `User-Agent: ${userAgent}`,
    "Accept: text/html,application/xhtml+xml;q=0.9,text/plain;q=0.5,*/*;q=0.1",
    "Accept-Encoding: identity",
    "Connection: close",
    "",
    "",
  ];
  return new TextEncoder().encode(linhas.join("\r\n"));
}

// Lê a resposta crua (cabeçalho e corpo) e devolve status, cabeçalhos e corpo, com o corpo cortado em maxBytes.
function fimDoCabecalho(bruto: Uint8Array, de: number): number {
  for (let i = de; i + 3 < bruto.length && i < de + TETO_CABECALHO; i++) {
    if (bruto[i] === 13 && bruto[i + 1] === 10 && bruto[i + 2] === 13 && bruto[i + 3] === 10) return i;
  }
  return -1;
}

export function lerResposta(entrada: Uint8Array, maxBytes: number): Resposta {
  let bruto = entrada;
  let fimCabecalho = fimDoCabecalho(bruto, 0);
  // Respostas informativas (100 Continue, 103 Early Hints) vêm antes da final: pula cada uma (até 5).
  for (let n = 0; n < 5 && fimCabecalho >= 0 && /^HTTP\/1\.[01] 1\d\d/.test(new TextDecoder("latin1").decode(bruto.subarray(0, 16))); n++) {
    bruto = bruto.subarray(fimCabecalho + 4);
    fimCabecalho = fimDoCabecalho(bruto, 0);
  }
  if (fimCabecalho < 0) throw new FalhaRede("resposta sem cabeçalho completo");
  const cabecalho = new TextDecoder("latin1").decode(bruto.subarray(0, fimCabecalho));
  const [primeira, ...resto] = cabecalho.split("\r\n");
  const m = /^HTTP\/1\.[01] (\d{3})/.exec(primeira);
  if (!m || m[1].startsWith("1")) throw new FalhaRede("linha de status inválida");
  const cabecalhos = new Map<string, string>();
  for (const linha of resto) {
    const dp = linha.indexOf(":");
    if (dp <= 0) continue;
    const nome = linha.slice(0, dp).trim().toLowerCase();
    const valor = linha.slice(dp + 1).trim();
    cabecalhos.set(nome, cabecalhos.has(nome) ? `${cabecalhos.get(nome)}, ${valor}` : valor);
  }
  let corpo = bruto.subarray(fimCabecalho + 4);
  if ((cabecalhos.get("transfer-encoding") ?? "").toLowerCase().includes("chunked")) corpo = semPedacos(corpo, maxBytes);
  else {
    const declarado = Number(cabecalhos.get("content-length"));
    if (Number.isInteger(declarado) && declarado >= 0 && declarado < corpo.length) corpo = corpo.subarray(0, declarado);
  }
  return { status: Number(m[1]), cabecalhos, corpo: corpo.subarray(0, maxBytes) };
}

// Desfaz o Transfer-Encoding: chunked, tolerando o corte no meio (o corpo foi lido até o teto).
export function semPedacos(dados: Uint8Array, maxBytes: number): Uint8Array {
  const saida: Uint8Array[] = [];
  let total = 0;
  let i = 0;
  while (i < dados.length && total < maxBytes) {
    let fimLinha = -1;
    for (let j = i; j + 1 < dados.length && j < i + 100; j++) {
      if (dados[j] === 13 && dados[j + 1] === 10) {
        fimLinha = j;
        break;
      }
    }
    if (fimLinha < 0) break;
    const tamanho = parseInt(new TextDecoder("latin1").decode(dados.subarray(i, fimLinha)).split(";")[0].trim(), 16);
    if (!Number.isFinite(tamanho) || tamanho <= 0) break;
    const comeco = fimLinha + 2;
    const pedaco = dados.subarray(comeco, Math.min(comeco + tamanho, dados.length));
    saida.push(pedaco);
    total += pedaco.length;
    i = comeco + tamanho + 2;
  }
  const junto = new Uint8Array(Math.min(total, maxBytes));
  let pos = 0;
  for (const p of saida) {
    const cabe = Math.min(p.length, junto.length - pos);
    junto.set(p.subarray(0, cabe), pos);
    pos += cabe;
    if (pos >= junto.length) break;
  }
  return junto;
}

// O transporte de verdade (Deno). Ensaio e teste usam um Pedir falso no lugar deste.
export function transporteDeno(userAgent: string, rede: Rede = REDE_DENO): Pedir {
  return async (url, maxBytes, prazo) => {
    const https = url.protocol === "https:";
    const porta = url.port ? Number(url.port) : https ? 443 : 80;
    const host = url.hostname.replace(/^\[|\]$/g, "");
    const enderecos = await resolver(rede, host, prazo);
    if (!enderecos.length) throw new FalhaRede("nome sem endereço");
    if (!enderecos.every(enderecoPublico)) throw new EnderecoNaoPublico("endereço que não é público");

    let conexao: Deno.Conn | null = null;
    let ultimo: unknown = null;
    for (const ip of enderecos) {
      try {
        conexao = await comPrazo(rede.connect({ hostname: ip, port: porta, transport: "tcp" }), prazo, (tardia) => tardia.close());
        break;
      } catch (e) {
        ultimo = e;
        if (e instanceof PrazoEsgotado) throw e;
      }
    }
    if (!conexao) throw new FalhaRede(ultimo instanceof Error ? ultimo.name : "sem conexão");
    try {
      const remoto = conexao.remoteAddr as Deno.NetAddr;
      if (!enderecoPublico(remoto.hostname)) throw new EnderecoNaoPublico("endereço que não é público");
      let canal: Deno.Conn = conexao;
      if (https) {
        canal = await comPrazo(rede.startTls(conexao as Deno.TcpConn, { hostname: host }), prazo);
        conexao = canal;
      }
      await comPrazo(escreverTudo(canal, pedidoGet(url, userAgent)), prazo);
      const teto = maxBytes + TETO_CABECALHO + Math.ceil(maxBytes / 8); // folga para o chunked
      const bruto = await lerAte(canal, teto, prazo);
      return lerResposta(bruto, maxBytes);
    } finally {
      try {
        conexao.close();
      } catch {
        // já fechada
      }
    }
  };
}

async function escreverTudo(c: Deno.Conn, dados: Uint8Array): Promise<void> {
  let enviado = 0;
  while (enviado < dados.length) enviado += await c.write(dados.subarray(enviado));
}

// Se a resposta já chegou inteira: Content-Length completo, ou o último pedaço do chunked. O site que ignora o
// "Connection: close" e deixa a conexão aberta não faz a leitura esperar o prazo (pré-revisão do MOT-482).
export function respostaCompleta(bruto: Uint8Array): boolean {
  let fim = fimDoCabecalho(bruto, 0);
  let base = 0;
  while (fim >= 0 && /^HTTP\/1\.[01] 1\d\d/.test(new TextDecoder("latin1").decode(bruto.subarray(base, base + 16)))) {
    base = fim + 4;
    fim = fimDoCabecalho(bruto, base);
  }
  if (fim < 0) return false;
  const cabecalho = new TextDecoder("latin1").decode(bruto.subarray(base, fim)).toLowerCase();
  const corpo = bruto.length - (fim + 4);
  if (/\r\ntransfer-encoding:[^\r]*chunked/.test(cabecalho)) {
    const cauda = new TextDecoder("latin1").decode(bruto.subarray(Math.max(fim + 4, bruto.length - 7)));
    return /(^|\r\n)0\r\n\r\n$/.test(cauda) || cauda.endsWith("\r\n0\r\n\r\n");
  }
  const cl = /\r\ncontent-length:\s*(\d+)/.exec(cabecalho);
  if (cl) return corpo >= Number(cl[1]);
  const status = /^http\/1\.[01] (\d{3})/.exec(cabecalho)?.[1] ?? "";
  return status === "204" || status === "304"; // sem tamanho declarado: lê até o site fechar (ou o teto, ou o prazo)
}

async function lerAte(c: Deno.Conn, teto: number, prazo: number): Promise<Uint8Array> {
  const partes: Uint8Array[] = [];
  let total = 0;
  const buf = new Uint8Array(64 * 1024);
  while (total < teto) {
    if (total > 0 && respostaCompleta(juntar(partes, total, teto))) break;
    let n: number | null;
    try {
      n = await comPrazo(c.read(buf), prazo);
    } catch (e) {
      if (e instanceof PrazoEsgotado) throw e;
      if (total > 0) break; // conexão cortada depois de algum dado: usa o que chegou
      throw new FalhaRede(e instanceof Error ? e.name : "erro de leitura");
    }
    if (n === null) break;
    partes.push(buf.slice(0, n));
    total += n;
  }
  return juntar(partes, total, teto);
}

function juntar(partes: Uint8Array[], total: number, teto: number): Uint8Array {
  const junto = new Uint8Array(Math.min(total, teto));
  let pos = 0;
  for (const p of partes) {
    const cabe = Math.min(p.length, junto.length - pos);
    junto.set(p.subarray(0, cabe), pos);
    pos += cabe;
  }
  return junto;
}
