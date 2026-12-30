import { describe, expect, it, vi } from "vitest";
import { conferirHtml } from "./checagem/html.mjs";
import { abrir, enderecoDeLink, limparColado, paraOEditor, serializar } from "./html";

const limpo = (h: string) => serializar(abrir(h));

describe("o HTML que sai do editor", () => {
  it("um bloco por linha, com lista, tabela e figura no formato dos textos do site", () => {
    const h = [
      "<p>Um <strong>dois</strong> <em>três</em>.</p>", "<h2>Parte</h2>", "<ul>", "<li>a</li>", "<li>b</li>", "</ul>", '<ol start="3">', "<li>c</li>", "</ol>", "<table>", "<thead><tr><th>A</th><th>B</th></tr></thead>",
      "<tbody>", '<tr><td colspan="2">1</td></tr>', "</tbody>", "</table>", "<figure>", '<img src="/wp-content/uploads/2026/12/x.png" alt="Gráfico" width="10" height="20" loading="lazy" decoding="async">',
      "<figcaption>Legenda</figcaption>", "</figure>", "<blockquote>", "<p>Fala</p>", "</blockquote>",
    ].join("\n");
    expect(limpo(h)).toBe(h);
    expect(conferirHtml(h)).toEqual([]);
  });

  it("deixa de fora o que o site não aceita, e guarda o texto", () => {
    const sujo = '<div style="color:red"><p onclick="x()" class="a">Oi <span>gente</span></p><script>alert(1)</script></div><p><a href="javascript:alert(1)">link</a></p><img src="https://fora.exemplo/x.png"><iframe src="https://fora.exemplo/"></iframe>';
    // O conteúdo do script vira texto inofensivo aqui; na colagem ele é retirado.
    expect(limpo(sujo)).not.toMatch(/<(script|img|iframe|div|span)|onclick|style|javascript/);
    expect(limpo(sujo)).toContain("<p>Oi gente</p>");
    expect(limpo(sujo)).toContain("<p>link</p>");
  });

  it("endereço de link: o que serve e o que não serve", () => {
    for (const v of ["/geo/", "https://exemplo.test/a?b=1", "#parte", "mailto:a@exemplo.test"]) expect(enderecoDeLink(v)).toBe(v);
    for (const v of ["javascript:alert(1)", " JaVaScript:alert(1)", "data:text/html,x", "//fora.exemplo", "geo/", "", "https://a b"]) expect(enderecoDeLink(v)).toBe("");
    expect(enderecoDeLink("https://www.google.com/url?q=https://exemplo.test/a&sa=D")).toBe("https://exemplo.test/a");
  });

  it("o link da imagem passa pelo editor guardado nela", () => {
    expect(paraOEditor('<figure>\n<a href="https://exemplo.test/">\n<img src="/wp-content/x.png" alt="">\n</a>\n</figure>')).toContain('data-href="https://exemplo.test/"');
  });

  it("o link de uma imagem guarda só as marcas que o site aceita", () => {
    const figura = (rel: string) => `<figure>\n<a href="https://exemplo.test/"${rel}>\n<img src="/wp-content/x.png" alt="" loading="lazy" decoding="async">\n</a>\n</figure>`;
    expect(paraOEditor(figura(' rel="sponsored noopener"'))).toContain('data-rel="sponsored noopener"');
    expect(limpo(figura(' rel="sponsored tag"'))).toBe(figura(' rel="sponsored"'));
    expect(limpo(figura(' rel="tag"'))).toBe(figura(""));
  });
});

describe("colar de outro programa", () => {
  it("Google Docs: o embrulho em negrito some, e o negrito de verdade fica", () => {
    const { html, imagens } = limparColado(
      '<meta charset="utf-8"><b style="font-weight:normal;" id="docs-internal-guid-1"><h1 dir="ltr"><span style="font-weight:700">Título</span></h1><p dir="ltr"><span style="font-weight:400">Texto </span><span style="font-weight:700">forte</span><span style="font-style:italic"> e leve</span> <a href="https://www.google.com/url?q=https://exemplo.test/&amp;sa=D"><span style="text-decoration:underline">fonte</span></a></p><ul><li dir="ltr"><p><span>item</span></p></li></ul><img src="https://lh3.exemplo/x"></b>',
    );
    expect(html).toBe('<h2>Título</h2>\n<p>Texto <strong>forte</strong><em> e leve</em> <a href="https://exemplo.test/">fonte</a></p>\n<ul>\n<li>item</li>\n</ul>');
    expect(imagens).toBe(1);
  });

  it("lê o negrito e o itálico mesmo com o estilo bloqueado pela política de segurança", () => {
    const estilo = vi.spyOn(HTMLElement.prototype, "style", "get").mockReturnValue({} as CSSStyleDeclaration);
    expect(limparColado('<p><span style="color:red; FONT-WEIGHT: 700 !important">a</span><span style="font-style:italic">b</span><b style="font-weight:normal">c</b></p>').html).toBe("<p><strong>a</strong><em>b</em>c</p>");
    estilo.mockRestore();
  });

  it("Word: parágrafos com marcador viram lista, com o nível de dentro", () => {
    const item = (nivel: number, marca: string, t: string) => `<p class="MsoListParagraph" style="mso-list:l0 level${nivel} lfo1"><span style="mso-list:Ignore">${marca}<span>&nbsp;&nbsp;</span></span>${t}</p>`;
    const { html } = limparColado(`<style>p{}</style><p class="MsoNormal">Antes</p>${item(1, "·", "um")}${item(2, "o", "dentro")}${item(1, "·", "dois")}<p>Meio</p>${item(1, "1.", "primeiro")}`);
    expect(html.replace(/\n/g, "")).toBe("<p>Antes</p><ul><li>um<ul><li>dentro</li></ul></li><li>dois</li></ul><p>Meio</p><ol><li>primeiro</li></ol>");
  });

  it("não traz script, estilo nem endereço perigoso", () => {
    const { html } = limparColado('<script>alert(1)</script><p style="x">a<a href="javascript:x">b</a></p><svg><text>c</text></svg>');
    expect(html).toBe("<p>ab</p>");
  });

  it("lista solta dentro da lista entra no item de cima, em qualquer nível, e nada some", () => {
    const junto = (h: string) => limparColado(h).html.replace(/\n/g, "");
    expect(junto("<ul><li>A</li><ul><li>B</li><ol><li>C</li></ol></ul><li>D</li></ul>")).toBe("<ul><li>A<ul><li>B<ol><li>C</li></ol></li></ul></li><li>D</li></ul>");
    expect(junto("<ul><ul><li>B</li></ul><li>A</li></ul>")).toBe("<ul><li>B</li><li>A</li></ul>");
    expect(junto("<ul><li>A</li><p>solto</p></ul>")).toBe("<ul><li>A</li><li>solto</li></ul>");
  });

  it("vídeo do YouTube fica; o que não entra é contado para a tela avisar", () => {
    const video = '<iframe src="https://www.youtube.com/embed/abc" title="t"></iframe>';
    expect(limparColado(`<p>a</p>${video}`)).toEqual({ html: `<p>a</p>\n<iframe src="https://www.youtube.com/embed/abc" title="t" loading="lazy" allowfullscreen></iframe>`, imagens: 0 });
    expect(limparColado(`<figure>${video}</figure>`).html).toContain("<iframe");
    expect(limparColado('<p>a</p><iframe src="https://exemplo.test/x"></iframe><img src="x">')).toEqual({ html: "<p>a</p>", imagens: 2 });
  });
});
