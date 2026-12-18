// Edge Function ler-pagina-materia (MOT-482): recebe o link de uma matéria e devolve o título, o nome do site e a data
// de publicação que a página traz, para a tela de lançar preencher e a pessoa conferir antes de gravar. Não grava nada.
//
// Quem pode chamar: só membro. O verify_jwt fica ligado (supabase/config.toml), então sem login a chamada nem chega
// aqui; dentro, saas.e_membro() é conferido com o login de quem chamou (o mesmo critério do banco). Conta logada que
// não é membro recebe 403.
//
// A busca da página segue a conduta da checagem de link vivo (ler.ts e http.ts). O veículo não sai daqui: a tela acha
// o veículo pelo domínio nas matérias já lançadas (decisão do Felipe, 18/12/2026).
//
// Log: só o motivo, o status HTTP e o tempo. Nem o link, nem a página, nem o título vão para o log.

import { lerPagina, USER_AGENT } from "./ler.ts";
import { transporteDeno } from "./http.ts";

const ORIGENS = new Set(["https://saas.motim.cc", "http://localhost:5173"]);
const TETO_CORPO = 8 * 1024;

function cors(req: Request): Record<string, string> {
  const origem = req.headers.get("origin") ?? "";
  const h: Record<string, string> = {
    "access-control-allow-methods": "POST, OPTIONS",
    "access-control-allow-headers": "authorization, apikey, content-type, x-client-info",
    "access-control-max-age": "600",
    vary: "Origin",
  };
  if (ORIGENS.has(origem)) h["access-control-allow-origin"] = origem;
  return h;
}

function responder(req: Request, status: number, corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", ...cors(req) },
  });
}

// saas.e_membro() com o login de quem chamou, pela API do próprio projeto.
async function eMembro(autorizacao: string): Promise<boolean> {
  const base = Deno.env.get("SUPABASE_URL");
  const chave = Deno.env.get("SUPABASE_ANON_KEY");
  if (!base || !chave) return false;
  const r = await fetch(`${base}/rest/v1/rpc/e_membro`, {
    method: "POST",
    headers: {
      authorization: autorizacao,
      apikey: chave,
      "content-type": "application/json",
      "content-profile": "saas",
      "accept-profile": "saas",
    },
    body: "{}",
    signal: AbortSignal.timeout(5000),
  });
  if (!r.ok) {
    await r.body?.cancel();
    return false;
  }
  return (await r.json()) === true;
}

// O corpo do pedido lido em fluxo, parando ao passar do teto (sem Content-Length, o req.text() leria tudo antes).
async function corpoComTeto(req: Request): Promise<string | null> {
  if (!req.body) return "";
  const leitor = req.body.getReader();
  const partes: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await leitor.read();
    if (done) break;
    total += value.byteLength;
    if (total > TETO_CORPO) {
      await leitor.cancel().catch(() => {});
      return null;
    }
    partes.push(value);
  }
  const junto = new Uint8Array(total);
  let pos = 0;
  for (const p of partes) {
    junto.set(p, pos);
    pos += p.byteLength;
  }
  return new TextDecoder().decode(junto);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors(req) });
  if (req.method !== "POST") return responder(req, 405, { erro: "só POST" });

  const autorizacao = req.headers.get("authorization") ?? "";
  if (!/^Bearer \S+$/.test(autorizacao)) return responder(req, 401, { erro: "sem login" });
  let membro = false;
  try {
    membro = await eMembro(autorizacao);
  } catch {
    return responder(req, 503, { erro: "não deu para conferir o acesso" });
  }
  if (!membro) return responder(req, 403, { erro: "sem acesso" });

  const declarado = Number(req.headers.get("content-length") ?? "0");
  if (declarado > TETO_CORPO) return responder(req, 413, { erro: "corpo grande demais" });
  let url: unknown;
  try {
    const texto = await corpoComTeto(req);
    if (texto === null) return responder(req, 413, { erro: "corpo grande demais" });
    url = (JSON.parse(texto) as { url?: unknown }).url;
  } catch {
    return responder(req, 400, { erro: "corpo inválido" });
  }
  if (typeof url !== "string" || !url.trim() || url.length > 2000) return responder(req, 400, { erro: "url inválida" });

  const inicio = Date.now();
  const leitura = await lerPagina(url, transporteDeno(USER_AGENT));
  console.log(
    JSON.stringify({
      leitura: leitura.ok ? "ok" : leitura.motivo,
      status: leitura.ok ? 200 : (leitura.status ?? null),
      ms: Date.now() - inicio,
    }),
  );
  return responder(req, 200, leitura);
});
