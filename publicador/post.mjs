// O post: do banco para o arquivo do site, e do arquivo para o banco. Só contas, sem rede e sem disco.
import { blocos, imagens, links, semEntidades, texto } from "../app/src/blog/checagem/html.mjs";
import { checarTexto } from "../app/src/blog/checar.ts";
import { Falha } from "./falha.mjs";

// [no arquivo do site, no banco], na ordem em que o site escreve.
const CAMPOS = [
  ["titulo", "titulo"], ["tituloSeo", "titulo_seo"], ["descricao", "descricao"], ["imagem", "imagem"], ["capaAlt", "imagem_descricao"],
  ["publicado", "publicado"], ["hora", "hora"], ["atualizado", "atualizado"], ["grupo", "grupo"], ["corpo", "corpo"], ["guia", "guia"],
  ["servico", "servico"], ["autor", "autor"], ["resumo", "resumo"], ["faq", "faq"],
];
// Estes o site escreve sempre, vazios quando não há valor. Os outros só aparecem quando existem.
const SEMPRE = new Set(["titulo", "tituloSeo", "descricao", "imagem", "publicado", "atualizado", "grupo", "corpo", "guia", "servico"]);
const vazio = (v) => v === null || v === undefined || v === "" || (Array.isArray(v) && !v.length);
export const ENDERECO = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
export const caminhoDoPost = (endereco) => {
  if (!ENDERECO.test(endereco ?? "") || endereco.length > 120) throw new Falha("endereco", "O endereço do texto está fora do formato.");
  return `src/data/posts/${endereco}.json`;
};

/** O arquivo do post. Com o arquivo que já está no site, a ordem dos campos fica e só muda o que mudou. */
export function montarArquivo(post, atual) {
  const antes = atual ? JSON.parse(atual) : {};
  const conhecidos = new Map(CAMPOS);
  const estranho = Object.keys(antes).find((k) => !conhecidos.has(k));
  if (estranho) throw new Falha("campo_desconhecido", `O arquivo deste texto no site tem um campo que o SaaS não conhece (${estranho.slice(0, 40)}). Nada foi gravado.`);
  const novo = {};
  for (const chave of [...Object.keys(antes), ...CAMPOS.map(([c]) => c).filter((c) => !(c in antes))]) {
    const valor = post[conhecidos.get(chave)];
    if (!vazio(valor)) novo[chave] = chave === "faq" ? valor.map((f) => ({ pergunta: f.pergunta, resposta: f.resposta })) : valor;
    else if (SEMPRE.has(chave)) novo[chave] = "";
  }
  return `${JSON.stringify(novo, null, 2)}\n`;
}

/** O arquivo do site com os nomes do banco, sem os vazios. */
export function camposDoArquivo(arquivo) {
  const post = JSON.parse(arquivo);
  const conhecidos = new Map(CAMPOS);
  const estranho = Object.keys(post).find((k) => !conhecidos.has(k));
  if (estranho) throw new Falha("campo_desconhecido", "O arquivo tem um campo que o SaaS não conhece.");
  return Object.fromEntries(Object.entries(post).filter(([, v]) => !vazio(v)).map(([k, v]) => [conhecidos.get(k), v]));
}

/** A troca de frase de um link aceito. O trecho tem de aparecer uma vez só; nada além dele muda. */
export function aplicarLink(arquivo, link, endereco) {
  const post = JSON.parse(arquivo);
  const partes = post.corpo.split(link.trecho_antes);
  if (partes.length !== 2) throw new Falha("link", "A frase que recebe o link mudou no texto de origem. Aceite o link de novo e peça outra vez.");
  if (!link.trecho_depois.includes(`/blog/${endereco}/`)) throw new Falha("link", "O link aceito não aponta para este texto.");
  post.corpo = partes.join(link.trecho_depois);
  return `${JSON.stringify(post, null, 2)}\n`;
}

const queBarram = (itens) => itens.filter((i) => i.nivel === "barra");
const motivoDa = (barra, onde) => new Falha("checagem", `${onde}: ${barra.map((i) => i.mensagem).join(" ")}`.slice(0, 480));

/** A mesma checagem da tela, com o texto que vai ao site e o índice do site de agora. */
export function checarPost(pedido, arquivoAtual, indice, hoje) {
  const { post, checagem, imagens: registradas } = pedido;
  const noAr = arquivoAtual ? { ...vazios, ...camposDoArquivo(arquivoAtual), relacao_comercial: checagem.relacao_no_ar } : null;
  const barra = queBarram(checarTexto({ ...post, relacao_comercial: checagem.relacao_comercial }, pedido.modo, {
    aberto: {
      texto: { endereco: pedido.endereco, situacao: noAr ? "no_ar" : "rascunho", publicado: post.publicado, hora: post.hora, atualizado: noAr?.atualizado ?? null },
      ficha: checagem.tipo_texto ? { tipo_texto: checagem.tipo_texto } : null,
      imagens: registradas,
      autorizacoes: checagem.autor_ok ? [{ autor: post.autor }] : [],
    },
    noAr,
    links: pedido.links_de_entrada.map((l) => ({ de_texto: l.de_texto, de_endereco: l.de_endereco, vai_na_publicacao: true })),
    numeros: checagem.numeros,
    indice,
    enderecos: new Map(),
    hoje,
  }));
  if (barra.length) throw motivoDa(barra, "A checagem do site barrou");
}
const vazios = Object.fromEntries(CAMPOS.map(([, b]) => [b, null]));

