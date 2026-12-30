// Um site de mentira num repositório git de verdade, e um banco de mentira que anota o que o robô pediu.
import { execFileSync } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { createHash } from "node:crypto";
import { rodar } from "../robo.mjs";
import { site as abrirSite } from "../site.mjs";

export const git = (pasta, ...args) => execFileSync("git", ["-c", "core.autocrlf=false", "-c", "user.name=t", "-c", "user.email=t@t.test", ...args], { cwd: pasta, encoding: "utf8" }).trimEnd();
export const arquivo = (post) => `${JSON.stringify(post, null, 2)}\n`;
export const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.from("resto da imagem")]);
export const sha256 = (b) => createHash("sha256").update(b).digest("hex");

export const antigo = (titulo, corpo) => ({
  titulo, tituloSeo: titulo, descricao: `Descrição de ${titulo}, com o que a pessoa encontra na página.`, imagem: "",
  publicado: "2025-03-10", atualizado: "", grupo: "guias", corpo, guia: "guia-um", servico: "/servico-um/",
});
const INDICE = `import { readdirSync, readFileSync } from "node:fs";
export function indiceDoSite() {
  const posts = readdirSync("src/data/posts").map((f) => ({ slug: f.slice(0, -5), ...JSON.parse(readFileSync("src/data/posts/" + f, "utf8")) }));
  return { rotas: ["/blog/", "/servico-um/", "/guias/guia-um/", ...posts.map((p) => "/blog/" + p.slug + "/")], guias: ["guia-um"], servicos: ["/servico-um/"], autores: [], grupos: ["guias"],
    posts: posts.map(({ slug, titulo, tituloSeo, descricao, publicado, atualizado }) => ({ slug, titulo, tituloSeo, descricao, publicado, atualizado, links: [] })) };
}
`;

// O build de mentira: grava o ambiente que recebeu, para o teste do container.
const GERAR = {
  gerar: `import { mkdirSync, writeFileSync } from "node:fs";
mkdirSync("dist", { recursive: true });
writeFileSync("dist/index.html", JSON.stringify(process.env));
writeFileSync("dist/.htaccess", 'Header set X-Robots-Tag "noindex, nofollow"');
writeFileSync("dist/robots.txt", "User-agent: *\\nDisallow: /\\n");
`,
  conferir: `import { readdirSync } from "node:fs";
if (readdirSync("src/data/posts").includes("com-defeito.json")) { console.error("erros:\\n  /blog/com-defeito/: sem canonical"); process.exit(1); }
if (readdirSync("src/data/posts").includes("sem-memoria.json")) process.exit(137);
if (readdirSync("src/data/posts").includes("demorado.json")) setTimeout(() => {}, 120_000);
`,
  "gravar-indice": `import { mkdirSync, writeFileSync } from "node:fs";
import { indiceDoSite } from "./checagem/indice.mjs";
mkdirSync(".indice", { recursive: true });
writeFileSync(process.argv[2], JSON.stringify(indiceDoSite()));
`,
};

const modelos = new Map(); // o repositório de cada conjunto de posts é criado uma vez e copiado: quase todo o tempo é do git
process.on("exit", () => modelos.forEach((p) => rmSync(p, { recursive: true, force: true })));
function modelo(posts) {
  const chave = JSON.stringify(posts);
  if (modelos.has(chave)) return modelos.get(chave);
  const pasta = mkdtempSync(join(tmpdir(), "robo-modelo-")), semente = join(pasta, "semente");
  git(pasta, "init", "--quiet", "--bare", "--initial-branch=main", "origem.git");
  git(pasta, "init", "--quiet", "--initial-branch=main", "semente");
  git(semente, "remote", "add", "origin", "../origem.git");
  const por = escrever(semente);
  for (const [slug, p] of Object.entries(posts)) por(`src/data/posts/${slug}.json`, arquivo(p));
  por("scripts/checagem/indice.mjs", INDICE);
  por("scripts/enderecos.mjs", 'export const enderecos = { previa: "https://previa.test" };\n');
  por("package.json", JSON.stringify({ name: "s", version: "1.0.0", type: "module", scripts: { build: "node scripts/gerar.mjs", conferir: "node scripts/conferir.mjs", indice: "node scripts/gravar-indice.mjs" } }));
  por("package-lock.json", JSON.stringify({ name: "s", version: "1.0.0", lockfileVersion: 3, requires: true, packages: { "": { name: "s", version: "1.0.0" } } }));
  for (const [nome, codigo] of Object.entries(GERAR)) por(`scripts/${nome}.mjs`, codigo);
  git(semente, "add", "--all");
  git(semente, "commit", "--quiet", "-m", "site");
  git(semente, "push", "--quiet", "origin", "main");
  const base = git(semente, "rev-parse", "HEAD");
  git(semente, "commit", "--quiet", "--allow-empty", "-m", `Site gerado a partir de ${base}`);
  git(semente, "push", "--quiet", "origin", "HEAD:publicar-previa");
  git(semente, "reset", "--quiet", "--hard", base);
  modelos.set(chave, pasta);
  return pasta;
}
const escrever = (pasta) => (caminho, conteudo) => (mkdirSync(dirname(join(pasta, caminho)), { recursive: true }), writeFileSync(join(pasta, caminho), conteudo));

