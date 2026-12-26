// Regras da checagem de um texto do blog. Código puro: recebe o texto e o índice do site e devolve a lista.
// Não lê arquivo, não acessa a rede e não tem dependência, para rodar igual no site, no navegador e no SaaS.
//
// Três níveis: BARRA (verdade, risco ou quebra), AVISA (forma que costuma ajudar) e INFORMA (só contexto).
// Mais LEITURA: o que a máquina não sabe responder e uma pessoa confere e assina.
// O porquê de cada regra está em docs/checagem-geo.md.
//
// Regra nova: rode "npm run checar-geo -- --todos" e leia os casos. Ela entra como AVISA e só vira BARRA sem alarme falso.
import { TAMANHO_MAXIMO, blocos, conferirHtml, imagens, links, semEntidades, texto } from "./html.mjs";
import { dataValida, problemasDeFormato } from "./campos.mjs";

export const VERSAO = 1;
export const TIPOS = {
  definicao: "Definição", metodo: "Método", comparacao: "Comparação", lista: "Lista", opiniao: "Opinião", historia_de_cliente: "História de cliente", noticia_da_casa: "Notícia da casa",
};
export const SITUACOES = ["novo", "atualizacao", "correcao"];
// Em que tipos a falta avisa. Nos outros, não aparece: aviso que acende sempre deixa de ser lido.
const PEDE_FAQ = new Set(["definicao", "metodo", "comparacao"]);
const PEDE_CASE = new Set(["metodo", "historia_de_cliente"]);

const palavras = (t) => (t.match(/[\p{L}\p{N}%$]+/gu) ?? []).length;
const frases = (t) => t.split(/(?<=[.!?])\s+/).filter((f) => f.trim().length > 3).length;
const corta = (t, n = 110) => (t.length > n ? `${t.slice(0, n).trimEnd()}...` : t);
const igualavel = (t) => String(t ?? "").toLowerCase().replace(/[^\p{L}\p{N} ]/gu, "").replace(/\s+/g, " ").trim();
const unicos = (lista) => [...new Set(lista)];

// ---- Afirmações que pedem fonte ----
// Percentual, dinheiro, grandeza (mil, milhões, bilhões) e "3 vezes mais". "100%" fica de fora: quase sempre é jeito de dizer.
const N = "(?<!\\d|\\d[.,])\\d+(?:[.,]\\d+)*", GRANDEZA = "(?:mil|milhão|milhões|bilhão|bilhões|trilhão|trilhões)(?![\\p{L}])";
const NUMERO = new RegExp(`(?:US?\\$|R\\$|€|£)\\s?${N}(?:\\s?(?:${GRANDEZA}|(?:mi|bi)(?![\\p{L}])))?|${N}\\s?(?:%|por cento(?![\\p{L}])|p\\.p\\.)|${N}\\s?${GRANDEZA}|${N}\\s?(?:vezes|x)\\s(?:mais|maior|menos|menor)(?![\\p{L}])`, "giu");
export const chaveDoNumero = (n) => String(n).toLowerCase().replace(/por cento/g, "%").replace(/\s+/g, "");
export const numerosDoTexto = (t) => [...t.matchAll(NUMERO)].map((m) => ({ numero: m[0].trim(), chave: chaveDoNumero(m[0]), trecho: corta(t.slice(Math.max(0, m.index - 50), m.index + 60).trim(), 120) }))
  .filter((n) => n.chave !== "100%");
const ESTUDO = "(?:pesquisa|estudo|levantamento|relatório)s?";
const PESQUISA = new RegExp([
  `(?<![\\p{L}])(?:segundo|de acordo com|conforme)\\s+(?:(?:uma?|o|a|os|as)\\s+)?(?:(?:novo|nova|recente|último|última)\\s+)?${ESTUDO}(?![\\p{L}])`,
  `(?<![\\p{L}])(?<!ferramentas? de )${ESTUDO}(?![\\p{L}])(?:(?!(?<![\\p{L}])que(?![\\p{L}]))[^.!?;:]){0,70}?(?<![\\p{L}])(?:mostr|revel|apont|indic|constat|identific|conclu|comprov)(?:a|am|ou|aram|i|em|iu|íram|iram),?\\s+(?:[^.!?;:]{0,40},\\s+)?(?:que|como|quais|quanto|cerca|\\d)`,
].join("|"), "giu");
const FONTE_PROPRIA = /^\/(?:pesquisa|2-pesquisa|materiais\/|clientes\/)|\/blog\/[^/]*pesquisa/;

