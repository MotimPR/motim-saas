import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { Editor } from "@tiptap/core";
import { describe, expect, it } from "vitest";
import { extensoes, Galeria, htmlDoEditor } from "./editor";
import { paraOEditor } from "./html";

// Abrir um texto antigo e mudar uma letra regrava o texto inteiro: o resto não pode mudar na página.
// POSTS_DO_SITE=<pasta src/data/posts do motim-site> passa todos os textos de verdade, que não ficam neste repositório.

function idaEVolta(corpo: string): string {
  const e = new Editor({ element: document.createElement("div"), extensions: extensoes(new Galeria(), { sem_previa: "", video: "" }), content: paraOEditor(corpo) });
  const html = htmlDoEditor(e);
  e.destroy();
  return html;
}

// O que o leitor recebe: cada bloco, com os seus atributos, e cada trecho de texto com o negrito, o itálico e o link dele. Fica de
// fora só o que muda a escrita e não a página: a ordem de negrito e link, o negrito partido em dois, a quebra de linha entre
// blocos, o bloco e o link sem nada dentro, e o espaço que o navegador junta ou não mostra. O espaço duro (&nbsp;) conta.
const MARCAS = /^(a|em|strong)$/;
const VAZIO = /^<(p|ul|ol|li|h[2-4]|figcaption)>$/;
function pagina(html: string): string[] {
  const saida: { marcas: string; texto: string; bloco: boolean }[] = [];
  const andar = (n: Node, dentro: string[]) => {
    if (n.nodeType === 3) {
      const anterior = saida.at(-1);
      const marcas = [...dentro].sort().join(" ");
      let texto = n.nodeValue!.replace(/[ \t\r\n]+/g, " ");
      if (!anterior || anterior.bloco || anterior.texto.endsWith(" ")) texto = texto.replace(/^ /, "");
      if (!texto) return;
      if (anterior && !anterior.bloco && anterior.marcas === marcas) anterior.texto += texto;
      else saida.push({ marcas, texto, bloco: false });
      return;
    }
    if (!(n instanceof Element)) return;
    const nome = `${n.localName}${[...n.attributes].map((a) => ` ${a.name}=${JSON.stringify(a.value)}`).sort().join("")}`;
    const marca = MARCAS.test(n.localName) && !n.querySelector("img");
    const abrirOuFechar = (texto: string) => {
      const anterior = saida.at(-1);
      if (marca) return;
      if (anterior && !anterior.bloco && !(anterior.texto = anterior.texto.replace(/ $/, ""))) saida.pop();
      if (texto.startsWith("</") && VAZIO.test(saida.at(-1)?.texto ?? "")) saida.pop();
      else saida.push({ marcas: "", texto, bloco: true });
    };
    abrirOuFechar(`<${nome}>`);
    n.childNodes.forEach((x) => andar(x, marca ? [...dentro, nome] : dentro));
    abrirOuFechar(`</${n.localName}>`);
  };
  new DOMParser().parseFromString(html, "text/html").body.childNodes.forEach((x) => andar(x, []));
  return saida.map((x) => (x.bloco ? x.texto : `${x.marcas}|${x.texto}`));
}

// Os dois textos em que a página muda, com a mudança que cada um pode ter: qualquer outra deixa o teste vermelho. No primeiro, o link
// de uma imagem passava pelo redirecionador do Google e vai direto; no segundo, imagens sozinhas dentro de um parágrafo saem dele.
const MUDAM: Record<string, (h: string) => string> = {
  "influencia-digital-maximizando-alcance-e-relevancia-das-fintechs": (h) => h.replace(/<a href="https:\/\/www\.google\.com\/url\?q=([^&"]+)[^"]*"(?= rel="noopener">\s*<img)/, '<a href="$1"'),
  "o-que-e-cobranding": (h) => h.replace(/<p>((?:\s*<img [^>]*>)+\s*)<\/p>/g, "$1"),
};

const pasta = process.env.POSTS_DO_SITE;

