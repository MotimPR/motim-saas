// O corpo do pedido à função (MOT-482), separado do index.ts para ter teste.

export const TETO_CORPO = 8 * 1024;

// O corpo do pedido lido em fluxo, parando ao passar do teto (sem Content-Length, o req.text() leria tudo antes).
export async function corpoComTeto(req: Request, teto = TETO_CORPO): Promise<string | null> {
  if (!req.body) return "";
  const leitor = req.body.getReader();
  const partes: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await leitor.read();
    if (done) break;
    total += value.byteLength;
    if (total > teto) {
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
