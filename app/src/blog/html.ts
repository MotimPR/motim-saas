// O HTML do corpo de um texto, sempre passando por uma lista de permitidos: o que o editor grava, o que alguém cola do Google
// Docs ou do Word e o que a prévia desenha. A lista é a mesma do site (checagem/html.mjs), que é quem barra de verdade. Nada
// aqui escreve HTML na página: o navegador lê o texto num documento à parte (DOMParser) e devolve uma árvore.

export const abrir = (html: string): HTMLElement => new DOMParser().parseFromString(`<!doctype html><body>${html}</body>`, "text/html").body;
export const escapar = (t: string) => t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
const noAtributo = (t: string) => escapar(t).replace(/"/g, "&quot;");

export const RELS = ["nofollow", "sponsored", "ugc", "noopener", "noreferrer"];
/** O endereço de link que o site aceita, já limpo; vazio quando não serve. */
export function enderecoDeLink(bruto: string): string {
  let v = bruto.trim();
  // O Google Docs cola o link embrulhado num endereço do Google.
  const embrulho = v.match(/^https?:\/\/www\.google\.com\/url\?(.*)$/i);
  if (embrulho) v = new URLSearchParams(embrulho[1]).get("q") ?? v;
  return /^(https?:\/\/[^\s/]|\/(?!\/)|#|mailto:|tel:)/i.test(v) && !/[\u0000-\u0020\\<>"]/.test(v) ? v : "";
}
export const imagemDoSite = (src: string) => /^\/wp-content\/[^\s"<>\\]+$/.test(src) && !src.includes("..");
const VIDEO = /^https:\/\/www\.(youtube|youtube-nocookie)\.com\/embed\/[\w-]+(\?[\w=&;-]*)?$/;
export const videoPermitido = (src: string) => VIDEO.test(src);

const LINHA = new Set(["strong", "em", "a", "br"]);
const EM_VARIAS_LINHAS = new Set(["ul", "ol", "tbody", "table", "figure", "blockquote"]);

// O espaço que não quebra linha fica: os textos do site têm muitos, e tirá-lo mudaria texto que ninguém tocou.
const semSobra = (t: string) => t.replace(/^[ \t\r\n]+|[ \t\r\n]+$/g, "");

/** Do que está na árvore para o HTML do arquivo do site: só etiquetas permitidas, um bloco por linha, como nos textos de hoje. */
export function serializar(raiz: Node): string {
  return blocosDe(raiz).join("\n");
}
function blocosDe(raiz: Node): string[] {
  const partes: string[] = [];
  let linha = "";
  const fechar = () => {
    if (linha.trim()) partes.push(`<p>${semSobra(linha)}</p>`);
    linha = "";
  };
  for (const n of raiz.childNodes) {
    if (n.nodeType === 3 || (n instanceof Element && LINHA.has(n.localName))) linha += emLinha(n);
    else if (n instanceof Element) {
      fechar();
      partes.push(...bloco(n));
    }
  }
  fechar();
  return partes;
}
const dentroDe = (e: Element) => semSobra([...e.childNodes].map(emLinha).join(""));
function emLinha(n: Node): string {
  if (n.nodeType === 3) return escapar(n.nodeValue ?? "");
  if (!(n instanceof Element)) return "";
  const dentro = [...n.childNodes].map(emLinha).join("");
  if (n.localName === "br") return "<br>";
  if (n.localName === "img") return imagemEmHtml(n);
  if (n.localName === "strong" || n.localName === "em") return dentro.trim() ? `<${n.localName}>${dentro}</${n.localName}>` : dentro;
  if (n.localName === "a") {
    const link = aberturaDoLink(n);
    return link && dentro.trim() ? `${link}${dentro}</a>` : dentro;
  }
  return dentro;
}
/** O <a> com o endereço e as marcas que o site aceita; vazio quando o endereço não serve. */
function aberturaDoLink(a: Element): string {
  const href = enderecoDeLink(a.getAttribute("href") ?? "");
  const rel = (a.getAttribute("rel") ?? "").split(/\s+/).filter((r) => RELS.includes(r)).join(" ");
  return href && `<a href="${noAtributo(href)}"${rel ? ` rel="${rel}"` : ""}>`;
}
function imagemEmHtml(e: Element): string {
  const src = e.getAttribute("src") ?? "";
  if (!imagemDoSite(src)) return "";
  const medida = (nome: string) => (/^\d{1,4}$/.test(e.getAttribute(nome) ?? "") ? ` ${nome}="${e.getAttribute(nome)}"` : "");
  return `<img src="${noAtributo(src)}" alt="${noAtributo(e.getAttribute("alt") ?? "")}"${medida("width")}${medida("height")} loading="lazy" decoding="async">`;
}
// Item de lista e célula: um parágrafo só não precisa de <p>.
function solto(e: Element): string {
  const blocos = blocosDe(e);
  const primeiro = blocos[0]?.match(/^<p>([^]*)<\/p>$/);
  if (!blocos.length) return "";
  return primeiro && (blocos.length === 1 || e.localName === "li") ? [primeiro[1], ...blocos.slice(1)].join("\n") : blocos.join("\n");
}
// A lista solta dentro da lista, sem item em volta, é como alguns programas copiam subitens: ela entra no item de cima. O que mais
// vier solto vira um item, para nada sumir.
function itensDe(lista: Element): string[] {
  const itens: string[] = [];
  for (const x of lista.children) {
    const subitens = x.localName === "ul" || x.localName === "ol";
    if (subitens && !itens.length) itens.push(...itensDe(x));
    else {
      const t = subitens ? bloco(x).join("\n") : solto(x);
      if (subitens && t) itens[itens.length - 1] += `\n${t}`;
      else if (t) itens.push(t);
    }
  }
  return itens;
}
function bloco(e: Element): string[] {
  const nome = e.localName;
  if (/^(p|h[2-4])$/.test(nome)) {
    const dentro = dentroDe(e);
    return dentro.trim() ? [`<${nome}>${dentro}</${nome}>`] : [];
  }
  if (nome === "ul" || nome === "ol") {
    const itens = itensDe(e).map((t) => `<li>${t}</li>`);
    const inicio = nome === "ol" && /^\d{1,4}$/.test(e.getAttribute("start") ?? "") && e.getAttribute("start") !== "1" ? ` start="${e.getAttribute("start")}"` : "";
    return itens.length ? [`<${nome}${inicio}>\n${itens.join("\n")}\n</${nome}>`] : [];
  }
  if (nome === "blockquote") {
    const dentro = blocosDe(e);
    return dentro.length ? [`<blockquote>\n${dentro.join("\n")}\n</blockquote>`] : [];
  }
  if (nome === "table") return tabela(e);
  if (nome === "img") return [imagemEmHtml(e)].filter(Boolean);
  if (nome === "iframe") {
    const src = e.getAttribute("src") ?? "";
    return VIDEO.test(src) ? [`<iframe src="${noAtributo(src)}" title="${noAtributo(e.getAttribute("title") ?? "")}" loading="lazy" allowfullscreen></iframe>`] : [];
  }
  if (nome === "figure") {
    const midia = e.querySelector("img, iframe");
    const legenda = e.querySelector("figcaption");
    const embrulho = midia?.closest("a");
    const alvo = midia ? (midia.localName === "img" ? imagemEmHtml(midia) : bloco(midia)[0]) : "";
    if (!alvo) return legenda ? blocosDe(legenda) : [];
    const link = embrulho && e.contains(embrulho) ? aberturaDoLink(embrulho) : "";
    const texto = legenda ? dentroDe(legenda) : "";
    return [`<figure>\n${link ? `${link}\n${alvo}\n</a>` : alvo}\n${texto ? `<figcaption>${texto}</figcaption>\n` : ""}</figure>`];
  }
  return blocosDe(e); // div, section e o que mais vier: fica o que está dentro
}
function tabela(e: Element): string[] {
  const linhas = [...e.querySelectorAll("tr")].filter((tr) => tr.closest("table") === e);
  const emHtml = (tr: Element) =>
    `<tr>${[...tr.children]
      .filter((c) => c.localName === "td" || c.localName === "th")
      .map((c) => {
        const vao = (n: string) => (/^([2-9]|\d{2,3})$/.test(c.getAttribute(n) ?? "") ? ` ${n}="${c.getAttribute(n)}"` : "");
        return `<${c.localName}${vao("colspan")}${vao("rowspan")}>${solto(c)}</${c.localName}>`;
      })
      .join("")}</tr>`;
  if (!linhas.length) return [];
  const cabeca = linhas[0]!.children.length > 0 && [...linhas[0]!.children].every((c) => c.localName === "th");
  const corpo = (cabeca ? linhas.slice(1) : linhas).map(emHtml);
  return [`<table>\n${cabeca ? `<thead>${emHtml(linhas[0]!)}</thead>\n` : ""}${corpo.length ? `<tbody>\n${corpo.join("\n")}\n</tbody>\n` : ""}</table>`];
}

/** O HTML do arquivo como o editor o lê: sem a quebra de linha entre blocos, e com o link da imagem, e as marcas dele, guardados nela. */
export function paraOEditor(html: string): string {
  const corpo = abrir(html);
  for (const img of corpo.querySelectorAll("a img")) {
    const a = img.closest("a")!;
    img.setAttribute("data-href", a.getAttribute("href") ?? "");
    if (a.hasAttribute("rel")) img.setAttribute("data-rel", a.getAttribute("rel")!);
    if (!a.textContent?.trim()) a.replaceWith(...a.childNodes);
  }
  return serializarParaLeitura(corpo);
}
// Só tira o espaço que separa blocos. O XMLSerializer escreveria XHTML; por isso a árvore vira texto aqui mesmo.
const SEM_FECHAR = new Set(["br", "img"]);
function serializarParaLeitura(raiz: Node): string {
  const andar = (n: Node): string => {
    if (n.nodeType === 3) {
      const t = n.nodeValue ?? "";
      const pai = (n.parentNode as Element | null)?.localName ?? "";
      return !t.trim() && (pai === "body" || pai === "tr" || pai === "thead" || EM_VARIAS_LINHAS.has(pai)) ? "" : escapar(t);
    }
    if (!(n instanceof Element)) return "";
    const atributos = [...n.attributes].map((a) => ` ${a.name}="${noAtributo(a.value)}"`).join("");
    return `<${n.localName}${atributos}>${SEM_FECHAR.has(n.localName) ? "" : `${[...n.childNodes].map(andar).join("")}</${n.localName}>`}`;
  };
  return [...raiz.childNodes].map(andar).join("");
}

// O valor sai do texto do atributo: com a política de segurança do app (style-src 'self'), o navegador não aplica o estilo do
// que foi colado, e a propriedade style vem vazia.
const doEstilo = (e: Element, nome: string) => e.getAttribute("style")?.match(new RegExp(`(?:^|;)\\s*${nome}\\s*:\\s*([^;!]+)`, "i"))?.[1]?.trim().toLowerCase() ?? "";
const TROCAS: Record<string, string> = { b: "strong", i: "em", h1: "h2", h5: "h4", h6: "h4" };
/**
 * O que alguém copiou, de outro lugar ou do próprio editor, só com o que o site aceita. Imagem colada não entra: ela precisa de
 * origem e descrição. `imagens` conta as imagens e os vídeos que ficaram de fora, para a tela avisar.
 */
export function limparColado(html: string): { html: string; imagens: number } {
  const corpo = abrir(html);
  const doc = corpo.ownerDocument;
  const midias = corpo.querySelectorAll("img, iframe").length;
  for (const x of corpo.querySelectorAll("style, script, meta, title, link, img, iframe, object, svg, noscript, template")) if (x.localName !== "iframe" || !videoPermitido(x.getAttribute("src") ?? "")) x.remove();
  const trocar = (e: Element, nome: string) => {
    const novo = doc.createElement(nome);
    for (const a of ["href", "rel", "colspan", "rowspan", "start"]) if (e.hasAttribute(a)) novo.setAttribute(a, e.getAttribute(a)!);
    novo.append(...e.childNodes);
    e.replaceWith(novo);
  };
  listasDoWord(corpo);
  // O Google Docs embrulha tudo num <b> que não é negrito, e diz o negrito no estilo do <span>.
  for (const e of [...corpo.querySelectorAll("b, strong, i, em, span, font")].reverse()) {
    const peso = doEstilo(e, "font-weight");
    const inclinado = doEstilo(e, "font-style");
    const negrito = peso ? peso === "bold" || peso === "bolder" || Number(peso) >= 600 : /^(b|strong)$/.test(e.localName);
    const italico = inclinado ? inclinado === "italic" : /^(i|em)$/.test(e.localName);
    const temBloco = e.querySelector("p, h1, h2, h3, h4, h5, h6, ul, ol, table, div, blockquote") !== null;
    const noTitulo = e.closest("h1, h2, h3, h4, h5, h6, th") !== null;
    let dentro: Node[] = [...e.childNodes];
    for (const nome of [italico && "em", negrito && !noTitulo && "strong"]) {
      if (!nome || temBloco || !e.textContent?.trim()) continue;
      const novo = doc.createElement(nome);
      novo.append(...dentro);
      dentro = [novo];
    }
    e.replaceWith(...dentro);
  }
  for (const [de, para] of Object.entries(TROCAS)) for (const e of [...corpo.querySelectorAll(de)]) trocar(e, para);
  // Espaço duro no meio da frase vem do programa de origem, não de quem escreveu.
  const andar = doc.createTreeWalker(corpo, 4);
  while (andar.nextNode()) andar.currentNode.nodeValue = (andar.currentNode.nodeValue ?? "").replace(/[\u00a0\s]+/g, " ").replace(/[\u200b\ufeff\u00ad]/g, "");
  const limpo = serializar(corpo);
  return { html: limpo, imagens: midias - (limpo.match(/<iframe /g)?.length ?? 0) };
}

// O Word cola lista como parágrafos com o marcador escrito no texto. O nível e o marcador vêm no estilo, que o navegador não
// entende: por isso a leitura é do atributo.
function listasDoWord(corpo: HTMLElement) {
  const doc = corpo.ownerDocument;
  let pilha: { nivel: number; lista: Element }[] = [];
  let anterior: Element | null = null;
  for (const p of [...corpo.querySelectorAll("p")]) {
    const nivel = Number(p.getAttribute("style")?.match(/mso-list:\s*l\d+\s+level(\d+)/i)?.[1] ?? 0);
    const marca = [...p.querySelectorAll("span")].find((s) => /mso-list:\s*Ignore/i.test(s.getAttribute("style") ?? ""));
    const numerada = /^\s*\(?[\da-z]{1,3}[.)]/i.test(marca?.textContent ?? "");
    marca?.remove();
    if (!nivel) continue;
    if (!anterior || p.previousElementSibling !== anterior) pilha = [];
    while (pilha.length && pilha.at(-1)!.nivel > nivel) pilha.pop();
    if (!pilha.length || pilha.at(-1)!.nivel < nivel) {
      const lista = doc.createElement(numerada ? "ol" : "ul");
      const dono = pilha.at(-1)?.lista.lastElementChild;
      if (dono) dono.append(lista);
      else {
        p.before(lista);
        anterior = lista;
      }
      pilha.push({ nivel, lista });
    }
    const li = doc.createElement("li");
    li.append(...p.childNodes);
    pilha.at(-1)!.lista.append(li);
    p.remove();
  }
}
