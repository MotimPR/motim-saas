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
