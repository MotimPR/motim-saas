// Testes das abas [Fila] casadas pelo nome do cabeçalho (repositorio_12, 04/12/2026).
// Roda sem rede e sem planilha: node --experimental-strip-types banco_central/copia_diaria/filas_teste.mjs
import { readFileSync } from "node:fs";
import vm from "node:vm";
import {
  camposDaCadencia, ehAbaFila, filtrarCampos, lerAba, saidaDaAba, separarCadastradas, separarPorTipo,
} from "../../supabase/functions/copia-central/filas.ts";

const codigo = readFileSync(new URL("./apps_script.gs", import.meta.url), "utf8");
// A planilha de mentira: as abas são matrizes de texto, e cada célula escrita fica em escritas.
let abas = {};
let escritas = [];
let aoEscrever = () => {};
// a função do banco, de mentira: guarda os pedidos e devolve o que estiver em resposta
let pedidos = [];
let resposta = {};
const propriedades = { ROTINA_TOKEN: "a".repeat(64), FILAS_LIGADAS: "sim" };
const folha = (nome) => ({
  getName: () => nome,
  getDataRange: () => ({ getDisplayValues: () => abas[nome].map((l) => [...l]) }),
  getRange: (lin, col) => {
    const faixa = {
      setNumberFormat: () => faixa, getDisplayValue: () => abas[nome][lin - 1][col - 1],
      setValue: (v) => { abas[nome][lin - 1][col - 1] = v; escritas.push([nome, lin, col, v]); aoEscrever(); },
    };
    return faixa;
  },
});
const registro = [];
const ctx = vm.createContext({
  Logger: { log: (t) => registro.push(String(t)) },
  PropertiesService: { getScriptProperties: () => ({ getProperty: (k) => propriedades[k] ?? null }) },
  Utilities: { formatDate: () => "4" },
  UrlFetchApp: { fetch: (_, o) => { pedidos.push(JSON.parse(o.payload)); return { getResponseCode: () => 200, getContentText: () => JSON.stringify(resposta) }; } },
  SpreadsheetApp: { getActiveSpreadsheet: () => ({ getSheets: () => Object.keys(abas).map(folha), getSheetByName: (n) => (abas[n] ? folha(n) : null) }) },
});
vm.runInContext(codigo + "\nthis.mesclarFila_ = mesclarFila_; this.ehAbaFila_ = ehAbaFila_; this.lerFilas_ = lerFilas_; " +
  "this.colunasDaCadencia_ = colunasDaCadencia_; this.preencherIds_ = preencherIds_; this.copiarCentral = copiarCentral; this.conferirFilas = conferirFilas;", ctx);
const { mesclarFila_, ehAbaFila_, lerFilas_, colunasDaCadencia_, preencherIds_, copiarCentral, conferirFilas } = ctx;

let falhas = 0;
const ok = (cond, msg) => { if (!cond) { falhas++; console.log("FALHOU:", msg); } };
const lanca = (f, trecho, msg) => { try { f(); ok(false, msg + " (não lançou)"); } catch (e) { ok(String(e.message).includes(trecho), msg + " (" + e.message + ")"); } };

// Banco: ordem da visão. Aba: o time acrescentou colunas no meio e no fim.
const cabBanco = ["Nome (rotina)", "Seleção do CEO", "Empresa (rotina)", "Motivo fora da fila (rotina)", "ID no banco central", "Observação do time"];
const cabAba = ["Nome (rotina)", "Enviado?", "Seleção do CEO", "", "Empresa (rotina)", "Motivo fora da fila (rotina)", "ID no banco central", "Observação do time", "Situação (Cowork)", "Cargo (rotina)"];
const atuais = () => [
  ["A", "sim", "entra", "", "Velha", "", "10", "obs", "reunião marcada", "x"],
  ["B", "", "talvez", "", "Outra", "", "11", "", "", "y"],
];
const banco = [
  ["A", "nao", "Nova", "", "10", "do banco"],
  ["B", "entra", "Outra 2", "", "11", ""],
  ["C", "", "Terceira", "", "12", ""],
];

