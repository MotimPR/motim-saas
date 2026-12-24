// Teste do roteamento da função copia-central (MOT-560): a função de verdade, com um banco de mentira que anota cada
// consulta. Prova que a aba de seleção (Direito USP) faz as mesmas consultas de sempre e que a aba de cadência
// (Sinais CMO) vai para a fila_grava_cadencia, depois da carga e na mesma transação. Sem rede e sem banco; dado inventado.
//
// Uso, da raiz: node --experimental-transform-types banco_central/copia_diaria/roteamento_teste.mjs [index.ts de antes]
// Com o segundo argumento (o index.ts de antes da mudança, numa pasta com o parser.ts e o filas.ts dele), os pedidos da
// Direito USP rodam nas duas versões, e as consultas e a resposta têm de ser as mesmas.
import { createHash } from "node:crypto";
import { registerHooks } from "node:module";
import { pathToFileURL } from "node:url";
import { resolve } from "node:path";

const BANCO = "data:text/javascript,export default (...a) => globalThis.bancoDeMentira(...a)";
registerHooks({
  resolve: (nome, contexto, seguinte) =>
    nome.startsWith("https://deno.land/x/postgresjs") ? { url: BANCO, shortCircuit: true } : seguinte(nome, contexto),
});

let falhas = 0;
const ok = (cond, msg) => { if (!cond) { falhas++; console.log("FALHOU:", msg); } };
const igual = (a, b, msg) => ok(JSON.stringify(a) === JSON.stringify(b), `${msg}\n  veio     ${JSON.stringify(a)}\n  esperado ${JSON.stringify(b)}`);

const USP = "Fila | Direito USP";
const SINAIS = "Fila | Sinais CMO";
const cabUsp = ["Nome (rotina)", "Seleção do CEO", "ID no banco central", "Observação do time"];
const IDS = [{ link: "https://www.linkedin.com/in/teste-a", id: 1001 }];
const CHAVE = "a".repeat(64);
const sha = (t) => createHash("sha256").update(t).digest("hex");
let consultas, cadastro, ids, quebra;
let chaves = [{ nome: "copia_central", ativa: true, sha: sha(CHAVE) }];

function responde(texto, v) {
  // a chave: cada condição só vale se estiver na consulta
  if (texto.includes("chaves_rotina")) {
    return chaves.filter((c) => (!texto.includes("token_sha256 = ?") || v.includes(c.sha)) && (!/\band ativa\b/.test(texto) || c.ativa)
      && (!texto.includes("nome = 'copia_central' or starts_with(nome, 'teste_copia')") || c.nome === "copia_central" || c.nome.startsWith("teste_copia")));
  }
  if (quebra && texto.includes(quebra)) throw Object.assign(new Error("erro de mentira"), { code: "P0001" });
  if (texto.startsWith("update banco_central.cargas")) return [];
  if (texto.includes("banco_central.abas_fila")) return cadastro;
  if (texto.includes("carga_central_diaria")) return [{ r: { carga_id: 77, contagens: {} } }];
  if (texto.includes("fila_grava_time")) return [{ r: { aba: v[0], contagens: { iguais: 1 }, avisos: [] } }];
  if (texto.includes("fila_grava_cadencia")) return [{ r: { aba: v[0], ligada: true, conferir: !v[2], contagens: { linhas: 1 }, avisos: [], ids } }];
  if (texto.includes("fila_linhas")) return [{ r: [["A", "entra", "10", ""]] }];
  throw new Error("consulta não prevista: " + texto);
}
// O sql e o tx são objetos diferentes, como no driver: consulta feita com o sql dentro do begin fica fora da transação.
globalThis.bancoDeMentira = () => {
  const cliente = (dentro) => async (partes, ...v) => {
    const texto = partes.join("?").replace(/\s+/g, " ").trim();
    // a leitura do cadastro e a da chave não gravam nada da aba: ficam fora da comparação
    if (!texto.includes("chaves_rotina") && !texto.includes("banco_central.abas_fila")) consultas.push({ texto, v, dentro });
    return responde(texto, v);
  };
  const sql = cliente(false);
  sql.begin = (f) => f(cliente(true));
  sql.end = async () => {};
  return sql;
};

