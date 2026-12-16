import { describe, expect, it } from "vitest";
import { arred, contagem, ddmm, partes, pct, pontos, preencher, sinalizado } from "./numeros";

const PONTO = ["ponto", "pontos"] as const;

describe("formatação igual à do painel estático", () => {
  it("arredonda para cima no meio, como o Python", () => {
    expect(arred(0.5)).toBe(1);
    expect(arred(2.5)).toBe(3);
    expect(arred(1.25, 1)).toBe(1.3);
  });

  it("pct segue as faixas do painel_pagina.html", () => {
    expect(pct(null)).toBe("sem dado");
    expect(pct(undefined)).toBe("sem dado");
    expect(pct(0)).toBe("0%");
    expect(pct(0.0004)).toBe("menos de 0,1%");
    expect(pct(0.0525)).toBe("5,3%");
    expect(pct(0.05)).toBe("5%");
    expect(pct(0.125)).toBe("13%");
    expect(pct(1)).toBe("100%");
  });

  it("pontos e sinalizado", () => {
    expect(pontos(0.07, PONTO)).toBe("7 pontos");
    expect(pontos(-0.01, PONTO)).toBe("1 ponto");
    expect(sinalizado(0.07, PONTO)).toBe("+7 pontos");
    expect(sinalizado(-0.11, PONTO)).toBe("-11 pontos");
    expect(sinalizado(0.001, PONTO)).toBe("0 pontos");
    expect(contagem(1, ["pergunta", "perguntas"])).toBe("1 pergunta");
    expect(contagem(1200, ["pergunta", "perguntas"])).toBe("1.200 perguntas");
  });

  it("ddmm", () => {
    expect(ddmm("2026-12-11")).toBe("11/12");
  });
});

describe("moldes vindos do Python", () => {
  it("preencher troca só os marcadores conhecidos", () => {
    expect(preencher("{x} de {n} respostas", { x: "3", n: "12" })).toBe("3 de 12 respostas");
    expect(preencher("subiu {pontos}", {})).toBe("subiu {pontos}");
  });

  it("partes separa texto e marcadores, na ordem", () => {
    expect(partes("Você está vendo {janela}, nas perguntas {filtro}, {motor}.")).toEqual([
      { texto: "Você está vendo " },
      { marcador: "janela" },
      { texto: ", nas perguntas " },
      { marcador: "filtro" },
      { texto: ", " },
      { marcador: "motor" },
      { texto: "." },
    ]);
  });
});
