// Testes da leitura de página (MOT-482): deno test supabase/functions/ler-pagina-materia
// Sem rede: o pedido é um falso, exceto o teste de transporteDeno contra 127.0.0.1, que precisa recusar sem conectar.

import { enderecoPublico, hostInterno } from "./endereco.ts";
import { EnderecoNaoPublico, FalhaRede, lerResposta, PrazoEsgotado, respostaCompleta, semPedacos, transporteDeno, type Pedir, type Resposta } from "./http.ts";
import { lerPagina, TETO_PEDIDOS, USER_AGENT } from "./ler.ts";
import { diaDe, metadados } from "./pagina.ts";
import { corpoComTeto, TETO_CORPO } from "./corpo.ts";
import { casa, lerRobots } from "./robots.ts";

// Sem biblioteca de fora: as duas conferências que os testes usam.
function assert(v: unknown, msg = ""): asserts v {
  if (!v) throw new Error("falhou: " + msg);
}
function assertEquals(a: unknown, b: unknown, msg = ""): void {
  const x = JSON.stringify(a), y = JSON.stringify(b);
  if (x !== y) throw new Error(`diferente ${msg}\n  veio:     ${x}\n  esperado: ${y}`);
}

Deno.test("endereço público: os mesmos casos da checagem", () => {
  for (const ip of ["8.8.8.8", "200.147.67.142", "2606:4700::1111", "::ffff:8.8.8.8", "2804:14c::1"]) {
    assert(enderecoPublico(ip), ip);
  }
  for (
    const ip of [
      "127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.255", "192.168.0.1", "169.254.169.254", "100.64.0.1", "0.0.0.0",
      "224.0.0.1", "255.255.255.255", "192.0.2.1", "198.18.0.1", "::1", "::", "fe80::1", "fc00::1", "fd12::1",
      "::ffff:127.0.0.1", "::ffff:10.0.0.1", "64:ff9b::7f00:1", "::127.0.0.1", "2002:7f00:1::", "2001::1",
      "2001:db8::1", "ff02::1", "fec0::1", "3fff::1", "abc", "1.2.3", "1.2.3.256", "",
    ]
  ) {
    assert(!enderecoPublico(ip), ip);
  }
});

Deno.test("host interno sem DNS: localhost e IP que não é público, em qualquer grafia que o URL aceita", () => {
  for (const u of ["http://localhost/", "http://a.localhost/", "http://[::1]/", "http://2130706433/", "http://0x7f.1/", "http://127.1/", "http://[::ffff:127.0.0.1]/", "http://169.254.169.254/"]) {
    assert(hostInterno(new URL(u).hostname), u);
  }
  assert(!hostInterno(new URL("https://www.exemplo.com.br/").hostname));
  assert(!hostInterno(new URL("https://8.8.8.8/").hostname));
});

Deno.test("transporte recusa 127.0.0.1 antes de conectar", async () => {
  let conectou = false;
  const servidor = Deno.serve({ port: 0, hostname: "127.0.0.1", onListen() {} }, () => {
    conectou = true;
    return new Response("<title>x</title>");
  });
  try {
    const pedir = transporteDeno(USER_AGENT);
    let erro: unknown = null;
    try {
      await pedir(new URL(`http://127.0.0.1:${servidor.addr.port}/`), 1000, Date.now() + 5000);
    } catch (e) {
      erro = e;
    }
    assert(erro instanceof EnderecoNaoPublico);
    assert(!conectou);
  } finally {
    await servidor.shutdown();
  }
});

Deno.test("transporte: nome que resolve para um endereço interno (entre outros públicos) não conecta", async () => {
  const conectados: string[] = [];
  const rede = {
    resolveDns: (_h: string, tipo: "A" | "AAAA") => Promise.resolve(tipo === "A" ? ["8.8.8.8", "10.0.0.5"] : []),
    connect: (o: { hostname: string }) => (conectados.push(o.hostname), Promise.reject(new Error("não devia conectar"))),
    startTls: () => Promise.reject(new Error("não devia")),
  };
  let erro: unknown = null;
  try {
    await transporteDeno(USER_AGENT, rede)(new URL("https://rebind.example/"), 1000, Date.now() + 5000);
  } catch (e) {
    erro = e;
  }
  assert(erro instanceof EnderecoNaoPublico);
  assertEquals(conectados, []);
});

