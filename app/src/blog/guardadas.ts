import type { Campos, CamposDaFicha, Decisao, FonteDoBlog } from "./fonteBlog";
import { mudaram, soCampos } from "./uteis";

// O que a pessoa escreveu e o banco não tem: a gravação da saída falhou, outra pessoa gravou antes, ou a ficha ficou sem salvar.
// Fica guardado nesta aba do navegador, com um aviso nas telas do Blog, até alguém recuperar ou descartar.

export interface EscritaDaFicha { c: CamposDaFicha; perguntas: string; decisao: { o_que: Decisao; texto: number | null } | null }
interface Comum { chave: string; id: number | null; titulo: string | null; quando: string }
export type GuardadaDoTexto = Comum & { tipo: "texto"; id: number; dados: Campos };
export type GuardadaDaFicha = Comum & { tipo: "ficha"; atualizar: number | null; dados: EscritaDaFicha };
export type Guardada = GuardadaDoTexto | GuardadaDaFicha;

const LUGAR = "motim-blog-por-salvar";
let memoria: Guardada[] | null = null; // só quando o navegador recusa guardar (sem espaço, por exemplo)
let serie = 0;
export const novaChave = () => `${Date.now()}-${++serie}`;

/** As gravações de saída que ainda não terminaram, por texto. Quem reabre o texto espera por ela. */
export const saidas = new Map<number, Promise<unknown>>();

export function guardadas(): Guardada[] {
  if (memoria) return memoria;
  try {
    const lista: unknown = JSON.parse(window.sessionStorage.getItem(LUGAR) ?? "[]");
    return Array.isArray(lista) ? (lista as Guardada[]) : [];
  } catch {
    return [];
  }
}
/** As que pedem uma decisão: a gravação já terminou e não deu certo. */
export const paradas = () => guardadas().filter((g) => g.tipo === "ficha" || !saidas.has(g.id));
/**
 * A gravação da saída pode ter chegado ao banco e só a resposta ter se perdido: a cópia igual ao que o banco tem não pede decisão.
 * As cópias são lidas depois do banco, porque a pessoa pode ter escrito mais enquanto ele respondia.
 */
export async function esquecerAsGravadas(fonte: FonteDoBlog): Promise<void> {
  const textos = new Set(paradas().flatMap((g) => (g.tipo === "texto" ? [g.id] : [])));
  await Promise.all(
    [...textos].map(async (id) => {
      const lido = await fonte.lerTexto(id).catch(() => null); // sem ler, o aviso fica
      if (!lido) return;
      for (const g of paradas()) if (g.tipo === "texto" && g.id === id && !Object.keys(mudaram(soCampos(lido.versao), g.dados)).length) esquecer(g.chave);
    }),
  );
}

function por(lista: Guardada[]) {
  try {
    if (lista.length) window.sessionStorage.setItem(LUGAR, JSON.stringify(lista));
    else window.sessionStorage.removeItem(LUGAR);
    memoria = null;
  } catch {
    memoria = lista;
  }
}
// Fechar a aba apagaria o que está guardado: o navegador pergunta antes, em qualquer tela do app.
const segurar = (e: BeforeUnloadEvent) => {
  if (guardadas().length) e.preventDefault();
};
export function guardar(g: Guardada) {
  por([...guardadas().filter((x) => x.chave !== g.chave), g]);
  window.addEventListener("beforeunload", segurar);
}
export function esquecer(chave: string) {
  const antes = guardadas();
  const lista = antes.filter((x) => x.chave !== chave);
  if (lista.length !== antes.length) por(lista);
}
