import { describe, expect, it } from "vitest";
import { conferirHtml } from "./checagem/html.mjs";
import type { TextoDaLista } from "./fonteBlog";
import { comFraseNova, enderecoSugerido, lugaresParaOLink, paragrafosDe, parecidos, termoNoCorpo, trazerLinks } from "./links";

const noAr = (corpo: string, endereco = "outro") => ({ id: 1, endereco, titulo: "Outro", corpo });

describe("lugar do link num texto que está no ar", () => {
  const achar = (corpo: string, termo = "assessoria de imprensa") => lugaresParaOLink([noAr(corpo)], [termo], "meu-texto");

  it("troca só a expressão, dentro do parágrafo inteiro", () => {
    const [l] = achar("<p>Quem faz Assessoria de imprensa sabe.</p>");
    expect(l!.antes).toBe("<p>Quem faz Assessoria de imprensa sabe.</p>");
    expect(l!.depois).toBe('<p>Quem faz <a href="/blog/meu-texto/">Assessoria de imprensa</a> sabe.</p>');
    expect(l!.contexto).toEqual(["Quem faz ", " sabe."]);
    expect(conferirHtml(l!.depois)).toEqual([]);
  });

  it("não usa link, título, pedaço de palavra, parágrafo repetido nem texto que já aponta", () => {
    expect(achar('<p><a href="/x/">assessoria de imprensa</a></p>')).toEqual([]);
    expect(achar("<h2>assessoria de imprensa</h2>")).toEqual([]);
    expect(achar("<p>geografia</p>", "geo")).toEqual([]);
    expect(achar("<p>assessoria de imprensa</p>\n<p>assessoria de imprensa</p>")).toEqual([]);
    expect(achar('<p>assessoria de imprensa e <a href="/blog/meu-texto/">este</a></p>')).toEqual([]);
    expect(lugaresParaOLink([noAr("<p>assessoria de imprensa</p>", "meu-texto")], ["assessoria de imprensa"], "meu-texto")).toEqual([]);
  });

  it("pula a que está em link e usa a seguinte, também em item de lista", () => {
    const [l] = achar('<ul><li><a href="/x/">assessoria de imprensa</a> ou assessoria de imprensa</li></ul>');
    expect(l!.depois).toBe('<li><a href="/x/">assessoria de imprensa</a> ou <a href="/blog/meu-texto/">assessoria de imprensa</a></li>');
  });

  it("termo com & acha o texto, que o guarda como HTML, e mostra a expressão como a pessoa lê", () => {
    const [l] = achar("<p>A área de P&amp;D tem 1 &lt; 2 dados.</p>", "P&D");
    expect(l!.depois).toBe('<p>A área de <a href="/blog/meu-texto/">P&amp;D</a> tem 1 &lt; 2 dados.</p>');
    expect([l!.ancora, ...l!.contexto]).toEqual(["P&D", "A área de ", " tem 1 < 2 dados."]);
    expect(termoNoCorpo("  P&D  <novo> ")).toBe("P&amp;D &lt;novo&gt;");
  });

  it("frase nova: escapa o texto e pede a âncora uma vez só", () => {
    const [p] = paragrafosDe("<p>Um.</p>\n<h2>T</h2>");
    expect(comFraseNova(p!.html, "Veja A & B.", "A & B", "meu-texto")).toBe('<p>Um. Veja <a href="/blog/meu-texto/">A &amp; B</a>.</p>');
    expect(comFraseNova(p!.html, "nada", "outra", "meu-texto")).toBeNull();
    expect(comFraseNova(p!.html, "ver ver", "ver", "meu-texto")).toBeNull();
    expect(comFraseNova(p!.html, "custa $& ou $1", "$&", "x")).toContain('<a href="/blog/x/">$&amp;</a>');
  });
});

it("traz os links que entraram, e conta o que não achou mais o trecho", () => {
  const l = (antes: string, depois: string) => ({ sentido: "sai", aplicado_em: "2026-12-20", trecho_antes: antes, trecho_depois: depois });
  const todos = [l("<p>a</p>", "<p>A</p>"), l("<p>b</p>", "<p>B</p>")];
  expect(trazerLinks("<p>a</p><p>mudou</p>", "<p>A</p><p>B</p>", todos)).toEqual({ corpo: "<p>A</p><p>mudou</p>", faltou: 1 });
  expect(trazerLinks("<p>A</p><p>B</p>", "<p>A</p><p>B</p>", todos).faltou).toBe(0);
});

it("endereço sugerido: sem acento, sem símbolo e sem cortar palavra", () => {
  expect(enderecoSugerido("O que é GEO? Guia, 2ª edição")).toBe("o-que-e-geo-guia-2-edicao");
  const longo = enderecoSugerido("palavra ".repeat(30));
  expect(longo.length).toBeLessThanOrEqual(80);
  expect(longo.endsWith("palavra")).toBe(true);
});

it("parecidos: o termo manda, texto sem nada em comum fica fora, e são no máximo cinco", () => {
  const t = (id: number, titulo: string) => ({ id, titulo, descricao: null, ficha: null }) as unknown as TextoDaLista;
  const textos = [t(1, "Como medir share of voice"), t(2, "Receita de bolo"), t(3, "Porta-voz na crise"), ...[4, 5, 6, 7, 8, 9].map((n) => t(n, `Share of voice parte ${n}`))];
  const achados = parecidos({ termo: "share of voice", texto: "Como medir?" }, textos, null);
  expect(achados[0]!.id).toBe(1);
  expect(achados).toHaveLength(5);
  expect(achados.map((x) => x.id)).not.toContain(2);
  expect(parecidos({ termo: "", texto: "" }, textos, null)).toEqual([]);
  expect(parecidos({ termo: "share of voice", texto: "" }, textos, 1).map((x) => x.id)).not.toContain(1);
});