Deno.test("transporte: a conexão aberta num endereço interno fecha antes de qualquer byte", async () => {
  let escritos = 0;
  let fechou = false;
  const conn = {
    remoteAddr: { transport: "tcp", hostname: "127.0.0.1", port: 443 },
    write: (b: Uint8Array) => ((escritos += b.length), Promise.resolve(b.length)),
    read: () => Promise.resolve(null),
    close: () => void (fechou = true),
  } as unknown as Deno.Conn;
  const rede = {
    resolveDns: (_h: string, tipo: "A" | "AAAA") => Promise.resolve(tipo === "A" ? ["8.8.8.8"] : []),
    connect: () => Promise.resolve(conn),
    startTls: () => Promise.reject(new Error("não devia abrir TLS")),
  };
  let erro: unknown = null;
  try {
    await transporteDeno(USER_AGENT, rede)(new URL("https://site.example/"), 1000, Date.now() + 5000);
  } catch (e) {
    erro = e;
  }
  assert(erro instanceof EnderecoNaoPublico);
  assertEquals(escritos, 0);
  assert(fechou);
});

Deno.test("transporte: endereço público, TLS com o nome do host e GET sem cookie", async () => {
  const enc = new TextEncoder();
  let pedido = "";
  let tlsCom = "";
  let lido = false;
  const conn = {
    remoteAddr: { transport: "tcp", hostname: "8.8.8.8", port: 443 },
    write: (b: Uint8Array) => ((pedido += new TextDecoder().decode(b)), Promise.resolve(b.length)),
    read: (buf: Uint8Array) => {
      if (lido) return Promise.resolve(null);
      lido = true;
      const r = enc.encode("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n\r\n<title>ok</title>");
      buf.set(r);
      return Promise.resolve(r.length);
    },
    close: () => {},
  } as unknown as Deno.Conn;
  const rede = {
    resolveDns: (_h: string, tipo: "A" | "AAAA") => Promise.resolve(tipo === "A" ? ["8.8.8.8"] : []),
    connect: () => Promise.resolve(conn),
    startTls: (_c: Deno.TcpConn, o: { hostname: string }) => ((tlsCom = o.hostname), Promise.resolve(conn)),
  };
  const r = await transporteDeno(USER_AGENT, rede)(new URL("https://site.example/m?x=1"), 1000, Date.now() + 5000);
  assertEquals(r.status, 200);
  assertEquals(tlsCom, "site.example");
  assert(pedido.startsWith("GET /m?x=1 HTTP/1.1\r\nHost: site.example\r\n"), pedido);
  assert(pedido.includes("User-Agent: MotimNews/"), "user-agent");
  assert(!/cookie|referer/i.test(pedido), "sem cookie nem referer");
});

Deno.test("robots.txt: grupo do robô, regra mais longa, empate para Allow, * e $", () => {
  const r = lerRobots(
    ["User-agent: *", "Disallow: /", "", "User-agent: MotimNews", "Disallow: /privado", "Allow: /privado/publico", "Disallow: /*.pdf$"].join("\n"),
    "MotimNews",
  );
  assert(r.permite("/noticia/1"));
  assert(!r.permite("/privado/x"));
  assert(r.permite("/privado/publico/x"));
  assert(!r.permite("/a/b.pdf"));
  assert(r.permite("/a/b.pdf?x=1"));
  assert(r.permite("/robots.txt"));
  const s = lerRobots("User-agent: *\nDisallow: /busca\nAllow: /busca\n", "MotimNews");
  assert(s.permite("/busca")); // empate: Allow
  const t = lerRobots("User-agent: Googlebot\nDisallow: /\n", "MotimNews");
  assert(t.permite("/qualquer")); // grupo que não nos atinge
  const u = lerRobots("User-agent: *\nDisallow:\n", "MotimNews");
  assert(u.permite("/x")); // Disallow vazio
  assert(casa("/*/materia", "/2026/12/materia"));
  assert(!casa("/a$", "/ab"));
});

Deno.test("metadados: og:title, nome do site, data no dia de São Paulo", () => {
  const html = `<html><head><meta charset="utf-8">
    <title>Título da aba | Jornal Exemplo</title>
    <meta property="og:site_name" content="Jornal Exemplo">
    <meta property="og:title" content="Empresa lan&ccedil;a produto &amp; cresce">
    <meta property="article:published_time" content="2026-12-10T01:30:00Z">
  </head><body>...</body></html>`;
  const m = metadados(html, new Date("2026-12-18T12:00:00Z"));
  assertEquals(m.titulo, "Empresa lança produto & cresce");
  assertEquals(m.site, "Jornal Exemplo");
  assertEquals(m.publicado_em, "2026-12-09"); // 01:30 UTC é 22:30 do dia 9 em São Paulo
});

Deno.test("metadados: <title> sem o nome do site no fim, data do JSON-LD", () => {
  const html = `<head><TITLE>Matéria boa - Portal X</TITLE><meta name="application-name" content="Portal X">
    <script type="application/ld+json">{"@graph":[{"@type":"NewsArticle","datePublished":"2026-11-03T10:00:00-03:00"}]}</script></head>`;
  const m = metadados(html, new Date("2026-12-18T12:00:00Z"));
  assertEquals(m.titulo, "Matéria boa");
  assertEquals(m.publicado_em, "2026-11-03");
});

