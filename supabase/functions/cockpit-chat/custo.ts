// O preço do modelo e a conta de cada pergunta (MOT-542). Preços em US$ por milhão de tokens, da página oficial, conferidos
// em 23/12/2026. Trocou o modelo, troque os preços junto: o teste confere que o par é este.

export const MODELO = "claude-sonnet-5-6";
export const PRECO = { entrada: 2, cacheLeitura: 0.1, cacheEscrita: 2.5, saida: 10 } as const;

export type Uso = { entrada: number; cacheLeitura: number; cacheEscrita: number; saida: number };
export const USO_ZERO: Uso = { entrada: 0, cacheLeitura: 0, cacheEscrita: 0, saida: 0 };

export function custo(u: Uso): number {
  return (u.entrada * PRECO.entrada + u.cacheLeitura * PRECO.cacheLeitura + u.cacheEscrita * PRECO.cacheEscrita +
    u.saida * PRECO.saida) / 1e6;
}

export function somar(a: Uso, b: Uso): Uso {
  return {
    entrada: a.entrada + b.entrada,
    cacheLeitura: a.cacheLeitura + b.cacheLeitura,
    cacheEscrita: a.cacheEscrita + b.cacheEscrita,
    saida: a.saida + b.saida,
  };
}

// Estimativa para cima: 1 token a cada 2 caracteres (o português fica perto de 2,5 a 3), tudo ao preço da escrita de cache.
export const tokensDe = (caracteres: number): number => Math.ceil(caracteres / 2);
export const custoDaEntrada = (tokens: number): number => (tokens * PRECO.cacheEscrita) / 1e6;
