// Regras puras das abas [Fila] da Central de Controle (Deno e Node, sem dependências).
// Desde 04/12/2026 (migração repositorio_12): o nome da aba começa com "[Fila] " ou com "Fila | ",
// só abas cadastradas em banco_central.abas_fila voltam para o banco, e as linhas saem com os
// cabeçalhos da visão para o Apps Script gravar cada coluna (rotina) pelo nome.

export const PREFIXOS_FILA = ["[Fila] ", "Fila | "];

export function ehAbaFila(nome: string): boolean {
  return PREFIXOS_FILA.some((p) => nome.startsWith(p));
}

export type Aviso = { tipo: string; aba: string; detalhe?: string };

export type Linha = { id: string; campos: Record<string, string> };

// O tipo da aba em banco_central.abas_fila (MOT-560): "selecao" grava com fila_grava_time e recebe as linhas da visão;
// "cadencia" grava com fila_grava_cadencia e recebe só os IDs que faltavam.
export type AbaCadastrada = { tipo: string; cabecalhos: string[] | null };

// Uma linha do cadastro. Sem a coluna tipo (função publicada antes da migração), a aba é de seleção, como sempre foi.
export function lerAba(l: { tipo?: unknown; cabecalhos?: unknown }): AbaCadastrada {
  return {
    tipo: typeof l.tipo === "string" && l.tipo ? l.tipo : "selecao",
    cabecalhos: Array.isArray(l.cabecalhos) ? (l.cabecalhos as string[]) : null,
  };
}

// Separa as abas já cadastradas pelo tipo. Tipo que esta versão da função não conhece vira aviso e não é gravado.
export function separarPorTipo(
  abas: string[],
  cadastro: Map<string, AbaCadastrada>,
  avisos: Aviso[],
): { selecao: string[]; cadencia: string[] } {
  const r = { selecao: [] as string[], cadencia: [] as string[] };
  for (const aba of abas) {
    const tipo = cadastro.get(aba)?.tipo;
    if (tipo === "selecao") r.selecao.push(aba);
    else if (tipo === "cadencia") r.cadencia.push(aba);
    else avisos.push({ tipo: "aba_fila_de_tipo_desconhecido", aba });
  }
  return r;
}

// Separa as abas pedidas entre cadastradas e não cadastradas (as não cadastradas viram aviso).
export function separarCadastradas(
  pedidas: string[],
  cadastro: Map<string, unknown>,
  avisos: Aviso[],
): string[] {
  const ok: string[] = [];
  for (const aba of pedidas) {
    if (cadastro.has(aba)) ok.push(aba);
    else avisos.push({ tipo: "aba_fila_nao_cadastrada", aba });
  }
  return ok;
}

// Monta a saída de uma aba: { cabecalhos, linhas }, ou null com aviso quando não dá para casar pelo nome.
export function saidaDaAba(
  aba: string,
  cabecalhos: string[] | null | undefined,
  linhas: unknown,
  avisos: Aviso[],
): { cabecalhos: string[]; linhas: unknown[][] } | null {
  if (!cabecalhos || cabecalhos.length === 0) {
    avisos.push({ tipo: "aba_fila_sem_cabecalhos", aba, detalhe: "nenhuma coluna volta para a aba" });
    return null;
  }
  const lista = Array.isArray(linhas) ? (linhas as unknown[][]) : [];
  const torta = lista.find((l) => !Array.isArray(l) || l.length !== cabecalhos.length);
  if (torta) {
    avisos.push({
      tipo: "aba_fila_tamanho_diferente",
      aba,
      detalhe: `cabeçalhos ${cabecalhos.length}, linha ${Array.isArray(torta) ? torta.length : "inválida"}`,
    });
    return null;
  }
  return { cabecalhos, linhas: lista };
}


// Só os campos do time que a aba cadastrada conhece seguem para fila_grava_time: cabeçalhos da visão que
// não terminam em "(rotina)" e não são a coluna de ID. Assim uma coluna nova do time com nome parecido
// ("Comentário TOUCH 1", "Relação (Cowork)") não sobrescreve seleção, relação, comentário ou onda, e
// colunas que o banco não usa (como as da leitura do Cowork) não trafegam.
export function filtrarCampos(
  linhas: Linha[],
  cabecalhos: string[] | null | undefined,
  colunaId = "ID no banco central",
): Linha[] {
  const permitidos = new Set((cabecalhos ?? []).filter((h) => !h.endsWith("(rotina)") && h !== colunaId && h !== ""));
  return linhas.map((l) => ({
    id: l.id,
    campos: Object.fromEntries(Object.entries(l.campos).filter(([k]) => permitidos.has(k))),
  }));
}

// Aba de cadência (MOT-560): as quatro colunas que o banco usa, achadas pelo cabeçalho. As do time começam com o nome de
// quem anota ("<nome>: andamento (...)"), então vale o que vem depois dos dois-pontos; quando a coluna sem nome também
// existe (a observação da rotina), a que tem nome é a do time. Coluna que falta, ou duas que servem, deixa a aba de fora:
// ler a coluna errada gravaria toque errado.
const COLUNAS_CADENCIA: Array<[string, (h: string) => boolean]> = [
  ["linkedin", (h) => h === "linkedin"],
  ["andamento", (h) => /^[^:]+: *andamento\b/.test(h)],
  ["primeiro_toque", (h) => /^[^:]+: *data do 1[ºo°] toque$/.test(h)],
  ["observacao", (h) => /^[^:]+: *observa[çc][ãa]o$/.test(h)],
];

export function camposDaCadencia(aba: string, linhas: Linha[], avisos: Aviso[]): Linha[] | null {
  if (!linhas.length) {
    avisos.push({ tipo: "aba_fila_sem_linhas", aba, detalhe: "nenhuma linha com ID ou link; nada desta aba foi gravado" });
    return null;
  }
  const cabecalhos = Array.from(new Set(linhas.flatMap((l) => Object.keys(l.campos))));
  const de: Array<[string, string]> = [];
  for (const [campo, serve] of COLUNAS_CADENCIA) {
    const achadas = cabecalhos.filter((h) => serve(h.normalize("NFC").trim().toLowerCase()));
    if (achadas.length !== 1) {
      avisos.push({
        tipo: achadas.length ? "aba_fila_coluna_repetida" : "aba_fila_sem_coluna",
        aba,
        detalhe: `${campo}: ${achadas.length} colunas; nada desta aba foi gravado`,
      });
      return null;
    }
    de.push([campo, achadas[0]]);
  }
  return linhas.map((l) => ({
    id: l.id,
    campos: Object.fromEntries(de.map(([campo, h]) => [campo, l.campos[h] ?? ""])),
  }));
}
