import { PainelInvalido } from "./painel";

// O JSON de cockpit.ler_taxas (migração cockpit_5, MOT-522). Por pessoa abordada (decisão do Felipe, 18/12/2026): de quem
// recebeu pelo menos um toque enviado nos 30 dias até o dia, quantas pessoas responderam e quantas têm reunião marcada.
// Só contagens, códigos e o nome de quem enviou o toque, que é gente do time: nenhum dado de quem foi abordado.

export interface Contas {
  tocadas: number;
  responderam: number;
  com_reuniao: number;
}

export interface TaxasDoCockpit {
  versao: "cockpit_5";
  dia: string;
  de: string;
  escopo: string;
  time: Contas & { so_resposta_sem_data: number };
  por_cadencia: Array<Contas & { cadencia: number | null; estrategia: string | null; situacao: string | null }>;
  por_qualificador: Array<Contas & { qualificador: string | null }>;
}

export class TaxasInvalidas extends PainelInvalido {}

// Abaixo disto a tela avisa que a base é pequena: com 30 pessoas, uma resposta a mais muda a taxa em mais de 3 pontos.
export const BASE_PEQUENA = 30;

export function basePequena(c: Contas): boolean {
  return c.tocadas > 0 && c.tocadas < BASE_PEQUENA;
}

const eObjeto = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const eContagem = (v: unknown): v is number => typeof v === "number" && Number.isInteger(v) && v >= 0;
const eDia = (v: unknown): v is string => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v);
const eTextoOuNulo = (v: unknown): v is string | null => v === null || typeof v === "string";

function exigir(ok: boolean, onde: string): void {
  if (!ok) throw new TaxasInvalidas(`${onde} fora do formato`);
}

// Quem respondeu e quem tem reunião saem de quem foi abordado: numerador maior que o denominador é erro, não taxa.
function contas(v: unknown): v is Record<string, unknown> {
  return (
    eObjeto(v) &&
    eContagem(v.tocadas) &&
    eContagem(v.responderam) &&
    eContagem(v.com_reuniao) &&
    v.responderam <= v.tocadas &&
    v.com_reuniao <= v.tocadas
  );
}

// Confere o formato antes de mostrar: um campo que falta ou muda de tipo vira o aviso de erro, nunca um zero na tela.
export function lerTaxasDoCockpit(bruto: unknown): TaxasDoCockpit {
  exigir(eObjeto(bruto), "taxas");
  const t = bruto as Record<string, unknown>;
  exigir(t.versao === "cockpit_5", "versao");
  exigir(eDia(t.dia) && eDia(t.de) && t.de <= t.dia, "dia");
  exigir(contas(t.time) && eContagem(t.time.so_resposta_sem_data), "time");
  exigir(Array.isArray(t.por_cadencia), "por_cadencia");
  for (const x of t.por_cadencia as unknown[]) {
    exigir(
      contas(x) &&
        (x.cadencia === null || eContagem(x.cadencia)) &&
        eTextoOuNulo(x.estrategia) &&
        eTextoOuNulo(x.situacao),
      "por_cadencia",
    );
  }
  exigir(Array.isArray(t.por_qualificador), "por_qualificador");
  for (const x of t.por_qualificador as unknown[]) {
    exigir(contas(x) && eTextoOuNulo(x.qualificador), "por_qualificador");
  }
  return bruto as TaxasDoCockpit;
}
