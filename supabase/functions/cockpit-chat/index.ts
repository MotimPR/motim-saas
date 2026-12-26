// Edge Function cockpit-chat (MOT-542): o chat do Cockpit. Recebe {texto, conversa?} de um membro logado, responde em SSE
// com o modelo da Anthropic e três ferramentas só de leitura, e grava a resposta e o uso. O caminho está no atender.ts.
//
// Segredos: ANTHROPIC_API_KEY e CHAT_REGISTRO_DB_URL (a conexão do papel chat_registro pelo pooler, porta 6543). O
// SUPABASE_URL e a SUPABASE_ANON_KEY o Supabase já põe. A service_role não é usada. Falta algum: 503, antes de abrir pergunta.
// O HUBSPOT_TOKEN_LEITURA (MOT-563) é opcional: sem ele a function sobe, e as ferramentas do HubSpot respondem que não
// leram. É uma chave só de leitura, e o hubspot.ts é o único arquivo que a vê.

import { atender, type Deps } from "./atender.ts";
import { rpcComLogin } from "./banco.ts";
import { hubspotComChave } from "./hubspot.ts";
import { modeloAnthropic } from "./modelo.ts";
import { registroPostgres } from "./registro.ts";

declare const EdgeRuntime: { waitUntil(p: Promise<unknown>): void } | undefined;

const vivas = new Set<AbortController>();
// a function vai desligar (tempo ou memória): cada pergunta em andamento fecha como falha, com o custo pelo teto
addEventListener("beforeunload", () => vivas.forEach((c) => c.abort("desligamento")));

function montar(): Deps | null {
  const [base, anon, api, banco] = ["SUPABASE_URL", "SUPABASE_ANON_KEY", "ANTHROPIC_API_KEY", "CHAT_REGISTRO_DB_URL"].map((n) => Deno.env.get(n));
  if (!base || !anon || !api || !banco) return null;
  return {
    rpc: (autorizacao) => rpcComLogin(base, anon, autorizacao),
    modelo: modeloAnthropic(api),
    registro: registroPostgres(banco),
    hubspot: ((chave) => (chave ? hubspotComChave(chave) : null))(Deno.env.get("HUBSPOT_TOKEN_LEITURA")?.trim()),
    segundoPlano: (p) => typeof EdgeRuntime === "undefined" ? void p : EdgeRuntime.waitUntil(p),
    vivas,
    agora: () => Date.now(),
  };
}

const deps = montar();
Deno.serve((req) => {
  if (deps || req.method === "OPTIONS") return atender(req, deps ?? ({} as Deps));
  console.error(JSON.stringify({ erro: "falta segredo" }));
  return new Response(JSON.stringify({ erro: "o chat ainda não está configurado" }), {
    status: 503,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
  });
});
