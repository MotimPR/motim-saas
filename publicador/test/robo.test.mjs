// O robô inteiro, com git de verdade em pastas temporárias. O banco, o build do site e a prévia são simulados.
import assert from "node:assert/strict";
import { describe, test as um } from "node:test";
import { antigo, arquivo, executar, git, montar, pedidoDe, PNG, sha256 } from "./apoio.mjs";

// Cada teste tem o próprio repositório; rodam alguns por vez, porque quase todo o tempo é do git.
const testes = [];
const test = (nome, fazer) => testes.push([nome, fazer]);
const UM = antigo("Texto um", "<p>Primeiro parágrafo do texto um.</p>\n<p>Segundo parágrafo.</p>");
const DOIS = antigo("Texto dois", "<p>Uma frase que recebe link no texto dois.</p>");
const site = (t, posts = { "texto-um": UM, "texto-dois": DOIS }) => {
  const m = { ...montar(posts), noAr: posts };
  t.after(m.apagar);
  return m;
};
const CORRIGIDO = "<p>Primeiro parágrafo corrigido.</p>\n<p>Segundo parágrafo.</p>";
const caminho = (s) => `src/data/posts/${s}.json`;

test("correção pequena: só o arquivo do texto muda, a prévia sai e a página é confirmada", async (t) => {
  const m = site(t);
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", { pedido: 9 }, { corpo: CORRIGIDO })] });
  assert.equal(r.certo, true, r.log);
  assert.equal(m.naMain(caminho("texto-um")), arquivo({ ...UM, corpo: CORRIGIDO }));
  assert.equal(m.naMain(caminho("texto-dois")), arquivo(DOIS));
  const [pedido, commit, sha, links] = r.de("concluir")[0];
  assert.deepEqual([pedido, sha, links], [9, m.sha("texto-um"), []]);
  assert.match(commit, /^[0-9a-f]{40}$/);
  assert.match(m.commits()[0], /^Blog: correção pequena pelo SaaS, texto-um[\s\S]*\nBlog-Pedido: 9$/);
  assert.deepEqual(r.de("confirmar"), [[9, null]]);
  assert.equal(r.de("gravarIndice")[0][1], commit);
  assert.equal(r.construidos.length, 1, "o site gerado para conferir o texto é o mesmo que vai à prévia");
});

test("o log não traz título, texto nem endereço", async (t) => {
  const m = site(t);
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", {}, { corpo: CORRIGIDO }), pedidoDe(m, "texto-dois", { pedido: 2 }, { corpo: '<p>Com <a href="/nao-existe/">link quebrado</a>.</p>' })] });
  assert.doesNotMatch(r.log, /texto-um|texto-dois|Texto um|Texto dois|parágrafo|nao-existe/);
});

test("link de entrada: a troca entra no texto de origem, no mesmo commit, e nada além da frase muda", async (t) => {
  const m = site(t);
  const frase = "frase que recebe link", troca = '<a href="/blog/texto-um/">frase que recebe link</a>';
  const link = { id: 31, de_texto: 2, de_endereco: "texto-dois", de_arquivo_sha: m.sha("texto-dois"), trecho_antes: frase, trecho_depois: troca };
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", { links_de_entrada: [link] }, { corpo: CORRIGIDO })] });
  assert.equal(r.certo, true, r.log);
  assert.equal(m.naMain(caminho("texto-dois")), arquivo({ ...DOIS, corpo: DOIS.corpo.replace(frase, troca) }));
  assert.deepEqual(r.de("concluir")[0][3], [{ id: 31, arquivo_sha: m.sha("texto-dois") }]);
  assert.match(m.commits()[0], /\nBlog-Link: 31 texto-dois$/);
  assert.equal(m.commits().length, 2);
});

test("a checagem barra: nada é gravado, e o motivo vai só para o banco", async (t) => {
  const m = site(t);
  const antes = m.commits().length;
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", {}, { corpo: `${UM.corpo}<p>Veja <a href="/pagina-que-nao-existe/">a página</a>.</p>` })] });
  assert.equal(m.commits().length, antes);
  assert.equal(r.de("falhar")[0][1], "checagem");
  assert.match(r.de("falhar")[0][2], /pagina-que-nao-existe/);
  assert.equal(r.certo, true, "texto barrado não é defeito do robô");
});

