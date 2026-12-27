import assert from "node:assert/strict";
import { X509Certificate } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { ambienteDoBanco, banco, literal } from "../banco.mjs";
import { Falha, semConteudo } from "../falha.mjs";
import { baixarImagem, conferirNoAr, paraEndereco } from "../no-ar.mjs";
import { aplicarLink, caminhoDoPost, camposDoArquivo, faltaNaPagina, imagensDoPost, montarArquivo } from "../post.mjs";
import { conferirPrevia, site, soArquivosDoSite } from "../site.mjs";
import { antigo, arquivo, git, montar, pagina, PNG, sha256 } from "./apoio.mjs";

const falha = (etapa) => (e) => e instanceof Falha && e.etapa === etapa;
const POST = antigo("Título", "<p>Um parágrafo com uma frase boa.</p>");

test("o arquivo volta igual depois de passar pelo banco, na ordem em que estava", () => {
  const { titulo, ...resto } = POST;
  for (const p of [POST, { ...resto, titulo, faq: [{ pergunta: "P?", resposta: "R." }], hora: "09:15", capaAlt: "Capa", autor: "gabriel" }]) {
    const texto = arquivo(p);
    assert.equal(montarArquivo(camposDoArquivo(texto), texto), texto);
  }
});

test("texto novo: os campos obrigatórios aparecem vazios, e os opcionais só com valor", () => {
  const novo = JSON.parse(montarArquivo({ titulo: "T", corpo: "<p>C</p>", publicado: "2026-12-26", hora: "10:00", resumo: null, faq: [] }));
  assert.deepEqual(novo, { titulo: "T", tituloSeo: "", descricao: "", imagem: "", publicado: "2026-12-26", hora: "10:00", atualizado: "", grupo: "", corpo: "<p>C</p>", guia: "", servico: "" });
});

test("campo que o SaaS não conhece para tudo, em vez de sumir do arquivo", () => {
  const texto = arquivo({ ...POST, campoNovo: 1 });
  assert.throws(() => montarArquivo(camposDoArquivo(arquivo(POST)), texto), falha("campo_desconhecido"));
  assert.throws(() => camposDoArquivo(texto), falha("campo_desconhecido"));
});

test("endereço fora do formato não vira caminho", () => {
  for (const ruim of ["../x", "a/b", "A", "a--b", "", null, "a.json", "a\n"]) assert.throws(() => caminhoDoPost(ruim), falha("endereco"), String(ruim));
  assert.equal(caminhoDoPost("texto-um"), "src/data/posts/texto-um.json");
});

test("troca de frase: uma ocorrência só, para este texto, e cifrão não é atalho", () => {
  const l = { trecho_antes: "frase boa", trecho_depois: '<a href="/blog/x/">frase de $& R$ 10</a>' };
  assert.equal(JSON.parse(aplicarLink(arquivo(POST), l, "x")).corpo, '<p>Um parágrafo com uma <a href="/blog/x/">frase de $& R$ 10</a>.</p>');
  assert.throws(() => aplicarLink(arquivo({ ...POST, corpo: "frase boa, frase boa" }), l, "x"), falha("link"));
  assert.throws(() => aplicarLink(arquivo({ ...POST, corpo: "outra" }), l, "x"), falha("link"));
  assert.throws(() => aplicarLink(arquivo(POST), l, "y"), falha("link"));
});

const SHA = sha256(PNG);
const IMAGEM = { caminho: `/wp-content/uploads/2026/12/foto-${SHA.slice(0, 8)}.png`, sha256: SHA, tipo_mime: "image/png", baixar: `/object/sign/blog-imagens/1/${SHA}.png?token=a.b-c_d` };
test("imagem: só as usadas, e só com o caminho certo", () => {
  const p = (i, imagem = i.caminho) => ({ post: { imagem, corpo: "" }, imagens: [i] });
  assert.equal(imagensDoPost(p(IMAGEM)).length, 1);
  assert.equal(imagensDoPost(p(IMAGEM, null)).length, 0);
  for (const ruim of [{ caminho: "/../../x.png" }, { caminho: `/wp-content/uploads/2026/12/../foto-${SHA.slice(0, 8)}.png` }, { caminho: IMAGEM.caminho.replace("png", "svg") }, { caminho: `/wp-content/uploads/2026/12/foto-00000000.png` }, { tipo_mime: "image/gif" }, { sha256: null }])
    assert.throws(() => imagensDoPost(p({ ...IMAGEM, ...ruim })), falha("imagem"), JSON.stringify(ruim));
});