export function montar(posts) {
  const pasta = mkdtempSync(join(tmpdir(), "robo-"));
  cpSync(modelo(posts), pasta, { recursive: true });
  const origem = join(pasta, "origem.git"), semente = join(pasta, "semente"), trabalho = join(pasta, "trabalho");
  mkdirSync(trabalho);
  const por = escrever(semente);
  return {
    pasta, origem, semente, trabalho,
    /** Uma mudança de outra pessoa na main. */
    mexer(caminho, conteudo, mensagem = "outra pessoa") {
      git(semente, "pull", "--quiet", "origin", "main");
      por(caminho, conteudo);
      git(semente, "add", "--all");
      git(semente, "commit", "--quiet", "-m", mensagem);
      git(semente, "push", "--quiet", "origin", "main");
      return git(semente, "rev-parse", "HEAD");
    },
    /** Uma pessoa publicou a prévia a partir deste commit da main. */
    previaDeFora(commit) {
      git(semente, "fetch", "--quiet", "origin", "publicar-previa");
      const previa = git(semente, "commit-tree", "FETCH_HEAD^{tree}", "-p", "FETCH_HEAD", "-m", `Site gerado a partir de ${commit}`);
      git(semente, "push", "--quiet", "origin", `${previa}:refs/heads/publicar-previa`);
      return previa;
    },
    naPrevia: (caminho) => git(origem, "show", `publicar-previa:${caminho}`),
    naMain: (caminho) => git(origem, "show", `main:${caminho}`) + "\n",
    sha: (slug, ref = "main") => git(origem, "rev-parse", `${ref}:src/data/posts/${slug}.json`),
    commits: () => git(origem, "log", "--format=%B%x1e", "main").split("\x1e").map((c) => c.trim()).filter(Boolean),
    apagar: () => rmSync(pasta, { recursive: true, force: true, maxRetries: 5 }),
  };
}

const escapar = (s) => s.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll('"', "&quot;");
export const pagina = (p) => `<html><head><title>${escapar(p.tituloSeo || p.titulo)} | MOTIM</title><meta name="description" content="${escapar(p.descricao)}">
<script type="application/ld+json">${JSON.stringify({ "@type": "BlogPosting", headline: p.titulo, ...(p.publicado && { datePublished: p.publicado }), ...(p.atualizado && { dateModified: p.atualizado }) })}</script></head>
<body><h1>${escapar(p.titulo)}</h1>${p.imagem ? `<img src="${p.imagem}">` : ""}<p>${escapar(p.resumo ?? "")}</p>${p.corpo}</body></html>`;

/** Um pedido como o banco o devolve em pegar_proximo. */
export const pedidoDe = (m, slug, mudar = {}, post = {}) => {
  const noAr = m.noAr?.[slug];
  return {
    pedido: 1, texto: 1, situacao: "publicando", endereco: slug, tipo: noAr ? "atualizar" : "publicar", modo: "correcao", arquivo_sha_conhecido: noAr ? m.sha(slug) : null,
    post: { titulo: noAr?.titulo, titulo_seo: noAr?.tituloSeo, descricao: noAr?.descricao, resumo: null, corpo: noAr?.corpo, imagem: null, imagem_descricao: null, grupo: "guias", guia: "guia-um", servico: "/servico-um/", autor: null, faq: null, publicado: "2025-03-10", hora: null, atualizado: null, ...post },
    links_de_entrada: [], imagens: [], checagem: { tipo_texto: null, relacao_comercial: null, relacao_no_ar: null, autor_ok: false, numeros: [] }, ...mudar,
  };
};