test("a página gerada sem um pedaço do texto: nada é gravado", async (t) => {
  const m = site(t);
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", {}, { corpo: CORRIGIDO })], trocarPagina: (h) => h.replace("<p>Segundo parágrafo.</p>", "") });
  assert.equal(m.naMain(caminho("texto-um")), arquivo(UM));
  assert.deepEqual(r.de("falhar")[0].slice(1), ["pagina", "A página gerada não ficou igual ao texto aprovado: parágrafo ou subtítulo."]);
});

test("um texto que falha não segura o próximo, nem deixa resto no commit dele", async (t) => {
  const m = site(t);
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", { pedido: 1 }, { corpo: "<p>Quebra no build.</p>" }), pedidoDe(m, "texto-dois", { pedido: 2 }, { corpo: "<p>Texto dois corrigido.</p>" })], aoConstruir: () => { if (!m.falhou) { m.falhou = true; throw Object.assign(new Error("x"), { code: "preparo_do_build" }); } } });
  assert.deepEqual([r.de("falhar").map((f) => [f[0], f[1]]), r.de("concluir").map((c) => c[0])], [[[1, "robo"]], [2]]);
  assert.equal(m.naMain(caminho("texto-um")), arquivo(UM));
  assert.equal(r.certo, false, "defeito do robô deixa a execução vermelha");
});

test("a main anda no meio: recomeça da main nova e mantém a mudança da outra pessoa", async (t) => {
  const m = site(t);
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", {}, { corpo: CORRIGIDO })], aoConstruir: (n) => { if (!n) m.mexer("src/outro.txt", "da outra pessoa\n"); } });
  assert.equal(r.certo, true, r.log);
  assert.equal(m.naMain("src/outro.txt"), "da outra pessoa\n");
  assert.equal(m.naMain(caminho("texto-um")), arquivo({ ...UM, corpo: CORRIGIDO }));
  assert.match(r.log, /recomeçando/);
});

test("o mesmo texto mudou no site no meio: não grava por cima", async (t) => {
  const m = site(t);
  const deFora = arquivo({ ...UM, corpo: "<p>Mexido no repositório.</p>" });
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", {}, { corpo: CORRIGIDO })], aoConstruir: (n) => { if (!n) m.mexer(caminho("texto-um"), deFora); } });
  assert.equal(r.de("falhar")[0][1], "site_mudou");
  assert.equal(m.naMain(caminho("texto-um")), deFora);
});

test("antes da fila, o texto mexido no repositório e o marcado são acertados; os outros não", async (t) => {
  const m = site(t);
  m.shasDoBanco = { "texto-um": "0".repeat(40) };
  const r = await executar(m, { conferir: ["texto-dois"] });
  assert.deepEqual(r.de("acertar").map(([e, c, s]) => [e, c.titulo_seo, s]).sort(), [["texto-dois", "Texto dois", m.sha("texto-dois")], ["texto-um", "Texto um", m.sha("texto-um")]]);
  assert.ok(r.chamadas.findIndex((c) => c[0] === "acertar") < r.chamadas.findIndex((c) => c[0] === "pegarProximo"));
});

test("arquivo de outra origem no endereço de um rascunho: nada muda, e o log diz o número do texto", async (t) => {
  const m = site(t);
  const textos = [{ texto: 7, endereco: "texto-um", arquivo_sha: null, situacao: "rascunho", conferir: true }, { texto: 8, endereco: "texto-dois", arquivo_sha: m.sha("texto-dois"), situacao: "no_ar", conferir: false }];
  const r = await executar(m, { textos, aoAcertar: () => ({ acao: "endereco_ocupado" }) });
  assert.equal(r.certo, false);
  assert.match(r.log, /texto 7: o site tem outro arquivo no endereço deste rascunho/);
});

test("rascunho marcado que nunca chegou ao site: a marca sai", async (t) => {
  const m = site(t);
  const textos = ["texto-um", "texto-dois"].map((e, n) => ({ texto: n + 1, endereco: e, arquivo_sha: m.sha(e), situacao: "no_ar", conferir: false }));
  const r = await executar(m, { textos: [...textos, { texto: 3, endereco: "cancelado", arquivo_sha: null, situacao: "rascunho", conferir: true }, { texto: 4, endereco: "comum", arquivo_sha: null, situacao: "rascunho", conferir: false }] });
  assert.deepEqual(r.de("acertar"), [["cancelado", null, null]]);
});

