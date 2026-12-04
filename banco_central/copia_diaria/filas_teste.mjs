// Testes das abas [Fila] casadas pelo nome do cabeçalho (repositorio_12, 04/12/2026).
// Roda sem rede e sem planilha: node --experimental-strip-types banco_central/copia_diaria/filas_teste.mjs
import { readFileSync } from "node:fs";
import vm from "node:vm";
import { ehAbaFila, saidaDaAba, separarCadastradas } from "../../supabase/functions/copia-central/filas.ts";

const codigo = readFileSync(new URL("./apps_script.gs", import.meta.url), "utf8");
const ctx = vm.createContext({});
vm.runInContext(codigo + "\nthis.mesclarFila_ = mesclarFila_; this.ehAbaFila_ = ehAbaFila_;", ctx);
const { mesclarFila_, ehAbaFila_ } = ctx;

let falhas = 0;
const ok = (cond, msg) => { if (!cond) { falhas++; console.log("FALHOU:", msg); } };
const lanca = (f, trecho, msg) => { try { f(); ok(false, msg + " (não lançou)"); } catch (e) { ok(String(e.message).includes(trecho), msg + " (" + e.message + ")"); } };

// Banco: ordem da visão. Aba: o time acrescentou colunas no meio e no fim.
const cabBanco = ["Nome (rotina)", "Seleção do Gaba", "Empresa (rotina)", "Motivo fora da fila (rotina)", "ID no banco central", "Observação do time"];
const cabAba = ["Nome (rotina)", "Enviado?", "Seleção do Gaba", "", "Empresa (rotina)", "Motivo fora da fila (rotina)", "ID no banco central", "Observação do time", "Situação (Cowork)", "Cargo (rotina)"];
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

console.log(falhas ? `${falhas} falhas` : "filas: todos passaram");
process.exit(falhas ? 1 : 0);
