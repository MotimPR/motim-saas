// Leitura do HTML do corpo de um post: o que é permitido, o que está solto e o texto de cada bloco.
// Código puro (sem arquivo, sem rede, sem dependência): roda igual no site, no navegador e no SaaS.

const ENTIDADES = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", mdash: "\u2014", ndash: "\u2013", hellip: "...", middot: "\u00b7" };
export const semEntidades = (t) => String(t ?? "").replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);?/gi, (inteiro, nome) => {
  if (nome[0] !== "#") return ENTIDADES[nome.toLowerCase()] ?? inteiro;
  const n = /^#x/i.test(nome) ? parseInt(nome.slice(2), 16) : Number(nome.slice(1));
  return n > 0 && n <= 0x10ffff ? String.fromCodePoint(n) : "";
});
/** O texto que a pessoa lê. */
export const texto = (html) => semEntidades(String(html ?? "").replace(/<[^<>]+>/g, " ")).replace(/\s+/g, " ").trim();

const VIDEO = /^https:\/\/www\.(youtube|youtube-nocookie)\.com\/embed\/[\w-]+(\?[\w=&;-]*)?$/;
const REL = new Set(["nofollow", "sponsored", "ugc", "noopener", "noreferrer"]);
const numero = (v) => /^\d{1,4}$/.test(v);
/** Endereço de link aceito: página do site, âncora, https, http (barrado em outra regra, com mensagem própria), e-mail e telefone. */
const enderecoDeLink = (v) => /^(https?:\/\/[^\s/]|\/(?!\/)|#|mailto:|tel:)/i.test(v) && !/[\u0000-\u0020\\<>"]/.test(v);

// Etiquetas e atributos aceitos. Tudo o que não está aqui barra.
const PERMITIDO = {
  p: {}, h2: {}, h3: {}, h4: {}, strong: {}, em: {}, ul: {}, li: {}, br: {}, blockquote: {}, figure: {}, figcaption: {},
  ol: { start: numero },
  a: { href: enderecoDeLink, rel: (v) => v.split(/\s+/).every((r) => REL.has(r)) },
  img: { src: (v) => /^\/wp-content\/[^\s"<>\\]+$/.test(v) && !v.includes(".."), alt: () => true, loading: (v) => v === "lazy" || v === "eager", decoding: (v) => v === "async", width: numero, height: numero },
  iframe: { src: (v) => VIDEO.test(v), title: () => true, loading: (v) => v === "lazy", allowfullscreen: () => true },
  table: {}, thead: {}, tbody: {}, tr: {}, th: { colspan: numero, rowspan: numero, scope: (v) => v === "col" || v === "row" }, td: { colspan: numero, rowspan: numero },
};
const BLOCO = new Set(["p", "h2", "h3", "h4", "ul", "ol", "table", "figure", "blockquote"]), SO_FRASE = new Set(["p", "h2", "h3", "h4"]);
const SEM_FECHAR = new Set(["br", "img"]);
export const ETIQUETAS_PERMITIDAS = Object.keys(PERMITIDO);

// Uma etiqueta bem formada: nome, atributos com aspas duplas (ou sem valor) e fim. O que não couber aqui sobra como "<" solto.
const ETIQUETA = /<(\/?)([a-z][a-z0-9]*)((?:\s+[a-z][a-z0-9-]*(?:="[^"<>]*")?)*)\s*\/?>/gi;

/** Tamanho máximo do corpo, em caracteres. O maior texto de hoje tem 15 mil. */
export const TAMANHO_MAXIMO = 60_000;

/** Lista do que não é permitido no corpo. Cada item tem o trecho e uma chave, para comparar com a versão anterior. */
export function conferirHtml(corpo) {
  const problemas = [];
  const add = (chave, mensagem, trecho) => problemas.push({ chave, mensagem, trecho: String(trecho).slice(0, 120) });
  const abertas = [];
  const resto = String(corpo ?? "").replace(ETIQUETA, (inteira, fecha, nomeBruto, atributos) => {
    const nome = nomeBruto.toLowerCase();
    // O índice do post e as imagens leves só reconhecem o nome em minúscula.
    if (nome !== nomeBruto && !fecha) add(`maiuscula:${nome}`, `Escreva <${nome}> em minúscula.`, inteira);
    if (!Object.hasOwn(PERMITIDO, nome)) { add(`etiqueta:${nome}`, `O elemento <${nome}> não é permitido.`, inteira); return " "; }
    if (fecha) {
      if (atributos.trim() || SEM_FECHAR.has(nome)) add(`fecha:${nome}`, `Fechamento inválido de <${nome}>.`, inteira);
      else if (abertas.at(-1) === nome) abertas.pop();
      else {
        add(`ordem:${nome}`, `</${nome}> não fecha o elemento aberto antes dele${abertas.length ? ` (<${abertas.at(-1)}>)` : ""}.`, inteira);
        const n = abertas.lastIndexOf(nome);
        if (n >= 0) abertas.length = n;
      }
      return " ";
    }
    // O navegador fecha sozinho o de fora, e a página sai diferente do que foi escrito.
    const fora = nome === "a" ? abertas.includes("a") && "a" : BLOCO.has(nome) && abertas.findLast((n) => SO_FRASE.has(n));
    if (fora) add(`dentro:${nome}.${fora}`, `<${nome}> não pode ficar dentro de <${fora}>.`, inteira);
    const vistos = new Set();
    for (const [, attr, , valor] of atributos.matchAll(/([a-z][a-z0-9-]*)(="([^"]*)")?/gi)) {
      const a = attr.toLowerCase(), v = semEntidades(valor ?? "");
      if (vistos.has(a)) add(`repetido:${nome}.${a}`, `O atributo ${a} aparece duas vezes em <${nome}>.`, inteira);
      vistos.add(a);
      if (!Object.hasOwn(PERMITIDO[nome], a)) add(`atributo:${nome}.${a}`, `O atributo ${a} não é permitido em <${nome}>.`, inteira);
      else if (!PERMITIDO[nome][a](v)) add(`valor:${nome}.${a}:${v}`, `Valor não permitido em ${a} de <${nome}>.`, inteira);
    }
    for (const a of { a: ["href"], img: ["src"], iframe: ["src", "title"] }[nome] ?? []) if (!vistos.has(a)) add(`falta:${nome}.${a}`, `Falta ${a} em <${nome}>.`, inteira);
    if (!SEM_FECHAR.has(nome)) abertas.push(nome);
    return " ";
  });
  for (let i = resto.indexOf("<"); i >= 0; i = resto.indexOf("<", i + 1)) add("solto", 'Há um sinal de "<" solto ou uma marcação mal formada.', resto.slice(i, i + 80));
  for (const nome of abertas) add(`aberta:${nome}`, `<${nome}> foi aberto e não foi fechado.`, `<${nome}>`);
  for (const b of blocos(corpo)) if (b.tipo === "solto") add("fora", "Há texto fora de parágrafo.", b.texto);
  return problemas;
}

const BLOCOS = new Set(["p", "ul", "ol", "table", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "figure"]);
// Dentro destes não cabe outro bloco: se um bloco novo começa, o anterior acabou, mesmo sem o fechamento.
const SEM_BLOCO_DENTRO = /^(?:p|h[1-6])$/;
/** Os blocos de fora do corpo, na ordem, com o HTML de dentro e o texto. Texto que não está em bloco nenhum sai com o tipo "solto". */
export function blocos(corpo) {
  const html = String(corpo ?? ""), lista = [], pilha = [];
  let inicio = 0, tipo = "";
  const guardar = (ate) => { const dentro = html.slice(inicio, ate); lista.push({ tipo, html: dentro, texto: texto(dentro) }); pilha.length = 0; };
  for (const m of html.matchAll(/<(\/?)([a-z][a-z0-9]*)\b[^<>]*>/gi)) {
    const nome = m[2].toLowerCase(), fim = m.index + m[0].length;
    if (!BLOCOS.has(nome)) continue;
    if (!m[1]) {
      if (pilha.length === 1 && SEM_BLOCO_DENTRO.test(pilha[0])) { guardar(m.index); inicio = m.index; }
      if (!pilha.length) {
        const solto = html.slice(inicio, m.index);
        if (texto(solto)) lista.push({ tipo: "solto", html: solto, texto: texto(solto) });
        inicio = fim; tipo = nome;
      }
      pilha.push(nome);
    } else if (pilha.includes(nome)) {
      pilha.length = pilha.lastIndexOf(nome);
      if (!pilha.length) { guardar(m.index); inicio = fim; }
    }
  }
  if (pilha.length) guardar(html.length);
  else if (texto(html.slice(inicio))) lista.push({ tipo: "solto", html: html.slice(inicio), texto: texto(html.slice(inicio)) });
  return lista;
}
export const links = (html) => [...String(html ?? "").matchAll(/<a\b([^<>]*)>([\s\S]*?)<\/a>/gi)].map((m) => ({
  href: semEntidades(m[1].match(/\bhref="([^"]*)"/i)?.[1] ?? ""), rel: m[1].match(/\brel="([^"]*)"/i)?.[1] ?? "", texto: texto(m[2]), temImagem: /<img\b/i.test(m[2]),
}));
export const imagens = (html) => [...String(html ?? "").matchAll(/<img\b[^<>]*>/gi)].map((m) => ({
  src: semEntidades(m[0].match(/\bsrc="([^"]*)"/i)?.[1] ?? ""), alt: semEntidades(m[0].match(/\balt="([^"]*)"/i)?.[1] ?? "").trim(),
}));
