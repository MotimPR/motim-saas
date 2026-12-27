import { checar, VERSAO, type FichaDaChecagem, type IndiceDoSite, type Item, type PostDoSite } from "./checagem/regras.mjs";
import { links } from "./checagem/html.mjs";
import type { Campos, ItemGravado, LinkDoTexto, Modo, Numero, TextoAberto } from "./fonteBlog";

// A ponte entre o texto que está na tela e as regras do site (checagem/, cópia fiel de scripts/checagem do site). As regras não
// mudam aqui: mudam no site e vêm para cá.

export const REGRAS = `site-${VERSAO}`;

export function postDoSite(c: Campos, t: { publicado?: string | null; hora?: string | null; atualizado?: string | null }): PostDoSite {
  const ou = (v: string | null | undefined) => v ?? undefined;
  return {
    titulo: c.titulo ?? "", tituloSeo: c.titulo_seo ?? "", descricao: c.descricao ?? "", resumo: ou(c.resumo), corpo: c.corpo ?? "",
    imagem: c.imagem ?? "", capaAlt: ou(c.imagem_descricao), grupo: ou(c.grupo), guia: c.guia ?? "", servico: c.servico ?? "", autor: ou(c.autor),
    faq: c.faq ?? undefined, publicado: ou(t.publicado), hora: ou(t.hora), atualizado: ou(t.atualizado),
  };
}

export interface Contexto {
  aberto: TextoAberto;
  noAr: Campos | null; // a versão no ar, com o corpo
  links: LinkDoTexto[];
  numeros: Numero[];
  indice: IndiceDoSite;
  enderecos: Map<number, string>; // de cada texto no ar
  hoje: string;
}

const pagos = (c: Campos) => links(c.corpo ?? "").some((l) => /(?:^|\s)sponsored(?:\s|$)/.test(l.rel));
// Link marcado como pago pede a declaração ao leitor, mesmo que ninguém tenha descrito a relação.
const comercial = (c: Campos) => Boolean(c.relacao_comercial?.trim()) || pagos(c);

/** O que as provas, as imagens e os links registrados dizem à checagem. */
export function fichaDaChecagem(c: Campos, x: Pick<Contexto, "aberto" | "links" | "numeros" | "enderecos">): FichaDaChecagem {
  const { aberto, numeros } = x;
  return {
    ...(aberto.ficha?.tipo_texto && { tipo: aberto.ficha.tipo_texto }),
    provas: numeros.filter((n) => !n.exemplo_de_conta && !n.falta.length).map((n) => ({ numero: n.valor, fonte: n.fonte_nome ?? "", case: n.fonte_tipo === "cliente", autorizada: true })),
    exemplos: numeros.filter((n) => n.exemplo_de_conta).map((n) => n.valor),
    imagens: Object.fromEntries(aberto.imagens.filter((i) => i.origem_tipo && (i.origem || i.origem_tipo === "propria")).map((i) => [i.caminho, i.origem || i.origem_tipo!])),
    entradas: x.links.filter((l) => l.vai_na_publicacao).map((l) => x.enderecos.get(l.de_texto) ?? l.de_endereco ?? "").filter(Boolean),
    relacaoComercial: comercial(c),
    autorOk: Boolean(c.autor) && aberto.autorizacoes.some((a) => a.autor === c.autor),
  };
}

export function checarTexto(c: Campos, modo: Modo, x: Contexto): Item[] {
  const { texto, imagens } = x.aberto;
  const novo = texto.situacao !== "no_ar";
  const situacao = novo ? "novo" : modo === "correcao" ? "correcao" : "atualizacao";
  const anterior = novo || !x.noAr ? undefined : postDoSite(x.noAr, texto);
  const post = postDoSite(c, novo ? { publicado: x.hoje, atualizado: x.hoje } : { ...texto, atualizado: modo === "texto" ? x.hoje : texto.atualizado });
  // A imagem que ainda está só aqui não está no índice do site: ela vai junto na publicação.
  const site = x.indice.arquivos ? { ...x.indice, arquivos: [...x.indice.arquivos, ...imagens.map((i) => i.caminho)] } : x.indice;
  const conferir = (como: "novo" | "correcao" | "atualizacao") => checar({
    slug: texto.endereco ?? "", post, site, situacao: como, anterior, hoje: x.hoje, ficha: fichaDaChecagem(c, x),
    medidas: Object.fromEntries(imagens.filter((i) => i.largura && i.altura).map((i) => [i.caminho, { largura: i.largura!, altura: i.altura! }])),
  }).itens;
  let itens = conferir(situacao);
  // A correção pequena compara com o texto no ar usando a mesma ficha. Se a relação comercial nasceu nesta edição, a falta da
  // declaração pareceria antiga e só avisaria: aqui ela barra, como na mudança de conteúdo.
  if (situacao === "correcao" && comercial(c) && !(x.noAr && comercial(x.noAr))) {
    itens = [...conferir("atualizacao").filter((i) => i.regra === "comercial"), ...itens.filter((i) => i.regra !== "comercial")];
  }
  // Sem endereço, a frase da regra de formato confunde: a falta tem frase própria.
  return texto.endereco ? itens : [{ nivel: "barra", regra: "endereco", chave: "endereco:falta", mensagem: "Falta o endereço do texto, em Detalhes." }, ...itens.filter((i) => !i.mensagem.includes('o endereço ""'))];
}

