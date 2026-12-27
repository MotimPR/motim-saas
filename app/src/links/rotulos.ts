import { preencher } from "../painel/numeros";
import type { Textos } from "./materias";
import type { Ciclo } from "./metas";

// Os rótulos de mês e de ciclo, usados no mês pronto e nas metas.
export function rotuloDoMes(T: Textos["mes"], mes: string): string {
  const i = Number(mes.slice(5, 7)) - 1;
  return preencher(T.rotulo_mes, { mes: T.meses[i] ?? mes.slice(5, 7), ano: mes.slice(0, 4) });
}

export function rotuloDoPeriodo(T: Textos["mes"], inicio: string, fim: string): string {
  const [de, ate] = [rotuloDoMes(T, inicio), rotuloDoMes(T, fim)];
  return de === ate ? de : preencher(T.rotulo_periodo, { de, ate });
}

export function rotuloDoCiclo(T: Textos["mes"], c: Pick<Ciclo, "inicio" | "fim">): string {
  return rotuloDoPeriodo(T, c.inicio, c.fim);
}