Deno.test("metadados: data em <time itemprop>, título de modelo cai para o headline, sufixo parte do nome do site", () => {
  const agora = new Date("2026-12-18T12:00:00Z");
  const a = metadados(`<meta property="og:title" content="Matéria"><time itemprop="datePublished" datetime="2025-08-08T06:00:39-03:00">08/08</time>`, agora);
  assertEquals(a.publicado_em, "2025-08-08");
  const b = metadados(`<meta property="og:title" content="#post_title #separator_sa Marca"><title>#post_title #separator_sa Marca</title>
    <script type="application/ld+json">{"@type":"Article","headline":"Título de verdade","datePublished":"2025-09-22T09:19:26+00:00"}</script>`, agora);
  assertEquals(b.titulo, "Título de verdade");
  assertEquals(b.publicado_em, "2025-09-22");
  const c = metadados(`<meta property="og:site_name" content="Portal Exemplo"><meta property="og:title" content="Coluna boa — Autora | Exemplo">`, agora);
  assertEquals(c.titulo, "Coluna boa — Autora");
});

Deno.test("data: formatos aceitos e recusa de futuro e de antes de 1990", () => {
  const agora = new Date("2026-12-18T12:00:00Z");
  assertEquals(diaDe("05/03/2025", agora), "2025-03-05");
  assertEquals(diaDe("2025-03-05", agora), "2025-03-05");
  assertEquals(diaDe("2027-01-10", agora), null);
  assertEquals(diaDe("1989-12-31", agora), null);
  assertEquals(diaDe("2025-02-30", agora), null);
  assertEquals(diaDe("ontem", agora), null);
});

Deno.test("metadados em página enorme com <title repetido: tempo linear", () => {
  const html = "<titlea".repeat(150_000) + "<title>fim</title>";
  const inicio = performance.now();
  assertEquals(metadados(html).titulo, "fim");
  assert(performance.now() - inicio < 2000);
});

Deno.test("resposta: content-length e chunked, com teto", () => {
  const enc = new TextEncoder();
  const r = lerResposta(enc.encode("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 5\r\n\r\nabcdefgh"), 100);
  assertEquals(r.status, 200);
  assertEquals(new TextDecoder().decode(r.corpo), "abcde");
  const c = lerResposta(enc.encode("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n4\r\ndefg\r\n0\r\n\r\n"), 100);
  assertEquals(new TextDecoder().decode(c.corpo), "abcdefg");
  assertEquals(new TextDecoder().decode(semPedacos(enc.encode("3\r\nabc\r\n4\r\ndefg\r\n0\r\n\r\n"), 5)), "abcde");
});

// --- a conduta, com um pedido falso -----------------------------------------------------------------------------------

function resp(status: number, corpo = "", cabecalhos: Record<string, string> = {}): Resposta {
  return { status, cabecalhos: new Map(Object.entries(cabecalhos).map(([k, v]) => [k.toLowerCase(), v])), corpo: new TextEncoder().encode(corpo) };
}

function falso(rotas: Record<string, Resposta | Error>): { pedir: Pedir; pedidos: string[] } {
  const pedidos: string[] = [];
  return {
    pedidos,
    pedir: (url) => {
      pedidos.push(url.toString());
      const r = rotas[url.toString()];
      if (r instanceof Error) return Promise.reject(r);
      return Promise.resolve(r ?? resp(404));
    },
  };
}

const PAGINA = resp(200, `<title>Matéria</title><meta property="og:site_name" content="Site"><meta property="article:published_time" content="2026-12-01">`, { "content-type": "text/html; charset=utf-8" });

Deno.test("lê a página quando o robots.txt deixa", async () => {
  const f = falso({ "https://site.com.br/robots.txt": resp(200, "User-agent: *\nDisallow: /admin"), "https://site.com.br/m/1": PAGINA });
  const l = await lerPagina("https://site.com.br/m/1#topo", f.pedir);
  assertEquals(l, { ok: true, url_final: "https://site.com.br/m/1", titulo: "Matéria", site: "Site", publicado_em: "2026-12-01" });
  assertEquals(f.pedidos, ["https://site.com.br/robots.txt", "https://site.com.br/m/1"]);
});

Deno.test("robots.txt proíbe: a página não é pedida", async () => {
  const f = falso({ "https://site.com.br/robots.txt": resp(200, "User-agent: MotimNews\nDisallow: /") });
  assertEquals(await lerPagina("https://site.com.br/m/1", f.pedir), { ok: false, motivo: "robots_proibe" });
  assertEquals(f.pedidos.length, 1);
});

