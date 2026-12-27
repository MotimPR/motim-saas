// O container de verdade, com um site de mentira. Só no GitHub: na máquina de quem desenvolve, use o ensaio.
import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { site } from "../site.mjs";
import { antigo, arquivo, montar } from "./apoio.mjs";

const POST = antigo("Texto um", "<p>Um.</p>");
const noGitHub = { skip: process.env.GITHUB_ACTIONS ? false : "só no GitHub" };

test("geração que passa do limite é cortada, e não é defeito do texto", noGitHub, (t) => {
  const m = montar({ "texto-um": POST }), log = [];
  t.after(m.apagar);
  const s = site({ origem: m.origem, trabalho: m.trabalho, limite: 15, dizer: (l) => log.push(l) });
  s.baixar();
  s.escrever("src/data/posts/demorado.json", arquivo(POST));
  assert.throws(() => s.construir(), (e) => !e.motivo && e.code === "build_interrompido_na_etapa_3");
  assert.match(log.join(), /geração do site: \d+ s/);
});

test("o código do site roda no container: índice, build e as três falhas", noGitHub, (t) => {
  const m = montar({ "texto-um": POST });
  t.after(m.apagar);
  process.env.VALOR_DO_ROBO = "nao-pode-passar";
  t.after(() => delete process.env.VALOR_DO_ROBO);
  const s = site({ origem: m.origem, trabalho: m.trabalho, dizer: () => {} });
  s.baixar();
  assert.deepEqual(s.indiceDosArquivos().posts.map((p) => p.slug), ["texto-um"]);

  // o índice não escreve nada no clone, nem se o código dele tentar
  s.escrever("scripts/checagem/indice.mjs", 'import { writeFileSync } from "node:fs";\nexport const indiceDoSite = () => (writeFileSync("escrito", ""), {});\n');
  assert.throws(() => s.indiceDosArquivos(), (e) => e.code === "indice");
  assert.equal(existsSync(join(s.clone, "escrito")), false);
  s.atualizar();

  const { dist, indice } = s.construir();
  assert.deepEqual(indice.posts.map((p) => p.slug), ["texto-um"]);
  const ambiente = JSON.parse(s.lerGerado(dist, "index.html"));
  assert.equal(ambiente.PREVIA, "1");
  assert.equal("VALOR_DO_ROBO" in ambiente, false);

  s.escrever("src/data/posts/com-defeito.json", arquivo(POST));
  assert.throws(() => s.construir(), (e) => e.etapa === "build" && /guarda de SEO e GEO.*sem canonical/.test(e.motivo));
  s.atualizar();
  // morto pela máquina: não é defeito do texto
  s.escrever("src/data/posts/sem-memoria.json", arquivo(POST));
  assert.throws(() => s.construir(), (e) => !e.motivo && /^build_/.test(e.code ?? ""));
  s.atualizar();
  // instalação que falha para ali, e também não é defeito do texto: o lockfile não tem o pacote pedido
  s.escrever("package.json", JSON.stringify({ ...JSON.parse(s.ler("package.json")), dependencies: { "pacote-fora-do-lock": "1.0.0" } }));
  s.escrever("package-lock.json", `${s.ler("package-lock.json")}\n`);
  assert.throws(() => s.construir(), (e) => !e.motivo && e.code === "preparo_do_build");
});

test("a marca de etapa que não é arquivo comum não prende o robô", noGitHub, (t) => {
  const m = montar({ "texto-um": POST });
  t.after(m.apagar);
  const s = site({ origem: m.origem, trabalho: m.trabalho, limite: 20, dizer: () => {} });
  s.baixar();
  s.escrever("scripts/gravar-indice.mjs", 'import { execSync } from "node:child_process";\nexecSync("rm .etapa && mkfifo .etapa");\n');
  assert.throws(() => s.construir(), (e) => !e.motivo && e.code === "preparo_do_build");
});
