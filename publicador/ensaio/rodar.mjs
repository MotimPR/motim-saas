// O robô de verdade contra um Postgres num container e uma cópia local do site. Chamado pelo ponta_a_ponta.py, que passa a
// configuração num arquivo. Só três coisas são trocadas: o endereço do repositório, o Storage e a prévia no ar, que aqui é
// o próprio branch publicar-previa.
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, rmSync, symlinkSync } from "node:fs";
import { join } from "node:path";
import { banco } from "../banco.mjs";
import { rodar } from "../robo.mjs";
import { site } from "../site.mjs";

const c = JSON.parse(readFileSync(process.argv[2], "utf8"));
const modulos = join(c.trabalho, "obra", "node_modules");
if (c.modulos) {
  mkdirSync(join(c.trabalho, "obra"), { recursive: true });
  symlinkSync(c.modulos, modulos, "junction");
}
const buscar = async (url) => {
  if (url.startsWith(c.storage)) return new Response(readFileSync(c.imagem));
  const caminho = decodeURIComponent(new URL(url).pathname.slice(1));
  const nome = caminho === "" || caminho.endsWith("/") ? `${caminho}index.html` : caminho;
  return new Response(execFileSync("git", ["show", `publicar-previa:${nome}`], { cwd: c.origem, maxBuffer: 64e6 }), { headers: { "x-robots-tag": "noindex, nofollow" } });
};
try {
  const certo = await rodar({
    banco: banco(c.url, c.comando), storage: c.storage, buscar, execucao: `ensaio/${process.pid}`, conferencia: { minutos: 0, pausa: 1 },
    tempo: 12 * 3600_000, // a máquina de quem ensaia pode estar cheia: o limite de tempo é do workflow, e não do que se prova aqui
    site: site({ origem: c.origem, trabalho: c.trabalho, construtor: c.construtor, limite: 3 * 3600 }),
  });
  process.exitCode = certo ? 0 : 1;
} finally {
  if (c.modulos && existsSync(modulos)) rmSync(modulos); // só o atalho: a pasta de dependências é de quem chamou
}