Deno.test("403 e 429 param sem nova tentativa, também no robots.txt", async () => {
  const a = falso({ "https://site.com.br/robots.txt": resp(429) });
  assertEquals(await lerPagina("https://site.com.br/m/1", a.pedir), { ok: false, motivo: "bloqueada", status: 429 });
  assertEquals(a.pedidos.length, 1);
  const b = falso({ "https://site.com.br/robots.txt": resp(404), "https://site.com.br/m/1": resp(403) });
  assertEquals(await lerPagina("https://site.com.br/m/1", b.pedir), { ok: false, motivo: "bloqueada", status: 403 });
  assertEquals(b.pedidos.length, 2);
});

Deno.test("robots.txt ilegível conta como proibido; 401 proíbe tudo; 404 libera", async () => {
  const a = falso({ "https://site.com.br/robots.txt": resp(503) });
  assertEquals(await lerPagina("https://site.com.br/m/1", a.pedir), { ok: false, motivo: "robots_ilegivel" });
  assertEquals(a.pedidos.length, 1);
  const b = falso({ "https://site.com.br/robots.txt": resp(401) });
  assertEquals(await lerPagina("https://site.com.br/m/1", b.pedir), { ok: false, motivo: "robots_proibe" });
  const c = falso({ "https://site.com.br/robots.txt": resp(404), "https://site.com.br/m/1": PAGINA });
  assert((await lerPagina("https://site.com.br/m/1", c.pedir)).ok);
});

Deno.test("redirecionamento para endereço interno não é seguido", async () => {
  for (const destino of ["http://127.0.0.1/", "http://169.254.169.254/latest/meta-data/", "http://localhost/", "http://[::1]/", "file:///etc/passwd", "http://site.com.br:8080/x"]) {
    const f = falso({ "https://site.com.br/robots.txt": resp(404), "https://site.com.br/m/1": resp(302, "", { location: destino }) });
    assertEquals(await lerPagina("https://site.com.br/m/1", f.pedir), { ok: false, motivo: "nao_pedida" }, destino);
    assertEquals(f.pedidos.length, 2, destino);
  }
});

Deno.test("redirecionamento do robots.txt para endereço interno: ilegível, nada mais é pedido", async () => {
  const f = falso({ "https://site.com.br/robots.txt": resp(301, "", { location: "http://10.0.0.1/robots.txt" }) });
  assertEquals(await lerPagina("https://site.com.br/m/1", f.pedir), { ok: false, motivo: "robots_ilegivel" });
  assertEquals(f.pedidos.length, 1);
});

Deno.test("redirecionamento para outra origem lê o robots.txt de lá; mais de 5 saltos para", async () => {
  const f = falso({
    "https://a.com/robots.txt": resp(404),
    "https://a.com/m": resp(301, "", { location: "https://b.com/m" }),
    "https://b.com/robots.txt": resp(200, "User-agent: *\nDisallow: /m"),
  });
  assertEquals(await lerPagina("https://a.com/m", f.pedir), { ok: false, motivo: "robots_proibe" });
  assertEquals(f.pedidos, ["https://a.com/robots.txt", "https://a.com/m", "https://b.com/robots.txt"]);
  const rotas: Record<string, Resposta> = { "https://a.com/robots.txt": resp(404) };
  for (let i = 0; i < 10; i++) rotas[`https://a.com/${i}`] = resp(302, "", { location: `/${i + 1}` });
  assertEquals(await lerPagina("https://a.com/0", falso(rotas).pedir), { ok: false, motivo: "redirecionamentos_demais" });
});

Deno.test("endereço fora da regra nem é pedido", async () => {
  for (const u of ["ftp://site.com/x", "http://localhost/x", "http://10.0.0.1/", "https://site.com:8443/x", "https://user:senha@site.com/x", "javascript:alert(1)"]) {
    const f = falso({});
    assertEquals(await lerPagina(u, f.pedir), { ok: false, motivo: "nao_pedida" }, u);
    assertEquals(f.pedidos.length, 0, u);
  }
  assertEquals(await lerPagina("não é link", falso({}).pedir), { ok: false, motivo: "url" });
});

Deno.test("falhas da conexão viram motivo, sem derrubar a função", async () => {
  const a = falso({ "https://site.com.br/robots.txt": new EnderecoNaoPublico("x") });
  assertEquals(await lerPagina("https://site.com.br/m", a.pedir), { ok: false, motivo: "nao_pedida" });
  const b = falso({ "https://site.com.br/robots.txt": resp(404), "https://site.com.br/m": new FalhaRede("x") });
  assertEquals(await lerPagina("https://site.com.br/m", b.pedir), { ok: false, motivo: "erro_rede" });
});

