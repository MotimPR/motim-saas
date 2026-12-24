// As chamadas ao banco com o login de quem perguntou, pela API do próprio projeto (PostgREST). Nunca a service_role.

export class ErroRpc extends Error {
  constructor(readonly status: number, readonly codigo: string, readonly detalhe: string | null = null) {
    super(`rpc ${status} ${codigo}`);
  }
}

export type Rpc = (esquema: "saas" | "cockpit", funcao: string, args: Record<string, unknown>, sinal?: AbortSignal) => Promise<unknown>;

export const PRAZO_RPC_MS = 10_000;

export function rpcComLogin(base: string, chavePublica: string, autorizacao: string, buscar: typeof fetch = fetch): Rpc {
  return async (esquema, funcao, args, sinal) => {
    const prazo = AbortSignal.timeout(PRAZO_RPC_MS);
    const r = await buscar(`${base}/rest/v1/rpc/${funcao}`, {
      method: "POST",
      headers: {
        authorization: autorizacao,
        apikey: chavePublica,
        "content-type": "application/json",
        "content-profile": esquema,
        "accept-profile": esquema,
      },
      body: JSON.stringify(args),
      signal: sinal ? AbortSignal.any([sinal, prazo]) : prazo,
    });
    if (r.ok) return await r.json();
    // a mensagem do banco não sai daqui: só o código e, no limite do dia, os dois valores
    const e = (await r.json().catch(() => ({}))) as { code?: unknown; details?: unknown };
    throw new ErroRpc(r.status, typeof e.code === "string" ? e.code : "", typeof e.details === "string" ? e.details : null);
  };
}
