// Confere o build de produção (app/dist) antes de ele poder ir para o Cloudflare Pages (MOT-419).
// Sai 1, com a lista do que achou, se:
//   - aparece endereço http(s) de um host fora da lista abaixo (a página só fala com o Supabase do motim-editor; os
//     outros hosts da lista só aparecem como texto dentro das bibliotecas, nunca como requisição);
//   - o build leva os dados de demonstração (src/demo), que são só do modo dev:demo;
//   - o build leva alguma chave secreta do Supabase;
//   - falta o _headers com a política de conteúdo que fecha as requisições no navegador.
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const raiz = fileURLToPath(new URL("../dist", import.meta.url));

const HOST_DO_APP = "ouljcwujlcbjfbcguesa.supabase.co";
// Hosts que só aparecem como texto de biblioteca, conferidos no build de 16/12/2026: o espaço de nomes do SVG/MathML/
// XLink do React (www.w3.org), endereços de documentação em mensagens de erro do React e do supabase-js (react.dev,
// github.com) e o endereço padrão do Auth do supabase-js (http://localhost:9999), que o nosso cliente sobrescreve com o
// SUPABASE_URL. Host novo aqui exige conferir onde aparece; a prova de que a página só fala com o Supabase é a lista de
// requisições do navegador, no corpo da PR.
const HOSTS_SO_TEXTO = new Set(["www.w3.org", "react.dev", "reactjs.org", "supabase.com", "github.com", "localhost"]);
const PROIBIDOS = [
  [/Marca Exemplo|dados de demonstra|DEMONSTRA[ÇC][ÃA]O|demonstracao/i, "dados de demonstração no build"],
  // O supabase-js traz o prefixo "sb_secret_" sozinho, no validador de chave; uma chave de verdade tem o corpo depois.
  [/sb_secret_[A-Za-z0-9_-]{8,}/, "chave secreta do Supabase (sb_secret_…)"],
  [/"role"\s*:\s*"service_role"|cm9sZSI6InNlcnZpY2Vfcm9sZS/, "JWT da service_role"],
];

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
  if (!/\.(js|css|html|txt|json|webmanifest)$/.test(arquivo) && !arquivo.endsWith("_headers")) continue;
  const texto = readFileSync(arquivo, "utf8");
  const rel = relative(raiz, arquivo);
  for (const m of texto.matchAll(/https?:\/\/([a-z0-9.-]+)/gi)) {
    const host = m[1].toLowerCase();
    hostsVistos.set(host, (hostsVistos.get(host) ?? 0) + 1);
    if (host !== HOST_DO_APP && !HOSTS_SO_TEXTO.has(host)) problemas.push(`${rel}: endereço de host não permitido: ${host}`);
  }
  if (!rel.endsWith("_headers")) {
    for (const [re, motivo] of PROIBIDOS) if (re.test(texto)) problemas.push(`${rel}: ${motivo}`);
  }
}

let headers = "";
try {
  headers = readFileSync(join(raiz, "_headers"), "utf8");
} catch {
  problemas.push("falta dist/_headers");
}
if (headers && !headers.includes(`connect-src https://${HOST_DO_APP};`)) {
  problemas.push("dist/_headers sem connect-src fechado no Supabase do motim-editor");
}
if (headers && !headers.includes("default-src 'none'")) problemas.push("dist/_headers sem default-src 'none'");

console.log(`conferir_build: ${todos.length} arquivos; hosts vistos: ${[...hostsVistos].map(([h, n]) => `${h} (${n})`).join(", ") || "nenhum"}`);
if (problemas.length) {
  console.error("conferir_build: FALHOU");
  for (const p of problemas) console.error("  - " + p);
  process.exit(1);
}
console.log("conferir_build: ok");