async function carregar(caminho) {
  let atende;
  globalThis.Deno = { serve: (f) => { atende = f; }, env: { get: () => "postgres://de-mentira" } };
  await import(pathToFileURL(resolve(caminho)).href);
  return atende;
}
const calado = console.log, caladoErro = console.error;
async function pedir(atende, corpo, chave = CHAVE) {
  consultas = [];
  const registro = [];
  console.log = console.error = (t) => registro.push(String(t));
  try {
    const r = await atende(new Request("https://exemplo.invalid", { method: "POST", headers: { "x-rotina-token": chave }, body: JSON.stringify(corpo) }));
    return { status: r.status, json: await r.json(), consultas, registro };
  } finally { console.log = calado; console.error = caladoErro; }
}

const grids = { "Estratégias": [["Estratégia"], ["x"]] };
const filaUsp = [{ id: "10", campos: { "Seleção do CEO": "entra", "Observação do time": "obs", "Coluna nova do time": "não vai" } }];
const filaSinais = [{ id: "", campos: { "LinkedIn": IDS[0].link, "Fulana: andamento (a fazer, enviado)": "enviado", "Fulana: data do 1º toque": "10/12/2026",
  "Fulana: observação": "10/12 · Convite de conexão enviado" } }];
const gravaUsp = JSON.stringify([{ id: "10", campos: { "Seleção do CEO": "entra", "Observação do time": "obs" } }]);
const gravaSinais = JSON.stringify([{ id: "", campos: { linkedin: IDS[0].link, andamento: "enviado", primeiro_toque: "10/12/2026", observacao: "10/12 · Convite de conexão enviado" } }]);
const PEDIDOS_USP = [
  { grids, filas: { [USP]: filaUsp } },
  { filas: { [USP]: filaUsp } },
  { grids, abas_fila: [USP] },
  { modo: "conferir_filas", filas: { [USP]: filaUsp } },
  { modo: "linhas", abas_fila: [USP] },
  { grids },
];
const nomeDa = (c) => c.texto.match(/banco_central\.(\w+)/)[1];

const nova = await carregar("supabase/functions/copia-central/index.ts");

// 1. Direito USP, com o cadastro de antes da migração (sem a coluna tipo) e com o de depois
for (const [quando, tipo] of [["antes da migração", undefined], ["depois da migração", "selecao"]]) {
  cadastro = [{ aba: USP, cabecalhos: cabUsp, ...(tipo ? { tipo } : {}) }, ...(tipo ? [{ aba: SINAIS, tipo: "cadencia", cabecalhos: null }] : [])];
  const r = await pedir(nova, PEDIDOS_USP[0]);
  igual(r.consultas.map(nomeDa), ["carga_central_diaria", "fila_grava_time", "fila_linhas"], `Direito USP, ${quando}: as três consultas, nesta ordem`);
  ok(r.consultas.every((c) => c.dentro), `Direito USP, ${quando}: tudo na mesma transação`);
  igual(r.consultas[1].v, [USP, gravaUsp, 77], `Direito USP, ${quando}: os mesmos campos e a carga do dia`);
  igual(r.json.filas_saida, { [USP]: { cabecalhos: cabUsp, linhas: [["A", "entra", "10", ""]] } }, `Direito USP, ${quando}: as linhas voltam com os cabeçalhos`);
  igual(r.json.avisos, [], `Direito USP, ${quando}: sem aviso`);
}

