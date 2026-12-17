// Formatação de número igual à do painel estático (src/motim_crawler/geo/painel_pagina.html, funções arred, pct,
// num, pontos, sinalizado e ddmm), para o número do app bater com o do painel da mesma rodada. Só formata número:
// frase nenhuma é montada aqui (as frases vêm prontas do Python, em leitura.textos.pagina).

// Arredonda para cima no meio, igual ao Python.
export function arred(v: number, casas = 0): number {
  const f = Math.pow(10, casas);
  return Math.floor(v * f + 0.5 + 1e-9) / f;
}

export function pct(v: number | null | undefined): string {
  if (v === null || v === undefined || Number.isNaN(v)) return "sem dado";
  const x = v * 100;
  if (x > 0 && x < 0.1) return "menos de 0,1%";
  if (x > 0 && x < 10) {
    const r = arred(x, 1);
    return (r === Math.floor(r) ? String(r) : String(r).replace(".", ",")) + "%";
  }
  return String(Math.floor(arred(x))) + "%";
}

export function num(v: number | null | undefined): string {
  return v === null || v === undefined ? "sem dado" : Math.round(Number(v)).toLocaleString("pt-BR");
}

export function contagem(n: number, unidade: readonly [string, string]): string {
  return num(n) + " " + (n === 1 ? unidade[0] : unidade[1]);
}

export function pontos(v: number, unidade: readonly [string, string]): string {
  const p = Math.floor(arred(Math.abs(v) * 100));
  return p + " " + (p === 1 ? unidade[0] : unidade[1]);
}

export function sinalizado(v: number, unidade: readonly [string, string]): string {
  const p = Math.floor(arred(Math.abs(v) * 100));
  return (p === 0 ? "0" : (v > 0 ? "+" : "-") + p) + " " + (p === 1 ? unidade[0] : unidade[1]);
}

export function ddmm(dia: string): string {
  return dia.slice(8, 10) + "/" + dia.slice(5, 7);
}

export function ddmmaaaa(dia: string): string {
  return dia.slice(8, 10) + "/" + dia.slice(5, 7) + "/" + dia.slice(0, 4);
}

// Troca os marcadores {nome} de um molde vindo do Python pelos valores já formatados. Marcador sem valor fica como
// está, para a falha aparecer na tela em vez de sumir.
export function preencher(molde: string, valores: Record<string, string>): string {
  return molde.replace(/\{([a-z_]+)\}/g, (inteiro, nome: string) => (Object.hasOwn(valores, nome) ? valores[nome]! : inteiro));
}

// Lê um dicionário do JSON pela chave que vem do dado. Só conta a chave própria do dicionário: um dado com
// "__proto__" ou "constructor" não pode devolver o que todo objeto herda.
export function doDicionario<T>(dic: Record<string, T>, chave: string): T | undefined {
  return Object.hasOwn(dic, chave) ? dic[chave] : undefined;
}

// Divide um molde nos marcadores, para pôr um controle (um seletor) no lugar de cada um.
export function partes(molde: string): Array<{ texto: string } | { marcador: string }> {
  const saida: Array<{ texto: string } | { marcador: string }> = [];
  let resto = molde;
  const re = /\{([a-z_]+)\}/;
  for (;;) {
    const m = re.exec(resto);
    if (!m) break;
    if (m.index > 0) saida.push({ texto: resto.slice(0, m.index) });
    saida.push({ marcador: m[1]! });
    resto = resto.slice(m.index + m[0].length);
  }
  if (resto) saida.push({ texto: resto });
  return saida;
}
