import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, expect, it } from "vitest";
import { bancoDoBlog } from "../demo/blog";
import { marcarTodos } from "../testes_apoio";
import T from "./textos.json";

// Num arquivo só dele: marca o dicionário inteiro antes de carregar o módulo.
const originais = marcarTodos(T);
afterEach(cleanup);

it("nenhuma frase das telas está escrita no código", async () => {
  const { default: Blog } = await import("./Blog");
  window.history.replaceState(null, "", "/blog");
  render(<Blog fonte={bancoDoBlog()} />);
  const vistas: string[] = [];
  // O conteúdo dos textos inventados e as frases das regras do site são dado, e não frase da tela.
  const olhar = () => {
    const copia = document.body.cloneNode(true) as HTMLElement;
    copia.querySelectorAll(".blog-corpo, .texto, .blog-nivel, .blog-publicar li, input, textarea, h1, .chamada, .blog-google, .blog-tabela a").forEach((x) => x.remove());
    vistas.push(copia.textContent!);
  };
  const botao = (chave: string) => fireEvent.click(screen.getByRole("button", { name: `⟦${chave}⟧` }));
  const linha = await screen.findByRole("link", { name: "Como medir o resultado da assessoria de imprensa" });
  olhar();
  fireEvent.click(linha);
  await screen.findByRole("textbox", { name: "⟦escrever.corpo⟧" });
  olhar();
  for (const a of ["links", "google", "imagens", "detalhes", "versoes"]) {
    fireEvent.click(screen.getByRole("tab", { name: `⟦abas.${a}⟧` }));
    olhar();
  }
  botao("escrever.previa");
  olhar();
  botao("escrever.ver_ficha");
  await screen.findByRole("heading", { name: "⟦ficha.titulo⟧" });
  olhar();
  const tudo = vistas.join("\n");
  expect(tudo).toContain("⟦");
  expect(originais.filter((p) => tudo.includes(p))).toEqual([]);
}, 90000); // percorre todas as telas: 22 s com a máquina ocupada