// 2. A mesma coisa contra a versão de antes, pedido a pedido
if (process.argv[2]) {
  const antiga = await carregar(process.argv[2]);
  for (const [i, corpo] of PEDIDOS_USP.entries()) {
    const a = await pedir(antiga, corpo);
    const n = await pedir(nova, corpo);
    igual(n.consultas, a.consultas, `pedido ${i + 1} da Direito USP: mesmas consultas nas duas versões`);
    const { ids_filas, ...resto } = n.json;
    igual(resto, a.json, `pedido ${i + 1} da Direito USP: mesma resposta`);
    ok(ids_filas === undefined || Object.keys(ids_filas).length === 0, `pedido ${i + 1}: nenhum ID a preencher`);
    igual(n.registro.length, a.registro.length, `pedido ${i + 1}: mesmo registro`);
  }
  console.log(`Direito USP: ${PEDIDOS_USP.length} pedidos iguais nas duas versões`);
}

// 3. As duas abas juntas: cada uma na sua função, e a de cadência depois da carga
cadastro = [{ aba: USP, cabecalhos: cabUsp, tipo: "selecao" }, { aba: SINAIS, tipo: "cadencia", cabecalhos: null }];
ids = IDS;
let r = await pedir(nova, { grids, filas: { [SINAIS]: filaSinais, [USP]: filaUsp } });
igual(r.consultas.map(nomeDa), ["carga_central_diaria", "fila_grava_time", "fila_grava_cadencia", "fila_linhas"], "as duas abas: ordem das consultas");
igual(r.consultas[1].v, [USP, gravaUsp, 77], "as duas abas: a Direito USP não muda com a outra no pedido");
igual(r.consultas[2].v, [SINAIS, gravaSinais, 77], "cadência: os quatro campos, com nome fixo, e a carga do dia");
ok(r.consultas[2].dentro && r.consultas[2].texto.includes(", false)"), "cadência: grava na mesma transação");
igual(r.json.ids_filas, { [SINAIS]: IDS }, "cadência: os IDs que faltavam voltam à parte");
igual(Object.keys(r.json.filas_saida), [USP], "cadência: não entra em filas_saida, que a versão antiga do script usaria para acrescentar linhas");
ok(!JSON.stringify(r.json.filas).includes("linkedin.com"), "cadência: as contagens não levam link");
ok(!r.registro.some((t) => t.includes("linkedin.com") || t.includes("Convite")), "o registro da função não tem dado das linhas");

ids = [];
r = await pedir(nova, { filas: { [SINAIS]: filaSinais } });
igual([r.consultas.map(nomeDa), r.consultas[0].v[2], r.json.ids_filas], [["fila_grava_cadencia"], null, {}], "cadência sozinha: sem carga e sem ID a preencher");
r = await pedir(nova, { modo: "conferir_filas", filas: { [SINAIS]: filaSinais } });
igual(r.consultas.map(nomeDa), ["fila_grava_cadencia"], "conferir: chama a função de cadência");
ok(!r.consultas[0].dentro && r.consultas[0].texto.includes("null, true)") && r.json.conferencia[SINAIS].conferir === true, "conferir: no modo que não grava");
r = await pedir(nova, { modo: "linhas", abas_fila: [SINAIS] });
igual([r.status, r.consultas, r.json.filas_saida], [200, [], {}], "linhas (inicializarFilas): a aba de cadência não é regravada");

// 4. Aba de cadência sem uma coluna: aviso, e o resto da cópia segue
const semObs = [{ id: "", campos: { ...filaSinais[0].campos } }];
delete semObs[0].campos["Fulana: observação"];
r = await pedir(nova, { grids, filas: { [SINAIS]: semObs, [USP]: filaUsp } });
igual([r.status, r.consultas.map(nomeDa), r.json.avisos.map((a) => a.tipo)],
  [200, ["carga_central_diaria", "fila_grava_time", "cargas", "fila_linhas"], ["aba_fila_sem_coluna"]], "coluna faltando: a aba fica fora e a cópia segue");


