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
  // Erro no AAAA (que não é "não existe") com A respondido: vale o A. Erro no A derruba a leitura (falha fechada).
  const [v4, v6] = await comPrazo(Promise.all([busca("A"), busca("AAAA").catch(() => null)]), prazo);
  if (v6 === null && !v4.length) throw new FalhaRede("dns");
  return [...v4, ...(v6 ?? [])];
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
  for (let n = 0; n < 5 && fimCabecalho >= 0 && /^HTTP\/1\.[01] 1\d\d(?: |\r|$)/.test(new TextDecoder("latin1").decode(bruto.subarray(0, 16))); n++) {
    bruto = bruto.subarray(fimCabecalho + 4);
    fimCabecalho = fimDoCabecalho(bruto, 0);
  }
  if (fimCabecalho < 0) throw new FalhaRede("resposta sem cabeçalho completo");
  const cabecalho = new TextDecoder("latin1").decode(bruto.subarray(0, fimCabecalho));
  const [primeira, ...resto] = cabecalho.split("\r\n");
  const m = /^HTTP\/1\.[01] (\d{3})(?: |$)/.exec(primeira);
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
    // Content-Length repetido só vale se todos os valores forem iguais ("2, 2"); diferentes, a resposta é ambígua.
    const valores = (cabecalhos.get("content-length") ?? "").split(",").map((v) => v.trim()).filter(Boolean);
    if (valores.length && valores.some((v) => v !== valores[0])) throw new FalhaRede("content-length ambíguo");
    const declarado = valores.length ? Number(valores[0]) : NaN;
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
        canal = await comPrazo(rede.startTls(conexao as Deno.TcpConn, { hostname: host }), prazo, (tardio) => tardio.close());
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

// Como saber que a resposta terminou, decidido uma vez quando o cabeçalho final chega (depois dos 1xx): pelo
// Content-Length, pelo último pedaço do chunked, ou só quando o site fecha.
type PlanoDeFim = { tipo: "tamanho"; fim: number } | { tipo: "pedacos"; inicio: number } | { tipo: "fechar" };

export function planoDeFim(bruto: Uint8Array): PlanoDeFim | null {
  let base = 0;
  for (let n = 0; n < 6; n++) {
    const fim = fimDoCabecalho(bruto, base);
    // Cabeçalho acima do teto: a resposta já é inválida; lê até fechar ou ao teto, sem procurar de novo.
    if (fim < 0) return bruto.length - base >= TETO_CABECALHO ? { tipo: "fechar" } : null;
    const cabecalho = new TextDecoder("latin1").decode(bruto.subarray(base, fim)).toLowerCase();
    const status = /^http\/1\.[01] (\d{3})(?: |\r|$)/.exec(cabecalho)?.[1] ?? "";
    if (status.startsWith("1")) {
      base = fim + 4;
      continue;
    }
    if (/\r\ntransfer-encoding:[^\r]*chunked/.test(cabecalho)) return { tipo: "pedacos", inicio: fim + 4 };
    const cl = /\r\ncontent-length:\s*(\d+)\s*(?:\r|$)/.exec(cabecalho);
    if (cl) return { tipo: "tamanho", fim: fim + 4 + Number(cl[1]) };
    if (status === "204" || status === "304") return { tipo: "tamanho", fim: fim + 4 };
    return { tipo: "fechar" };
  }
  return { tipo: "fechar" };
}

function terminou(plano: PlanoDeFim, bruto: Uint8Array): boolean {
  if (plano.tipo === "tamanho") return bruto.length >= plano.fim;
  if (plano.tipo === "pedacos") {
    if (bruto.length - plano.inicio < 5) return false;
    const cauda = new TextDecoder("latin1").decode(bruto.subarray(Math.max(plano.inicio, bruto.length - 7)));
    return cauda === "0\r\n\r\n" || cauda.endsWith("\r\n0\r\n\r\n");
  }
  return false;
}

// Se a resposta já chegou inteira (para os testes e para quem tiver o corpo todo na mão).
export function respostaCompleta(bruto: Uint8Array): boolean {
  const plano = planoDeFim(bruto);
  return plano !== null && terminou(plano, bruto);
}

function temFimDeCabecalho(buf: Uint8Array, de: number, ate: number): boolean {
  for (let i = de; i + 3 < ate; i++) {
    if (buf[i] === 13 && buf[i + 1] === 10 && buf[i + 2] === 13 && buf[i + 3] === 10) return true;
  }
  return false;
}

// Lê até o teto, o fim da conexão ou a resposta completa, num buffer único (sem copiar o que já chegou a cada leitura:
// site que manda pedaços pequenos fazia o custo crescer com o quadrado do tamanho, revisão da #150). O cabeçalho é
// procurado só até ser achado; depois, cada leitura custa o tamanho dela.
async function lerAte(c: Deno.Conn, teto: number, prazo: number): Promise<Uint8Array> {
  const buf = new Uint8Array(teto);
  let total = 0;
  let plano: PlanoDeFim | null = null;
  while (total < teto) {
    let n: number | null;
    try {
      n = await comPrazo(c.read(buf.subarray(total)), prazo);
    } catch (e) {
      if (e instanceof PrazoEsgotado) throw e;
      if (total > 0) break; // conexão cortada depois de algum dado: usa o que chegou
      throw new FalhaRede(e instanceof Error ? e.name : "erro de leitura");
    }
    if (n === null) break;
    const antes = total;
    total += n;
    if (plano === null) {
      // Só procura o cabeçalho de novo quando um "\r\n\r\n" chegou agora (contando 3 bytes antes): no máximo uma vez por
      // resposta 1xx e uma pela final, e não a cada pedaço.
      if (temFimDeCabecalho(buf, Math.max(0, antes - 3), total)) plano = planoDeFim(buf.subarray(0, total));
    }
    if (plano !== null && terminou(plano, buf.subarray(0, total))) break;
  }
  return buf.subarray(0, total);
}