/**
 * O que a troca de frase de um link estragaria no texto de origem: só o que barra, e só o que ele já não tinha. A tela confere
 * antes de aceitar o link, e o robô confere de novo antes de gravar.
 */
export function defeitosDoLink(
  origem: { endereco: string | null; publicado: string | null; hora: string | null; atualizado: string | null },
  antes: Campos, depois: Campos, destino: Pick<Campos, "titulo" | "titulo_seo" | "descricao"> & { endereco: string }, indice: IndiceDoSite, hoje: string,
): Item[] {
  // O texto de destino pode ser novo: para o link não parecer quebrado, ele entra no índice como se já estivesse no ar.
  const comDestino = indice.posts.some((p) => p.slug === destino.endereco) ? indice : {
    ...indice, rotas: [...indice.rotas, `/blog/${destino.endereco}/`],
    posts: [...indice.posts, { slug: destino.endereco, titulo: destino.titulo ?? "", tituloSeo: destino.titulo_seo ?? "", descricao: destino.descricao ?? "", publicado: hoje, atualizado: hoje, links: [] }],
  };
  const [noAr, campos] = [antes, depois].map((c) => ({ ...c, relacao_comercial: null })) as [Campos, Campos];
  const { endereco, publicado, hora, atualizado } = origem;
  return checarTexto(campos, "correcao", {
    aberto: { texto: { endereco, situacao: "no_ar", publicado, hora, atualizado }, ficha: null, imagens: [], autorizacoes: campos.autor ? [{ autor: campos.autor }] : [] } as unknown as TextoAberto,
    noAr, links: [], numeros: [], indice: comDestino, enderecos: new Map(), hoje,
  }).filter((i) => i.nivel === "barra");
}

/** O texto antigo com número ou pesquisa sem fonte: na correção isso não barra, mas a tela pede a fonte ao abrir. */
export const semFonte = (itens: Item[]) => itens.filter((i) => i.regra === "numero-sem-fonte" || i.regra === "pesquisa-sem-fonte");
export const codigoDaRegra = (regra: string) => regra.replace(/[^a-z0-9]+/g, "_").slice(0, 60);
const ORDEM = { barra: 0, leitura: 1, avisa: 2, informa: 3 };

// Cortar no meio de um emoji deixa meio caractere, que o banco não aceita.
const cortar = (s: string, n: number) => s.slice(0, n).replace(/\p{Surrogate}/gu, "");

/** Os itens como o banco os guarda. O que barra e a lista de leitura vêm primeiro: o banco aceita até 500. */
export function itensParaGravar(itens: Item[]): ItemGravado[] {
  return [...itens]
    .sort((a, b) => ORDEM[a.nivel] - ORDEM[b.nivel])
    .slice(0, 500)
    .map((i) => ({
      tipo: i.nivel === "leitura" ? "leitura" : "maquina",
      nivel: i.nivel === "leitura" ? null : i.nivel,
      codigo: codigoDaRegra(i.regra),
      onde: cortar(i.chave, 300),
      detalhe: cortar(i.trecho ? `${i.mensagem} | ${i.trecho}` : i.mensagem, 1000),
    }));
}

const emPalavras = (html: string) => html.replace(/<[^>]*>/g, " ").toLowerCase().match(/[\p{L}\p{N}]+/gu) ?? [];
/** Quanto do texto mudou, em palavras que entraram ou saíram. Serve para avisar que a correção pequena já não é pequena. */
export function mudanca(antes: Campos, depois: Campos): { palavras: number; grande: boolean } {
  const tudo = (c: Campos) => emPalavras([c.titulo, c.resumo, c.corpo, ...(c.faq ?? []).flatMap((f) => [f.pergunta, f.resposta])].join(" "));
  const a = tudo(antes);
  const conta = new Map<string, number>();
  for (const p of a) conta.set(p, (conta.get(p) ?? 0) + 1);
  for (const p of tudo(depois)) conta.set(p, (conta.get(p) ?? 0) - 1);
  const palavras = [...conta.values()].reduce((n, v) => n + Math.abs(v), 0);
  return { palavras, grande: palavras > 80 || (a.length > 0 && palavras / a.length > 0.15) };
}
