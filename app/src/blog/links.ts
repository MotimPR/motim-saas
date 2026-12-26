import type { LinkASugerir, TextoDaLista, TextoNoAr } from "./fonteBlog";
import { escapar } from "./html";

// Os textos parecidos, que a ficha mostra, e o lugar de um link num texto que já está no ar.

const COMUNS = new Set("para como mais sobre pela pelo pelas pelos entre quando onde qual quais isso esse essa este esta seus suas muito muita tambem cada todo toda porque pode podem deve fazer com que uma uns umas nao sao por dos das nos nas aos ser ter seu sua".split(" "));
const semAcento = (t: string) => t.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
const palavras = (t: string) => new Set(semAcento(t).split(/[^a-z0-9]+/).filter((p) => p.length > 1 && !COMUNS.has(p)).map((p) => p.replace(/s$/, "")));

/** O endereço que a tela sugere a partir do título. */
export const enderecoSugerido = (titulo: string) => {
  const partes = semAcento(titulo).split(/[^a-z0-9]+/).filter(Boolean);
  let s = "";
  for (const p of partes) {
    if (s.length + p.length > 70) break;
    s += (s && "-") + p;
  }
  return s;
};

/** Os textos com mais palavras em comum. Palavra que está em muitos textos pesa menos; a do termo principal pesa mais. */
export function parecidos(pedido: { termo: string; texto: string }, textos: TextoDaLista[], fora: number | null, quantos = 5): TextoDaLista[] {
  const termo = palavras(pedido.termo);
  const meus = new Set([...termo, ...palavras(pedido.texto)]);
  if (!meus.size) return [];
  const deles = textos.map((t) => ({ t, titulo: palavras(`${t.titulo ?? ""} ${t.ficha?.termo_principal ?? ""}`), resto: palavras(`${t.descricao ?? ""} ${t.ficha?.perguntas.join(" ") ?? ""}`) }));
  const emQuantos = (p: string) => deles.filter((d) => d.titulo.has(p) || d.resto.has(p)).length;
  const pesos = new Map([...meus].map((p) => [p, Math.log(1 + deles.length / Math.max(1, emQuantos(p))) * (termo.has(p) ? 3 : 1)]));
  return deles
    .filter((d) => d.t.id !== fora && d.t.titulo)
    .map((d) => ({ t: d.t, nota: [...pesos].reduce((n, [p, peso]) => n + (d.titulo.has(p) ? peso : d.resto.has(p) ? peso / 4 : 0), 0) }))
    .filter((x) => x.nota >= 2)
    .sort((a, b) => b.nota - a.nota)
    .slice(0, quantos)
    .map((x) => x.t);
}

export interface Lugar { texto: TextoNoAr; antes: string; depois: string; ancora: string; contexto: [string, string] }
const vezes = (corpo: string, trecho: string) => corpo.split(trecho).length - 1;
const semTags = (h: string) => h.replace(/<[^>]*>/g, " ").replace(/&nbsp;/g, " ").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&").replace(/\s+/g, " ");
const aponta = (corpo: string, endereco: string) => corpo.includes(`/blog/${endereco}/`) || corpo.includes(`/blog/${endereco}"`);

/** O termo como ele está no corpo guardado, que é HTML: o banco compara letra por letra, e "P&D" lá é "P&amp;D". */
export const termoNoCorpo = (termo: string) => escapar(termo.trim().replace(/\s+/g, " "));

/** O primeiro lugar de cada texto em que um dos termos aparece fora de link, de título e de legenda. */
export function lugaresParaOLink(textos: TextoNoAr[], termos: string[], endereco: string): Lugar[] {
  const buscados = termos.map((t) => t.trim()).filter((t) => t.length >= 3).sort((a, b) => b.length - a.length);
  return textos.flatMap((texto) => {
    if (texto.endereco === endereco || aponta(texto.corpo, endereco)) return [];
    for (const termo of buscados) {
      const lugar = lugarNoTexto(texto, termo, endereco);
      if (lugar) return [lugar];
    }
    return [];
  });
}
function lugarNoTexto(texto: TextoNoAr, termo: string, endereco: string): Lugar | null {
  const re = new RegExp(`(?<![\\p{L}\\p{N}])${escapar(termo).replace(/[.*+?^${}()|[\]\\]/g, "\\$&").replace(/\s+/g, "\\s+")}(?![\\p{L}\\p{N}])`, "iu");
  for (const m of texto.corpo.matchAll(/<(p|li)\b[^>]*>([^]*?)<\/\1>/g)) {
    const antes = m[0];
    if (antes.length > 5000 || vezes(texto.corpo, antes) !== 1) continue;
    let emLink = 0;
    let posicao = 0;
    for (const parte of antes.split(/(<[^>]*>)/)) {
      if (/^<a\b/i.test(parte)) emLink++;
      else if (/^<\/a>/i.test(parte)) emLink--;
      else if (!parte.startsWith("<") && !emLink) {
        const achado = parte.match(re);
        if (achado) {
          const de = posicao + achado.index!;
          const ate = de + achado[0].length;
          const depois = `${antes.slice(0, de)}<a href="/blog/${endereco}/">${achado[0]}</a>${antes.slice(ate)}`;
          const esquerda = semTags(antes.slice(0, de));
          const direita = semTags(antes.slice(ate));
          return { texto, antes, depois, ancora: semTags(achado[0]), contexto: [esquerda.slice(-70).trimStart(), direita.slice(0, 70).trimEnd()] };
        }
      }
      posicao += parte.length;
    }
  }
  return null;
}
export const linkDoLugar = (l: Lugar, para: number): LinkASugerir => ({
  de_texto: l.texto.id, para_texto: para, ancora: l.ancora, trecho_antes: l.antes, trecho_depois: l.depois, frase_nova: false, por_maquina: true,
});

/** Os parágrafos de um texto no ar em que dá para acrescentar uma frase, com o texto de cada um. */
export function paragrafosDe(corpo: string): { html: string; texto: string }[] {
  return [...corpo.matchAll(/<p>[^]*?<\/p>/g)]
    .map((m) => ({ html: m[0], texto: semTags(m[0]).trim() }))
    .filter((p) => p.texto && p.html.length <= 4500 && vezes(corpo, p.html) === 1);
}
/** Uma frase nova no fim de um parágrafo, com parte dela levando ao texto. Nulo se as palavras do link não estão na frase. */
export function comFraseNova(paragrafo: string, frase: string, ancora: string, endereco: string): string | null {
  const f = escapar(frase.trim());
  const a = escapar(ancora.trim());
  if (!a || vezes(f, a) !== 1) return null;
  return paragrafo.replace(/\s*<\/p>$/, () => ` ${f.replace(a, () => `<a href="/blog/${endereco}/">${a}</a>`)}</p>`);
}

/** Põe no rascunho os links que entraram no texto que está no ar. Conta os que não acharam mais o trecho. */
export function trazerLinks(meu: string, noAr: string, links: { sentido: string; aplicado_em: string | null; trecho_antes: string | null; trecho_depois: string | null }[]): { corpo: string; faltou: number } {
  let corpo = meu;
  let faltou = 0;
  for (const l of links) {
    if (l.sentido !== "sai" || !l.aplicado_em || !l.trecho_antes || !l.trecho_depois || !noAr.includes(l.trecho_depois) || corpo.includes(l.trecho_depois)) continue;
    if (vezes(corpo, l.trecho_antes) === 1) corpo = corpo.replace(l.trecho_antes, () => l.trecho_depois!);
    else faltou++;
  }
  return { corpo, faltou };
}