export async function executar(m, { fila = [], publicando = [], conferir = [], textos, indiceEm = "x", semConfirmar = [], trocarPagina = (h) => h, aoConstruir = () => {}, noAr = {}, baixar, aoAcertar = () => ({ acao: "sha" }), aoConcluir = () => {}, remoto = { origem: m.origem } } = {}) {
  const chamadas = [], log = [], construidos = [];
  const abertos = [...fila], confirmar = [...semConfirmar];
  let atual = null; // o pedido que esta execução pegou
  const anotar = (nome, resposta) => (...a) => (chamadas.push([nome, ...a]), typeof resposta === "function" ? resposta(...a) : resposta);
  const pedidos = new Map(fila.map((p) => [p.pedido, p]));
  const banco = {
    estado: () => ({
      textos: textos ?? Object.keys(m.noAr ?? {}).map((e, n) => ({ texto: n + 1, endereco: e, arquivo_sha: m.shasDoBanco?.[e] ?? m.sha(e), situacao: "no_ar", conferir: conferir.includes(e) })),
      publicando: [...publicando.splice(0), ...(atual && !m.cancelado ? [{ pedido: atual.pedido, endereco: atual.endereco }] : [])], sem_confirmar: confirmar, na_fila: abertos.length, commit_do_indice: indiceEm,
    }),
    pegarProximo: anotar("pegarProximo", () => { const p = abertos.shift(); return (atual = typeof p === "function" ? p() : p ?? null); }),
    concluir: anotar("concluir", (id) => { atual = null; aoConcluir(id); const p = pedidos.get(id); if (p) confirmar.push({ pedido: id, endereco: p.endereco, origens: p.links_de_entrada.map((l) => l.de_endereco) }); }),
    falhar: anotar("falhar", () => { atual = null; }),
    acertar: anotar("acertar", aoAcertar),
    confirmar: anotar("confirmar", true),
    gravarIndice: anotar("gravarIndice"),
  };
  const real = abrirSite({ ...remoto, trabalho: mkdtempSync(join(m.trabalho, "e-")), construtor: "local", pausa: 1, dizer: (l) => log.push(l) });
  const site = {
    ...real,
    construir() {
      aoConstruir(construidos.length);
      const dist = mkdtempSync(join(m.trabalho, "dist-"));
      const por = (c, t) => (mkdirSync(dirname(join(dist, c)), { recursive: true }), writeFileSync(join(dist, c), t));
      const nomes = readdirSync(join(real.clone, "src/data/posts")).map((f) => f.slice(0, -5));
      for (const n of nomes) por(`blog/${n}/index.html`, trocarPagina(pagina(JSON.parse(readFileSync(join(real.clone, `src/data/posts/${n}.json`), "utf8")))));
      por("blog/index.html", nomes.join(" ")); por("rss.xml", nomes.join(" ")); por("sitemap-0.xml", nomes.join(" "));
      construidos.push(dist);
      return { dist, indice: { rotas: nomes, posts: nomes } };
    },
  };
  const buscar = async (url) => {
    if (url.startsWith("https://storage.test")) return baixar?.(url) ?? new Response(PNG);
    const c = new URL(url).pathname.slice(1);
    const nome = c.endsWith("/") ? `${c}index.html` : c;
    if (nome in noAr) return new Response(noAr[nome], { headers: { "x-robots-tag": "noindex, nofollow" } });
    return new Response(git(m.origem, "show", `publicar-previa:${nome}`), { headers: { "x-robots-tag": "noindex, nofollow" } });
  };
  m.log = log;
  m.chamadas = chamadas;
  const certo = await rodar({ banco, site, execucao: "teste/1", storage: "https://storage.test", buscar, dizer: (l) => log.push(l), hoje: () => "2026-12-26", conferencia: { minutos: 0, pausa: 1 } });
  return { certo, chamadas, log: log.join("\n"), construidos, de: (nome) => chamadas.filter((c) => c[0] === nome).map((c) => c.slice(1)) };
}
