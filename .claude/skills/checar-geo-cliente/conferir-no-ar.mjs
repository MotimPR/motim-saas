// Conferência depois de publicar: compara a página no ar com o rascunho aprovado (o briefing).
// Uso: node conferir-no-ar.mjs caminho/do/rascunho.md caminho/da/ficha-do-cliente.json https://site-do-cliente/pagina/
//      (no lugar do endereço, vale o caminho de um arquivo .html salvo da página)
// Sai com 1 se houver diferença que barra. Os sete defeitos conferidos estão no SKILL.md desta pasta.
import { readFileSync, existsSync } from "node:fs";

const [arquivo, arquivoFicha, alvo] = process.argv.slice(2);
if (!arquivo || !arquivoFicha || !alvo) { console.error("Diga o rascunho (.md), a ficha do cliente (.json) e o endereço da página no ar (ou um arquivo .html)."); process.exit(2); }
const ficha = JSON.parse(readFileSync(arquivoFicha, "utf8"));
const bruto = readFileSync(arquivo, "utf8").replace(/\r\n/g, "\n");
const m = bruto.match(/^---\n([\s\S]*?)\n---\n?([\s\S]*)$/);
if (!m) { console.error("O rascunho precisa começar com o cabeçalho entre duas linhas '---'."); process.exit(2); }
const campos = {};
for (const linha of m[1].split("\n")) {
  const c = linha.match(/^([\wÀ-ÿ]+):\s*(.*)$/);
  if (c) campos[c[1]] = c[2].trim().replace(/^"(.*)"$/, "$1");
}
const corpo = m[2].trim();

let html;
if (existsSync(alvo)) html = readFileSync(alvo, "utf8");
else {
  const resposta = await fetch(alvo, { redirect: "follow" });
  if (!resposta.ok) { console.error(`A página respondeu ${resposta.status}. Confira o endereço: ${alvo}`); process.exit(2); }
  html = await resposta.text();
}

