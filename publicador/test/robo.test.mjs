// O robô inteiro, com git de verdade em pastas temporárias. O banco, o build do site e a prévia são simulados.
import assert from "node:assert/strict";
import { renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { describe, test as um } from "node:test";
import { antigo, arquivo, executar, git, montar, pedidoDe, PNG, sha256 } from "./apoio.mjs";
import { servir } from "./servidor.mjs";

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

test("repositório privado: toda conversa com o GitHub leva o token, com a fila vazia e com um pedido", async (t) => {
  const m = site(t);
  const { url, parar } = await servir(m.pasta, "token-de-teste");
  t.after(parar);
  const remoto = { origem: `${url}/origem.git`, token: "token-de-teste" };
  const vazia = await executar(m, { remoto });
  assert.equal(vazia.certo, true, vazia.log);
  assert.equal(vazia.de("gravarIndice").length, 1);
  const r = await executar(m, { remoto, fila: [pedidoDe(m, "texto-um", { pedido: 9 }, { corpo: CORRIGIDO })] });
  assert.equal(r.certo, true, r.log);
  assert.equal(m.naMain(caminho("texto-um")), arquivo({ ...UM, corpo: CORRIGIDO }));
  assert.deepEqual(r.de("confirmar"), [[9, null]]);
  await assert.rejects(executar(m, { remoto: { ...remoto, token: "outro" } }), { code: "git_clone" });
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

test("texto mexido no repositório: o acerto também leva a mudança à prévia, mesmo com a fila vazia", async (t) => {
  const m = site(t);
  const commit = m.mexer(caminho("texto-um"), arquivo({ ...UM, corpo: "<p>Mexido no repositório.</p>" }));
  const r = await executar(m, { indiceEm: commit });
  assert.equal(r.certo, true, r.log);
  assert.match(m.naPrevia("blog/texto-um/index.html"), /Mexido no repositório/);
  assert.equal(git(m.origem, "log", "-1", "--format=%s", "publicar-previa"), `Site gerado a partir de ${commit}`);
  const outra = await executar(m, { indiceEm: commit });
  assert.equal(outra.construidos.length, 0, "a prévia já saiu desta main");
});

test("prévia mais nova que a deste robô: não volta atrás, e a execução seguinte gera da main nova e confirma o pedido", async (t) => {
  const m = site(t);
  const pedido = { pedido: 3, endereco: "texto-um", origens: [] };
  let previa;
  const r = await executar(m, { semConfirmar: [pedido], aoConstruir: () => { previa = m.previaDeFora(m.mexer(caminho("texto-dois"), arquivo({ ...DOIS, corpo: "<p>Texto dois mexido.</p>" }))); } });
  assert.equal(git(m.origem, "rev-parse", "publicar-previa"), previa);
  assert.match(r.log, /previa_mais_nova/);
  assert.match(r.de("confirmar")[0][1], /Chame o robô de novo/);
  assert.equal(r.certo, false);
  const seguinte = await executar(m, { semConfirmar: [pedido] });
  assert.equal(seguinte.certo, true, seguinte.log);
  assert.deepEqual(seguinte.de("confirmar"), [[3, null]]);
  assert.match(m.naPrevia("blog/texto-dois/index.html"), /Texto dois mexido/);
});

test("mudança do site fora do blog não gera a prévia sozinha", async (t) => {
  const m = site(t);
  const r = await executar(m, { indiceEm: m.mexer("src/outro.txt", "x\n") });
  assert.equal(r.construidos.length, 0);
});

test("pedido cancelado enquanto o site era gerado: nada vai à main nem à prévia", async (t) => {
  const m = site(t);
  const antes = m.commits().length;
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", {}, { corpo: CORRIGIDO })], aoConstruir: () => { m.cancelado = true; }, indiceEm: git(m.origem, "rev-parse", "main") });
  assert.deepEqual([m.commits().length, r.de("concluir").length, r.de("falhar")[0][1]], [antes, 0, "cancelado"]);
  assert.throws(() => m.naPrevia("blog/texto-um/index.html"));
  assert.equal(r.certo, true);
});

test("pedido cancelado no instante do envio: o banco é acertado, a prévia sai e o próximo pedido anda", async (t) => {
  const m = site(t);
  const r = await executar(m, {
    fila: [pedidoDe(m, "texto-um", { pedido: 1 }, { corpo: CORRIGIDO }), pedidoDe(m, "texto-dois", { pedido: 2 }, { corpo: "<p>Texto dois corrigido.</p>" })],
    aoConcluir: (id) => { if (id === 1) { m.shasDoBanco = { "texto-um": "0".repeat(40) }; throw Object.assign(new Error("x"), { code: "MB072" }); } },
  });
  assert.equal(r.certo, true, r.log);
  assert.deepEqual(r.de("concluir").map((c) => c[0]), [1, 2]);
  assert.deepEqual(r.de("acertar").map((a) => [a[0], a[1].corpo, a[2]]), [["texto-um", CORRIGIDO, m.sha("texto-um")]]);
  assert.match(m.naPrevia("blog/texto-um/index.html"), /Primeiro parágrafo corrigido/);
  assert.deepEqual(r.de("confirmar"), [[2, null]]);
});

test("envio recusado pelo GitHub: um motivo só, sem gerar de novo, e a execução fica vermelha", async (t) => {
  const m = site(t);
  writeFileSync(join(m.origem, "hooks/pre-receive"), "#!/bin/sh\nexit 1\n", { mode: 0o755 });
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", {}, { corpo: CORRIGIDO })], indiceEm: git(m.origem, "rev-parse", "main") });
  assert.deepEqual([r.construidos.length, r.de("falhar").map((f) => f[1]), r.certo], [1, ["robo"], false]);
  assert.match(r.log, /falhou em envio_recusado/);
});

test("data de publicação corrigida direto no site: a publicação seguinte não volta à do banco", async (t) => {
  const m = site(t);
  m.mexer(caminho("texto-um"), arquivo({ ...UM, publicado: "2024-01-15" }));
  const r = await executar(m, { fila: [pedidoDe(m, "texto-um", {}, { corpo: CORRIGIDO, publicado: "2025-03-10", hora: "10:00" })] });
  assert.equal(r.certo, true, `${r.log} ${JSON.stringify(r.de("falhar"))}`);
  assert.equal(m.naMain(caminho("texto-um")), arquivo({ ...UM, publicado: "2024-01-15", corpo: CORRIGIDO }));
});

test("envio sem resposta: o pedido não é fechado como falha, porque pode estar no site", async (t) => {
  const m = site(t);
  m.shasDoBanco = { "texto-um": m.sha("texto-um"), "texto-dois": m.sha("texto-dois") }; // o repositório sai do ar no meio
  const fila = [pedidoDe(m, "texto-um", { pedido: 4 }, { corpo: CORRIGIDO }), pedidoDe(m, "texto-dois", { pedido: 5 })];
  await assert.rejects(executar(m, { fila, aoConstruir: () => renameSync(m.origem, `${m.origem}-fora`) }), (e) => e.code === "envio_sem_resposta");
  assert.deepEqual(m.chamadas.map((c) => c[0]), ["pegarProximo"], "nem falhar, nem concluir, nem o pedido seguinte");
  assert.match(m.log.join("\n"), /::warning::O pedido 4 pode ter chegado ao site/);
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
