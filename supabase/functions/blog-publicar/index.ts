// Edge Function blog-publicar (MOT-584): depois que a pessoa publica um texto do blog, a tela chama esta função, que prepara
// as imagens e chama o robô da publicação (.github/workflows/publicar-blog.yml).
//
// Quem pode chamar: só membro. O verify_jwt fica ligado (supabase/config.toml), e as funções do esquema blog conferem o
// login de quem chamou. O corpo do pedido é ignorado: não há o que escolher aqui, porque a fila está no banco.
//
// Segredo: BLOG_TOKEN_DISPARO, um token do GitHub que só dispara workflow neste repositório.
// Log: só em que passo parou e o status HTTP. Nada do texto, dos links nem de quem chamou.

import { chamarORobo } from "./publicar.ts";

const ORIGENS = new Set(["https://saas.motim.cc", "http://localhost:5173"]);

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

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors(req) });
  await req.body?.cancel();
  if (req.method !== "POST") return responder(req, 405, { erro: "só POST" });
  const autorizacao = req.headers.get("authorization") ?? "";
  if (!/^Bearer \S+$/.test(autorizacao)) return responder(req, 401, { erro: "sem login" });
  const base = Deno.env.get("SUPABASE_URL"), chave = Deno.env.get("SUPABASE_ANON_KEY");
  if (!base || !chave) return responder(req, 503, { erro: "não deu para chamar o robô" });
  const { status, corpo } = await chamarORobo(
    { base, chave, autorizacao, token: (Deno.env.get("BLOG_TOKEN_DISPARO") ?? "").trim(), buscar: fetch },
    (onde) => console.log(JSON.stringify({ parou: onde })),
  );
  return responder(req, status, corpo);
});
