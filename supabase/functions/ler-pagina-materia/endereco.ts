// Só endereço público (MOT-482): a mesma regra de endereco_publico e host_interno da checagem de link vivo
// (src/motim_crawler/clipping/checagem.py), escrita em TypeScript porque o Deno não tem o módulo ipaddress do Python.
//
// Recusa: loopback, rede privada, compartilhada (100.64.0.0/10), link-local, documentação, benchmark, reservado,
// multicast e broadcast. IPv6 com IPv4 mapeado (::ffff:a.b.c.d) vale pelo IPv4. Os outros IPv6 precisam estar no
// unicast global (2000::/3), fora do 6to4 (2002::/16), do Teredo e do bloco de protocolos da IETF (2001::/23), da
// documentação (2001:db8::/32 e 3fff::/20). Na dúvida, não pede: é mais estrito que o Python em alguns cantos do
// 2001::/23, e isso é de propósito.

type Faixa = [number, number, number, number, number]; // a.b.c.d/prefixo

const IPV4_NAO_PUBLICO: Faixa[] = [
  [0, 0, 0, 0, 8], // "esta rede"
  [10, 0, 0, 0, 8], // privada
  [100, 64, 0, 0, 10], // compartilhada (CGNAT)
  [127, 0, 0, 0, 8], // loopback
  [169, 254, 0, 0, 16], // link-local, inclui o endereço de metadados da nuvem (169.254.169.254)
  [172, 16, 0, 0, 12], // privada
  [192, 0, 0, 0, 24], // protocolos da IETF
  [192, 0, 2, 0, 24], // documentação
  [192, 88, 99, 0, 24], // relay 6to4
  [192, 168, 0, 0, 16], // privada
  [198, 18, 0, 0, 15], // benchmark
  [198, 51, 100, 0, 24], // documentação
  [203, 0, 113, 0, 24], // documentação
  [224, 0, 0, 0, 4], // multicast
  [240, 0, 0, 0, 4], // reservado, inclui o broadcast 255.255.255.255
];

// "a.b.c.d" em 4 números de 0 a 255, só na forma decimal com 4 partes. Outras formas (hexa, octal, inteiro) não chegam
// aqui como texto do usuário: o new URL() já normaliza o host para a.b.c.d. Fora disso, null.
export function ipv4(texto: string): number[] | null {
  const partes = texto.split(".");
  if (partes.length !== 4) return null;
  const n: number[] = [];
  for (const p of partes) {
    if (!/^\d{1,3}$/.test(p)) return null;
    const v = Number(p);
    if (v > 255) return null;
    n.push(v);
  }
  return n;
}

function dentro(ip: number[], [a, b, c, d, prefixo]: Faixa): boolean {
  const valor = ((ip[0] << 24) | (ip[1] << 16) | (ip[2] << 8) | ip[3]) >>> 0;
  const rede = ((a << 24) | (b << 16) | (c << 8) | d) >>> 0;
  const mascara = prefixo === 0 ? 0 : (0xffffffff << (32 - prefixo)) >>> 0;
  return (valor & mascara) === (rede & mascara);
}

function ipv4Publico(ip: number[]): boolean {
  return !IPV4_NAO_PUBLICO.some((f) => dentro(ip, f));
}

// O IPv6 em 8 grupos de 16 bits, aceitando "::" e um IPv4 no fim. Fora disso, null.
export function ipv6(texto: string): number[] | null {
  let t = texto.toLowerCase();
  if (!/^[0-9a-f:.]+$/.test(t) || t.length > 45) return null;
  // IPv4 no fim ("::ffff:1.2.3.4"): vira os dois grupos hexadecimais que ele ocupa.
  const ultimoDoisPontos = t.lastIndexOf(":");
  if (ultimoDoisPontos < 0) return null;
  const fim = t.slice(ultimoDoisPontos + 1);
  if (fim.includes(".")) {
    const v4 = ipv4(fim);
    if (!v4) return null;
    t = t.slice(0, ultimoDoisPontos + 1) + ((v4[0] << 8) | v4[1]).toString(16) + ":" + ((v4[2] << 8) | v4[3]).toString(16);
  }
  if (t.includes(".")) return null;
  const metades = t.split("::");
  if (metades.length > 2) return null;
  const grupo = (s: string): number[] | null => {
    if (s === "") return [];
    const gs = s.split(":");
    const out: number[] = [];
    for (const g of gs) {
      if (!/^[0-9a-f]{1,4}$/.test(g)) return null;
      out.push(parseInt(g, 16));
    }
    return out;
  };
  const esquerda = grupo(metades[0]);
  const direita = metades.length === 2 ? grupo(metades[1]) : [];
  if (!esquerda || !direita) return null;
  const total = esquerda.length + direita.length;
  if (metades.length === 2) {
    if (total > 7) return null;
    return [...esquerda, ...new Array(8 - total).fill(0), ...direita];
  }
  if (total !== 8) return null;
  return esquerda;
}

function ipv6Publico(g: number[]): boolean {
  // IPv4 mapeado: ::ffff:a.b.c.d
  if (g.slice(0, 5).every((x) => x === 0) && g[5] === 0xffff) {
    return ipv4Publico([g[6] >> 8, g[6] & 0xff, g[7] >> 8, g[7] & 0xff]);
  }
  if ((g[0] & 0xe000) !== 0x2000) return false; // fora do 2000::/3
  if (g[0] === 0x2002) return false; // 6to4
  if (g[0] === 0x2001 && g[1] < 0x0200) return false; // 2001::/23: Teredo, benchmark, ORCHID e outros da IETF
  if (g[0] === 0x2001 && g[1] === 0x0db8) return false; // documentação
  if (g[0] === 0x3fff && g[1] < 0x1000) return false; // documentação (3fff::/20)
  return true;
}

// Se o endereço IP pode receber o pedido. Texto que não é IP: false.
export function enderecoPublico(ip: string): boolean {
  const semZona = ip.replace(/^\[|\]$/g, "").split("%", 1)[0];
  const v4 = ipv4(semZona);
  if (v4) return ipv4Publico(v4);
  const v6 = ipv6(semZona);
  if (v6) return ipv6Publico(v6);
  return false;
}

// Se o texto é um IP (v4 ou v6, com ou sem colchetes).
export function eIp(host: string): boolean {
  const semZona = host.replace(/^\[|\]$/g, "").split("%", 1)[0];
  return ipv4(semZona) !== null || ipv6(semZona) !== null;
}

// Se o host aponta para dentro sem precisar de DNS: localhost (e *.localhost) ou IP que não é público. Nome de host
// comum passa aqui e é conferido na conexão, com todo endereço que o DNS devolver.
export function hostInterno(host: string): boolean {
  const nome = host.replace(/^\[|\]$/g, "").replace(/\.$/, "").toLowerCase();
  if (nome === "" || nome === "localhost" || nome.endsWith(".localhost")) return true;
  if (eIp(nome)) return !enderecoPublico(nome);
  return false;
}
