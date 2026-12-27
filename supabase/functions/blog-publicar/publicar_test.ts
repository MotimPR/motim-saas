// deno test publicar_test.ts: a rede é toda simulada.
import { chamarORobo, DISPARO, type Meio } from "./publicar.ts";

const igual = (a: unknown, b: unknown) => {
  if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`esperava ${JSON.stringify(b)}, veio ${JSON.stringify(a)}`);
};
const OBJETO = `7/${"a".repeat(64)}.png`;
const ASSINADO = `/object/sign/blog-imagens/${OBJETO}?token=um.token.de.mentira`;

type Resposta = { status?: number; corpo?: unknown } | "sem rede";
async function rodar(respostas: Record<string, Resposta>, token = "token-de-disparo") {
  const pedidos: { url: string; corpo: unknown; cabecalhos: Record<string, string> }[] = [];
  const log: string[] = [];
  const meio: Meio = {
    base: "https://projeto.test", chave: "publica", autorizacao: "Bearer login-da-pessoa", token,
    buscar: ((url: string, init: RequestInit) => {
      pedidos.push({ url, corpo: JSON.parse(init.body as string), cabecalhos: init.headers as Record<string, string> });
      const r = respostas[url.split("/").pop()!];
      if (r === "sem rede") return Promise.reject(new TypeError("rede"));
      const status = r?.status ?? 200;
      return Promise.resolve(new Response(status === 204 ? null : JSON.stringify(r?.corpo ?? null), { status }));
    }) as typeof fetch,
  };
  return { ...(await chamarORobo(meio, (o) => log.push(o))), pedidos, log };
}
const tudoCerto: Record<string, Resposta> = {
  preparar_publicacao: { corpo: { chamar: true, imagens: [{ id: 3, objeto: OBJETO }] } },
  "blog-imagens": { corpo: [{ error: null, path: OBJETO, signedURL: ASSINADO }] },
  guardar_links_de_imagem: { corpo: 1 },
  dispatches: { status: 204 },
};

Deno.test("assina as imagens com o login da pessoa e só então chama o robô", async () => {
  const r = await rodar(tudoCerto);
  igual([r.status, r.corpo], [200, { chamado: true }]);
  igual(r.pedidos.map((p) => p.url.split("/").pop()), ["preparar_publicacao", "blog-imagens", "guardar_links_de_imagem", "dispatches"]);
  igual(r.pedidos[2].corpo, { p_links: [{ id: 3, caminho: ASSINADO }] });
  igual(r.pedidos.slice(0, 3).map((p) => p.cabecalhos.authorization), Array(3).fill("Bearer login-da-pessoa"));
});

Deno.test("para o GitHub vai só o pedido de rodar, com o token de disparo e sem o login da pessoa", async () => {
  const p = (await rodar(tudoCerto)).pedidos.at(-1)!;
  igual([p.url, p.corpo], [DISPARO, { ref: "main" }]);
  igual([p.cabecalhos.authorization, p.cabecalhos.apikey], ["Bearer token-de-disparo", undefined]);
});

Deno.test("aceita 200 e 204 do GitHub", async () => igual((await rodar({ ...tudoCerto, dispatches: { status: 200, corpo: {} } })).status, 200));

Deno.test("quem não é membro para antes do GitHub", async () => {
  const r = await rodar({ ...tudoCerto, preparar_publicacao: { status: 403 } });
  igual([r.status, r.pedidos.length], [403, 1]);
});

Deno.test("sem nada na fila, não chama o robô", async () => {
  const r = await rodar({ ...tudoCerto, preparar_publicacao: { corpo: { chamar: false, imagens: [] } } });
  igual([r.corpo, r.pedidos.length], [{ chamado: false }, 1]);
});

Deno.test("muitas imagens: assina e guarda em lotes de até 200, sem perder nenhuma", async () => {
  const imagens = Array.from({ length: 450 }, (_, n) => ({ id: n + 1, objeto: `7/${String(n).padStart(64, "0")}.png` }));
  const r = await rodar({ ...tudoCerto, preparar_publicacao: { corpo: { chamar: true, imagens } } });
  const nome = (p: { url: string }) => p.url.split("/").pop();
  igual(r.pedidos.filter((p) => nome(p) === "blog-imagens").map((p) => (p.corpo as { paths: string[] }).paths.length), [200, 200, 50]);
  igual(r.pedidos.filter((p) => nome(p) === "blog-imagens").flatMap((p) => (p.corpo as { paths: string[] }).paths), imagens.map((i) => i.objeto));
  igual([r.status, nome(r.pedidos.at(-1)!)], [200, "dispatches"]);
});

Deno.test("imagem sem assinatura não segura os outros textos", async () => {
  const r = await rodar({ ...tudoCerto, "blog-imagens": { corpo: [{ error: "sumiu", path: OBJETO, signedURL: null }] } });
  igual([r.status, r.pedidos.map((p) => p.url.split("/").pop())], [200, ["preparar_publicacao", "blog-imagens", "dispatches"]]);
});

Deno.test("GitHub fora do ar, recusado ou sem token: 503, e o log diz só o passo", async () => {
  for (const [resposta, onde] of [["sem rede", "github sem resposta"], [{ status: 401 }, "github 401"], [{ status: 422 }, "github 422"]] as const) {
    const r = await rodar({ ...tudoCerto, dispatches: resposta });
    igual([r.status, r.log], [503, [onde]]);
  }
  const semToken = await rodar(tudoCerto, "");
  igual([semToken.status, semToken.log, semToken.pedidos.length], [503, ["sem token"], 3]);
});

Deno.test("resposta fora do formato não vira 200", async () => igual((await rodar({ ...tudoCerto, preparar_publicacao: { corpo: null } })).status, 503));
