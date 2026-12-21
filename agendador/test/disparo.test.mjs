// Testes do agendador externo (MOT-456), sem rede: o fetch é trocado por um falso que anota o pedido.
// Rodar: node --test agendador/test/disparo.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import trabalhador, { CORPO, DISPARO, disparar } from "../src/index.js";

function pedidoFalso(status) {
  const pedidos = [];
  const fazer = async (url, opcoes) => {
    pedidos.push({ url, opcoes });
    return { status };
  };
  return { pedidos, fazer };
}

test("dispara o geo-monitor da main só com a entrada agendada", async () => {
  const { pedidos, fazer } = pedidoFalso(204);
  assert.equal(await disparar({ GITHUB_TOKEN_DISPARO: "token-sintetico" }, fazer), 204);
  assert.equal(pedidos.length, 1);
  const [{ url, opcoes }] = pedidos;
  assert.equal(url, "https://api.github.com/repos/MotimPR/motim-saas/actions/workflows/geo-monitor.yml/dispatches");
  assert.equal(url, DISPARO);
  assert.equal(opcoes.method, "POST");
  assert.deepEqual(JSON.parse(opcoes.body), { ref: "main", inputs: { agendada: "true" } });
  assert.deepEqual(CORPO, { ref: "main", inputs: { agendada: "true" } });
  assert.equal(opcoes.headers.Authorization, "Bearer token-sintetico");
  assert.equal(opcoes.headers.Accept, "application/vnd.github+json");
});

test("aceita o 200 da API que devolve o id da execução", async () => {
  const { fazer } = pedidoFalso(200);
  assert.equal(await disparar({ GITHUB_TOKEN_DISPARO: "token-sintetico" }, fazer), 200);
});

for (const status of [401, 403, 404, 422, 500]) {
  test(`HTTP ${status} fica vermelho sem repetir o token`, async () => {
    const { fazer } = pedidoFalso(status);
    await assert.rejects(disparar({ GITHUB_TOKEN_DISPARO: "token-sintetico" }, fazer), (erro) => {
      assert.equal(erro.message, `disparo do geo-monitor recusado: HTTP ${status}`);
      assert.ok(!erro.message.includes("token-sintetico"));
      return true;
    });
  });
}

for (const ambiente of [{}, { GITHUB_TOKEN_DISPARO: "" }, { GITHUB_TOKEN_DISPARO: "  " }]) {
  test(`sem token não chama nada (${JSON.stringify(ambiente)})`, async () => {
    const { pedidos, fazer } = pedidoFalso(204);
    await assert.rejects(disparar(ambiente, fazer), /GITHUB_TOKEN_DISPARO ausente/);
    assert.equal(pedidos.length, 0);
  });
}

test("o Worker só tem o scheduled, sem endereço que dispare", () => {
  assert.deepEqual(Object.keys(trabalhador), ["scheduled"]);
});

// O scheduled de verdade (achado 1 da revisão da #158): ele dispara e entrega a promessa ao waitUntil, que rejeita
// quando o GitHub recusa. Sem isto, um scheduled que não dispara, sem waitUntil ou que engole o erro passava verde.
async function rodarScheduled(status, ambiente = { GITHUB_TOKEN_DISPARO: "token-sintetico" }) {
  const pedidos = [];
  const promessas = [];
  const original = globalThis.fetch;
  globalThis.fetch = async (url, opcoes) => {
    pedidos.push({ url, opcoes });
    return { status };
  };
  try {
    const retorno = trabalhador.scheduled({ cron: "17 15 * * *", scheduledTime: Date.now() }, ambiente,
                                          { waitUntil: (promessa) => promessas.push(promessa) });
    await retorno;
    assert.equal(promessas.length, 1);
    const resultado = await Promise.allSettled(promessas);
    return { pedidos, resultado: resultado[0] };
  } finally {
    globalThis.fetch = original;
  }
}

test("o scheduled dispara uma vez, com o corpo certo, pelo waitUntil", async () => {
  const { pedidos, resultado } = await rodarScheduled(204);
  assert.equal(pedidos.length, 1);
  assert.equal(pedidos[0].url, DISPARO);
  assert.deepEqual(JSON.parse(pedidos[0].opcoes.body), { ref: "main", inputs: { agendada: "true" } });
  assert.equal(resultado.status, "fulfilled");
});

for (const status of [401, 500]) {
  test(`o scheduled com HTTP ${status} entrega ao waitUntil uma promessa que rejeita`, async () => {
    const { pedidos, resultado } = await rodarScheduled(status);
    assert.equal(pedidos.length, 1);
    assert.equal(resultado.status, "rejected");
    assert.equal(resultado.reason.message, `disparo do geo-monitor recusado: HTTP ${status}`);
  });
}

test("o scheduled sem token rejeita sem chamar nada", async () => {
  const { pedidos, resultado } = await rodarScheduled(204, {});
  assert.equal(pedidos.length, 0);
  assert.equal(resultado.status, "rejected");
});
