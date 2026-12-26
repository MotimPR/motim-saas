// Teste do roteamento da função copia-central (MOT-560): a função de verdade, com um banco de mentira que anota cada
// consulta. Prova que a aba de seleção (Direito USP) faz as mesmas consultas de sempre e que a aba de cadência
// (Sinais CMO) vai para a fila_grava_cadencia, depois da carga e na mesma transação. Sem rede e sem banco; dado inventado.
//
// Uso, da raiz: node --experimental-transform-types banco_central/copia_diaria/roteamento_teste.mjs [index.ts de antes]
// Com o segundo argumento (o index.ts de antes da mudança, numa pasta com o parser.ts e o filas.ts dele), os pedidos da
// Direito USP rodam nas duas versões, e as consultas e a resposta têm de ser as mesmas.
// Prova também que uma célula errada (data, situação da estratégia, caractere que o banco recusa) não derruba a cópia, e que a
// data e a situação viram aviso na carga do dia (MOT-580).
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
let consultas, travas, cadastro, ids, quebra, noEnsaio = [], noBanco = {}, situacoes = {};
let chaves = [{ nome: "copia_central", ativa: true, sha: sha(CHAVE) }];

function responde(texto, v) {
  // a chave: cada condição só vale se estiver na consulta
  if (texto.includes("chaves_rotina")) {
    return chaves.filter((c) => (!texto.includes("token_sha256 = ?") || v.includes(c.sha)) && (!/\band ativa\b/.test(texto) || c.ativa)
      && (!texto.includes("nome = 'copia_central' or starts_with(nome, 'teste_copia')") || c.nome === "copia_central" || c.nome.startsWith("teste_copia")));
  }
  if (quebra && texto.includes(quebra)) throw Object.assign(new Error("erro de mentira"), { code: "P0001" });
  if (texto.startsWith("update banco_central.cargas")) return [];
  if (/^(rollback to )?savepoint ensaio$/.test(texto)) return [];
  if (texto.includes("a.depois ->> 'nome' = 'ensaio ' || (a.depois ->> 'fonte_ref')")) return noEnsaio;
  if (texto.startsWith("select situacao from banco_central.estrategias where codigo = ")) return situacoes[v[0]] ? [{ situacao: situacoes[v[0]] }] : [];
  if (texto.includes("from banco_central.toques where id = ")) return noBanco[v.join(" ")] ? [{ dia: noBanco[v.join(" ")] }] : [];   // "id envio"
  if (texto.includes("banco_central.abas_fila")) return cadastro;
  if (texto.includes("carga_central_diaria")) return [{ r: { carga_id: 77, contagens: {}, avisos: 1 } }];
  if (texto.includes("fila_grava_time")) return [{ r: { aba: v[0], contagens: { iguais: 1 }, avisos: [] } }];
  if (texto.includes("fila_grava_cadencia")) return [{ r: { aba: v[0], ligada: true, conferir: !v[2], contagens: { linhas: 1 }, avisos: [], ids } }];
  if (texto.includes("fila_linhas")) return [{ r: [["A", "entra", "10", ""]] }];
  throw new Error("consulta não prevista: " + texto);
}
// O sql e o tx são objetos diferentes, como no driver: consulta feita com o sql dentro do begin fica fora da transação.
globalThis.bancoDeMentira = () => {
  const cliente = (dentro) => async (partes, ...v) => {
    const texto = partes.join("?").replace(/\s+/g, " ").trim();
    // a trava de uma cópia por vez, com o que já tinha rodado antes dela: fora da comparação, porque vem em toda cópia
    if (texto.includes("pg_advisory_xact_lock")) { travas.push({ dentro, antes: consultas.length }); return [{}]; }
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
  travas = [];
  const registro = [];
  console.log = console.error = (t) => registro.push(String(t));
  try {
    const r = await atende(new Request("https://exemplo.invalid", { method: "POST", headers: { "x-rotina-token": chave }, body: JSON.stringify(corpo) }));
    return { status: r.status, json: await r.json(), consultas, travas, registro };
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
  igual(r.travas, [{ dentro: true, antes: 0 }], `Direito USP, ${quando}: a trava de uma cópia por vez vem antes de tudo, na mesma transação`);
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
    const { ids_filas: _, ...antes } = a.json;   // só a versão de antes da MOT-560 não tem o campo
    igual(resto, antes, `pedido ${i + 1} da Direito USP: mesma resposta`);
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
igual(r.travas, [], "conferir: não espera a cópia");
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

// 8. A data que não dá para ler (MOT-580). Primeiro a leitura, célula a célula, pela data de início da estratégia
const { montarPayload, semCelulas } = await import(pathToFileURL(resolve("supabase/functions/copia-central/parser.ts")).href);
const le = (celula) => {
  const celulas = semCelulas();
  const p = montarPayload({ "Estratégias": [["Estratégia"], ["x"], ["[Teste] A", "Em andamento", "", "", "", "", "", celula]] }, undefined, celulas);
  return [p.estrategias[0].inicio, ...celulas.avisos.map((a) => a.tipo)];
};
for (const [celula, dia] of [["30/11/2026", "2026-11-30"], ["31/12/2026", "2026-12-31"], ["28/02/2026", "2026-02-28"], ["29/02/2028", "2028-02-29"],
  ["29/02/2000", "2000-02-29"], [" 01/01/2026 ", "2026-01-01"], ["00000", "1899-12-30"], ["46356", "2026-11-30"], ["99999", "2173-10-13"], ["", null], ["  ", null]]) {
  igual(le(celula), [dia], `data "${celula}": lida como antes, sem aviso`);
}
for (const celula of ["31/11/2026", "31/04/2026", "31/06/2026", "31/09/2026", "32/01/2026", "30/02/2028", "29/02/2026", "29/02/2100", "00/11/2026", "10/00/2026",
  "10/13/2026", "01/01/0000"]) {
  igual(le(celula), [null, "data_que_nao_existe"], `data "${celula}": não existe, entra vazia e vira aviso`);
}
for (const celula of ["1/2/2026", "01/02/26", "2026-02-01", "01-02-2026", "01/02/2026 10:00", "1/02/2026", "4635", "a combinar", "-"]) {
  igual(le(celula), [null, "data_em_outro_formato"], `data "${celula}": em outro formato, entra vazia e vira aviso`);
}

// A aba inteira: um contato por caso, com a data errada em cada um dos lugares, ao lado do que está certo
const ABA = "Aba de teste", EST = "aba_de_teste", ERRADA = "31/11/2026";
const comDatas = (envio2) => ({
  "Estratégias": [["Estratégia"], ["x"], ["[Teste] A", "Em andamento", "", "", "", "", "", "01/11/2026"], [], ["[Teste] B", "Em andamento", "", "", "", "", "", ERRADA]],
  [ABA]: [["Aba"], ["Contato", "Fulana Um", "Fulano Dois", "Fulana Três", "Fulano Quatro"], ["Empresa", "Empresa Um", "", "Empresa Três"],
    ["LinkedIn", "https://www.linkedin.com/in/fulana-um"], ["Conexão em", "02/11/2026", ERRADA],
    ["Toque 1", "Convite", "Convite", "Convite", "Convite"], ["Copy", "Olá", "Olá", "", "Olá"], ["Envio", "Enviado", "Enviado", "Não enviado"],
    ["Data de envio", "03/11/2026", envio2, ERRADA, ERRADA],
    ["Resposta", "Oi", "Oi"], ["Data da resposta", ERRADA, "05/11/2026"]],
});
const aviso = (ref, campo, mais) => ({ tipo: "data_que_nao_existe", estrategia: EST, ref: `${ABA}!${ref}`, campo, ...mais });
const OUTROS = [{ ...aviso("", "inicio"), estrategia: "teste_b", ref: "Estratégias!H5" }, aviso("B11", "resposta")];
const cargas = (r) => r.consultas.filter((c) => c.texto.includes("carga_central_diaria")).map((c) => JSON.parse(c.v[0]));
const daCarga = (r) => cargas(r).at(-1);   // a de verdade: a anterior, quando há, é o ensaio
const passos = (r) => r.consultas.map((c) => (/savepoint/.test(c.texto) ? c.texto : nomeDa(c)));
const TOQUE = `${ABA}!C6`, PREVISTO = `${ABA}!E6`;   // as células dos toques que o ensaio procura: o enviado e o que só tem a data prevista
const oPrevisto = { ref: PREVISTO, id: "502", envio: "planejado", apagou: true, dia: null };
const doUpdate = (r) => r.consultas.filter((c) => c.texto.startsWith("update banco_central.cargas")).map((c) => [JSON.parse(c.v[0]), ...c.v.slice(1)]);

const ENSAIO = ["savepoint ensaio", "carga_central_diaria", "auditoria", "rollback to savepoint ensaio"];
noEnsaio = [{ ref: TOQUE, id: "501", envio: "enviado", apagou: true, dia: null }, oPrevisto];
r = await pedir(nova, { grids: comDatas(ERRADA) });
igual([r.status, passos(r), r.consultas.every((c) => c.dentro), r.travas], [200, [...ENSAIO, "toques", "toques", "carga_central_diaria", "cargas"], true, [{ dentro: true, antes: 0 }]],
  "datas erradas: ensaia e desfaz, procura a data dos dois toques que ficaram sem ela, grava e avisa, na mesma transação");
const [ensaiado, gravado] = cargas(r);
igual([ensaiado.fotos, gravado.fotos.length], [[], 2], "datas erradas: o ensaio não leva as fotos das abas");
igual(ensaiado.abas[0].inscricoes.map((i) => i.toques.map((t) => t.nome)), [["Convite"], [`ensaio ${TOQUE}`], [], [`ensaio ${PREVISTO}`]], "datas erradas: no ensaio, só os toques procurados levam a célula no nome");
gravado.abas[0].inscricoes[1].toques[0].nome = `ensaio ${TOQUE}`;
gravado.abas[0].inscricoes[3].toques[0].nome = `ensaio ${PREVISTO}`;
igual({ ...ensaiado, fotos: 0 }, { ...gravado, fotos: 0 }, "datas erradas: fora isso, o ensaio e a carga são iguais");
igual(daCarga(r).estrategias.map((e) => e.inicio), ["2026-11-01", null, null], "datas erradas: só o início errado fica vazio");
igual(daCarga(r).abas[0].inscricoes.map((i) => [i.conexao_em, i.toques.map((t) => [t.envio, t.enviado_em, t.resposta?.data ?? null])]),
  [["2026-11-02", [["enviado", "2026-11-03", null]]], [null, [["enviado", null, "2026-11-05"]]], [null, []], [null, [["planejado", null, null]]]], "datas erradas: o resto do contato entra como sempre");
igual(doUpdate(r), [[[...OUTROS, aviso("C9", "envio", { tipo: "enviado_sem_data" }), aviso("C5", "conexao"), aviso("D9", "envio"), aviso("E9", "envio")], 77]],
  "datas erradas: um aviso por célula, com a aba e a célula da data, e o envio feito sem data com tipo próprio");
ok(r.consultas.at(-1).texto.includes("case when situacao = 'ok' then 'com_aviso' else situacao end"), "datas erradas: a carga passa a com_aviso, sem esconder uma divergência");
igual(r.json.resumo.avisos, 7, "datas erradas: a resposta conta os avisos do banco e os daqui");
ok(!/Fulan|Empresa/.test(JSON.stringify([doUpdate(r), r.json, r.registro])), "datas erradas: nenhum nome no aviso, na resposta nem no registro");

// O envio que o banco já tem com data: a data fica, e o aviso diz qual é
noBanco = { "501 enviado": "2026-11-04" };
r = await pedir(nova, { grids: comDatas(ERRADA) });
igual(cargas(r)[0].abas[0].inscricoes[1].toques[0].enviado_em, null, "envio que já tinha data: o ensaio vai sem ela");
igual(daCarga(r).abas[0].inscricoes[1].toques[0].enviado_em, "2026-11-04", "envio que já tinha data: a do banco continua");
igual(doUpdate(r)[0][0][2], aviso("C9", "envio", { enviado_em: "2026-11-04" }), "envio que já tinha data: o aviso traz a data que ficou");
// A data prevista de um toque ainda não enviado: a Fila do Cockpit depende dela. O mesmo caminho
noBanco = { "502 planejado": "2026-12-10" };
r = await pedir(nova, { grids: comDatas(ERRADA) });
igual([daCarga(r).abas[0].inscricoes[3].toques[0].enviado_em, doUpdate(r)[0][0][5]], ["2026-12-10", aviso("E9", "envio", { enviado_em: "2026-12-10" })], "data prevista: a do banco continua, e o aviso a traz");
// O toque que mudou de envio: a data prevista não vira a do envio feito, nem a do envio feito vira a prevista
noBanco = { "501 planejado": "2026-11-04", "502 enviado": "2026-11-04" };
r = await pedir(nova, { grids: comDatas(ERRADA) });
igual([[1, 3].map((i) => daCarga(r).abas[0].inscricoes[i].toques[0].enviado_em), doUpdate(r)[0][0][2], doUpdate(r)[0][0][5]],
  [[null, null], aviso("C9", "envio", { tipo: "enviado_sem_data" }), aviso("E9", "envio")], "toque que mudou de envio: não herda a data do envio de antes");
// A célula diz planejado, e o toque terminou o ensaio como enviado (outra coluna, ou o Cockpit): basta o aviso
noEnsaio = [{ ...oPrevisto, envio: "enviado", dia: "2026-11-04" }];
r = await pedir(nova, { grids: comDatas(ERRADA) });
igual([passos(r), doUpdate(r)[0][0][5]], [[...ENSAIO, "carga_central_diaria", "cargas"], aviso("E9", "envio")], "envio que não vale: só o aviso da data");
noBanco = { "501 enviado": "2026-11-04" };
// A data que ficou no banco mesmo no ensaio (o envio da fila, com a repositorio_21): só o aviso a leva
noEnsaio = [{ ref: TOQUE, id: "501", envio: "enviado", apagou: false, dia: "2026-11-04" }];
r = await pedir(nova, { grids: comDatas(ERRADA) });
igual([passos(r), daCarga(r).abas[0].inscricoes[1].toques[0].enviado_em, doUpdate(r)[0][0][2]], [[...ENSAIO, "toques", "carga_central_diaria", "cargas"], null, aviso("C9", "envio", { enviado_em: "2026-11-04" })],
  "envio que o banco guarda sozinho: a data vai no aviso, e não na carga");
// A mesma pessoa em outra coluna, com a data certa: a célula errada não passa a data para vazia no caminho, e o aviso traz a
// data com que o toque fica. Se o banco não tinha data nenhuma, ela também é a da outra coluna
noEnsaio = [{ ref: TOQUE, id: "501", envio: "enviado", apagou: true, dia: "2026-11-06" }];
r = await pedir(nova, { grids: comDatas(ERRADA) });
igual([daCarga(r).abas[0].inscricoes[1].toques[0].enviado_em, doUpdate(r)[0][0][2]], ["2026-11-04", aviso("C9", "envio", { enviado_em: "2026-11-06" })], "pessoa em duas colunas: a carga leva a data do banco");
noBanco = {};
r = await pedir(nova, { grids: comDatas(ERRADA) });
igual([daCarga(r).abas[0].inscricoes[1].toques[0].enviado_em, doUpdate(r)[0][0][2]], [null, aviso("C9", "envio", { enviado_em: "2026-11-06" })], "pessoa em duas colunas, nova no banco: a data da outra coluna");
// A célula que a carga não usou (cadência fechada)
noEnsaio = [];
r = await pedir(nova, { grids: comDatas(ERRADA) });
igual([passos(r), daCarga(r).abas[0].inscricoes[1].toques[0].enviado_em, doUpdate(r)[0][0][2]], [[...ENSAIO, "carga_central_diaria", "cargas"], null, aviso("C9", "envio")], "célula que a carga não usou: só o aviso da data");
r = await pedir(nova, { grids: { [ABA]: comDatas("04/11/2026")[ABA].map((l) => l.map((x) => (x === ERRADA ? "" : x))) } });
igual([r.status, r.consultas.map(nomeDa), r.json.resumo.avisos], [200, ["carga_central_diaria"], 1], "sem data errada: nenhuma consulta a mais");
// Data em outro formato: o mesmo caminho da que não existe, com o tipo dela
noEnsaio = [{ ref: TOQUE, id: "501", envio: "enviado", apagou: true, dia: null }];
noBanco = { "501 enviado": "2026-11-04" };
r = await pedir(nova, { grids: comDatas("4/11/2026") });
igual([passos(r).slice(0, 4), daCarga(r).abas[0].inscricoes[1].toques[0].enviado_em, doUpdate(r)[0][0][2]],
  [ENSAIO, "2026-11-04", { ...aviso("C9", "envio", { enviado_em: "2026-11-04" }), tipo: "data_em_outro_formato" }], "data em outro formato: a do banco continua, e o aviso tem tipo próprio");

// 9. A situação da estratégia (MOT-580). As que estão na lista entram como sempre, sem consulta a mais
const comSituacoes = (...s) => ({ "Estratégias": [["Estratégia"], ["x"], ...s.map(([nome, sit]) => [nome, sit])] });
r = await pedir(nova, { grids: comSituacoes(["A", "Em andamento"], ["B", "Em pausa"], ["C", "Planejada"], ["D", " Encerrado "], ["E", "Encerrada"]) });
igual([r.consultas.map(nomeDa), daCarga(r).estrategias.map((e) => e.situacao)], [["carga_central_diaria"], ["em_andamento", "em_pausa", "planejada", "encerrada", "encerrada"]], "situação na lista: entra como antes");
situacoes = { existe_vazia: "em_pausa", existe_minuscula: "em_andamento", existe_fora: "encerrada", duas_linhas: "encerrada" };
r = await pedir(nova, { grids: { ...comSituacoes(["Existe Vazia", ""], ["Existe Minúscula", "em andamento"], ["Existe Fora", "Pausada"], ["Nova Vazia", " "], ["Certa", "Em pausa"], ["Nova Repetida", ""], ["Nova Repetida", "Encerrada"],
  ["Duas Linhas", "Em andamento"], ["Duas Linhas", "Encerado"]), "Nova Vazia": [["Aba"], ["Contato", "Fulana"], ["Toque 1", "Convite"], ["Copy", "Olá"]] } });
igual([r.status, daCarga(r).estrategias.map((e) => [e.codigo, e.situacao])], [200, [["existe_vazia", "em_pausa"], ["existe_minuscula", "em_andamento"], ["existe_fora", "encerrada"], ["certa", "em_pausa"],
  ["nova_repetida", "encerrada"], ["nova_repetida", "encerrada"], ["duas_linhas", "em_andamento"], ["duas_linhas", "encerrada"]]],
  "situação fora da lista: vale a do banco, mesmo com outra linha da estratégia na aba; a nova usa a da outra linha; e a nova sem nenhuma fica fora do dia");
igual([daCarga(r).abas.map((x) => x.estrategia), daCarga(r).fotos.map((f) => f.aba)], [["nova_vazia"], ["Estratégias", "Nova Vazia"]], "estratégia que ficou de fora: a aba dela vai com a foto, e a carga a conta como divergência");
igual(doUpdate(r), [[[3, 4, 5, 6, 8, 11].map((n) => ({ tipo: "situacao_nao_reconhecida", ref: `Estratégias!B${n}`, campo: "situacao" })), 77]], "situação fora da lista: um aviso por célula, sem mais nada");
ok(!/exist|nova|repetid|duas|pausada|encerado/i.test(JSON.stringify([doUpdate(r), r.json, r.registro])), "situação fora da lista: nem o nome da estratégia nem o texto da célula no aviso, na resposta e no registro");
ok(r.consultas.every((c) => c.dentro), "situação fora da lista: tudo na mesma transação");

// 10. O caractere nulo e o meio emoji, que o banco recusa, saem de todos os textos. O emoji inteiro fica
const SUJO = "a\u0000b\ud83dc\ude00d\ud83d\ude00", LIMPO = "abcd\ud83d\ude00";
const sujo = (v) => JSON.parse(JSON.stringify(v).replaceAll("XX", JSON.stringify(SUJO).slice(1, -1)));
const limpo = (v) => JSON.parse(JSON.stringify(v).replaceAll("XX", LIMPO));
const comTexto = { lida_em: "XX", grids: { "Estratégias": [["Estratégia"], ["x"], ["Nome XX", "Em andamento"]], "Aba XX": [["XX"], ["Contato", "Fulana XX"], ["Empresa", "Empresa XX"], ["Toque 1", "Convite"], ["Copy", "Olá XX"], ["Envio", "Enviado"], ["Data de envio", "03/11/2026"]] },
  filas: { [USP]: [{ id: "10XX", campos: { "Seleção do CEO": "XX", "Observação do time": "obs XX" } }], [SINAIS]: [{ id: "XX", campos: { ...filaSinais[0].campos, "Fulana: observação": "XX" } }] } };
const [a, n] = [await pedir(nova, limpo(comTexto)), await pedir(nova, sujo(comTexto))];
igual([n.status, n.consultas, n.json], [200, a.consultas, a.json], "caractere que o banco recusa: as mesmas consultas e a mesma resposta do texto limpo, nas abas de cadência e nas de fila");
ok(n.consultas.length === 4 && n.consultas.every((c) => c.v.some((x) => String(x).includes(LIMPO)) || nomeDa(c) === "fila_linhas"), "caractere que o banco recusa: o resto do texto chega inteiro");

console.log(falhas ? `${falhas} falhas` : "roteamento: todos passaram");
process.exit(falhas ? 1 : 0);