/** O texto de origem, já com a troca: não pode ganhar nenhum defeito que não tinha. */
export function checarOrigem(endereco, antes, depois, indice, destino, hoje) {
  const [noAr, campos] = [antes, depois].map((a) => ({ ...vazios, ...camposDoArquivo(a), relacao_comercial: null }));
  const rota = `/blog/${destino.endereco}/`;
  const comDestino = indice.posts.some((p) => p.slug === destino.endereco) ? indice : {
    ...indice, rotas: [...indice.rotas, rota],
    posts: [...indice.posts, { slug: destino.endereco, titulo: destino.titulo, tituloSeo: destino.titulo_seo ?? "", descricao: destino.descricao ?? "", publicado: hoje, atualizado: hoje, links: [] }],
  };
  const barra = queBarram(checarTexto(campos, "correcao", {
    aberto: { texto: { endereco, situacao: "no_ar", publicado: noAr.publicado, hora: noAr.hora, atualizado: noAr.atualizado }, ficha: null, imagens: [], autorizacoes: campos.autor ? [{ autor: campos.autor }] : [] },
    noAr, links: [], numeros: [], indice: comDestino, enderecos: new Map(), hoje,
  }));
  if (barra.length) throw motivoDa(barra, "O link criaria um problema no texto de origem");
}

const PASTA_DE_IMAGENS = /^\/wp-content\/uploads\/20[0-9]{2}\/(?:0[1-9]|1[0-2])\/[a-z0-9]+(?:-[a-z0-9]+)*-([0-9a-f]{8})\.(jpg|png|webp|avif|gif)$/;
const TIPO = { jpg: "image/jpeg", png: "image/png", webp: "image/webp", avif: "image/avif", gif: "image/gif" };
/** As imagens guardadas no SaaS que o post usa: só estas vão ao site. */
export function imagensDoPost(pedido) {
  const usadas = new Set([pedido.post.imagem, ...imagens(pedido.post.corpo).map((i) => i.src)].filter(Boolean));
  return pedido.imagens.filter((i) => usadas.has(i.caminho)).map((i) => {
    const m = i.caminho.match(PASTA_DE_IMAGENS);
    if (!m || i.caminho.length > 300 || !/^[0-9a-f]{64}$/.test(i.sha256 ?? "") || m[1] !== i.sha256.slice(0, 8) || TIPO[m[2]] !== i.tipo_mime)
      throw new Falha("imagem", "O caminho de uma imagem do texto está fora do formato. Envie a imagem de novo.");
    return i;
  });
}
const COMECO = {
  "image/jpeg": (b) => b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff,
  "image/png": (b) => b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])),
  "image/gif": (b) => /^GIF8[79]a$/.test(b.toString("latin1", 0, 6)),
  "image/webp": (b) => b.toString("latin1", 0, 4) === "RIFF" && b.toString("latin1", 8, 12) === "WEBP",
  "image/avif": (b) => /^ftypavi[fs]$/.test(b.toString("latin1", 4, 12)),
};
export const eDoTipo = (bytes, tipo) => Boolean(COMECO[tipo]?.(bytes));

const semCodigo = (html) => html.replace(/<script\b[\s\S]*?<\/script>/gi, " ").replace(/<style\b[\s\S]*?<\/style>/gi, " ");
const junto = (t) => texto(t).replace(/\s+/g, "");
/** O que falta na página gerada em relação ao texto aprovado. Vazio: está tudo lá. */
export function faltaNaPagina(html, arquivo) {
  const post = JSON.parse(arquivo), falta = [];
  const corpo = semCodigo(html), visivel = junto(corpo);
  const titulo = semEntidades(html.match(/<title>([\s\S]*?)<\/title>/)?.[1] ?? "");
  if (titulo !== `${post.tituloSeo || post.titulo} | MOTIM`) falta.push("título de busca");
  if (semEntidades(html.match(/<meta name="description" content="([^"]*)"/)?.[1] ?? "") !== post.descricao) falta.push("descrição");
  if (!visivel.includes(junto(post.titulo))) falta.push("título");
  if (post.resumo && !visivel.includes(junto(post.resumo))) falta.push("resposta curta");
  if (blocos(post.corpo).some((b) => b.texto && !visivel.includes(b.texto.replace(/\s+/g, "")))) falta.push("parágrafo ou subtítulo");
  const naPagina = new Set(links(corpo).map((l) => l.href));
  if (links(post.corpo).some((l) => l.href && !naPagina.has(l.href))) falta.push("link");
  const base = (src) => src.split("/").pop().replace(/\.[^.]+$/, "");
  if ([post.imagem, ...imagens(post.corpo).map((i) => i.src)].filter(Boolean).some((src) => !corpo.includes(base(src)))) falta.push("imagem");
  if ((post.faq ?? []).some((f) => !visivel.includes(junto(f.pergunta)) || !visivel.includes(junto(f.resposta)))) falta.push("pergunta frequente");
  const dados = [...html.matchAll(/<script type="application\/ld\+json"[^>]*>([\s\S]*?)<\/script>/g)].flatMap((m) => { try { const d = JSON.parse(m[1]); return Array.isArray(d) ? d : d["@graph"] ?? [d]; } catch { return []; } });
  const artigo = dados.find((d) => d["@type"] === "BlogPosting");
  if (!artigo || artigo.headline !== post.titulo || (artigo.datePublished ?? "") !== post.publicado || (artigo.dateModified ?? "") !== (post.atualizado ?? "")) falta.push("dados estruturados");
  return falta;
}