// 1. Só colunas (rotina), casando pelo nome
let r = mesclarFila_(cabAba, cabBanco, atuais(), banco, false, "04/12/2026");
ok(r.atuais[0][4] === "Nova" && r.atuais[1][4] === "Outra 2", "empresa (rotina) atualizada pelo nome");
ok(r.atuais[0][1] === "sim" && r.atuais[0][2] === "entra" && r.atuais[0][8] === "reunião marcada", "colunas do time e da leitura do Cowork ficam como estavam");
ok(r.atuais[0][7] === "obs", "observação do time não é regravada com tudo = false");
ok(r.atuais[0][9] === "x", "coluna (rotina) que o banco não manda fica como está");
ok(r.faltando.length === 1 && r.faltando[0] === "Cargo (rotina)", "coluna (rotina) ausente no banco vai para faltando");
ok(r.novas.length === 1 && r.novas[0][6] === "12" && r.novas[0][1] === "" && r.novas[0][8] === "", "pessoa nova entra no fim, só com o que o banco manda");
ok(r.nAtualizadas === 2 && r.nSairam === 0, "contagens");
ok(JSON.stringify(r.colunas) === JSON.stringify([0, 4, 5]), "só as colunas (rotina) que o banco manda são gravadas: " + JSON.stringify(r.colunas));

// 2. Quem saiu da base é marcado
r = mesclarFila_(cabAba, cabBanco, atuais(), banco.filter((l) => l[4] !== "11"), false, "04/12/2026");
ok(r.atuais[1][5] === "saiu da base em 04/12/2026" && r.nSairam === 1, "quem saiu da base é marcado no motivo");

// 3. Nenhuma linha casa pelo ID: nada é gravado
lanca(() => mesclarFila_(cabAba, cabBanco, atuais(), [["Z", "", "", "", "99", ""]], false, "04/12/2026"), "nenhuma linha", "nenhum ID casando lança erro");

// 4. Banco sem coluna de ID
lanca(() => mesclarFila_(cabAba, cabBanco.map((h) => (h === "ID no banco central" ? "id" : h)), atuais(), banco, false, "x"), "não mandou", "banco sem ID lança erro");

// 5. tudo = true regrava também as colunas do time que o banco manda
r = mesclarFila_(cabAba, cabBanco, atuais(), banco, true, "04/12/2026");
ok(r.atuais[0][2] === "nao" && r.atuais[0][7] === "do banco" && r.atuais[0][1] === "sim", "tudo = true: seleção e observação vêm do banco; Enviado? fica");

// 6. Prefixos
ok(ehAbaFila_("[Fila] Direito USP") && ehAbaFila_("Fila | Direito USP") && !ehAbaFila_("Filas") && !ehAbaFila_("SEQ | USP"), "prefixos no Apps Script");
ok(ehAbaFila("[Fila] X") && ehAbaFila("Fila | X") && !ehAbaFila("Fila X"), "prefixos na função");

// 7. Saída da função
const av = [];
ok(saidaDaAba("a", null, [], av) === null && av[0].tipo === "aba_fila_sem_cabecalhos", "sem cabeçalhos: nada volta");
ok(saidaDaAba("a", ["x", "y"], [["1", "2"], ["1"]], av) === null && av[1].tipo === "aba_fila_tamanho_diferente", "linha de tamanho diferente: nada volta");
const s = saidaDaAba("a", ["x", "y"], [["1", "2"]], av);
ok(s && s.cabecalhos.length === 2 && s.linhas.length === 1, "saída com cabeçalhos e linhas");
const av2 = [];
const cad = new Map([["Fila | Direito USP", ["x"]]]);
const sep = separarCadastradas(["Fila | Direito USP", "Fila | Sinais CMO"], cad, av2);
ok(sep.length === 1 && av2.length === 1 && av2[0].tipo === "aba_fila_nao_cadastrada", "aba não cadastrada vira aviso e não derruba a cópia");

// 8. ID com ponto de milhar na planilha casa com o ID do banco (achado da revisão)
const cab2 = ["Nome (rotina)", "Motivo fora da fila (rotina)", "ID no banco central"];
const banco2 = [["A", "", "999"], ["B", "", "1000"], ["C", "", "1001"]];
r = mesclarFila_(cab2, cab2, [["A", "", "999"], ["B", "", "1.000"], ["C", "", "1.001"]], banco2, false, "04/12/2026");
ok(r.nAtualizadas === 3 && r.nSairam === 0 && r.novas.length === 0, "ID 1.000 casa com 1000: " + JSON.stringify([r.nAtualizadas, r.nSairam, r.novas.length]));

// 9. Coluna de ID vazia em todas as linhas: nada é gravado
lanca(() => mesclarFila_(cab2, cab2, [["A", "", ""], ["B", "", ""]], banco2, false, "x"), "nenhuma com ID", "aba sem nenhum ID lança erro");