Deno.test("não é HTML, ou HTML sem nada: motivo próprio", async () => {
  const a = falso({ "https://s.com/robots.txt": resp(404), "https://s.com/a.pdf": resp(200, "%PDF", { "content-type": "application/pdf" }) });
  assertEquals(await lerPagina("https://s.com/a.pdf", a.pedir), { ok: false, motivo: "nao_e_pagina" });
  const b = falso({ "https://s.com/robots.txt": resp(404), "https://s.com/v": resp(200, "<html></html>", { "content-type": "text/html" }) });
  assertEquals(await lerPagina("https://s.com/v", b.pedir), { ok: false, motivo: "sem_dados" });
});

// --- achados da pré-revisão (18/12/2026) ------------------------------------------------------------------------------

async function gzip(texto: string): Promise<Uint8Array> {
  const fluxo = new Blob([texto]).stream().pipeThrough(new CompressionStream("gzip"));
  return new Uint8Array(await new Response(fluxo).arrayBuffer());
}

Deno.test("robots.txt comprimido é aberto e obedecido; compressão que não abre conta como ilegível", async () => {
  const proibe = { status: 200, cabecalhos: new Map([["content-encoding", "gzip"]]), corpo: await gzip("User-agent: *\nDisallow: /") };
  const a = falso({ "https://s.com/robots.txt": proibe, "https://s.com/a": PAGINA });
  assertEquals(await lerPagina("https://s.com/a", a.pedir), { ok: false, motivo: "robots_proibe" });
  assertEquals(a.pedidos.length, 1);
  const br = { status: 200, cabecalhos: new Map([["content-encoding", "br"]]), corpo: new Uint8Array([1, 2, 3]) };
  const b = falso({ "https://s.com/robots.txt": br, "https://s.com/a": PAGINA });
  assertEquals(await lerPagina("https://s.com/a", b.pedir), { ok: false, motivo: "robots_ilegivel" });
});

Deno.test("robots.txt hostil não queima CPU", () => {
  const linhas = ["User-agent: *"];
  for (let i = 0; i < 19_990; i++) linhas.push(`Disallow: /zz${i}*%c3%a9*q`);
  const r = lerRobots(linhas.join("\n"), "MotimNews");
  const caminho = "/" + "%C3%A9".repeat(280);
  const inicio = performance.now();
  for (let i = 0; i < 6; i++) r.permite(caminho);
  assert(performance.now() - inicio < 1000, `${performance.now() - inicio} ms`);
});

Deno.test("teto de pedidos por leitura, somando robots.txt e páginas", async () => {
  const rotas: Record<string, Resposta> = {};
  for (let i = 0; i < 6; i++) {
    rotas[`https://o${i}.com/robots.txt`] = resp(404);
    rotas[`https://o${i}.com/m`] = resp(302, "", { location: `https://o${i + 1}.com/m` });
  }
  const f = falso(rotas);
  assertEquals(await lerPagina("https://o0.com/m", f.pedir), { ok: false, motivo: "redirecionamentos_demais" });
  assert(f.pedidos.length <= TETO_PEDIDOS, String(f.pedidos.length));
});

Deno.test("resposta informativa 1xx antes da final é pulada", () => {
  const enc = new TextEncoder();
  const r = lerResposta(enc.encode("HTTP/1.1 103 Early Hints\r\nLink: </a>\r\n\r\nHTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"), 100);
  assertEquals(r.status, 200);
  assertEquals(new TextDecoder().decode(r.corpo), "ok");
});

Deno.test("resposta completa reconhecida sem esperar o site fechar", () => {
  const enc = new TextEncoder();
  assert(respostaCompleta(enc.encode("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")));
  assert(!respostaCompleta(enc.encode("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nok")));
  assert(respostaCompleta(enc.encode("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\nok\r\n0\r\n\r\n")));
  assert(!respostaCompleta(enc.encode("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\nok\r\n")));
  assert(respostaCompleta(enc.encode("HTTP/1.1 103 Early Hints\r\n\r\nHTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")));
  assert(!respostaCompleta(enc.encode("HTTP/1.1 200 OK\r\n\r\nsem tamanho")));
});

