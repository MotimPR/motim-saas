// Casos das regras que só o parser.ts tem (aba nova, estratégia sem mapa, abas ignoradas, datas).
import { readFileSync } from "node:fs";
import { montarPayload, slug } from "../../supabase/functions/copia-central/parser.ts";
const g = JSON.parse(readFileSync(process.argv[2], "utf8"));
let falhas = 0;
const ok = (cond: boolean, msg: string) => { if (!cond) { falhas++; console.log("FALHOU:", msg); } };

const copia = structuredClone(g);
copia["Nova Frente X"] = structuredClone(g["Consultorias TI"]);
copia["SEQ teste"] = structuredClone(g["Consultorias TI"]);
copia["Copies por pessoa"] = structuredClone(g["Consultorias TI"]);
copia["USP novembro - cadencia"] = structuredClone(g["Consultorias TI"]);
copia["Lixo"] = [["a"], ["b"]];
copia["Estratégias"].splice(copia["Estratégias"].length - 1, 0,
  ["[Ação Nova] \u2014 Teste", "Planejada", "", "", "", "", "", "45967", "", "", "", "", "", "", "", ""]);
const p = montarPayload(copia, "2026-11-24T09:00:00-03:00");
const nova = p.abas.find((a) => a.estrategia === "nova_frente_x");
ok(!!nova && nova.cadencia_padrao === "Nova Frente X", "aba nova vira estratégia slug com cadência = nome da aba");
ok((nova?.inscricoes[0] as any)?.ref?.startsWith("Nova Frente X!"), "ref da aba nova");
const estNova = p.estrategias.find((e) => e.codigo === "nova_frente_x");
ok(!!estNova && estNova.situacao === "planejada" && estNova.aba_central === "Nova Frente X", "aba nova entra em estrategias");
const semMapa = p.estrategias.find((e) => e.codigo === "acao_nova_teste");
ok(!!semMapa && semMapa.aba_central === null && semMapa.inicio === "2025-11-06", "estratégia sem mapa: slug, aba nula, data de série");
ok(!p.abas_lidas.some((n) => n.startsWith("SEQ") || n === "Copies por pessoa" || n === "USP novembro - cadencia" || n === "Lixo"), "abas ignoradas fora");
ok(p.fotos.length === p.abas_lidas.length, "uma foto por aba lida");
ok(p.lida_em === "2026-11-24T09:00:00-03:00", "lida_em");
ok(p.estrategias.filter((e) => e.codigo === "consultorias_ti").length === 1, "consultorias_ti uma vez");
ok(slug("[SOV] - BaaS e pagamentos") === "sov_baas_e_pagamentos" && slug("Seleção Ñ") === "selecao_n", "slug");
console.log(falhas ? `${falhas} falhas` : "casos: todos passaram");
process.exit(falhas ? 1 : 0);