test("baixar imagem: bytes, tipo e link conferidos; link vencido tem motivo próprio", async () => {
  const com = (r) => baixarImagem(IMAGEM, "https://s.test", async (u) => (assert.equal(u, `https://s.test${IMAGEM.baixar}`), r));
  assert.deepEqual(await com(new Response(PNG)), PNG);
  await assert.rejects(com(new Response("outra coisa")), falha("imagem"));
  await assert.rejects(baixarImagem({ ...IMAGEM, baixar: null }, "", assert.fail), falha("imagem"));
  for (const ruim of ["@evil.test/x", "/object/sign/outro/1/x.png?token=a", `${IMAGEM.baixar}&x=1`]) await assert.rejects(baixarImagem({ ...IMAGEM, baixar: ruim }, "", assert.fail), falha("imagem"));
  const texto = Buffer.from("não é imagem");
  await assert.rejects(baixarImagem({ ...IMAGEM, sha256: sha256(texto), baixar: IMAGEM.baixar.replace(SHA, sha256(texto)) }, "", async () => new Response(texto)), falha("imagem"));
});

test("a página: diz o que falta, e aceita o que o site muda na forma", () => {
  const p = { ...POST, resumo: "Resposta & curta", corpo: '<h2>Parte</h2><p>Um "texto" com <strong>negrito</strong> e <a href="/blog/x/?a=1&amp;b=2">link</a>.</p><ul><li>Item</li></ul>', faq: [{ pergunta: "P?", resposta: "R." }] };
  const html = pagina(p).replace("</body>", "<h3>P?</h3><p>R.</p></body>").replace("<h2>", '<h2 id="parte">');
  assert.deepEqual(faltaNaPagina(html, arquivo(p)), []);
  for (const [tirar, falta] of [["Item", "parágrafo ou subtítulo"], ['href="/blog/x/?a=1&amp;b=2"', "link"], ["<p>R.</p>", "pergunta frequente"], ["Resposta &amp; curta", "resposta curta"], ["2025-03-10", "dados estruturados"]])
    assert.deepEqual(faltaNaPagina(html.replace(tirar, ""), arquivo(p)), [falta], tirar);
  assert.ok(faltaNaPagina("", arquivo(p)).length > 5);
});

test("no ar: compara o arquivo inteiro e exige o noindex", async () => {
  const dist = mkdtempSync(join(tmpdir(), "dist-"));
  writeFileSync(join(dist, "a.xml"), "igual");
  const ver = (corpo, h = { "x-robots-tag": "noindex" }) => conferirNoAr("https://p.test", dist, ["a.xml"], { minutos: 0, buscar: async () => new Response(corpo, { headers: h }) });
  assert.deepEqual([await ver("igual"), await ver("outro"), await ver("igual", {})], [[], ["a.xml"], ["a.xml"]]);
  assert.deepEqual([paraEndereco("blog/x/index.html"), paraEndereco("index.html"), paraEndereco("rss.xml")], ["/blog/x/", "/", "/rss.xml"]);
  rmSync(dist, { recursive: true });
});

test("literal: aspas, barra, dois-pontos e quebra de linha entram como texto", () => {
  assert.equal(literal("d'água \\ :x\n$1"), "'d''água \\ :x\n$1'");
  assert.deepEqual([literal(null), literal(3), literal({ a: "'" })], ["null", "3", `'{"a":"''"}'`]);
  assert.throws(() => literal("a\0b"));
  assert.throws(() => literal(1.5));
});