Deno.test("transporte para de ler quando a resposta chega inteira, mesmo com a conexão aberta", async () => {
  const enc = new TextEncoder();
  let leituras = 0;
  const conn = {
    remoteAddr: { transport: "tcp", hostname: "8.8.8.8", port: 80 },
    write: (b: Uint8Array) => Promise.resolve(b.length),
    read: (buf: Uint8Array) => {
      leituras++;
      if (leituras > 1) return new Promise<number | null>(() => {}); // o site não fecha nunca
      const r = enc.encode("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 16\r\n\r\n<title>ok</title>".replace("16", "17"));
      buf.set(r);
      return Promise.resolve(r.length);
    },
    close: () => {},
  } as unknown as Deno.Conn;
  const rede = {
    resolveDns: (_h: string, tipo: "A" | "AAAA") => Promise.resolve(tipo === "A" ? ["8.8.8.8"] : []),
    connect: () => Promise.resolve(conn),
    startTls: () => Promise.reject(new Error("http")),
  };
  const inicio = Date.now();
  const r = await transporteDeno(USER_AGENT, rede)(new URL("http://site.example/"), 1000, Date.now() + 3000);
  assertEquals(r.status, 200);
  assert(Date.now() - inicio < 1000, "esperou o prazo");
});

Deno.test("teto de pedidos: robots.txt que redirecionam em cada origem não somam mais de 12 pedidos", async () => {
  const rotas: Record<string, Resposta> = {};
  for (let i = 0; i < 6; i++) {
    rotas[`https://o${i}.com/robots.txt`] = resp(301, "", { location: `https://o${i}.com/r1` });
    rotas[`https://o${i}.com/r1`] = resp(301, "", { location: `https://o${i}.com/r2` });
    rotas[`https://o${i}.com/r2`] = resp(404);
    rotas[`https://o${i}.com/m`] = resp(302, "", { location: `https://o${i + 1}.com/m` });
  }
  const f = falso(rotas);
  assertEquals(await lerPagina("https://o0.com/m", f.pedir), { ok: false, motivo: "redirecionamentos_demais" });
  assertEquals(f.pedidos.length, TETO_PEDIDOS);
});

Deno.test("robots.txt compara %xx sem diferença de caixa", () => {
  const r = lerRobots("User-agent: *\nDisallow: /%C3%A9\n", "MotimNews");
  assert(!r.permite("/%c3%a9/x"));
  const s = lerRobots("User-agent: *\nDisallow: /%c3%a9\n", "MotimNews");
  assert(!s.permite("/%C3%A9/x"));
});

// ---- Reentrega da revisão N3 (#150) ----

// Conexão falsa que entrega a resposta em pedaços de `tamanho` bytes e depois fecha (ou fica pendurada).
function conexaoEmPedacos(resposta: Uint8Array, tamanho: number, pendura = false): { conn: Deno.Conn; leituras: () => number } {
  let pos = 0;
  let n = 0;
  const conn = {
    remoteAddr: { transport: "tcp", hostname: "8.8.8.8", port: 80 },
    write: (b: Uint8Array) => Promise.resolve(b.length),
    read: (buf: Uint8Array) => {
      n++;
      if (pos >= resposta.length) return pendura ? new Promise<number | null>(() => {}) : Promise.resolve(null);
      const pedaco = resposta.subarray(pos, Math.min(pos + tamanho, pos + buf.length));
      buf.set(pedaco);
      pos += pedaco.length;
      return Promise.resolve(pedaco.length);
    },
    close: () => {},
  } as unknown as Deno.Conn;
  return { conn, leituras: () => n };
}

function redeCom(conn: Deno.Conn) {
  return {
    resolveDns: (_h: string, tipo: "A" | "AAAA") => Promise.resolve(tipo === "A" ? ["8.8.8.8"] : []),
    connect: () => Promise.resolve(conn),
    startTls: () => Promise.reject(new Error("http")),
  };
}

Deno.test("transporte: corpo em pedaços de 100 bytes, sem tamanho declarado, não cresce com o quadrado", async () => {
  const enc = new TextEncoder();
  // No teto real da página (2 MB): quase 20.000 leituras. Copiar o que já chegou a cada leitura estoura o prazo.
  const corpo = "<p>" + "x".repeat(1_990_000) + "</p>";
  const { conn, leituras } = conexaoEmPedacos(enc.encode("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n\r\n" + corpo), 100);
  const inicio = performance.now();
  const r = await transporteDeno(USER_AGENT, redeCom(conn))(new URL("http://site.example/"), 2_000_000, Date.now() + 5_000);
  const ms = performance.now() - inicio;
  assertEquals(r.status, 200);
  assertEquals(r.corpo.length, corpo.length);
  assert(leituras() > 19_000, String(leituras()));
  assert(ms < 3000, `${ms.toFixed(0)} ms`);
});

