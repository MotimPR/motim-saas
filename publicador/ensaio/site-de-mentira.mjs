// Monta um site pequeno e inventado num clone com origin/main, para o ponta_a_ponta.py rodar no GitHub sem o repositório do site.
import { mkdirSync } from "node:fs";
import { join, resolve } from "node:path";
import { antigo, git, montar } from "../test/apoio.mjs";

const destino = resolve(process.argv[2]);
const frase = (n) => `Este parágrafo inventado de número ${n} existe só para o ensaio e conta, com palavras comuns, como uma equipe pequena organiza a semana de trabalho.`;
const posts = Object.fromEntries(["a", "b", "c", "d", "e", "f"].map((l, n) => [`texto-${l}`, { ...antigo(`Texto inventado ${l.toUpperCase()}`, `<p>${frase(n)}</p>\n<h2>Parte dois</h2>\n<p>Fim do texto ${l}.</p>`) }]));
const m = montar(posts);
const GERAR = `import { mkdirSync, readFileSync, readdirSync, writeFileSync, cpSync, existsSync } from "node:fs";
const e = (s) => String(s ?? "").replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll('"', "&quot;");
const nomes = readdirSync("src/data/posts").map((f) => f.slice(0, -5));
mkdirSync("dist/blog", { recursive: true });
for (const n of nomes) {
  const p = JSON.parse(readFileSync("src/data/posts/" + n + ".json", "utf8"));
  mkdirSync("dist/blog/" + n);
  const dados = { "@type": "BlogPosting", headline: p.titulo, datePublished: p.publicado, ...(p.atualizado && { dateModified: p.atualizado }) };
  writeFileSync("dist/blog/" + n + "/index.html", '<html><head><title>' + e(p.tituloSeo || p.titulo) + ' | MOTIM</title><meta name="description" content="' + e(p.descricao) + '"><script type="application/ld+json">' + JSON.stringify(dados) + '</script></head><body><h1>' + e(p.titulo) + '</h1>' + (p.imagem ? '<img src="' + p.imagem + '">' : '') + p.corpo + '</body></html>');
}
for (const f of ["index.html", "blog/index.html", "rss.xml", "sitemap-0.xml"]) writeFileSync("dist/" + f, nomes.join(" "));
if (existsSync("public")) cpSync("public", "dist", { recursive: true });
writeFileSync("dist/.htaccess", 'Header set X-Robots-Tag "noindex, nofollow"');
writeFileSync("dist/robots.txt", "User-agent: *\\nDisallow: /\\n");
`;
m.mexer("scripts/gerar.mjs", GERAR, "build de mentira");
// o índice no formato do site: guias por endereço, links entre textos e os arquivos de public/
m.mexer("scripts/checagem/indice.mjs", `import { existsSync, readdirSync, readFileSync } from "node:fs";
export function indiceDoSite() {
  const posts = readdirSync("src/data/posts").map((f) => ({ slug: f.slice(0, -5), ...JSON.parse(readFileSync("src/data/posts/" + f, "utf8")) }));
  const arquivos = existsSync("public") ? readdirSync("public", { recursive: true, withFileTypes: true }).filter((f) => f.isFile()).map((f) => (f.parentPath + "/" + f.name).slice(6)) : [];
  return { rotas: ["/", "/blog/", "/servico-um/", "/guias/guia-um/", ...posts.map((p) => "/blog/" + p.slug + "/")], guias: ["/guias/guia-um/"], servicos: ["/servico-um/"], autores: [], cases: [], paginas: [], redirecionados: {}, arquivos,
    posts: posts.map(({ slug, titulo, tituloSeo, descricao, publicado, atualizado, corpo }) => ({ slug, titulo, tituloSeo, descricao, publicado, atualizado, links: [...corpo.matchAll(/href="(\\/[^"]*)"/g)].map((x) => x[1]) })) };
}
`, "índice de mentira");
mkdirSync(destino, { recursive: true });
git(destino, "clone", "--quiet", m.origem, "site");
m.apagar();
console.log(join(destino, "site"));
