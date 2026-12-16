// Checagem de GEO de um texto de cliente, antes de enviar para aprovação.
// Roda sozinha, sem depender do site de ninguém: lê um rascunho (.md) e a ficha do cliente (.json).
// Uso: node checar.mjs caminho/do/rascunho.md caminho/da/ficha-do-cliente.json
// Sai com 1 se houver item que barra. Os critérios estão no SKILL.md desta pasta.
import { readFileSync } from "node:fs";

const [arquivo, arquivoFicha] = process.argv.slice(2);
if (!arquivo || !arquivoFicha) { console.error("Diga o rascunho (.md) e a ficha do cliente (.json)."); process.exit(2); }
const ficha = JSON.parse(readFileSync(arquivoFicha, "utf8"));
const bruto = readFileSync(arquivo, "utf8").replace(/\r\n/g, "\n");

// Cabeçalho do rascunho: linhas "campo: valor" entre duas linhas de três hifens.
const m = bruto.match(/^---\n([\s\S]*?)\n---\n?([\s\S]*)$/);
if (!m) { console.error("O rascunho precisa começar com o cabeçalho entre duas linhas '---' (veja o modelo-de-rascunho.md)."); process.exit(2); }
const campos = {};
for (const linha of m[1].split("\n")) {
  const c = linha.match(/^([\wÀ-ÿ]+):\s*(.*)$/);
  if (c) campos[c[1]] = c[2].trim().replace(/^"(.*)"$/, "$1");
}
const corpoTodo = m[2].trim();