Deno.test("transporte: chunked e Content-Length em pedaços pequenos terminam sem esperar o site fechar", async () => {
  const enc = new TextEncoder();
  const pedacos = Array.from({ length: 2000 }, () => "40\r\n" + "y".repeat(64) + "\r\n").join("") + "0\r\n\r\n";
  for (
    const [bruto, esperado] of [
      ["HTTP/1.1 103 Early Hints\r\n\r\nHTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" + pedacos, 128_000],
      ["HTTP/1.1 200 OK\r\nContent-Length: 50000\r\n\r\n" + "z".repeat(50_000), 50_000],
    ] as const
  ) {
    const { conn } = conexaoEmPedacos(enc.encode(bruto), 37, true);
    const inicio = performance.now();
    const r = await transporteDeno(USER_AGENT, redeCom(conn))(new URL("http://site.example/"), 2_000_000, Date.now() + 3000);
    assertEquals(r.corpo.length, esperado);
    assert(performance.now() - inicio < 1500, "esperou o prazo");
  }
});

Deno.test("transporte: o fim do cabeçalho dividido entre leituras é achado (pedaços de 1, 2 e 3 bytes)", async () => {
  const enc = new TextEncoder();
  for (const [tamanho, prefixo] of [[1, ""], [2, ""], [2, "HTTP/1.1 100 Continue\r\n\r\n"], [3, ""]] as const) {
    // A espera fica pendurada depois do corpo: só termina cedo se o Content-Length for lido.
    const bruto = enc.encode(prefixo + "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok");
    for (const deslocamento of [0, 1]) {
      const { conn } = conexaoEmPedacos(enc.encode(" ".repeat(0)), 1, true);
      const partes = deslocamento ? [bruto.subarray(0, 1), bruto.subarray(1)] : [bruto];
      let i = 0;
      let pos = 0;
      (conn as unknown as { read: (b: Uint8Array) => Promise<number | null> }).read = (buf) => {
        while (i < partes.length && pos >= partes[i].length) (i++, pos = 0);
        if (i >= partes.length) return new Promise(() => {});
        const p = partes[i].subarray(pos, pos + Math.min(tamanho, buf.length));
        buf.set(p);
        pos += p.length;
        return Promise.resolve(p.length);
      };
      const inicio = Date.now();
      const r = await transporteDeno(USER_AGENT, redeCom(conn))(new URL("http://site.example/"), 1000, Date.now() + 2000);
      assertEquals(new TextDecoder().decode(r.corpo), "ok", `${tamanho}/${deslocamento}`);
      assert(Date.now() - inicio < 1000, `esperou o prazo com pedaços de ${tamanho} (deslocamento ${deslocamento})`);
    }
  }
});

Deno.test("status: 1xx com 4 dígitos não é pulado; linha de status sem frase vale", () => {
  const enc = new TextEncoder();
  let erro: unknown = null;
  try {
    lerResposta(enc.encode("HTTP/1.1 1000 X\r\n\r\nHTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"), 100);
  } catch (e) {
    erro = e;
  }
  assert(erro instanceof FalhaRede, "1000 pulado como 1xx");
  assert(respostaCompleta(enc.encode("HTTP/1.1 200\r\nContent-Length: 2\r\n\r\nok")), "200 sem frase");
  assert(respostaCompleta(enc.encode("HTTP/1.1 100\r\nX-A: b\r\n\r\nHTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")), "100 sem frase, com cabeçalho");
  assertEquals(lerResposta(enc.encode("HTTP/1.1 100\r\n\r\nHTTP/1.1 200\r\nContent-Length: 2\r\n\r\nok"), 100).status, 200);
});

Deno.test("prazo: a leitura usa 20 s, e o transporte para no prazo em cada etapa pendurada", async () => {
  let prazoVisto = 0;
  const agora = () => 1_000_000;
  await lerPagina("https://site.example/m", (_u, _m, prazo) => ((prazoVisto = prazo), Promise.resolve(resp(404))), agora);
  assertEquals(prazoVisto - agora(), 20_000);

  const nunca = <T>() => new Promise<T>(() => {});
  const { conn } = conexaoEmPedacos(new Uint8Array(0), 1, true);
  const redes = {
    dns: { ...redeCom(conn), resolveDns: () => nunca<string[]>() },
    conexao: { ...redeCom(conn), connect: () => nunca<Deno.Conn>() },
    leitura: redeCom(conn),
    tls: { ...redeCom(conn), startTls: () => nunca<Deno.Conn>() },
  };
  for (const [etapa, rede] of Object.entries(redes)) {
    const url = new URL(etapa === "tls" ? "https://site.example/" : "http://site.example/");
    const inicio = Date.now();
    let erro: unknown = null;
    try {
      await transporteDeno(USER_AGENT, rede)(url, 1000, Date.now() + 150);
    } catch (e) {
      erro = e;
    }
    assert(erro instanceof PrazoEsgotado, `${etapa}: ${erro}`);
    assert(Date.now() - inicio < 1000, `${etapa} passou do prazo`);
  }
});

