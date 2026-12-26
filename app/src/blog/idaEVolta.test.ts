import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { Editor } from "@tiptap/core";
import { describe, expect, it } from "vitest";
import { extensoes, Galeria, htmlDoEditor } from "./editor";
import { paraOEditor } from "./html";

// Abrir um texto antigo e salvar sem mexer não pode mudar o HTML: a primeira letra digitada regrava o texto inteiro.
// POSTS_DO_SITE=<pasta src/data/posts do motim-site> passa todos os textos de verdade, que não ficam neste repositório.

function idaEVolta(corpo: string): string {
  const e = new Editor({ element: document.createElement("div"), extensions: extensoes(new Galeria(), { sem_previa: "", video: "" }), content: paraOEditor(corpo) });
  const html = htmlDoEditor(e);
  e.destroy();
  return html;
}

const pasta = process.env.POSTS_DO_SITE;

describe("abrir e salvar sem mexer", () => {
  it("devolve o mesmo HTML, com tudo o que um texto do site pode ter", () => {
    const corpo = [
      '<h2>Parte</h2>', '<p>Um <strong>dois</strong>, <em>três</em> &amp; <a href="/blog/exemplo/">link</a>.</p>', "<ul>", "<li>a</li>", "<li>b</li>", "</ul>", "<table>",
      "<thead><tr><th>A</th><th>B</th></tr></thead>", "<tbody>", "<tr><td>1</td><td>2</td></tr>", "</tbody>", "</table>",
      "<figure>", '<img src="/wp-content/uploads/2026/12/x.png" alt="Gráfico" width="10" height="20" loading="lazy" decoding="async">', "<figcaption>Legenda</figcaption>", "</figure>",
      "<blockquote>", "<p>Fala</p>", "</blockquote>", '<iframe src="https://www.youtube.com/embed/abc" title="Vídeo" loading="lazy" allowfullscreen></iframe>',
    ].join("\n");
    expect(idaEVolta(corpo)).toBe(corpo);
  });

  it.runIf(pasta)("todos os textos do site", () => {
    const arquivos = readdirSync(pasta!).filter((a) => a.endsWith(".json"));
    const mudam = arquivos.flatMap((a) => {
      const { corpo } = JSON.parse(readFileSync(join(pasta!, a), "utf8")) as { corpo: string };
      const volta = idaEVolta(corpo);
      const i = [...corpo].findIndex((_, n) => corpo[n] !== volta[n]);
      return volta === corpo ? [] : [`${a}: ${JSON.stringify(corpo.slice(Math.max(0, i - 40), i + 80))} virou ${JSON.stringify(volta.slice(Math.max(0, i - 40), i + 80))}`];
    });
    console.info(`${arquivos.length} textos, ${mudam.length} mudam`);
    expect(arquivos.length).toBeGreaterThan(0);
    expect(mudam).toEqual([]);
  }, 120_000);
});
