// Chama o robô da publicação do blog. Separado do index.ts para ter teste, com a rede de fora.
//
// Tudo no banco e no Storage sai com o login de quem publica: quem não é membro para na primeira chamada. Para o GitHub
// vai só "rode o workflow", sem nada do texto: o robô lê a fila no banco.

export const DISPARO = "https://api.github.com/repos/MotimPR/motim-saas/actions/workflows/publicar-blog.yml/dispatches";
const LOTE = 200; // o banco não guarda mais links do que isto numa chamada
const VALE = 24 * 60 * 60; // segundos que o robô tem para baixar cada imagem

export interface Meio {
  base: string; // o endereço do projeto no Supabase
  chave: string; // a chave pública
  autorizacao: string; // o login de quem chamou
  token: string; // só dispara workflow neste repositório
  buscar: typeof fetch;
}
export type Resultado =
  | { status: 200; corpo: { chamado: boolean } }
  | { status: 401 | 403 | 503; corpo: { erro: string } };

class Parou extends Error {
  constructor(readonly status: 401 | 403 | 503, readonly erro: string, readonly onde: string) {
    super(onde);
  }
}

async function pedir(m: Meio, onde: string, url: string, corpo: unknown, cabecalhos: Record<string, string>): Promise<Response> {
  let r: Response;
  try {
    r = await m.buscar(url, {
      method: "POST",
      headers: { "content-type": "application/json", ...cabecalhos },
      body: JSON.stringify(corpo),
      signal: AbortSignal.timeout(10_000),
    });
  } catch {
    throw new Parou(503, "não deu para chamar o robô", `${onde} sem resposta`);
  }
  if (r.ok) return r;
  await r.body?.cancel();
  if (onde !== "github" && r.status === 401) throw new Parou(401, "sem login", onde);
  if (onde !== "github" && r.status === 403) throw new Parou(403, "sem acesso", onde);
  throw new Parou(503, "não deu para chamar o robô", `${onde} ${r.status}`);
}

export async function chamarORobo(m: Meio, registrar: (onde: string) => void): Promise<Resultado> {
  const comLogin = { authorization: m.autorizacao, apikey: m.chave };
  const banco = async (funcao: string, corpo: unknown) =>
    (await pedir(m, funcao, `${m.base}/rest/v1/rpc/${funcao}`, corpo, { ...comLogin, "content-profile": "blog", "accept-profile": "blog" })).json();
  try {
    const { chamar, imagens } = (await banco("preparar_publicacao", {})) as { chamar: boolean; imagens: { id: number; objeto: string }[] };
    if (!chamar) return { status: 200, corpo: { chamado: false } };
    for (let n = 0; n < imagens.length; n += LOTE) {
      const lote = imagens.slice(n, n + LOTE);
      const r = await pedir(m, "storage", `${m.base}/storage/v1/object/sign/blog-imagens`, { expiresIn: VALE, paths: lote.map((i) => i.objeto) }, comLogin);
      const assinados = new Map(((await r.json()) as { path: string; signedURL: string | null }[]).map((a) => [a.path, a.signedURL]));
      // Imagem que não deu para assinar fica sem link: o robô diz qual texto parou por causa dela, e os outros seguem.
      const links = lote.flatMap((i) => (assinados.get(i.objeto) ? [{ id: i.id, caminho: assinados.get(i.objeto) }] : []));
      if (links.length) await banco("guardar_links_de_imagem", { p_links: links });
    }
    if (!m.token) throw new Parou(503, "não deu para chamar o robô", "sem token");
    const r = await pedir(m, "github", DISPARO, { ref: "main" }, {
      authorization: `Bearer ${m.token}`,
      accept: "application/vnd.github+json",
      "x-github-api-version": "2022-11-28",
      "user-agent": "motim-blog-publicar",
    });
    await r.body?.cancel();
    return { status: 200, corpo: { chamado: true } };
  } catch (e) {
    const p = e instanceof Parou ? e : new Parou(503, "não deu para chamar o robô", "resposta fora do formato");
    registrar(p.onde);
    return { status: p.status, corpo: { erro: p.erro } };
  }
}
