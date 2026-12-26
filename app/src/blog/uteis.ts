import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import { extensaoDe, type ArquivoDeImagem, type Campos } from "./fonteBlog";
import T from "./textos.json";

export const CAMPOS = ["titulo", "titulo_seo", "descricao", "resumo", "corpo", "imagem", "imagem_descricao", "grupo", "guia", "servico", "autor", "faq", "teve_ia", "relacao_comercial"] as const;
export const soCampos = (v: Campos): Campos => Object.fromEntries(CAMPOS.map((k) => [k, v[k] ?? null])) as unknown as Campos;
/** O que o banco exige de toda imagem guardada no texto, esteja ela em uso ou não. */
export const imagemIncompleta = (i: { descricao: string | null; origem_tipo: string | null; origem: string | null }) =>
  !i.descricao || !i.origem_tipo || (!i.origem && i.origem_tipo !== "propria");
/** Setas trocam de aba e levam o foco, como pede o padrão de abas (WAI-ARIA). */
export function trocarComSetas<A extends string>(e: { key: string; currentTarget: HTMLElement; preventDefault(): void }, abas: readonly A[], atual: A, mudar: (a: A) => void): void {
  const passo = e.key === "ArrowRight" ? 1 : e.key === "ArrowLeft" ? -1 : 0;
  if (!passo) return;
  e.preventDefault();
  const n = (abas.indexOf(atual) + passo + abas.length) % abas.length;
  mudar(abas[n]!);
  e.currentTarget.querySelectorAll<HTMLElement>('[role="tab"]')[n]?.focus();
}
/** Põe o foco no que acabou de abrir e, se ele estiver fora da vista, rola até ele: em janela estreita os painéis ficam abaixo do texto. */
export function mostrar(foco: string, topo = foco): void {
  document.getElementById(foco)?.focus({ preventScroll: true });
  const e = document.getElementById(topo);
  const onde = e?.getBoundingClientRect().top ?? 0;
  if (e && (onde < 0 || onde > window.innerHeight * 0.6)) e.scrollIntoView();
}
export const igual = (a: unknown, b: unknown) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null);
/** Só os campos que mudaram desde a última gravação: campo que ninguém tocou não vai ao banco. */
export const mudaram = (de: Campos, para: Campos): Partial<Campos> => Object.fromEntries(CAMPOS.filter((k) => !igual(de[k], para[k])).map((k) => [k, para[k]]));

/** Se o post mudaria no site. O uso de IA e a relação comercial são controle do time: não entram na conta que o banco faz. */
export const mudouOPost = (de: Campos, para: Campos): boolean => Object.keys(mudaram(de, para)).some((k) => k !== "teve_ia" && k !== "relacao_comercial");

const fmt = (o: Intl.DateTimeFormatOptions) => new Intl.DateTimeFormat("pt-BR", { timeZone: "America/Sao_Paulo", ...o });
export const hora = (quando: string) => fmt({ hour: "2-digit", minute: "2-digit" }).format(new Date(quando));
export const diaEHora = (quando: string) => fmt({ day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit" }).format(new Date(quando)).replace(",", "");
export const dia = (d: string) => d.split("-").reverse().join("/");
export const porExtenso = (d: string) => new Intl.DateTimeFormat("pt-BR", { day: "2-digit", month: "long", year: "numeric", timeZone: "UTC" }).format(new Date(d));
// A mesma regra do site (datasVisiveis, em src/lib/blog.ts): 16/04/2026 é o dia da migração do blog anterior, e a data de
// atualização de antes de 25/11/2026 é a do WordPress. Nenhuma das duas aparece para o leitor.
export const datasVisiveis = (publicado: string | null, atualizado: string | null) => ({
  publicado: publicado !== "2026-04-16" ? publicado : null,
  atualizado: atualizado && publicado && atualizado > publicado && atualizado >= "2026-11-25" ? atualizado : null,
});
export const contarPalavras = (t: string) => (t.match(/[\p{L}\p{N}%$]+/gu) ?? []).length;

/** O erro do banco em português da tela. Código que a tela não conhece vira a frase geral, nunca o texto do banco. */
export function fraseDoErro(e: unknown): string {
  const E = T.erros as Record<string, string>;
  const codigo = e instanceof ErroDeGravacao || e instanceof ErroDeLeitura ? (e.codigo ?? "") : "";
  if (codigo === "MB016" && e instanceof ErroDeGravacao) {
    const nomes = (e.detalhe ?? "").split(", ").map((c) => (T.campos as Record<string, string>)[c]).filter(Boolean);
    return nomes.length ? `${E.MB016} ${nomes.join(", ")}.` : E.geral!;
  }
  return Object.hasOwn(E, codigo) ? E[codigo]! : E.geral!;
}
export const codigoDoErro = (e: unknown) => (e instanceof ErroDeGravacao ? e.codigo : undefined);

export async function lerArquivo(f: File): Promise<ArquivoDeImagem> {
  const bytes = new Uint8Array(await f.arrayBuffer());
  const resumo = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  return { bytes, sha256: [...resumo].map((b) => b.toString(16).padStart(2, "0")).join(""), tipo_mime: tipoReal(bytes) };
}
// O tipo vem dos primeiros bytes, não do nome do arquivo.
export function tipoReal(b: Uint8Array): string {
  const letras = (de: number, ate: number) => String.fromCharCode(...b.slice(de, ate));
  if (b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return "image/jpeg";
  if (letras(1, 4) === "PNG") return "image/png";
  if (letras(0, 4) === "GIF8") return "image/gif";
  if (letras(0, 4) === "RIFF" && letras(8, 12) === "WEBP") return "image/webp";
  if (letras(4, 12) === "ftypavif") return "image/avif";
  return "";
}
export const emDados = (b: Blob) =>
  new Promise<string>((ok, nao) => {
    const l = new FileReader();
    l.onload = () => ok(String(l.result));
    l.onerror = () => nao(l.error);
    l.readAsDataURL(b);
  });
export async function medir(dados: string): Promise<{ largura: number; altura: number }> {
  const img = new Image();
  img.src = dados;
  await img.decode();
  return { largura: img.naturalWidth, altura: img.naturalHeight };
}
/** Onde a imagem vai morar no site. O começo do sha no nome evita que uma imagem tome o lugar de outra. */
export const caminhoDaImagem = (nome: string, a: ArquivoDeImagem, hoje: string) => {
  const base = nome.replace(/\.[^.]*$/, "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 60) || "imagem";
  return `/wp-content/uploads/${hoje.slice(0, 4)}/${hoje.slice(5, 7)}/${base}-${a.sha256.slice(0, 8)}.${extensaoDe(a.tipo_mime)}`;
};
export const hojeEmSaoPaulo = () => new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo" }).format(new Date());
