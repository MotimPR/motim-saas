// Confere o build de produção (app/dist) antes de ele poder ir para o Cloudflare Pages (MOT-419).
// Sai 1, com a lista do que achou, se:
//   - aparece endereço http(s) de um host fora da lista abaixo (a página só fala com o Supabase do motim-editor; os
//     outros hosts da lista só aparecem como texto dentro das bibliotecas, nunca como requisição);
//   - o build leva os dados de demonstração (src/demo), que são só do modo dev:demo;
//   - o build leva alguma chave secreta do Supabase;
//   - falta o _headers, ou a política de conteúdo dele não é exatamente a esperada (CSP_ESPERADA);
//   - aparece JWT cujo "role" é service_role ou supabase_admin, token de acesso pessoal (sbp_) ou endereço postgres://.
// Lê todo arquivo do dist que não é imagem ou fonte (inclusive .map e .svg, se aparecerem).
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const raiz = fileURLToPath(new URL("../dist", import.meta.url));

const HOST_DO_APP = "ouljcwujlcbjfbcguesa.supabase.co";
// Hosts que só aparecem como texto de biblioteca, conferidos no build de 16/12/2026: o espaço de nomes do SVG/MathML/
// XLink do React (www.w3.org), endereços de documentação em mensagens de erro do React e do supabase-js (react.dev,
// github.com) e o endereço padrão do Auth do supabase-js (http://localhost:9999), que o nosso cliente sobrescreve com o
// SUPABASE_URL. O prosemirror.net (MOT-584, 25/12/2026) aparece uma vez, numa mensagem de erro da biblioteca do editor do Blog.
// Host novo aqui exige conferir onde aparece; a prova de que a página só fala com o Supabase é a lista de
// requisições do navegador, no corpo da PR.
const HOSTS_SO_TEXTO = new Set(["www.w3.org", "react.dev", "reactjs.org", "supabase.com", "github.com", "localhost", "prosemirror.net"]);
const CSP_ESPERADA =
  "Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; img-src 'self' data:; " +
  `connect-src https://${HOST_DO_APP}; manifest-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`;
const BINARIOS = /\.(png|jpe?g|gif|webp|avif|ico|woff2?|ttf|otf|eot)$/i;
const PROIBIDOS = [
  [/Marca Exemplo|dados de demonstra|DEMONSTRA[ÇC][ÃA]O|demonstracao/i, "dados de demonstração no build"],
  // Os códigos inventados do demo do Cockpit (src/demo/cockpit.ts, MOT-455).
  [/exemplo_(?:alfa|beta)/, "dados de demonstração do Cockpit no build"],
  // As pessoas inventadas do demo da Fila de hoje (src/demo/cockpit.ts, MOT-477).
  [/Pessoa Exemplo|exemplo\.test|perfil-de-exemplo/, "dados de demonstração da Fila no build"],
  // O supabase-js traz o prefixo "sb_secret_" sozinho, no validador de chave; uma chave de verdade tem o corpo depois.
  [/sb_secret_[A-Za-z0-9_-]{8,}/, "chave secreta do Supabase (sb_secret_…)"],
  [/"role"\s*:\s*"service_role"|cm9sZSI6InNlcnZpY2Vfcm9sZS/, "JWT da service_role"],
  [/\bsbp_[A-Za-z0-9]{20,}/, "token de acesso pessoal do Supabase (sbp_…)"],
  [/postgres(?:ql)?:\/\/[^\s"'`]+/i, "endereço de banco postgres://"],
];

// Todo JWT (eyJ….eyJ….…) é decodificado e o "role" conferido, em qualquer alinhamento do base64.
function papelDoJwt(jwt) {
  try {
    const corpo = jwt.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    return JSON.parse(Buffer.from(corpo, "base64").toString("utf8")).role;
  } catch {
    return undefined;
  }
}

function arquivos(pasta) {
  return readdirSync(pasta).flatMap((nome) => {
    const caminho = join(pasta, nome);
    return statSync(caminho).isDirectory() ? arquivos(caminho) : [caminho];
  });
}

const problemas = [];
const hostsVistos = new Map();
const todos = arquivos(raiz);
for (const arquivo of todos) {
  if (BINARIOS.test(arquivo)) continue;
  const texto = readFileSync(arquivo, "utf8");
  const rel = relative(raiz, arquivo);
  // O usuário antes do @ (https://github.com@outro.host) não engana: o host é o que vem depois dele.
  for (const m of texto.matchAll(/(?:https?|wss?):\/\/(?:[^\/\s"'`@]*@)?([a-z0-9.-]+)/gi)) {
    const host = m[1].toLowerCase();
    hostsVistos.set(host, (hostsVistos.get(host) ?? 0) + 1);
    if (host !== HOST_DO_APP && !HOSTS_SO_TEXTO.has(host)) problemas.push(`${rel}: endereço de host não permitido: ${host}`);
  }
  if (!rel.endsWith("_headers")) {
    for (const [re, motivo] of PROIBIDOS) if (re.test(texto)) problemas.push(`${rel}: ${motivo}`);
    for (const m of texto.matchAll(/eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*/g)) {
      const papel = papelDoJwt(m[0]);
      if (papel === "service_role" || papel === "supabase_admin") problemas.push(`${rel}: JWT com role ${papel}`);
    }
  }
}

// O Pages transforma _worker.js, _routes.json e functions/ em código do lado do servidor, cujas respostas não passam
// pelo _headers. O site é só estático.
for (const nome of ["_worker.js", "_routes.json", "functions"]) {
  if (existsSync(join(raiz, nome))) problemas.push(`dist/${nome}: código do lado do servidor no build`);
}

let headers = "";
try {
  headers = readFileSync(join(raiz, "_headers"), "utf8");
} catch {
  problemas.push("falta dist/_headers");
}
// Uma linha "! Cabeçalho" no _headers do Pages tira o cabeçalho.
if (headers && headers.split("\n").some((l) => l.trim().startsWith("!"))) problemas.push("dist/_headers tira cabeçalho com !");
if (headers) {
  const csp = headers.split("\n").map((l) => l.trim()).filter((l) => l.startsWith("Content-Security-Policy:"));
  if (csp.length !== 1 || csp[0] !== CSP_ESPERADA) problemas.push("dist/_headers com a política de conteúdo diferente da esperada");
}

console.log(`conferir_build: ${todos.length} arquivos; hosts vistos: ${[...hostsVistos].map(([h, n]) => `${h} (${n})`).join(", ") || "nenhum"}`);
if (problemas.length) {
  console.error("conferir_build: FALHOU");
  for (const p of problemas) console.error("  - " + p);
  process.exit(1);
}
console.log("conferir_build: ok");