test("pedido largado: se já está na main, conclui pelo commit; se não, fecha como falha", async (t) => {
  const m = site(t);
  const commit = m.mexer(caminho("texto-um"), arquivo({ ...UM, corpo: CORRIGIDO }), "Blog: correção\n\nBlog-Pedido: 7\nBlog-Link: 31 texto-dois");
  const sha = m.sha("texto-um");
  m.mexer("src/outro.txt", "depois\n");
  const r = await executar(m, { publicando: [{ pedido: 7, texto: 1, endereco: "texto-um" }, { pedido: 8, texto: 2, endereco: "texto-dois" }] });
  assert.deepEqual(r.de("concluir"), [[7, commit, sha, [{ id: 31, arquivo_sha: m.sha("texto-dois") }]]]);
  assert.deepEqual(r.de("falhar").map((f) => f.slice(0, 2)), [[8, "interrompida"]]);
});

test("texto com número de pedido no corpo não engana a busca pelo commit", async (t) => {
  const m = site(t);
  m.mexer("src/outro.txt", "x\n", "Mudança\n\nCita Blog-Pedido: 8 no meio da frase");
  const r = await executar(m, { publicando: [{ pedido: 8, texto: 2, endereco: "texto-dois" }] });
  assert.equal(r.de("concluir").length, 0);
});

test("imagem: entra no commit com os bytes registrados", async (t) => {
  const m = site(t);
  const sha = sha256(PNG), src = `/wp-content/uploads/2026/12/foto-da-equipe-${sha.slice(0, 8)}.png`;
  const imagem = { id: 1, caminho: src, descricao: "Equipe reunida", sha256: sha, tipo_mime: "image/png", largura: 1200, altura: 630, origem_tipo: "propria", origem: "MOTIM", baixar: `/object/sign/blog-imagens/1/${sha}.png?token=abc.def.ghi` };
  const sobra = { ...imagem, id: 2, caminho: "/wp-content/uploads/2026/12/sem-uso-00000000.png" };
  const corpo = `${UM.corpo}<p><img src="${src}" alt="Equipe reunida"></p>`;
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", { imagens: [imagem, sobra] }, { corpo })] });
  assert.equal(r.certo, true, `${r.log} ${JSON.stringify(r.de("falhar"))}`);
  assert.match(m.naMain(`public${src}`), /resto da imagem/);
  const outro = await executar(m, { fila: [pedidoDe(m, "texto-dois", { pedido: 2, imagens: [{ ...imagem, caminho: src.replace("foto", "outra") }] }, { corpo: `${DOIS.corpo}<p><img src="${src.replace("foto", "outra")}" alt="Equipe"></p>` })], baixar: () => new Response("trocada") });
  assert.equal(outro.de("falhar")[0][1], "imagem");
});

test("a prévia não ficou igual: o pedido segue sem confirmação, com aviso", async (t) => {
  const m = site(t);
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", {}, { corpo: CORRIGIDO })], noAr: { "blog/texto-um/index.html": "página velha" } });
  assert.equal(r.de("concluir").length, 1);
  assert.match(r.de("confirmar")[0][1], /ainda não apareceu/);
  assert.equal(r.certo, false);
});

test("fila vazia e índice em dia: nada é gerado nem publicado", async (t) => {
  const m = site(t);
  const r = await executar(m, { indiceEm: git(m.origem, "rev-parse", "main") });
  assert.deepEqual([r.construidos.length, r.chamadas.map((c) => c[0])], [0, ["pegarProximo"]]);
});

test("pedido que o banco fecha sozinho não mexe no site", async (t) => {
  const m = site(t);
  const antes = m.commits().length;
  const r = await executar(m, { fila: [{ pedido: 5, texto: 1, situacao: "falhou", etapa: "sem_link", links_de_entrada: [] }] });
  assert.deepEqual([m.commits().length, r.de("falhar").length, r.de("concluir").length], [antes, 0, 0]);
});

describe("robô", { concurrency: 4 }, () => testes.forEach(([nome, fazer]) => um(nome, fazer)));
