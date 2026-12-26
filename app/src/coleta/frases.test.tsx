import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, beforeAll, expect, it } from "vitest";
import { bancoDaColeta } from "../demo/coleta";
import { marcarTodos } from "../testes_apoio";
import T from "./textos.json";

// Num arquivo só dele: marca o dicionário inteiro antes de carregar o módulo.
const originais = marcarTodos(T);
beforeAll(() => void (window.scrollTo = () => {}));
afterEach(cleanup);

const semMes = { gasto: { gasto_usd: 149.55, comprometido_usd: 0 }, estudos: { 30: { parada_motivo: "limite_mensal" } } };
it.each(["/coleta", "/coleta/novo", "/coleta/26", "/coleta/27", "/coleta/28", "/coleta/29", "/coleta/30", "/coleta/31", "/coleta/32", "/coleta/33", "/coleta/999", "/coleta/30 no limite"])("nenhuma frase de %s está escrita no código", async (caso) => {
  const [caminho, limite] = caso.split(" ");
  const { Coleta } = await import("./Coleta");
  window.history.replaceState(null, "", caminho);
  render(<Coleta fonte={bancoDaColeta(limite ? semMes : {})} />);
  await screen.findAllByText(/⟦(lista\.titulo|pedido\.titulo|historia\.titulo|sem_estudo\.titulo)⟧/);
  await new Promise((ok) => setTimeout(ok, 0));
  const tudo = [document.body.textContent, ...[...document.querySelectorAll("[aria-label]")].map((e) => e.getAttribute("aria-label"))].join("\n");
  expect(tudo).toContain("⟦");
  // Título de estudo e nome de marca são dado: podem ter uma palavra igual à de uma frase.
  const dados = (await bancoDaColeta().listarEstudos()).flatMap((e) => [e.titulo, ...e.marcas]).sort((a, b) => b.length - a.length);
  const semMarcas = dados.reduce((t, d) => t.replaceAll(d, ""), tudo.replace(/⟦[^⟧]*⟧/g, ""));
  expect(originais.filter((p) => p.length > 3 && semMarcas.includes(p))).toEqual([]);
});