// 10. Mudança em massa para a rodada; liberada uma vez, passa
const muitos = Array.from({ length: 20 }, (_, i) => [String(i), "", String(100 + i)]);
const poucosNaAba = [["A", "", "100"]];
lanca(() => mesclarFila_(cab2, cab2, poucosNaAba, muitos, false, "x"), "mudança em massa", "19 pessoas novas acima do limite lança erro");
r = mesclarFila_(cab2, cab2, poucosNaAba, muitos, false, "x", true);
ok(r.novas.length === 19, "com a liberação de uma rodada, as 19 pessoas novas entram");
const abaGrande = () => Array.from({ length: 40 }, (_, i) => ["", "", String(200 + i)]);
const banco30 = abaGrande().slice(0, 30).map((l) => ["x", "", l[2]]);
lanca(() => mesclarFila_(cab2, cab2, abaGrande(), banco30, false, "x"), "mudança em massa", "10 fora da base acima do limite lança erro");
r = mesclarFila_(cab2, cab2, abaGrande(), banco30, true, "x");
ok(r.nSairam === 10, "tudo = true não tem trava de massa");

// 11. Pessoa nova só nas colunas que o banco manda
r = mesclarFila_(cabAba, cabBanco, atuais(), banco, false, "04/12/2026");
ok(JSON.stringify(r.colunasNovas) === JSON.stringify([0, 2, 4, 5, 6, 7]), "colunas da pessoa nova: " + JSON.stringify(r.colunasNovas));

// 12. Campos do time filtrados pelos cabeçalhos da visão
const f = filtrarCampos([{ id: "1", campos: { "Seleção do CEO": "entra", "Comentário TOUCH 1": "x", "Enviado?": "sim", "Empresa (rotina)": "y", "Observação do time": "o" } }], cabBanco);
ok(JSON.stringify(Object.keys(f[0].campos).sort()) === JSON.stringify(["Observação do time", "Seleção do CEO"]), "só seleção e observação seguem: " + JSON.stringify(f[0].campos));
ok(Object.keys(filtrarCampos([{ id: "1", campos: { "Seleção do CEO": "entra" } }], null)[0].campos).length === 0, "sem cabeçalhos, nenhum campo segue");

// 13. Aba de cadência (MOT-560). O pré-vendedor é "Fulana", nome de teste; os perfis são inventados.
const igual = (a, b, msg) => ok(JSON.stringify(a) === JSON.stringify(b), msg + ": " + JSON.stringify(a));
const cabSinais = ["empresa", "nome", "LinkedIn", "observação", "Fulana: andamento (a fazer, enviado, cortado)", "Fulana: data do 1º toque",
  "Fulana: observação", "Fulana positiva", "ID no banco central"];
const link = (k) => "https://www.linkedin.com/in/teste-" + k;
const linhaSinais = (k, id, and, obs) => ["Empresa " + k, "Pessoa " + k, k ? link(k) : "", "da rotina", and, "", obs, "sim", id];
const planilha = () => ({
  "Fila | Sinais CMO": [["faixa"], cabSinais, linhaSinais("a", "", "enviado", "10/12 · Convite de conexão enviado\n14/12 · LinkedIn 1 enviado"),
    linhaSinais("b", "1.002", "a fazer", ""), linhaSinais("", "", "enviado", "sem link"), linhaSinais("c", "", "cortado", "")],
  // a aba de seleção segue como antes: todas as colunas do time, e só linha com ID
  "Fila | Direito USP": [["faixa"], ["Nome (rotina)", "Seleção do CEO", "LinkedIn", "Observação do time", "ID no banco central"],
    ["A", "entra", link("x"), "obs", "10"], ["B", "", link("y"), "", ""]],
  "Fila | Sem coluna de ID": [["faixa"], cabSinais.slice(0, 8), linhaSinais("a", "", "enviado", "").slice(0, 8)],
  "Fila | Seleção sem ID": [["faixa"], ["Nome (rotina)", "Seleção do CEO"], ["A", "entra"]],
});
abas = planilha();
const semId = {};
const lidas = lerFilas_(semId);
igual(Object.keys(lidas).sort(), ["Fila | Direito USP", "Fila | Sinais CMO"], "sem a coluna do ID, a aba fica fora");
igual(semId, { "Fila | Sem coluna de ID": 'sem a coluna "ID no banco central"' }, "sem a coluna do ID, sai o motivo só da aba de cadência");
igual(lidas["Fila | Direito USP"], [{ id: "10", campos: { "Seleção do CEO": "entra", "LinkedIn": link("x"), "Observação do time": "obs" } }], "Direito USP: a mesma leitura de antes");
const sinais = lidas["Fila | Sinais CMO"];
igual(sinais.map((l) => l.id), ["", "1002", ""], "cadência: linha com link e sem ID também vai; sem os dois, não");
igual(Object.keys(sinais[0].campos), ["LinkedIn", cabSinais[4], cabSinais[5], cabSinais[6]], "cadência: só as quatro colunas saem da planilha");
ok(sinais[0].campos["Fulana: observação"].split("\n").length === 2, "a observação chega com as quebras de linha");

