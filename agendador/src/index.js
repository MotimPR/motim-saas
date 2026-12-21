// Agendador externo do Monitor de GEO (MOT-456): na hora marcada, dispara o geo-monitor.yml pelo workflow_dispatch.
//
// O disparo leva só "agendada": o workflow usa o cron do próprio arquivo para dar à rodada a data da hora marcada
// (MOT-445) e recusa a entrada junto de qualquer outra. A guarda do dia (MOT-452) faz o schedule de reserva do GitHub,
// que sai depois, cair no dia já coletado sem chamar as IAs.
//
// O token (GITHUB_TOKEN_DISPARO) vai só no cabeçalho; nada do pedido nem da resposta vai ao log, só o status HTTP.

export const DISPARO = "https://api.github.com/repos/MotimPR/motim-saas/actions/workflows/geo-monitor.yml/dispatches";
export const CORPO = { ref: "main", inputs: { agendada: "true" } };

export async function disparar(env, fazerPedido = fetch) {
  const token = env.GITHUB_TOKEN_DISPARO;
  if (typeof token !== "string" || token.trim() === "") {
    throw new Error("GITHUB_TOKEN_DISPARO ausente: nada foi disparado");
  }
  const resposta = await fazerPedido(DISPARO, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${token.trim()}`,
      Accept: "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
      "Content-Type": "application/json",
      "User-Agent": "motim-geo-agendador",
    },
    body: JSON.stringify(CORPO),
  });
  // A API responde 204 sem corpo quando aceita o disparo (ou 200, quando devolve o id da execução).
  if (resposta.status !== 204 && resposta.status !== 200) {
    throw new Error(`disparo do geo-monitor recusado: HTTP ${resposta.status}`);
  }
  return resposta.status;
}

export default {
  // Erro aqui fica vermelho no painel de Cron Events da Cloudflare; o schedule do GitHub segue como reserva.
  async scheduled(_controller, env, ctx) {
    ctx.waitUntil(disparar(env));
  },
};
