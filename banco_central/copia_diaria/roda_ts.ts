// Roda o parser.ts sobre um grids.json e grava o payload (uso: tsx roda_ts.ts <grids.json> <saida.json>).
import { readFileSync, writeFileSync } from "node:fs";
import { montarPayload } from "../../supabase/functions/copia-central/parser.ts";
const [entrada, saida] = process.argv.slice(2);
const grids = JSON.parse(readFileSync(entrada, "utf8"));
writeFileSync(saida, JSON.stringify(montarPayload(grids)));