describe("abrir e salvar sem mexer", () => {
  it("devolve o mesmo HTML, com tudo o que um texto do site pode ter", () => {
    const corpo = [
      '<h2>Parte</h2>', '<p>Um <strong>dois</strong>, <em>três</em> &amp; <a href="/blog/exemplo/">link</a>.</p>', "<ul>", "<li>a", "<ul>", "<li>de dentro</li>", "</ul></li>", "<li>b</li>", "</ul>", "<table>",
      "<thead><tr><th>A</th><th>B</th></tr></thead>", "<tbody>", "<tr><td>1</td><td>2</td></tr>", "</tbody>", "</table>",
      "<figure>", '<img src="/wp-content/uploads/2026/12/x.png" alt="Gráfico" width="10" height="20" loading="lazy" decoding="async">', "<figcaption>Legenda</figcaption>", "</figure>",
      '<h3>Dentro</h3>', '<h4>Mais dentro</h4>', '<p>Espaço\u00a0duro<br>e <a href="https://exemplo.test/" rel="noopener">link de fora</a>.</p>', '<ol start="3">', "<li>c</li>", "</ol>",
      "<table>", "<tbody>", '<tr><td colspan="2">1</td></tr>', "</tbody>", "</table>", "<figure>", '<a href="/blog/exemplo/">', '<img src="/wp-content/uploads/2026/12/y.png" alt="" loading="lazy" decoding="async">', "</a>", "</figure>",
      "<figure>", '<a href="https://exemplo.test/" rel="sponsored noopener">', '<img src="/wp-content/uploads/2026/12/z.png" alt="" loading="lazy" decoding="async">', "</a>", "<figcaption>Com marca</figcaption>", "</figure>",
      "<blockquote>", "<p>Fala</p>", "</blockquote>", '<iframe src="https://www.youtube.com/embed/abc" title="Vídeo" loading="lazy" allowfullscreen></iframe>',
    ].join("\n");
    expect(idaEVolta(corpo)).toBe(corpo);
  });

  it("a comparação da página vê o que importa", () => {
    const igual = (a: string, b: string) => JSON.stringify(pagina(a)) === JSON.stringify(pagina(b));
    expect(igual('<p>Um  <strong>dois </strong><strong>três</strong>. </p>', "<p>Um <strong>dois três</strong>.</p>\n")).toBe(true);
    expect(igual('<p><strong><a href="/x/">a</a></strong></p>', '<p><a href="/x/"><strong>a</strong></a></p>')).toBe(true);
    expect(igual("<p>a</p><p> </p><ul>\n</ul>", "<p>a</p>")).toBe(true);
    for (const [a, b] of [["<p>a b</p>", "<p>ab</p>"], ["<p>a\u00a0b</p>", "<p>a b</p>"], ["<p><strong>a</strong></p>", "<p>a</p>"], ['<p><a href="/x/">a</a></p>', '<p><a href="/y/">a</a></p>'], ["<h2>a</h2>", "<h3>a</h3>"], ["<p>a</p><p>b</p>", "<p>ab</p>"], ["<ul><li>a</li><li>b</li></ul>", "<ul><li>a</li></ul>"], ["<p>a</p><p>b</p>", "<p>a</p>"], ['<img src="/a.png" alt="a">', '<img src="/a.png" alt="">'], ["<p>a <strong>b</strong></p>", "<p>a<strong>b</strong></p>"]])
      expect(igual(a!, b!), a).toBe(false);
  });

  it.runIf(pasta)("todos os textos do site", () => {
    const arquivos = readdirSync(pasta!).filter((a) => a.endsWith(".json"));
    let iguais = 0;
    const mudam = arquivos.flatMap((a) => {
      const { corpo } = JSON.parse(readFileSync(join(pasta!, a), "utf8")) as { corpo: string };
      const volta = idaEVolta(corpo);
      if (volta === corpo) iguais++;
      const [antes, depois] = [pagina(MUDAM[a.slice(0, -5)]?.(corpo) ?? corpo), pagina(volta)];
      const i = antes.findIndex((x, n) => x !== depois[n]);
      if (i < 0 && antes.length === depois.length) return [];
      console.info(`${a}: ${JSON.stringify(antes.slice(i, i + 3))} virou ${JSON.stringify(depois.slice(i, i + 3))}`);
      return [a.slice(0, -5)];
    });
    console.info(`${arquivos.length} textos: ${iguais} com o HTML idêntico, ${mudam.length} mudam na página fora do previsto`);
    expect(arquivos.length).toBeGreaterThan(0);
    expect(mudam).toEqual([]);
  }, 120_000);
});