ok(colunasDaCadencia_(cabSinais) !== null && colunasDaCadencia_(cabBanco) === null, "o tipo da aba sai dos cabeçalhos");
ok(colunasDaCadencia_([...cabSinais, "Beltrano: andamento"]) === null, "duas colunas de andamento: não adivinha");

// o que a função manda para o banco: os quatro campos, com nome fixo
const avc = [];
const campos = camposDaCadencia("Fila | Sinais CMO", sinais, avc);
igual(campos[0], { id: "", campos: { linkedin: link("a"), andamento: "enviado", primeiro_toque: "", observacao: "10/12 · Convite de conexão enviado\n14/12 · LinkedIn 1 enviado" } }, "campos com nome fixo");
ok(campos.length === 3 && avc.length === 0, "todas as linhas seguem, sem aviso");
const todas = [{ id: "1", campos: Object.fromEntries(cabSinais.map((h) => [h, h])) }];
igual(camposDaCadencia("a", todas, avc)[0].campos.observacao, "Fulana: observação", "a observação é a do time, não a da rotina");
for (const [tira, poe, tipo] of [["Fulana: observação", null, "aba_fila_sem_coluna"], [null, "Beltrano: andamento", "aba_fila_coluna_repetida"], ["LinkedIn", null, "aba_fila_sem_coluna"]]) {
  const c = { ...todas[0].campos };
  if (tira) delete c[tira];
  if (poe) c[poe] = "";
  const a = [];
  ok(camposDaCadencia("a", [{ id: "1", campos: c }], a) === null && a.length === 1 && a[0].tipo === tipo, "coluna faltando ou repetida deixa a aba de fora: " + JSON.stringify(a));
}
const vazia = [];
ok(camposDaCadencia("a", [], vazia) === null && vazia.length === 1 && vazia[0].tipo === "aba_fila_sem_linhas", "aba sem linhas: aviso, nada gravado");

// o cadastro: sem a coluna tipo (antes da migração), tudo é seleção; tipo desconhecido não é gravado
igual(lerAba({ cabecalhos: ["x"] }), { tipo: "selecao", cabecalhos: ["x"] }, "cadastro de antes da migração");
igual(lerAba({ tipo: "cadencia", cabecalhos: null }), { tipo: "cadencia", cabecalhos: null }, "cadastro da aba de cadência");
const avt = [];
igual(separarPorTipo(["u", "s", "z"], new Map([["u", lerAba({ tipo: "selecao" })], ["s", lerAba({ tipo: "cadencia" })], ["z", lerAba({ tipo: "outro" })]]), avt),
  { selecao: ["u"], cadencia: ["s"] }, "separação por tipo");
ok(avt.length === 1 && avt[0].tipo === "aba_fila_de_tipo_desconhecido" && avt[0].aba === "z", "tipo desconhecido vira aviso");

// os IDs que voltam: só em célula vazia, pela linha que tem o link, mesmo que ela tenha mudado de lugar
const p2 = planilha()["Fila | Sinais CMO"];
abas = { "Fila | Sinais CMO": [p2[0], p2[1], p2[5], p2[3], p2[4], p2[2]] };
const antes = JSON.stringify(abas);
escritas = [];
preencherIds_({ "Fila | Sinais CMO": [{ link: link("a"), id: 1001 }, { link: link("b"), id: 7 }, { link: link("c"), id: 1003 }, { link: link("fora"), id: 9 }], "Fila | Que não existe": [{ link: "x", id: 1 }] });
igual(escritas, [["Fila | Sinais CMO", 3, 9, "1003"], ["Fila | Sinais CMO", 6, 9, "1001"]], "ID só nas células vazias, na linha do link");
abas["Fila | Sinais CMO"][2][8] = ""; abas["Fila | Sinais CMO"][5][8] = "";
ok(JSON.stringify(abas) === antes, "nenhuma outra célula muda");
preencherIds_(undefined);