// 5. O motivo de a aba ficar fora vai para a carga do dia, na mesma transação, seja a função ou o script quem descobriu
const naCarga = (r) => r.consultas.filter((c) => c.texto.startsWith("update banco_central.cargas")).map((c) => [c.dentro, ...c.v]);
igual(naCarga(r), [[true, SINAIS, "aba_fila_sem_coluna", "observacao: 0 colunas; nada desta aba foi gravado", 77]], "coluna faltando: o motivo fica na carga");
const motivo = "esperava uma coluna de cada: linkedin 1, andamento 1, primeiro_toque 1, observacao 0";
r = await pedir(nova, { grids, filas: { [USP]: filaUsp }, filas_fora: { [SINAIS]: motivo } });
igual([r.status, r.consultas.map(nomeDa), naCarga(r), r.json.avisos],
  [200, ["carga_central_diaria", "fila_grava_time", "cargas", "fila_linhas"], [[true, SINAIS, "aba_fila_fora", motivo, 77]], [{ tipo: "aba_fila_fora", aba: SINAIS, detalhe: motivo }]],
  "aba fora pelo script: a cópia segue, e o motivo fica na carga e na resposta");
r = await pedir(nova, { grids, filas: { [SINAIS]: [] } });
igual(naCarga(r).map((c) => c[2]), ["aba_fila_sem_linhas"], "aba sem nenhuma linha: outro motivo");
r = await pedir(nova, { grids, filas_fora: { "Fila | Outra": "x".repeat(900) } });
igual([r.status, naCarga(r), r.json.avisos], [200, [], [{ tipo: "aba_fila_nao_cadastrada", aba: "Fila | Outra" }]], "aba sem cadastro: só o aviso de sempre");
r = await pedir(nova, { grids, filas_fora: { [SINAIS]: "x".repeat(900) } });
igual(naCarga(r)[0]?.[3].length, 200, "o motivo tem teto de tamanho");
r = await pedir(nova, { filas: { [USP]: filaUsp }, filas_fora: { [SINAIS]: motivo } });
igual([r.status, naCarga(r), r.json.avisos?.length], [200, [], 1], "sem carga do dia: só o aviso na resposta");
r = await pedir(nova, { modo: "conferir_filas", filas: { [SINAIS]: semObs, [USP]: filaUsp } });
igual([r.status, r.consultas.map(nomeDa)], [200, ["fila_grava_time"]], "conferir com a aba fora: nada é gravado, nem o motivo");
for (const errado of [{ "Outra aba": motivo }, { [SINAIS]: 1 }, ["x"], "x"]) {
  r = await pedir(nova, { grids, filas_fora: errado });
  igual([r.status, r.consultas, String(r.json.erro).includes("filas_fora")], [400, [], true], "filas_fora fora do formato: 400 com o motivo, sem gravar");
}

// 6. A chave: a que não confere, a inativa e a de outra rotina recebem 401, sem nenhuma consulta
const boa = chaves;
for (const [quais, chave, msg] of [[boa, "b".repeat(64), "chave que não confere"], [[{ ...boa[0], ativa: false }], CHAVE, "chave inativa"],
  [[{ ...boa[0], nome: "outra_rotina" }], CHAVE, "chave de outra rotina"], [boa, "", "sem chave"]]) {
  chaves = quais;
  r = await pedir(nova, { grids, filas: { [SINAIS]: filaSinais } }, chave);
  igual([r.status, r.consultas, r.json.ok], [401, [], undefined], msg);
}
chaves = boa;

// 7. Erro no banco: a resposta é um erro, e o que vinha depois não roda
for (const [onde, antes] of [["carga_central_diaria", 1], ["fila_grava_cadencia", 2], ["update banco_central.cargas", 2]]) {
  quebra = onde;
  r = await pedir(nova, { grids, filas: { [SINAIS]: onde.startsWith("update") ? semObs : filaSinais } });
  igual([r.status, r.json, r.consultas.length], [400, { erro: "erro de mentira" }, antes], "erro em " + onde);
  ok(r.consultas.every((c) => c.dentro), "erro em " + onde + ": tudo na transação, que é desfeita");
}
quebra = undefined;

console.log(falhas ? `${falhas} falhas` : "roteamento: todos passaram");
process.exit(falhas ? 1 : 0);