/** Para cada bloco do corpo, se a parte do texto (de subtítulo a subtítulo) já citou uma fonte com link até ali. */
function blocosComFonte(corpo, site) {
  let fonte = false;
  const cases = new Set(site.cases ?? []);
  const eFonte = (l) => l.texto && ((/^https?:\/\//i.test(l.href) && !/^https?:\/\/([\w-]+\.)*motim\.cc/i.test(l.href)) || FONTE_PROPRIA.test(l.href) || cases.has(l.href.split(/[#?]/)[0]));
  const lista = blocos(corpo).map((b) => {
    const titulo = /^h[1-6]$/.test(b.tipo);
    if (titulo) fonte = false;
    if (links(b.html).some(eFonte)) fonte = true;
    return { ...b, titulo, fonte };
  });
  // "Fonte: ..." logo depois vale para o bloco de cima.
  lista.forEach((b, n) => { if (!b.fonte && !b.titulo && /^fontes?\s*:/i.test(lista[n + 1]?.texto ?? "") && lista[n + 1].fonte) b.fonte = true; });
  return lista;
}

const FRASES_FEITAS = /nos dias de hoje|no mundo (?:atual|de hoje|cada vez mais)|em um mundo (?:cada vez|onde|em que)|no cenário atual|é importante (?:ressaltar|destacar|lembrar|frisar)|vale (?:ressaltar|destacar|lembrar) que|não é segredo que|em suma|dito isso|sem sombra de dúvida|mergulh(?:e|ar|amos) (?:no|na|em) (?:universo|mundo)/giu;
const JARGAO = /(?<![\p{L}])(?:awareness|buzz|mídia espontânea|engajar|viralizar|storytelling)(?![\p{L}])/giu;
const DEPENDE = /^(?:isso|isto|el[ea]s?|ess[ea]s?|est[ea]s?|dess[ea]s?|dest[ea]s?|ness[ea]s?|nest[ea]s?|disso|nisso|aqui|como vimos|confira|veja)(?![\p{L}])/iu;
// "TODO" só em maiúsculas: sem isso, a palavra "todo" acusa 79 textos.
const RASCUNHO = [
  [/(?<![\p{L}])(?:TODO(?!\s+(?:MUNDO|DIA|ANO|MÊS|O|A)(?![\p{L}]))|TBD|FIXME)(?![\p{L}])/gu, "marca de rascunho"],
  [/(?<![\p{L}\d])XXX+(?![\p{L}])/gu, "marca de rascunho"],
  [/lorem ipsum/gi, "texto provisório"],
  [/[[(](?:(?:inserir|preencher|colocar|checar|verificar|conferir|completar|incluir)(?:\s[^\])]{0,60})?|(?:link|fonte|imagem|print|nome|dado|número)(?: aqui)?)\]|\((?:inserir|preencher|checar|completar)\s[^)]{0,60}\)/gi, "instrução de rascunho"],
  [/\?{3,}/g, "interrogações de rascunho"],
  [/\{\{[^}]*\}\}/g, "campo de modelo"],
];
const SOBRA = [
  [/mso-|\bMso[A-Z]\w+|<\/?[owv]:|\[if [^\]]*\]|\[endif\]/g, "sobra do Word"],
  [/docs-internal-guid/g, "sobra do Google Docs"],
  [/\ufffd|Ã[£§©¡³ºª­]|Â[ºª ]|â€/g, "letra quebrada"],
  [/<(?:p|li)>\s*[·•▪●◦]/g, "lista colada como texto"],
];
// O aviso ao leitor tem de declarar a relação. Só falar de publicidade não serve: 38 dos 204 textos falam.
const DECLARACAO = /(?:conteúdo|texto|artigo|post|publicação|matéria)\s+(?:foi\s+|é\s+)?patrocinad[oa]\s+(?:por|pel[oa]s?)(?![\p{L}])|(?<![\p{L}])(?:em|uma) parceria paga com(?![\p{L}])|(?<![\p{L}])est[ea] (?:conteúdo|texto|artigo|post|publicação|matéria)?\s*é (?:um |uma )?(?:publieditorial|publipost|publicidade|conteúdo pago)(?![\p{L}])/iu;
const ROTULO_DE_PUBLICIDADE = /^(?:publicidade|publieditorial|publipost|conteúdo patrocinado)(?:\s*[:.]|$)/iu;
const NUMERO_SOLTO = /(?<![\p{L}\d.,])\d{1,6}(?:[.,]\d{1,3})? (?:em cada|pontos percentuais)(?: \d{1,6})?|(?<![\p{L}\d.,])\d{1,4}(?:[.,]\d{1,2})?x(?![\p{L}\d])/giu;
/** Um endereço sem o que não muda o destino: https, www, caixa do domínio e barra do fim. */
const mesmoDestino = (href) => {
  const [, dominio, resto] = String(href ?? "").trim().match(/^(?:https?:)?\/\/([^/?#]*)([^]*)$/i) ?? [, "", String(href ?? "").trim()];
  return dominio.toLowerCase().replace(/^www\./, "") + resto.replace(/\/(?=$|[?#])/, "");
};

/**
 * Confere um texto.
 * @param {object} entrada
 * @param {string} entrada.slug endereço do texto, sem /blog/
 * @param {object} entrada.post os campos do post, como em src/data/posts/
 * @param {object} entrada.site índice do site (scripts/checagem/indice.mjs)
 * @param {"novo"|"atualizacao"|"correcao"} entrada.situacao correção só barra o defeito que ela mesma criou
 * @param {object} [entrada.anterior] o texto que está no site. Obrigatório na correção
 * @param {object} [entrada.ficha] { tipo, provas: [{ numero?, trecho?, fonte, case?, autorizada? }], exemplos: [numero], imagens: { src: origem }, entradas: [slug], linksPagos: [href], relacaoComercial, autorOk }
 * @param {Record<string, {largura:number, altura:number}>} [entrada.medidas] tamanho das imagens, quando se sabe
 * @param {string} [entrada.hoje] AAAA-MM-DD
 */
export function checar({ slug, post, site, situacao, anterior, ficha = {}, medidas = {}, hoje = new Date().toISOString().slice(0, 10) }) {
  if (!SITUACOES.includes(situacao)) throw new Error(`checar: situação desconhecida: ${situacao}`);
  if (!Array.isArray(site?.rotas) || !Array.isArray(site?.posts) || !site.rotas.length) throw new Error("checar: falta o índice do site");
  if (ficha.tipo !== undefined && !Object.hasOwn(TIPOS, ficha.tipo)) throw new Error(`checar: tipo de texto desconhecido: ${ficha.tipo}`);
  if (situacao === "correcao" && !anterior) throw new Error("checar: a correção precisa do texto que está no site");
  // Texto gigante não é texto: para antes das regras, que ficariam lentas.
  const tamanho = Object.values(post).map((v) => (typeof v === "string" ? v : JSON.stringify(v) ?? "")).join("").length;
  if (tamanho > TAMANHO_MAXIMO) return { versao: VERSAO, situacao, barrado: true, itens: [{ nivel: "barra", regra: "campos", chave: "campos:tamanho", mensagem: `O texto tem ${tamanho} caracteres, e o limite é ${TAMANHO_MAXIMO}.` }] };
  const itens = analisar({ slug, post, site, situacao, anterior, ficha, medidas, hoje });
  if (situacao === "correcao") {
    // O que já estava no texto antigo não barra: vira lista de melhorias. Conta por ocorrência: o segundo link quebrado igual ao primeiro é defeito novo.
    // Casa primeiro o trecho idêntico e depois só o tipo do defeito, para apontar como novo o que de fato é novo.
    // No HTML vale só o trecho idêntico: um "<" solto antigo não pode liberar uma marcação perigosa.
    const antes = analisar({ slug, post: anterior, site, situacao: "atualizacao", anterior, ficha, medidas, hoje }).filter((i) => i.nivel === "barra");
    for (const igual of [(a, b) => a.chave === b.chave && a.trecho === b.trecho, (a, b) => a.regra !== "html" && a.chave === b.chave]) for (const i of itens) {
      const n = i.nivel === "barra" ? antes.findIndex((a) => igual(a, i)) : -1;
      if (n < 0) continue;
      antes.splice(n, 1);
      i.nivel = "avisa";
      i.antigo = true;
    }
  }
  return { versao: VERSAO, situacao, itens, barrado: itens.some((i) => i.nivel === "barra") };
}

function analisar({ slug, post, site, situacao, anterior, ficha, medidas, hoje }) {
  const itens = [];
  const item = (nivel, regra, mensagem, chave = "", trecho = "") => itens.push({ nivel, regra, mensagem, chave: `${regra}:${chave}`, ...(trecho && { trecho: corta(trecho, 160) }) });
  const barra = (...a) => item("barra", ...a), avisa = (...a) => item("avisa", ...a), informa = (...a) => item("informa", ...a), leitura = (...a) => item("leitura", ...a);

  const novo = situacao === "novo";
  const tipo = ficha.tipo;
  const campo = (nome) => (typeof post[nome] === "string" ? post[nome].trim() : "");
  const corpo = typeof post.corpo === "string" ? post.corpo : "";
  const corpoTexto = texto(corpo);
  const faq = Array.isArray(post.faq) ? post.faq.map((f) => ({ pergunta: String(f?.pergunta ?? "").trim(), resposta: String(f?.resposta ?? "").trim() })) : [];
  const titulo = campo("titulo"), tituloSeo = campo("tituloSeo") || titulo, descricao = campo("descricao"), resumo = campo("resumo"), capaAlt = campo("capaAlt");
  const camposDeTexto = { título: titulo, "título de busca": tituloSeo, descrição: descricao, "resposta curta": resumo, "descrição da capa": capaAlt, ...Object.fromEntries(faq.flatMap((f, n) => [[`pergunta ${n + 1}`, f.pergunta], [`resposta ${n + 1}`, f.resposta]])) };
  const tudo = [...Object.values(camposDeTexto), corpoTexto].join(" ");
  const altsDoCorpo = imagens(corpo).map((i) => i.alt).filter(Boolean);
  const comAlts = [tudo, ...altsDoCorpo].join(" \n ");
  const partes = blocosComFonte(corpo, site);
  const total = palavras(corpoTexto);

  // ---- Campos, datas e endereço ----
  for (const [nome, valor] of [["título", titulo], ["título de busca", campo("tituloSeo")], ["descrição", descricao], ["corpo", corpoTexto]]) if (!valor) barra("campos", `Falta preencher: ${nome}.`, nome);
  if (novo && !tipo) barra("campos", "Falta o tipo do texto na ficha.", "tipo");
  for (const p of problemasDeFormato(slug, post)) barra("campos", `Campo com formato errado: ${p}.`, p);
  if (!post.atualizado) barra("datas", "Falta a data de atualização.", "falta");
  else if (dataValida(post.publicado) && dataValida(post.atualizado)) {
    if (post.atualizado < post.publicado) barra("datas", "A data de atualização é anterior à de publicação.", "ordem");
    if (post.atualizado > hoje || post.publicado > hoje) barra("datas", "Há data no futuro.", "futuro");
  }
  if (anterior && !novo) {
    const semDatas = ({ publicado, atualizado, hora, ...resto }) => JSON.stringify(Object.entries(resto).filter(([, v]) => v !== undefined && v !== "").sort(([a], [b]) => a.localeCompare(b)));
    if (anterior.publicado && post.publicado !== anterior.publicado) barra("datas", `A data de publicação mudou de ${anterior.publicado} para ${post.publicado}. Ela não muda depois que o texto sai.`, `publicado:${post.publicado}`);
    if (post.atualizado && post.atualizado !== anterior.atualizado) {
      if (semDatas(post) === semDatas(anterior)) barra("datas", "A data de atualização mudou, e o texto não.", `sem-mudanca:${post.atualizado}`);
      else if (situacao === "correcao") avisa("datas", "Correção pequena não pede data nova. Se o conteúdo mudou, publique como atualização.", "correcao");
    } else if (situacao === "atualizacao" && semDatas(post) !== semDatas(anterior)) avisa("datas", "O texto mudou, e a data de atualização é a mesma. Se a mudança é de conteúdo, ponha a data de hoje.", "mesma");
  }
  if (novo && (site.posts.some((p) => p.slug === slug) || site.rotas.includes(`/blog/${slug}/`))) barra("endereco", `Já existe um texto em /blog/${slug}/.`, slug);
  else if (novo && Object.hasOwn(site.redirecionados ?? {}, `/blog/${slug}`)) barra("endereco", `O endereço /blog/${slug}/ já foi usado e hoje leva para ${site.redirecionados[`/blog/${slug}`]}. Escolha outro.`, slug);

  // ---- Título e descrição de busca ----
  if (tituloSeo) {
    const naAba = `${tituloSeo} | MOTIM`;
    if (naAba.length > 65) avisa("titulo", `O título na busca tem ${naAba.length} caracteres com " | MOTIM" (até 65).`);
    const igual = site.posts.find((p) => p.slug !== slug && igualavel(p.tituloSeo || p.titulo) === igualavel(tituloSeo)) ?? (site.paginas ?? []).find((p) => igualavel(p.titulo) === igualavel(tituloSeo));
    if (igual) barra("titulo-repetido", `O título de busca é igual ao de ${igual.slug ? `/blog/${igual.slug}/` : igual.rota}.`, igual.slug ?? igual.rota);
  }
  if (descricao) {
    if (descricao.length < 120 || descricao.length > 160) avisa("descricao", `A descrição tem ${descricao.length} caracteres (de 120 a 160).`, "tamanho");
    if (!/[.!?]$/.test(descricao)) avisa("descricao", "A descrição não termina em frase inteira.", "fim");
    const p1 = partes.find((b) => b.tipo === "p" && b.texto)?.texto ?? "";
    if (resumo && (igualavel(resumo).includes(igualavel(descricao)) || igualavel(descricao).includes(igualavel(resumo)))) avisa("descricao", "A resposta curta repete a descrição. Escreva as duas com textos diferentes.", "resumo");
    else if (descricao.length > 60 && igualavel(p1).startsWith(igualavel(descricao).slice(0, 80))) avisa("descricao", "A descrição repete o começo do primeiro parágrafo.", "abertura");
  }

  // ---- HTML permitido, vazios e sobras ----
  for (const [nome, valor] of Object.entries(camposDeTexto)) for (const m of valor.matchAll(/<[a-z/!][^<]{0,100}/gi)) barra("html", `O campo ${nome} tem marcação de HTML. Ele é só texto.`, `campo:${nome}`, m[0]);
  for (const p of conferirHtml(corpo)) barra("html", p.mensagem, p.chave, p.trecho);
  for (const m of corpo.matchAll(/<(h[2-4]|ul|ol|li|table|figure|blockquote)\b[^<>]*>((?:\s|&nbsp;|<\/?(?:p|li|strong|em|br|tr|td|tbody)\b[^<>]*>)*)<\/\1>/gi)) barra("vazio", `Há ${/^h/i.test(m[1]) ? "um subtítulo vazio" : `um elemento <${m[1]}> vazio`}.`, m[1].toLowerCase(), m[0]);
  const pVazios = [...corpo.matchAll(/<p\b[^<>]*>(?:\s|&nbsp;|<br\s*\/?>)*<\/p>/gi)].length;
  if (pVazios) avisa("vazio", `Há ${pVazios} parágrafo(s) vazio(s).`, "p");
  for (const [re, nome] of SOBRA) for (const m of corpo.matchAll(re)) barra("sobra", `Há ${nome} no texto.`, `${nome}:${m[0]}`, corpo.slice(Math.max(0, m.index - 30), m.index + 60));
  for (const [re, nome] of RASCUNHO) for (const m of comAlts.matchAll(re)) barra("rascunho", `Há ${nome}: "${corta(m[0], 60)}".`, m[0], comAlts.slice(Math.max(0, m.index - 40), m.index + 60));
  for (const m of comAlts.matchAll(/[\u2013\u2014\u2015]/g)) barra("travessao", "Há travessão. Troque por vírgula, dois-pontos ou ponto.", "", comAlts.slice(Math.max(0, m.index - 40), m.index + 40).trim());

  // ---- Links ----
  const rotas = new Set(site.rotas), arquivos = new Set(site.arquivos ?? []);
  const todosOsLinks = links(corpo);
  const internos = [];
  for (const l of todosOsLinks) {
    const href = l.href, nome = l.texto || href;
    if (!l.texto && !l.temImagem) barra("link", "Há link sem texto.", `vazio:${href}`, href);
    if (/^http:\/\//i.test(href)) barra("link", `O link "${corta(nome, 50)}" não usa https.`, `http:${href}`, href);
    if (/^https?:\/\/(?:blog|conteudos?|explorar|pesquisarp|click\w*)\.motim\.cc/i.test(href)) barra("link", `O link "${corta(nome, 50)}" leva a um endereço antigo da MOTIM, que sai do ar.`, `antigo:${href}`, href);
    const caminho = href.replace(/^https?:\/\/(?:www\.)?motim\.cc(?=[/?#]|$)/i, "") || "/";
    if (!caminho.startsWith("/")) continue;
    const limpo = caminho.split(/[#?]/)[0] || "/";
    internos.push(limpo);
    if (/(?:^|\s)(?:nofollow|sponsored|ugc)(?:\s|$)/.test(l.rel)) barra("link", `O link interno "${corta(nome, 50)}" pede ao Google que não siga a página.`, `nofollow:${limpo}`, href);
    if (href !== caminho && /^https?:/i.test(href)) avisa("link", `O link "${corta(nome, 50)}" pode ser escrito só como ${caminho}.`, `absoluto:${href}`);
    if (rotas.has(limpo) || arquivos.has(limpo)) continue;
    if (/\.[a-z0-9]+$/i.test(limpo)) { if (site.arquivos) barra("link", `O arquivo ${limpo} não existe no site.`, `quebrado:${limpo}`); continue; }
    const destino = (site.redirecionados ?? {})[limpo.replace(/\/$/, "")];
    barra("link", destino ? `O link ${limpo} passa por redirecionamento. Use ${destino}.` : rotas.has(`${limpo}/`) ? `O link ${limpo} está sem a barra no fim.` : `O link ${limpo} leva a uma página que não existe.`, `quebrado:${limpo}`, nome);
  }
  for (const pago of ficha.linksPagos ?? []) {
    const achados = todosOsLinks.filter((l) => mesmoDestino(l.href) === mesmoDestino(pago));
    if (!achados.length) barra("comercial", `O link pago ${pago} não foi achado no texto. Confira o endereço na ficha.`, `falta:${pago}`);
    if (achados.some((l) => !/(?:^|\s)sponsored(?:\s|$)/.test(l.rel))) barra("comercial", `O link ${pago} é pago ou trocado e precisa sair marcado como patrocinado.`, `link:${pago}`);
  }
  if (ficha.relacaoComercial && !DECLARACAO.test(corpoTexto) && !partes.some((b) => ROTULO_DE_PUBLICIDADE.test(b.texto))) barra("comercial", "O texto tem relação comercial, e ela não está dita ao leitor. Declare no corpo, por exemplo: \"Conteúdo patrocinado por\" e o nome, ou um parágrafo que comece por \"Publicidade:\".", "aviso");

  // ---- Links que faltam ----
  const paraServico = campo("servico") || internos.some((h) => (site.servicos ?? []).includes(h) || h === "/servicos/");
  const paraGuia = campo("guia") || internos.some((h) => h.startsWith("/guias/"));
  if (campo("servico") && !(site.servicos ?? []).includes(campo("servico"))) barra("link", `O serviço do "Leia também" não existe: ${campo("servico")}.`, `servico:${campo("servico")}`);
  if (campo("guia") && !(site.guias ?? []).includes(`/guias/${campo("guia")}/`)) barra("link", `O guia do "Leia também" não existe: ${campo("guia")}.`, `guia:${campo("guia")}`);
  if (!paraServico && tipo !== "noticia_da_casa") avisa("links-de-saida", "Falta link para uma página de serviço.", "servico");
  if (!paraGuia && tipo !== "noticia_da_casa") avisa("links-de-saida", "Falta link para um guia.", "guia");
  if (PEDE_CASE.has(tipo) && !internos.some((h) => (site.cases ?? []).includes(h) || h === "/clientes/")) avisa("links-de-saida", `Texto do tipo "${TIPOS[tipo]}" costuma pedir link para um case.`, "case");
  // Vale o link que já existe no site e o que a pessoa aceitou agora, desde que o outro texto exista e não seja este mesmo.
  const aceitos = (ficha.entradas ?? []).filter((s) => s !== slug && site.posts.some((p) => p.slug === s));
  const existentes = site.posts.filter((p) => p.slug !== slug && (p.links ?? []).includes(`/blog/${slug}/`));
  if (!aceitos.length && !existentes.length && tipo !== "noticia_da_casa") (novo ? barra : avisa)("entrada", "Nenhum outro texto aponta para este. Aceite ao menos uma sugestão de link em um texto que já existe.");

  // ---- Fonte dos números e das pesquisas ----
  const provas = ficha.provas ?? [];
  for (const p of provas) if (p.autorizada === false || (p.case && p.autorizada !== true)) barra("autorizacao", `A prova "${corta(String(p.numero ?? p.fonte ?? ""), 60)}" não tem autorização de uso.`, String(p.numero ?? p.fonte ?? ""));
  const comFonte = new Set([...provas.filter((p) => p.numero && String(p.fonte ?? "").trim()).map((p) => chaveDoNumero(p.numero)), ...(ficha.exemplos ?? []).map(chaveDoNumero)]);
  const noCorpo = new Set();
  const jaLigados = new Set(); // números que já apareceram, mais acima no texto, com o link da fonte
  const todosOsNumeros = [];
  for (const b of partes) {
    if (b.titulo) continue;
    for (const n of numerosDoTexto(b.texto)) {
      noCorpo.add(n.chave);
      todosOsNumeros.push(n.numero);
      if (b.fonte) jaLigados.add(n.chave);
      else if (comFonte.has(n.chave)) continue;
      else if (jaLigados.has(n.chave)) avisa("numero-repetido", `O número ${n.numero} se repete longe do link da fonte. Confira se é o mesmo dado e, se der, repita o link.`, n.chave, n.trecho);
      else barra("numero-sem-fonte", `O número ${n.numero} não tem fonte. Ponha o link da fonte no trecho, registre a fonte ou marque como exemplo de conta.`, n.chave, n.trecho);
    }
    for (const m of b.texto.matchAll(PESQUISA)) if (!b.fonte && !provas.some((p) => p.trecho && b.texto.includes(p.trecho))) barra("pesquisa-sem-fonte", "O texto cita uma pesquisa sem dizer onde ela está. Ponha o link.", "", b.texto.slice(Math.max(0, m.index - 20), m.index + 110));
  }
  // Gráfico em uma parte que já tem o link da fonte está coberto por ela.
  const altsComFonte = new Set(partes.filter((b) => b.fonte).flatMap((b) => imagens(b.html).map((i) => i.alt)));
  const foraDoCorpo = [...Object.entries(camposDeTexto), ...partes.filter((b) => b.titulo).map((b) => ["subtítulo", b.texto]), ...altsDoCorpo.map((a) => ["descrição de imagem", a])];
  for (const [nome, valor] of foraDoCorpo) for (const n of numerosDoTexto(valor)) {
    todosOsNumeros.push(n.numero);
    if (nome === "descrição de imagem" && altsComFonte.has(valor)) continue;
    if (!noCorpo.has(n.chave) && !comFonte.has(n.chave)) barra("numero-sem-fonte", `O número ${n.numero}, no campo ${nome}, não aparece no corpo nem tem fonte registrada.`, `${nome}:${n.chave}`, n.trecho);
  }
  for (const m of comAlts.matchAll(NUMERO_SOLTO)) todosOsNumeros.push(m[0]); // formas que não barram, mas uma pessoa confere
  if (!/\d/.test(tudo)) avisa("sem-numero", "O texto não traz nenhum número. Um dado próprio, com fonte e período, costuma ajudar.");
  else if (todosOsNumeros.length && !/\b(?:19|20)\d\d\b|trimestre|semestre|\bmeses\b|\bciclo\b/i.test(tudo)) avisa("sem-periodo", "Há números, mas nenhum período (ano, trimestre, semestre ou meses).");
  if (todosOsNumeros.length) leitura("numeros", `Confira cada número na fonte e a autorização de uso do case: ${unicos(todosOsNumeros).slice(0, 25).join("; ")}${unicos(todosOsNumeros).length > 25 ? "; ..." : ""}.`);

  // ---- Abertura ----
  const abertura = resumo || partes.find((b) => b.tipo === "p" && b.texto)?.texto || "";
  if (!resumo) avisa("abertura", "Falta a resposta curta, que aparece no alto da página.", "resumo");
  if (abertura) {
    const n = frases(abertura), w = palavras(abertura);
    if (n > 4 || w > 90) avisa("abertura", `A abertura tem ${n} frases e ${w} palavras. A resposta direta cabe em 2 ou 3 frases, até cerca de 60 palavras.`, "longa");
    else if (w < 15) avisa("abertura", `A abertura tem só ${w} palavras: curta demais para responder a pergunta sozinha.`, "curta");
    if (DEPENDE.test(abertura)) avisa("abertura", "A abertura começa por uma palavra que depende de contexto. Ela precisa se sustentar sozinha.", "depende");
    leitura("abertura", `A abertura responde a pergunta do título? "${corta(abertura, 160)}"`);
  }

  // ---- Subtítulos e partes ----
  const titulos = [...corpo.matchAll(/<h([1-6])\b[^<>]*>([\s\S]*?)<\/h\1>/gi)].map((m) => ({ n: Number(m[1]), texto: texto(m[2]) }));
  let nivelAnterior = 1;
  for (const t of titulos) {
    if (t.n > nivelAnterior + 1) { avisa("titulos", `A ordem dos subtítulos pula de h${nivelAnterior} para h${t.n} em "${corta(t.texto, 50)}".`, "ordem"); break; }
    nivelAnterior = t.n;
  }
  const h2 = titulos.filter((t) => t.n === 2 && t.texto);
  if (!h2.length && total > 300) avisa("titulos", "O texto não tem subtítulos (h2).", "falta");
  const dependem = partes.filter((b, n) => b.tipo === "p" && partes[n - 1]?.titulo && DEPENDE.test(b.texto));
  if (dependem.length) avisa("parte-dependente", `${dependem.length} parte(s) do texto começam por "isso", "ele" ou parecido, e perdem o sentido quando lidas sozinhas.`, "", dependem[0].texto);
  if ((tipo === "comparacao" || /diferença|\bversus\b|\bvs\.?(?![\p{L}])|\bx\b/iu.test(titulo)) && !/<(?:table|ul|ol)\b/i.test(corpo)) avisa("comparacao", "O texto compara coisas e não tem tabela nem lista.");

  // ---- Perguntas frequentes ----
  if (PEDE_FAQ.has(tipo) && faq.length < 3) avisa("faq", `O texto tem ${faq.length} pergunta(s) frequente(s). Em "${TIPOS[tipo]}", três ou mais costumam ajudar.`, "falta");
  faq.forEach((f, n) => {
    if (!f.pergunta || !f.resposta) barra("campos", `A pergunta frequente ${n + 1} está sem ${f.pergunta ? "resposta" : "pergunta"}.`, `faq:${n}`);
    else if (frases(f.resposta) > 4 || palavras(f.resposta) > 90) avisa("faq", `Resposta longa: "${corta(f.pergunta, 60)}".`, `longa:${n}`);
    else if (palavras(f.resposta) < 12) avisa("faq", `Resposta curta demais para se sustentar sozinha: "${corta(f.pergunta, 60)}".`, `curta:${n}`);
  });

  // ---- Imagens ----
  const antigas = new Set(anterior ? [anterior.imagem, ...imagens(anterior.corpo).map((i) => i.src)] : []);
  const capa = campo("imagem");
  const lista = [...(capa ? [{ src: capa, alt: capaAlt, capa: true }] : []), ...imagens(corpo)];
  if (!capa) avisa("imagem", "O texto está sem capa.", "sem-capa");
  else if (!/^\/wp-content\/[^\s"<>\\]+$/.test(capa) || capa.includes("..")) barra("imagem", "A capa precisa ser uma imagem guardada no site.", `endereco:${capa}`);
  for (const i of lista) {
    const nome = i.capa ? "A capa" : `A imagem ${corta(i.src.split("/").pop() ?? "", 50)}`;
    // A capa sem descrição própria usa o título: nos textos que já saíram, é só um aviso.
    if (!i.alt) (i.capa && antigas.has(i.src) ? avisa : barra)("imagem", `${nome} está sem descrição.`, `alt:${i.src}`);
    if (site.arquivos && i.src.startsWith("/") && !arquivos.has(i.src)) barra("imagem", `${nome} não existe no site.`, `falta:${i.src}`);
    if (!antigas.has(i.src) && !String(ficha.imagens?.[i.src] ?? "").trim()) barra("imagem", `${nome} está sem origem registrada (quem fez ou de onde veio).`, `origem:${i.src}`);
    const m = medidas[i.src];
    if (i.capa && m && (m.largura < 1200 || Math.abs(m.largura / m.altura - 16 / 9) > 0.05)) avisa("imagem", `A capa tem ${m.largura} por ${m.altura}. O Google pede ao menos 1.200 de largura, em 16 por 9, para mostrar a imagem grande.`, "medida");
  }

  // ---- Assinatura ----
  const autor = campo("autor");
  if (autor && !(site.autores ?? []).includes(autor)) barra("autor", `Quem assina ("${autor}") não está cadastrado no site.`, autor);
  else if (autor && ficha.autorOk !== true && anterior?.autor !== autor) barra("autor", "Falta registrar o OK de quem assina o texto.", `ok:${autor}`);
  else if (autor) leitura("autor", `${autor} leu o texto e concordou em assinar?`);

  // ---- Forma ----
  const feitas = unicos([...corpoTexto.matchAll(FRASES_FEITAS)].map((m) => m[0].toLowerCase()));
  if (feitas.length) avisa("frase-feita", `Frase feita: ${feitas.join("; ")}.`);
  const jargao = unicos([...corpoTexto.matchAll(JARGAO)].map((m) => m[0].toLowerCase()));
  if (jargao.length) avisa("jargao", `Jargão de agência: ${jargao.join(", ")}. Prefira a língua do negócio de quem lê.`);
  if (!/motim/i.test(corpoTexto + resumo)) avisa("marca", "A MOTIM não aparece no texto. Cite ao menos uma vez, com o que ela faz e para quem.");
  for (const [certo, re] of [["Share of Voice", /share[ -]of[ -]voice|\bsov\b/gi], ["Tier 1", /tier[ -]1|tier one|tier um/gi]]) {
    const fora = (corpoTexto.match(re) ?? []).filter((x) => x !== certo);
    if (fora.length) avisa("grafia", `"${certo}" aparece escrito de outro jeito: ${unicos(fora).join(", ")}.`, certo);
  }
  if (internos.filter((h) => h === "/contato/").length > 2) avisa("chamada", "Há mais de dois links de contato no corpo. Deixe uma chamada só, ligada ao tema.");
  if (/(?:melhores|principais|maiores|top \d+)\b[^.]{0,40}(?:agências|assessorias|empresas de (?:pr|rp|comunicação|relações))/iu.test(titulo) && /motim/i.test(tudo)) avisa("lista-propria", "Lista de \"melhores\" que inclui a MOTIM: o Google avisou que esse formato está sob atenção. Diga que a lista é nossa e qual foi o critério.");

  // ---- Leitura e contexto ----
  const pagos = unicos((tudo.match(/patrocinad\p{L}+|publieditorial|publipost|branded content|mídia paga|influenciador\p{L}*|impulsionad\p{L}+/giu) ?? []).map((x) => x.toLowerCase()));
  if (pagos.length) leitura("midia-paga", `O texto fala de mídia paga (${pagos.join(", ")}). Ela está dita como paga e fora da soma do resultado de imprensa?`);
  leitura("pessoas", "Pessoas de clientes aparecem pelo cargo, sem nome?");
  const promessas = unicos(tudo.match(/garantimos|garantia de resultado|prometemos|em até \d+ (?:dias|semanas|meses)|R\$\s?[\d.,]+(?:\s?(?:mil|milhões))?/gi) ?? []);
  if (promessas.length) leitura("promessas", `Preço, prazo ou promessa: cada um foi aprovado? ${promessas.slice(0, 10).join("; ")}.`);
  const parecidas = textosParecidos({ slug, titulo: `${titulo} ${tituloSeo}`, site });
  if (parecidas.length) leitura("parecidos", `Este texto disputa a mesma busca de uma destas páginas? ${parecidas.slice(0, 5).map((p) => `${p.rota} ("${p.titulo}")`).join("; ")}.`);

  informa("tamanho", `${total} palavras no corpo${h2.length ? `, ${h2.length} subtítulo(s), ${h2.filter((t) => t.texto.endsWith("?")).length} em forma de pergunta` : ""}.`);
  const anos = unicos((corpoTexto.match(/\b20[0-2]\d\b/g) ?? []).map(Number)).filter((a) => a <= Number(hoje.slice(0, 4))).sort((a, b) => a - b);
  if (anos.length) informa("idade", `Anos citados: ${anos.join(", ")}.${anos[0] <= Number(hoje.slice(0, 4)) - 3 ? " Confirme se o dado mais antigo ainda vale." : ""}`);
  return itens;
}

const VAZIAS = new Set("a o e de da do das dos em para por com que como um uma os as no na nos nas seu sua é ao à ou se mais entre sobre quando qual quais".split(" "));
const termos = (t) => new Set((semEntidades(t).toLowerCase().match(/[\p{L}\p{N}]+/gu) ?? []).filter((w) => w.length > 2 && !VAZIAS.has(w)));
/** Páginas com título parecido, da mais para a menos parecida. */
export function textosParecidos({ slug, titulo, site }) {
  const meus = termos(titulo);
  if (!meus.size) return [];
  return [...site.posts.filter((p) => p.slug !== slug).map((p) => ({ rota: `/blog/${p.slug}/`, titulo: p.titulo })), ...(site.paginas ?? [])]
    .map((p) => {
      const t = termos(p.titulo), comuns = [...meus].filter((w) => t.has(w)).length;
      return { ...p, comuns, nota: comuns / (Math.min(meus.size, t.size) || 1) };
    })
    .filter((p) => p.comuns >= 2 && p.nota >= 0.5)
    .sort((a, b) => b.nota - a.nota || b.comuns - a.comuns)
    .map(({ rota, titulo: t }) => ({ rota, titulo: t }));
}
