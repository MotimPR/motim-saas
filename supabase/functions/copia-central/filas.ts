// Regras puras das abas [Fila] da Central de Controle (Deno e Node, sem dependências).
// Desde 04/12/2026 (migração repositorio_12): o nome da aba começa com "[Fila] " ou com "Fila | ",
// só abas cadastradas em banco_central.abas_fila voltam para o banco, e as linhas saem com os
// cabeçalhos da visão para o Apps Script gravar cada coluna (rotina) pelo nome.

export const PREFIXOS_FILA = ["[Fila] ", "Fila | "];

export function ehAbaFila(nome: string): boolean {
  return PREFIXOS_FILA.some((p) => nome.startsWith(p));
}

export type Aviso = { tipo: string; aba: string; detalhe?: string };

// Separa as abas pedidas entre cadastradas e não cadastradas (as não cadastradas viram aviso).
export function separarCadastradas(
  pedidas: string[],
  cadastro: Map<string, string[] | null>,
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