test("a senha do banco vai pelo ambiente, e a conexão confere o certificado da Supabase", () => {
  const e = ambienteDoBanco("postgresql://blog_publicador.projeto:s%40nha@pooler.test:5432/postgres");
  assert.deepEqual([e.PGUSER, e.PGPASSWORD, e.PGHOST, e.PGSSLMODE], ["blog_publicador.projeto", "s@nha", "pooler.test", "verify-full"]);
  const raiz = new X509Certificate(readFileSync(e.PGSSLROOTCERT));
  assert.equal(raiz.fingerprint256, "80:70:25:AD:50:D4:ED:21:9D:2C:9C:7D:29:9C:00:4F:82:4E:B0:0C:F7:F6:5A:FE:F6:07:D0:7B:72:E6:CA:FA");
  assert.ok(Date.parse(raiz.validTo) > Date.now() + 90 * 86400_000, "a raiz vence em menos de 90 dias: baixe a nova no painel da Supabase");
  // o endereço não afrouxa a conferência; só o banco do ensaio, na própria máquina, dispensa
  assert.deepEqual(["pooler.test", "localhost"].map((h) => ambienteDoBanco(`postgresql://u:s@${h}/x?sslmode=disable`).PGSSLMODE), ["verify-full", "disable"]);
  for (const ruim of ["https://x.test/", "postgresql://so-servidor/"]) assert.throws(() => ambienteDoBanco(ruim));
  assert.throws(() => banco("postgresql://u:segredo@h.test/x", ["comando-que-nao-existe"]).estado(), (x) => x.code === "sem_conexao" && !String(x.stack).includes("segredo"));
});

test("erro no log: etapa e código, nunca a mensagem", () => {
  assert.match(semConteudo(Object.assign(new Error("título secreto"), { code: "git_push" })), /^git_push( em [\w-]+\.mjs:\d+)?$/);
  assert.doesNotMatch(semConteudo(new SyntaxError('Unexpected token em "título secreto"')), /secreto/);
});

test("a prévia não sai aberta aos buscadores, com Tag Manager nem com atalho", () => {
  const dist = mkdtempSync(join(tmpdir(), "previa-"));
  const por = (f, t) => writeFileSync(join(dist, f), t);
  const certo = () => { por("index.html", "<p>oi</p>"); por(".htaccess", 'Header set X-Robots-Tag "noindex, nofollow"\n'); por("robots.txt", "User-agent: *\nDisallow: /\n"); };
  certo();
  conferirPrevia(dist);
  for (const [f, t, code] of [[".htaccess", "", "previa_sem_noindex"], ["robots.txt", "Disallow: /admin\n", "previa_sem_robots"], ["index.html", "https://www.googletagmanager.com/gtm.js", "previa_com_tag_manager"]]) {
    certo(); por(f, t);
    assert.throws(() => conferirPrevia(dist), (e) => e.code === code, f);
  }
  soArquivosDoSite(dist);
  mkdirSync(join(dist, "alvo"));
  symlinkSync(join(dist, "alvo"), join(dist, "atalho"), "junction");
  assert.throws(() => soArquivosDoSite(dist), (e) => e.code === "item_estranho_no_site_gerado");
  rmSync(dist, { recursive: true, force: true });
});

test("gravar recusa caminho fora do blog e mudança que ninguém pediu", () => {
  const m = montar({ "texto-um": POST });
  const s = site({ origem: m.origem, trabalho: m.trabalho, dizer: () => {} });
  s.baixar();
  for (const ruim of ["package.json", "src/data/site.js", "src/data/posts/../site.json", ".github/workflows/x.yml", "public/x.png", "public/wp-content/uploads/2026/12/x.svg"])
    assert.throws(() => s.gravar([ruim], "x"), (e) => e.code === "caminho_fora_do_blog", ruim);
  s.escrever("src/data/posts/texto-um.json", arquivo({ ...POST, titulo: "Outro" }));
  s.escrever("package.json", "{}");
  assert.throws(() => s.gravar(["src/data/posts/texto-um.json"], "x"), (e) => e.code === "mudanca_inesperada");
  assert.equal(git(m.origem, "log", "--format=%s", "main"), "site");
  m.apagar();
});