Deno.test("transporte: AAAA interno barra mesmo com A público; erro só no AAAA vale o A", async () => {
  let conectou = false;
  const { conn } = conexaoEmPedacos(new TextEncoder().encode("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n"), 1000);
  for (const interno of ["::1", "fd00:ec2::254", "::ffff:169.254.169.254"]) {
    const rede = {
      ...redeCom(conn),
      resolveDns: (_h: string, tipo: "A" | "AAAA") => Promise.resolve(tipo === "A" ? ["8.8.8.8"] : [interno]),
      connect: () => ((conectou = true), Promise.resolve(conn)),
    };
    let erro: unknown = null;
    try {
      await transporteDeno(USER_AGENT, rede)(new URL("http://site.example/"), 1000, Date.now() + 2000);
    } catch (e) {
      erro = e;
    }
    assert(erro instanceof EnderecoNaoPublico, interno);
    assert(!conectou, interno);
  }
  const rede = {
    ...redeCom(conn),
    resolveDns: (_h: string, tipo: "A" | "AAAA") => tipo === "A" ? Promise.resolve(["8.8.8.8"]) : Promise.reject(new Error("servfail")),
  };
  const r = await transporteDeno(USER_AGENT, rede)(new URL("http://site.example/"), 1000, Date.now() + 2000);
  assertEquals(r.status, 200);
});

Deno.test("endereço público: faixas de documentação, 6to4 relay e IETF", () => {
  for (const ip of ["192.0.0.8", "192.88.99.1", "198.51.100.7", "203.0.113.9", "::ffff:203.0.113.9"]) assert(!enderecoPublico(ip), ip);
  for (const ip of ["192.0.1.1", "192.88.98.1", "198.51.101.1", "203.0.114.1"]) assert(enderecoPublico(ip), ip);
});

Deno.test("robots.txt: padrão acima de 500 caracteres e regra acima de 2.000 são ignorados", () => {
  const longo = "/" + "a".repeat(500);
  assert(lerRobots(`User-agent: *\nDisallow: ${longo}\n`, "MotimNews").permite(longo), "501 caracteres vale");
  assert(!lerRobots(`User-agent: *\nDisallow: ${longo.slice(0, 500)}\n`, "MotimNews").permite(longo), "500 caracteres não vale");
  const enche = (n: number) => Array.from({ length: n }, (_, i) => `Disallow: /f${i}`).join("\n");
  assert(lerRobots(`User-agent: *\n${enche(2000)}\nDisallow: /x\n`, "MotimNews").permite("/x"), "regra 2.001 vale");
  assert(!lerRobots(`User-agent: *\n${enche(1999)}\nDisallow: /x\n`, "MotimNews").permite("/x"), "regra 2.000 não vale");
});

Deno.test("resposta: status com mais de 3 dígitos e Content-Length repetido diferente são recusados", () => {
  const enc = new TextEncoder();
  let erro: unknown = null;
  try {
    lerResposta(enc.encode("HTTP/1.1 2000 OK\r\n\r\nx"), 100);
  } catch (e) {
    erro = e;
  }
  assert(erro instanceof FalhaRede, "2000");
  erro = null;
  try {
    lerResposta(enc.encode("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nContent-Length: 5\r\n\r\nokokok"), 100);
  } catch (e) {
    erro = e;
  }
  assert(erro instanceof FalhaRede, "2 e 5");
  const igual = lerResposta(enc.encode("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nContent-Length: 2\r\n\r\nokok"), 100);
  assertEquals(new TextDecoder().decode(igual.corpo), "ok");
});

Deno.test("corpo do pedido: lido em fluxo, para ao passar de 8 KB sem Content-Length", async () => {
  let puxados = 0;
  const fluxo = new ReadableStream<Uint8Array>({
    pull(c) {
      puxados++;
      if (puxados > 1000) return c.close();
      c.enqueue(new Uint8Array(1024).fill(97));
    },
  });
  const grande = new Request("https://f.example/", { method: "POST", body: fluxo });
  assertEquals(grande.headers.get("content-length"), null);
  assertEquals(await corpoComTeto(grande), null);
  // 8 pedaços de 1 KB enchem o teto; o 9º passa dele. O fluxo pode ter pedido 1 pedaço adiantado.
  assert(puxados <= 10, String(puxados));
  const cabe = '{"url":"' + "a".repeat(TETO_CORPO - 10) + '"}';
  const pedido = (corpo: string) => new Request("https://f.example/", { method: "POST", body: corpo });
  assertEquals((await corpoComTeto(pedido(cabe)))?.length, TETO_CORPO);
  assertEquals(await corpoComTeto(pedido(cabe + " ")), null);
});