const entidades = (t) => t.replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&quot;/g, '"').replace(/&#0?39;|&apos;|&rsquo;|&lsquo;/g, "'").replace(/&#8211;|&ndash;/g, "\u2013").replace(/&#8212;|&mdash;/g, "\u2014").replace(/&lt;/g, "<").replace(/&gt;/g, ">");
const texto = (h) => entidades(h.replace(/<[^>]+>/g, " ")).replace(/\s+/g, " ").trim();
const limpo = (t) => t.replace(/!\[[^\]]*\]\([^)]*\)/g, " ").replace(/\[([^\]]+)\]\([^)]*\)/g, "$1").replace(/[*_`>#|]/g, " ").replace(/\s+/g, " ").trim();
const igual = (a, b) => a.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim() === b.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();
const semScript = html.replace(/<script[\s\S]*?<\/script>/g, " ").replace(/<style[\s\S]*?<\/style>/g, " ");
const principal = semScript.match(/<main\b[\s\S]*?<\/main>/)?.[0] ?? semScript.match(/<article\b[\s\S]*?<\/article>/)?.[0] ?? semScript.split(/<body[^>]*>/)[1] ?? semScript;

const barra = [], avisa = [], ok = [];

// 1. Título da página igual ao planejado.
const titleNoAr = texto(html.match(/<title[^>]*>([\s\S]*?)<\/title>/)?.[1] ?? "");
const titlePlanejado = `${campos.tituloSeo ?? campos.titulo ?? ""}${ficha.sufixoDoTitulo ?? ""}`;
if (!titleNoAr) barra.push("1. A página está sem título de página (title).");
else if (!igual(titleNoAr, titlePlanejado)) barra.push(`1. Título da página diferente do planejado.\n     No ar:     "${titleNoAr}"\n     Planejado: "${titlePlanejado}"`);
else ok.push("1. Título da página igual ao planejado.");

// 2. H1 igual ao título do rascunho, e um só.
const h1s = [...semScript.matchAll(/<h1\b[^>]*>([\s\S]*?)<\/h1>/g)].map((x) => texto(x[1]));
if (h1s.length !== 1) barra.push(`2. A página tem ${h1s.length} título(s) principal(is) (h1). Precisa de exatamente 1.`);
else if (!igual(h1s[0], campos.titulo ?? "")) barra.push(`2. H1 diferente do planejado.\n     No ar:     "${h1s[0]}"\n     Planejado: "${campos.titulo ?? ""}"`);
else ok.push("2. H1 igual ao planejado.");

// 3. Descrição igual à planejada.
const descNoAr = entidades(html.match(/<meta\s+name=["']description["']\s+content=["']([^"']*)["']/i)?.[1] ?? html.match(/<meta\s+content=["']([^"']*)["']\s+name=["']description["']/i)?.[1] ?? "");
if (!descNoAr) barra.push("3. A página está sem descrição (meta description).");
else if (!igual(descNoAr, campos.descricao ?? "")) barra.push(`3. Descrição diferente da planejada.\n     No ar:     "${descNoAr}"\n     Planejada: "${campos.descricao ?? ""}"`);
else ok.push("3. Descrição igual à planejada.");

// 4. Títulos vazios no código.
const hs = [...principal.matchAll(/<h([1-6])\b[^>]*>([\s\S]*?)<\/h\1>/g)].map((x) => ({ nivel: Number(x[1]), texto: texto(x[2]), temImagem: /<img\b[^>]*alt=["'][^"']+["']/.test(x[2]) }));
const vazios = hs.filter((h) => !h.texto && !h.temImagem).length;
if (vazios) barra.push(`4. ${vazios} título(s) vazio(s) no código (h1 a h6 sem texto). Apague no editor do site.`);
else ok.push("4. Nenhum título vazio no código.");

// 5. Subtítulo repetindo a descrição.
const paragrafosNoAr = [...principal.matchAll(/<(p|h2|h3|div)\b[^>]*>([\s\S]*?)<\/\1>/g)].map((x) => texto(x[2])).filter(Boolean);
if (descNoAr.length > 40 && paragrafosNoAr.some((p) => igual(p, descNoAr))) avisa.push("5. Um trecho visível da página repete a descrição palavra por palavra. O subtítulo e a descrição precisam de textos diferentes.");
else ok.push("5. A descrição não está repetida no texto visível.");

// 6. Ordem dos títulos e subtítulos do rascunho presentes, na ordem.
let nivel = 0;
for (const h of hs) {
  if (nivel && h.nivel > nivel + 1) { avisa.push(`6. A ordem dos títulos pula de h${nivel} para h${h.nivel} em "${h.texto.slice(0, 50)}".`); break; }
  nivel = h.nivel;
}
const planejados = [...corpo.matchAll(/^(#{2,3})\s+(.+)$/gm)].map((x) => limpo(x[2]));
const noAr = hs.map((h) => h.texto);
const faltam = planejados.filter((p) => !noAr.some((n) => igual(n, p)));
if (faltam.length) barra.push(`6. ${faltam.length} de ${planejados.length} subtítulos do rascunho não estão na página: ${faltam.slice(0, 5).map((f) => `"${f}"`).join("; ")}.`);
else {
  const posicoes = planejados.map((p) => noAr.findIndex((n) => igual(n, p)));
  if (posicoes.some((p, i) => i > 0 && p < posicoes[i - 1])) avisa.push("6. Os subtítulos estão na página, mas fora da ordem do rascunho.");
  else ok.push(`6. Os ${planejados.length} subtítulos do rascunho estão na página, na ordem.`);
}

// 7. Parágrafo quebrado em dois: parágrafo do rascunho que não está inteiro em nenhum bloco da página.
const textoNoAr = texto(principal);
const blocos = [...principal.matchAll(/<(p|li|td|blockquote)\b[^>]*>([\s\S]*?)<\/\1>/g)].map((x) => texto(x[2]).toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim());
const chave = (t) => t.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();
const paragrafos = corpo.split(/\n\s*\n/).map((p) => p.trim()).filter((p) => p && !/^(#|\||[-*] |\d+\. |!\[)/.test(p)).map(limpo).filter((p) => p.length > 80);
const quebrados = [], sumidos = [];
for (const p of paragrafos) {
  const k = chave(p);
  if (blocos.some((b) => b.includes(k))) continue;
  const comeco = k.slice(0, 60), fim = k.slice(-60);
  if (chave(textoNoAr).includes(comeco) && chave(textoNoAr).includes(fim)) quebrados.push(p.slice(0, 60));
  else sumidos.push(p.slice(0, 60));
}
if (quebrados.length) avisa.push(`7. ${quebrados.length} parágrafo(s) do rascunho aparecem quebrados ou com trecho no meio: "${quebrados[0]}...".`);
if (sumidos.length) barra.push(`7. ${sumidos.length} parágrafo(s) do rascunho não estão na página, ou foram mudados: "${sumidos[0]}...".`);
if (!quebrados.length && !sumidos.length) ok.push(`7. Os ${paragrafos.length} parágrafos do rascunho estão inteiros na página.`);

// 8. Links internos do rascunho presentes na página, e respondendo.
const dominio = (ficha.dominio ?? "").replace(/^https?:\/\//, "").replace(/\/$/, "");
const caminho = (u) => u.replace(new RegExp(`^https?://(www\\.)?${dominio.replace(/\./g, "\\.")}`), "").split(/[#?]/)[0].replace(/\/$/, "") || "/";
const linksPlanejados = [...new Set([...corpo.matchAll(/\[[^\]]+\]\(([^)\s]+)\)/g)].map((x) => x[1]).filter((u) => u.startsWith("/") || (dominio && u.includes(dominio))).map(caminho))];
const linksNoAr = new Set([...principal.matchAll(/href=["']([^"']+)["']/g)].map((x) => x[1]).filter((u) => u.startsWith("/") || (dominio && u.includes(dominio))).map(caminho));
const semLink = linksPlanejados.filter((u) => !linksNoAr.has(u));
if (semLink.length) barra.push(`8. ${semLink.length} link(s) interno(s) do rascunho não estão na página: ${semLink.join("; ")}.`);
else ok.push(`8. Os ${linksPlanejados.length} links internos do rascunho estão na página.`);
if (!existsSync(alvo) && dominio) {
  const quebradosNoAr = [];
  for (const u of [...linksNoAr].slice(0, 40)) {
    try {
      const r = await fetch(`https://${dominio}${u}`, { method: "HEAD", redirect: "follow" });
      if (r.status >= 400) quebradosNoAr.push(`${u} (${r.status})`);
    } catch { quebradosNoAr.push(`${u} (sem resposta)`); }
  }
  if (quebradosNoAr.length) barra.push(`8. Link interno quebrado na página: ${quebradosNoAr.join("; ")}.`);
  else ok.push("8. Os links internos da página respondem.");
} else avisa.push("8. Os links não foram testados (conferência feita em arquivo salvo). Rode com o endereço da página para testar.");

const bloco = (titulo, itens) => itens.length ? `\n${titulo} (${itens.length})\n${itens.map((i) => `  ${i}`).join("\n")}` : "";
console.log(`Conferência no ar para ${ficha.marca ?? "o cliente"}\n"${campos.titulo ?? "(sem título)"}"\n${alvo}`);
console.log(bloco("BARRA: pedir ajuste no site", barra) + bloco("AVISA: vale ajustar", avisa) + bloco("PASSOU", ok));
console.log(barra.length ? `\nResultado: ${barra.length} diferença(s) entre o planejado e o que está no ar.` : "\nResultado: a página no ar confere com o rascunho.");
process.exit(barra.length ? 1 : 0);