// Separa o corpo das perguntas frequentes.
const iFaq = corpoTodo.search(/^##\s+Perguntas frequentes\s*$/im);
const corpo = iFaq >= 0 ? corpoTodo.slice(0, iFaq).trim() : corpoTodo;
const faq = [];
if (iFaq >= 0) {
  for (const bloco of corpoTodo.slice(iFaq).split(/^###\s+/m).slice(1)) {
    const [pergunta, ...resto] = bloco.split("\n");
    faq.push({ pergunta: pergunta.trim(), resposta: resto.join(" ").replace(/\s+/g, " ").trim() });
  }
}

const limpo = (t) => t.replace(/!\[[^\]]*\]\([^)]*\)/g, " ").replace(/\[([^\]]+)\]\([^)]*\)/g, "$1").replace(/[*_`>#|]/g, " ").replace(/\s+/g, " ").trim();
const palavras = (t) => (t.match(/[\p{L}\p{N}%$]+/gu) ?? []).length;
const frases = (t) => t.split(/(?<=[.!?])\s+/).filter((f) => f.trim().length > 3).length;
const paragrafos = corpo.split(/\n\s*\n/).map((p) => p.trim()).filter((p) => p && !/^(#|\||[-*] |\d+\. |!\[)/.test(p));
const corpoTexto = limpo(corpo);
const abertura = limpo(campos.resumo ?? paragrafos[0] ?? "");
const tudo = [campos.titulo ?? "", campos.descricao ?? "", abertura, corpoTexto, ...faq.flatMap((f) => [f.pergunta, f.resposta])].join(" ");

const barra = [], avisa = [], conferir = [], ok = [];
const L = { titulo: 65, descricaoMin: 120, descricaoMax: 160, faq: 3, ...(ficha.limites ?? {}) };
const marca = ficha.marca ?? "a marca";

// 1. Resposta direta.
if (!abertura) barra.push("1. Não há abertura: falta o campo resumo ou o primeiro parágrafo.");
else {
  const n = frases(abertura), w = palavras(abertura);
  if (n > 4 || w > 90) barra.push(`1. A abertura tem ${n} frases e ${w} palavras. A resposta direta cabe em 2 ou 3 frases (até cerca de 60 palavras).`);
  else if (w < 15) barra.push(`1. A abertura tem só ${w} palavras: curta demais para responder a pergunta sozinha.`);
  else if (/^(isso|isto|ele|ela|eles|elas|esse|essa|este|esta|nesse|nessa|neste|nesta|aqui|como vimos|confira|veja|neste (post|artigo|texto))\b/i.test(abertura)) barra.push("1. A abertura começa por uma palavra que depende de contexto. Ela precisa se sustentar sozinha quando uma IA copiar o trecho.");
  else ok.push(`1. Abertura com ${n} frase(s) e ${w} palavras.`);
  conferir.push(`1. Leia a abertura e confirme que ela responde a pergunta do título: "${abertura.slice(0, 160)}${abertura.length > 160 ? "..." : ""}"`);
}

// 2 e 3. Dado com fonte e período.
const numeros = [...new Set(tudo.match(/(?:R\$\s?|US\$\s?)?\d[\d.]*(?:,\d+)?\s?(?:%|mi\b|bi\b|mil\b|milhões|bilhões|p\.p\.)?/g)?.map((n) => n.trim()).filter((n) => !/^(19|20)\d\d$/.test(n) && n.length > 1) ?? [])];
const temPeriodo = /\b(19|20)\d\d\b|trimestre|semestre|\bmeses\b|\bciclo\b/i.test(tudo);
if (ficha.exigirDado !== false) {
  if (numeros.length === 0) barra.push("2. O texto não traz nenhum número. Toda peça leva ao menos um dado, com fonte e período.");
  else if (!temPeriodo) barra.push("2. Há números, mas nenhum período (ano, trimestre, semestre ou meses). Dado sem período não entra.");
  else ok.push("2. Há números com período.");
}
if (numeros.length) conferir.push(`2 e 3. Confira cada número na fonte que o cliente aprovou${ficha.fontesDeDados?.length ? ` (${ficha.fontesDeDados.join("; ")})` : ""}: ${numeros.slice(0, 25).join("; ")}${numeros.length > 25 ? "; ..." : ""}`);

// 4. Regras próprias do cliente (termos que pedem conferência).
for (const regra of ficha.conferirQuandoAparecer ?? []) {
  const achados = [...new Set(tudo.match(new RegExp(regra.termos.join("|"), "gi"))?.map((x) => x.toLowerCase()) ?? [])];
  if (achados.length) conferir.push(`4. ${regra.oQueConferir} (aparece: ${achados.join(", ")})`);
}
// 5. Termos proibidos pelo cliente.
const proibidos = [...new Set((ficha.termosProibidos ?? []).filter((t) => new RegExp(`\\b${t}\\b`, "i").test(tudo)))];
if (proibidos.length) barra.push(`5. O texto usa termo que o cliente não usa: ${proibidos.join(", ")}.`);
else if (ficha.termosProibidos?.length) ok.push("5. Nenhum termo proibido pelo cliente.");

// 6. Perguntas frequentes.
if (faq.length < L.faq) barra.push(`6. O texto tem ${faq.length} pergunta(s) frequente(s). São pelo menos ${L.faq}, na seção "Perguntas frequentes".`);
else {
  const longas = faq.filter((f) => frases(f.resposta) > 4 || palavras(f.resposta) > 90);
  const curtas = faq.filter((f) => palavras(f.resposta) < 12);
  if (longas.length) barra.push(`6. ${longas.length} resposta(s) passam de 3 ou 4 frases: "${longas[0].pergunta}".`);
  else if (curtas.length) barra.push(`6. ${curtas.length} resposta(s) estão curtas demais para se sustentar sozinhas: "${curtas[0].pergunta}".`);
  else ok.push(`6. ${faq.length} perguntas frequentes, com respostas curtas.`);
}

// 6a. Resposta com dado: número, prazo, valor ou ano ajudam a IA a citar a resposta.
const semDado = faq.filter((f) => !/\d/.test(f.resposta));
if (faq.length >= L.faq && semDado.length > faq.length / 2) avisa.push(`6. ${semDado.length} de ${faq.length} respostas de pergunta frequente não trazem número (prazo, quantidade, valor ou ano): "${semDado[0].pergunta}".`);

// 6b. Blocos que o modelo do cliente exige: "Em resumo" em tópicos e seção de fontes.
if (ficha.emResumo) {
  const secao = corpoTodo.match(/^##\s+Em resumo\s*\n([\s\S]*?)(?=^##\s|$(?![\s\S]))/im);
  const itens = secao ? (secao[1].match(/^\s*[-*]\s+\S/gm) ?? []).length : 0;
  const { min = 3, max = 4 } = ficha.emResumo;
  if (!secao) barra.push(`6. Falta a seção "Em resumo", com ${min} a ${max} tópicos, que o modelo do cliente exige.`);
  else if (itens < min || itens > max) barra.push(`6. A seção "Em resumo" tem ${itens} tópico(s). O modelo do cliente pede de ${min} a ${max}.`);
  else ok.push(`6. "Em resumo" com ${itens} tópicos.`);
}
if (ficha.exigirFontes) {
  if (!/^##\s+Fontes\s*$/im.test(corpoTodo)) barra.push('6. Falta a seção "Fontes", com o nome e a data de cada fonte citada.');
  else ok.push('6. Seção "Fontes" presente.');
}

// 7. Título da página e descrição.
const title = `${campos.tituloSeo ?? campos.titulo ?? ""}${ficha.sufixoDoTitulo ?? ""}`;
if (!campos.titulo) barra.push("7. Falta o campo titulo.");
else if (title.length > L.titulo) barra.push(`7. O título da página tem ${title.length} caracteres (até ${L.titulo}): "${title}". Use o campo tituloSeo para um título de busca mais curto.`);
else ok.push(`7. Título da página com ${title.length} caracteres.`);
const desc = campos.descricao ?? "";
if (desc.length < L.descricaoMin || desc.length > L.descricaoMax) barra.push(`7. A descrição tem ${desc.length} caracteres (de ${L.descricaoMin} a ${L.descricaoMax}).`);
else if (!/[.!?]$/.test(desc)) barra.push("7. A descrição não termina em frase inteira.");
else ok.push(`7. Descrição com ${desc.length} caracteres.`);

// 7b. Resumo diferente da descrição: a descrição é para o resultado de busca; o resumo é o que a IA cita.
const semPonto = (t) => limpo(t ?? "").toLowerCase().replace(/[^\p{L}\p{N} ]/gu, "").replace(/\s+/g, " ").trim();
if (desc.length > 60 && abertura && (semPonto(abertura).includes(semPonto(desc)) || semPonto(desc).includes(semPonto(abertura)))) avisa.push("7. A abertura repete a descrição. Escreva as duas com textos diferentes.");

// 8. Um só título principal.
if (/^#\s+/m.test(corpoTodo)) barra.push("8. O corpo tem um título de nível 1 (#). O título principal é o campo titulo; no corpo, comece pelos ##.");
else ok.push("8. Corpo sem título de nível 1.");

// 9. Links internos.
const dominio = (ficha.dominio ?? "").replace(/^https?:\/\//, "").replace(/\/$/, "");
const links = [...corpoTodo.matchAll(/\[[^\]]+\]\(([^)\s]+)\)/g)].map((x) => x[1]);
const caminho = (u) => u.replace(new RegExp(`^https?://(www\\.)?${dominio.replace(/\./g, "\\.")}`), "").split(/[#?]/)[0] || "/";
const internos = links.filter((u) => u.startsWith("/") || (dominio && u.includes(dominio))).map(caminho);
const minLinks = ficha.linksInternosMinimos ?? 2;
if (internos.length < minLinks) barra.push(`9. O texto tem ${internos.length} link(s) para o site do cliente. São pelo menos ${minLinks}.`);
else ok.push(`9. ${internos.length} links para o site do cliente.`);
const conhecidas = (ficha.paginas ?? []).map((p) => p.url);
if (conhecidas.length) {
  const fora = [...new Set(internos.filter((u) => !conhecidas.includes(u) && !conhecidas.includes(`${u}/`) && !conhecidas.includes(u.replace(/\/$/, ""))))];
  if (fora.length) barra.push(`9. Link para página que não está na lista de páginas do cliente: ${fora.join("; ")}.`);
}
const conversao = ficha.paginasDeConversao ?? [];
if (conversao.length && !internos.some((u) => conversao.includes(u) || conversao.includes(`${u}/`))) barra.push(`9. Falta link para uma página que converte (${conversao.slice(0, 4).join(", ")}).`);

// 10. Página principal do tema.
const vazias = new Set("a o e de da do das dos em para por com que como um uma os as no na nos nas seu sua é ao à ou se mais entre sobre quando qual quais".split(" "));
const termos = (t) => new Set(limpo(t ?? "").toLowerCase().match(/[\p{L}\p{N}]+/gu)?.filter((w) => w.length > 2 && !vazias.has(w)) ?? []);
const meus = termos(`${campos.titulo ?? ""} ${campos.tituloSeo ?? ""}`);
const paginasDeTema = [...(ficha.paginas ?? []), ...(ficha.paginasDeReferencia ?? [])];
const parecidas = paginasDeTema.filter((p) => p.titulo).map((p) => {
  const t = termos(p.titulo); const comuns = [...meus].filter((w) => t.has(w)).length;
  return { ...p, comuns, nota: comuns / Math.max(1, Math.min(meus.size, t.size)) };
}).filter((p) => p.comuns >= 2 && p.nota >= 0.5).sort((a, b) => b.nota - a.nota);
if (!paginasDeTema.length) conferir.push("10. A ficha do cliente não tem a lista de páginas. Confira à mão se já existe página sobre o mesmo tema no site do cliente.");
else if (parecidas.length) conferir.push(`10. Páginas do cliente com título parecido. Confirme qual é a principal do tema: ${parecidas.slice(0, 5).map((p) => `"${p.titulo}"${p.url ? ` (${p.url})` : ""}`).join("; ")}`);
else ok.push("10. Nenhuma página do cliente com título parecido.");

// 11. Autor e data.
if (!campos.autor) barra.push("11. Falta o campo autor (o nome de quem assina, ou o nome da marca).");
else if ([ficha.marca, ficha.nomeCompleto].filter(Boolean).some((n) => n.toLowerCase() === campos.autor.toLowerCase())) ok.push(`11. Assinado pela marca: ${campos.autor}.`);
else if (ficha.autoriaSoPelaMarca) barra.push(`11. O cliente assina pela marca, sem nome de pessoa. Troque o autor "${campos.autor}" por "${ficha.nomeCompleto ?? ficha.marca}".`);
else conferir.push(`11. Confirme que ${campos.autor} leu o texto e concordou em assinar.`);
const hoje = new Date().toISOString().slice(0, 10);
if (!/^\d{4}-\d{2}-\d{2}$/.test(campos.data ?? "") || Number.isNaN(Date.parse(campos.data))) barra.push("11. Falta o campo data no formato AAAA-MM-DD.");
else if (campos.data > hoje) avisa.push(`11. A data (${campos.data}) está no futuro. Confirme se é a data prevista de publicação.`);
else ok.push(`11. Data: ${campos.data}.`);

// 12. Travessão (se o cliente pedir), preço e promessa.
if (ficha.proibirTravessao && /\u2014|\u2013/.test(tudo)) barra.push("12. O texto tem travessão. Troque por vírgula, dois-pontos ou ponto.");
const promessas = [...new Set(tudo.match(/(?:R\$|US\$)\s?[\d.,]+(?:\s?(?:mil|mi|bi|milhões))?|garantimos|garantia de resultado|prometemos|em até \d+ (?:dias|semanas|meses)/gi) ?? [])];
if (promessas.length) conferir.push(`12. Há preço, prazo ou promessa no texto. Confirme com o cliente que cada um pode ser publicado: ${promessas.slice(0, 10).join("; ")}`);

// 13 a 20. Avisos.
const h2 = [...corpo.matchAll(/^##\s+(.+)$/gm)].map((x) => x[1].trim());
const total = palavras(corpoTexto);
if (h2.length === 0 && total > 300) avisa.push("13. O texto não tem subtítulos (##).");
else if (h2.length) {
  const perguntas = h2.filter((h) => h.endsWith("?")).length;
  if (perguntas / h2.length < 0.5) avisa.push(`13. Só ${perguntas} de ${h2.length} subtítulos estão em forma de pergunta.`);
  const media = Math.round(total / (h2.length + 1));
  if (media > 350) avisa.push(`13. Os blocos têm em média ${media} palavras entre subtítulos (o alvo é de 200 a 300).`);
}
// 13b. Títulos vazios e ordem dos títulos (## antes de ###, ### antes de ####).
const titulos = [...corpoTodo.matchAll(/^(#{1,6})[ \t]*(.*)$/gm)].map((x) => ({ nivel: x[1].length, texto: limpo(x[2]) }));
const titulosVazios = titulos.filter((t) => !t.texto).length;
if (titulosVazios) barra.push(`13. O texto tem ${titulosVazios} título(s) vazio(s). Apague a marcação sem texto.`);
let nivelAnterior = 1;
for (const t of titulos) {
  if (t.nivel > nivelAnterior + 1) { avisa.push(`13. A ordem dos títulos pula do nível ${nivelAnterior} para o nível ${t.nivel} em "${t.texto.slice(0, 50)}".`); break; }
  nivelAnterior = t.nivel;
}
if (/diferença entre|\bversus\b|\bvs\.?\b|compar\w+/i.test(corpoTexto) && !/^\s*(\||[-*] |\d+\. )/m.test(corpo)) avisa.push("14. O texto compara coisas e não tem tabela nem lista.");
if (!new RegExp(`\\b${marca.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\\b`, "i").test(`${corpoTexto} ${abertura}`)) avisa.push(`15. ${marca} não aparece no texto. Cite a marca ao menos uma vez, com o que ela faz e para quem.`);
const anoAtual = Number(hoje.slice(0, 4));
const anos = [...new Set((corpoTexto.match(/\b20[0-2]\d\b/g) ?? []).map(Number))].filter((a) => a <= anoAtual - 3).sort();
if (anos.length) avisa.push(`16. O texto cita ${anos.join(", ")}. Confirme se o dado ainda vale ou diga que é histórico.`);
const chamadas = internos.filter((u) => conversao.includes(u) || conversao.includes(`${u}/`)).length;
if (chamadas > 2) avisa.push(`17. Há ${chamadas} links para páginas que convertem. Deixe uma chamada só, ligada ao tema.`);
for (const [certo, erradas] of Object.entries(ficha.termos ?? {})) {
  const fora = erradas.filter((e) => new RegExp(`\\b${e.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\\b`).test(corpoTexto));
  if (fora.length) avisa.push(`18. "${certo}" aparece escrito de outro jeito: ${fora.join(", ")}.`);
}
const semAlt = [...corpoTodo.matchAll(/!\[([^\]]*)\]\(/g)].filter((x) => !x[1].trim()).length;
if (semAlt) avisa.push(`19. ${semAlt} imagem(ns) sem descrição.`);
const jargao = [...new Set((ficha.jargao ?? []).filter((j) => new RegExp(`\\b${j}\\b`, "i").test(corpoTexto)))];
if (jargao.length) avisa.push(`20. Jargão que o leitor do cliente não usa: ${jargao.join(", ")}.`);

const bloco = (titulo, itens) => itens.length ? `\n${titulo} (${itens.length})\n${itens.map((i) => `  ${i}`).join("\n")}` : "";
console.log(`Checagem de GEO para ${marca}\n"${campos.titulo ?? "(sem título)"}"\n${total} palavras no corpo.`);
console.log(bloco("BARRA: corrigir antes de enviar ao cliente", barra) + bloco("AVISA: vale corrigir", avisa) + bloco("CONFERIR: precisa de leitura humana", conferir) + bloco("PASSOU", ok));
console.log(barra.length ? `\nResultado: BARRADO, com ${barra.length} item(ns) a corrigir.` : "\nResultado: PASSOU no que dá para medir. Faça a leitura dos itens de CONFERIR antes de enviar.");
process.exit(barra.length ? 1 : 0);