// alguém ordena a aba enquanto os IDs são escritos: o ID não vai para a linha de outra pessoa
abas = { "Fila | Sinais CMO": planilha()["Fila | Sinais CMO"] };
escritas = [];
aoEscrever = () => { aoEscrever = () => {}; const a = abas["Fila | Sinais CMO"]; [a[3], a[5]] = [a[5], a[3]]; };
preencherIds_({ "Fila | Sinais CMO": [{ link: link("a"), id: 1001 }, { link: link("c"), id: 1003 }] });
igual(escritas, [["Fila | Sinais CMO", 3, 9, "1001"]], "linha que mudou de lugar no meio: o ID fica para a próxima cópia");
ok(registro.at(-1).includes("1 IDs preenchidos, de 2"), "o registro conta só o que foi escrito: " + registro.at(-1));
aoEscrever = () => {};

// 14. Cabeçalho renomeado, repetido ou que sumiu: a aba não segue como as de seleção, com todas as colunas; vai só o motivo
const trocaCab = (f) => { abas = planilha(); delete abas["Fila | Sem coluna de ID"]; delete abas["Fila | Seleção sem ID"]; abas["Fila | Sinais CMO"][1] = f([...cabSinais]); };
for (const [msg, f, contagem] of [
  ["observação renomeada", (c) => { c[6] = "Fulana: obs"; return c; }, "linkedin 1, andamento 1, primeiro_toque 1, observacao 0"],
  ["andamento renomeado", (c) => { c[4] = "Fulana: situação"; return c; }, "linkedin 1, andamento 0, primeiro_toque 1, observacao 1"],
  ["data do 1º toque renomeada", (c) => { c[5] = "Fulana: 1ª data"; return c; }, "linkedin 1, andamento 1, primeiro_toque 0, observacao 1"],
  ["LinkedIn renomeado", (c) => { c[2] = "Perfil"; return c; }, "linkedin 0, andamento 1, primeiro_toque 1, observacao 1"],
  ["andamento repetido", (c) => { c[7] = "Beltrano: andamento"; return c; }, "linkedin 1, andamento 2, primeiro_toque 1, observacao 1"]]) {
  trocaCab(f);
  pedidos = [];
  resposta = {};
  copiarCentral();
  igual(Object.keys(pedidos[0].filas), ["Fila | Direito USP"], msg + ": a aba não manda nenhuma linha");
  igual(pedidos[0].filas_fora, { "Fila | Sinais CMO": "esperava uma coluna de cada: " + contagem }, msg + ": vai só o motivo");
}
// a Direito USP de verdade tem uma coluna "Andamento da abordagem (rotina)" e segue como sempre
abas = { "Fila | Direito USP": [["faixa"], ["Nome (rotina)", "Andamento da abordagem (rotina)", "Seleção do CEO", "Observação do time", "ID no banco central"], ["A", "x", "entra", "obs", "10"]] };
pedidos = [];
copiarCentral();
igual([pedidos[0].filas, pedidos[0].filas_fora], [{ "Fila | Direito USP": [{ id: "10", campos: { "Seleção do CEO": "entra", "Observação do time": "obs" } }] }, undefined],
  "Direito USP: a coluna de andamento da rotina não a deixa fora");

// 15. A cópia preenche os IDs que a função devolve em ids_filas; a conferência não grava nada, nem no banco nem na aba
abas = planilha();
pedidos = [];
escritas = [];
resposta = { resumo: {}, filas: { "Fila | Sinais CMO": { ligada: true, conferir: false, contagens: { linhas: 3 }, avisos: [] } }, filas_saida: {},
  ids_filas: { "Fila | Sinais CMO": [{ link: link("a"), id: 1001 }] }, avisos: [] };
copiarCentral();
ok(pedidos.length === 1 && pedidos[0].modo === undefined && pedidos[0].filas["Fila | Sinais CMO"].length === 3, "copiar: um pedido, com as três linhas");
igual(escritas, [["Fila | Sinais CMO", 3, 9, "1001"]], "copiar: o ID que voltou em ids_filas entra na linha do link");
abas = planilha();
pedidos = [];
escritas = [];
resposta = { ...resposta, conferencia: { "Fila | Sinais CMO": { ligada: true, conferir: true, contagens: { linhas: 3 }, avisos: [] } } };
conferirFilas();
igual([pedidos.map((p) => p.modo), escritas], [["conferir_filas"], []], "conferirFilas: pede só a conferência e não escreve na aba");

ok(!registro.some((t) => t.includes("linkedin.com") || t.includes("Pessoa ") || t.includes("Convite")), "o registro de execução não tem dado das linhas");

console.log(falhas ? `${falhas} falhas` : "filas: todos passaram");
process.exit(falhas ? 1 : 0);
