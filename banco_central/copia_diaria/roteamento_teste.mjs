// Teste do roteamento da função copia-central (MOT-560): a função de verdade, com um banco de mentira que anota cada
// consulta. Prova que a aba de seleção (Direito USP) faz as mesmas consultas de sempre e que a aba de cadência
// (Sinais CMO) vai para a fila_grava_cadencia, depois da carga e na mesma transação. Sem rede e sem banco; dado inventado.
//
// Uso, da raiz: node --experimental-transform-types banco_central/copia_diaria/roteamento_teste.mjs [index.ts de antes]
// Com o segundo argumento (o index.ts de antes da mudança, numa pasta com o parser.ts e o filas.ts dele), os pedidos da
// Direito USP rodam nas duas versões, e as consultas e a resposta têm de ser as mesmas.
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
let consultas, cadastro, ids;

function responde(texto, v) {
  if (texto.includes("chaves_rotina")) return [{ nome: "copia_central" }];
  if (texto.includes("banco_central.abas_fila")) return cadastro;
  if (texto.includes("carga_central_diaria")) return [{ r: { carga_id: 77, contagens: {} } }];
  if (texto.includes("fila_grava_time")) return [{ r: { aba: v[0], contagens: { iguais: 1 }, avisos: [] } }];
  if (texto.includes("fila_grava_cadencia")) return [{ r: { aba: v[0], ligada: true, conferir: !v[2], contagens: { linhas: 1 }, avisos: [], ids } }];
  if (texto.includes("fila_linhas")) return [{ r: [["A", "entra", "10", ""]] }];
  throw new Error("consulta não prevista: " + texto);
}
globalThis.bancoDeMentira = () => {
  let dentro = false;
  const sql = async (partes, ...v) => {
    const texto = partes.join("?").replace(/\s+/g, " ").trim();
    // a leitura do cadastro e a da chave não gravam nada da aba: ficam fora da comparação
    if (!texto.includes("chaves_rotina") && !texto.includes("banco_central.abas_fila")) consultas.push({ texto, v, dentro });
    return responde(texto, v);
  };
  sql.begin = async (f) => { dentro = true; try { return await f(sql); } finally { dentro = false; } };
  sql.end = async () => {};
  return sql;
};

async function carregar(caminho) {
  let atende;
  globalThis.Deno = { serve: (f) => { atende = f; }, env: { get: () => "postgres://de-mentira" } };
  await import(pathToFileURL(resolve(caminho)).href);
  return atende;
}
const calado = console.log;
async function pedir(atende, corpo) {
  consultas = [];
  const registro = [];
  console.log = (t) => registro.push(String(t));
  try {
    const r = await atende(new Request("https://exemplo.invalid", { method: "POST", headers: { "x-rotina-token": "a".repeat(64) }, body: JSON.stringify(corpo) }));
    return { status: r.status, json: await r.json(), consultas, registro };
  } finally { console.log = calado; }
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
  [200, ["carga_central_diaria", "fila_grava_time", "fila_linhas"], ["aba_fila_sem_coluna"]], "coluna faltando: a aba fica fora e a cópia segue");

console.log(falhas ? `${falhas} falhas` : "roteamento: todos passaram");
process.exit(falhas ? 1 : 0);