test("recusa pasta de controle no que sai do container, e a prévia leva só os arquivos do site", () => {
  const m = montar({ "texto-um": POST });
  const s = site({ origem: m.origem, trabalho: m.trabalho, dizer: () => {} });
  s.baixar();
  const dist = join(m.pasta, "dist"), rodou = join(m.pasta, "rodou").replaceAll("\\", "/");
  const por = (c, t) => (mkdirSync(dirname(join(dist, c)), { recursive: true }), writeFileSync(join(dist, c), t, { mode: 0o755 }));
  const gancho = `#!/bin/sh\ntouch "${rodou}"\n`;
  const topoDaPrevia = () => git(m.origem, "rev-parse", "publicar-previa");
  const antes = topoDaPrevia();
  for (const pedaco of [{ ".git/hooks/pre-push": gancho, ".git/hooks/pre-commit": gancho }, { ".git/config": `[core]\n\tfsmonitor = "touch '${rodou}'"\n` }, { "blog/.GIT/config": "" }, { "blog/.git": "gitdir: ../fora\n" }]) {
    rmSync(dist, { recursive: true, force: true });
    por("index.html", "<p>novo</p>");
    for (const [c, t] of Object.entries(pedaco)) por(c, t);
    assert.throws(() => s.publicarPrevia(dist, s.topo()), (e) => e.code === "item_estranho_no_site_gerado", Object.keys(pedaco)[0]);
  }
  assert.deepEqual([topoDaPrevia(), existsSync(rodou)], [antes, false]);

  // o caminho certo: a prévia fica com os arquivos do dist e mais nada
  rmSync(dist, { recursive: true, force: true });
  por("index.html", "<p>novo</p>"); por(".htaccess", "x"); por(".gitignore", "*\n");
  assert.deepEqual(s.publicarPrevia(dist, s.topo()).sort(), [".gitignore", ".htaccess", "index.html"]);
  assert.deepEqual(git(m.origem, "ls-tree", "-r", "--name-only", "publicar-previa").split("\n").sort(), [".gitignore", ".htaccess", "index.html"]);
  assert.equal(git(m.origem, "rev-parse", "publicar-previa~1"), antes, "histórico em linha, sem force");
  for (const g of ["pre-push", "post-commit"]) writeFileSync(join(s.clone, ".git/hooks", g), gancho, { mode: 0o755 });
  s.escrever("src/data/posts/texto-um.json", arquivo({ ...POST, titulo: "Outro" }));
  assert.equal(s.gravar(["src/data/posts/texto-um.json"], "x"), git(m.origem, "rev-parse", "main"));
  assert.equal(existsSync(rodou), false);
  m.apagar();
});

test("envio que chegou com a resposta perdida: a main diz que o commit está lá", () => {
  const m = montar({ "texto-um": POST });
  const s = site({ origem: m.origem, trabalho: m.trabalho, pausa: 1, dizer: () => {} });
  s.baixar();
  const recebe = join(m.pasta, "recebe.sh").replaceAll("\\", "/");
  writeFileSync(recebe, 'git receive-pack "$@"\nexit 1\n');
  git(s.clone, "config", "remote.origin.receivepack", `sh '${recebe}'`);
  s.escrever("src/data/posts/texto-um.json", arquivo({ ...POST, titulo: "Outro" }));
  assert.equal(s.gravar(["src/data/posts/texto-um.json"], "x"), git(m.origem, "rev-parse", "main"));
  m.apagar();
});

test("a prévia não volta a uma main mais antiga do que a que alguém já publicou", () => {
  const m = montar({ "texto-um": POST });
  const s = site({ origem: m.origem, trabalho: m.trabalho, dizer: () => {} });
  s.baixar();
  const antiga = s.topo(), nova = m.mexer("src/outro.txt", "x\n");
  const previa = m.previaDeFora(nova);
  const dist = join(m.pasta, "dist");
  mkdirSync(dist);
  writeFileSync(join(dist, "index.html"), "<p>oi</p>");
  assert.throws(() => s.publicarPrevia(dist, antiga), (e) => e.code === "previa_mais_nova");
  assert.equal(git(m.origem, "rev-parse", "publicar-previa"), previa);
  assert.deepEqual(s.publicarPrevia(dist, nova), ["index.html"]);
  m.apagar();
});
