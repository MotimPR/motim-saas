// Um servidor git que, como o GitHub num repositório privado, recusa qualquer chamada sem o token. Roda num processo à parte:
// o robô chama o git de forma síncrona e pararia um servidor que estivesse no mesmo processo.
import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";

/** Põe no ar os repositórios da pasta. Devolve o endereço e como parar. */
export async function servir(raiz, token) {
  const filho = spawn(process.execPath, [fileURLToPath(import.meta.url), raiz], { env: { ...process.env, TOKEN_DE_TESTE: token }, stdio: ["ignore", "pipe", "inherit"], windowsHide: true });
  const porta = await new Promise((ok, erro) => {
    filho.stdout.once("data", (d) => ok(String(d).trim()));
    filho.once("exit", () => erro(new Error("o servidor de teste não subiu")));
  });
  return { url: `http://127.0.0.1:${porta}`, parar: () => filho.kill() };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const certo = `basic ${Buffer.from(`x-access-token:${process.env.TOKEN_DE_TESTE}`).toString("base64")}`;
  // O GitHub aceita clone parcial; o git, por padrão, não.
  const comFiltro = { GIT_CONFIG_COUNT: "2", GIT_CONFIG_KEY_0: "uploadpack.allowFilter", GIT_CONFIG_VALUE_0: "true", GIT_CONFIG_KEY_1: "uploadpack.allowAnySHA1InWant", GIT_CONFIG_VALUE_1: "true" };
  const servidor = createServer(async (pedido, resposta) => {
    // 403, e não 401: com 401 o git abriria a janela de senha na máquina de quem roda o teste.
    if ((pedido.headers.authorization ?? "").toLowerCase() !== certo.toLowerCase()) return void resposta.writeHead(403).end();
    const corpo = Buffer.concat(await pedido.toArray());
    const { pathname, search } = new URL(pedido.url, "http://x");
    const cgi = spawn("git", ["http-backend"], { windowsHide: true, env: {
      ...process.env, ...comFiltro, GIT_PROJECT_ROOT: process.argv[2], GIT_HTTP_EXPORT_ALL: "1", REMOTE_USER: "robo", PATH_INFO: pathname, QUERY_STRING: search.slice(1), REQUEST_METHOD: pedido.method,
      CONTENT_TYPE: pedido.headers["content-type"] ?? "", CONTENT_LENGTH: String(corpo.length), HTTP_CONTENT_ENCODING: pedido.headers["content-encoding"] ?? "", GIT_PROTOCOL: pedido.headers["git-protocol"] ?? "" } });
    cgi.stdin.on("error", () => {}).end(corpo);
    const saida = Buffer.concat(await cgi.stdout.toArray()), fim = saida.indexOf("\r\n\r\n");
    const cabecalhos = Object.fromEntries(saida.subarray(0, fim).toString().split("\r\n").map((l) => l.split(/:\s*/, 2)));
    resposta.writeHead(Number.parseInt(cabecalhos.Status ?? "200", 10), cabecalhos).end(saida.subarray(fim + 4));
  });
  servidor.listen(0, "127.0.0.1", () => console.log(servidor.address().port));
}
