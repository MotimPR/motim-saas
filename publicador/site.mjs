// O repositório do site: ler, gravar os arquivos do blog na main, gerar o site isolado e publicar a prévia.
//
// Todo código do site (o índice, o npm ci e o build) roda num container, sem segredo nenhum e só com os arquivos do site.
// O token do repositório só vai para os comandos do git que falam com o GitHub, pelo ambiente.
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, lstatSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, relative, sep } from "node:path";
import { Falha } from "./falha.mjs";
import { caminhoDoPost } from "./post.mjs";

const AUTOR = ["-c", "user.name=SaaS da MOTIM", "-c", "user.email=saas@motim.cc"];
const PASTA = "src/data/posts/";
// A imagem oficial do Node 24, pelo resumo: a etiqueta pode mudar de dono, o resumo não.
const IMAGEM = process.env.IMAGEM_DO_NODE ?? "node:24-bookworm@sha256:94e2ee3f505eff24c7ce2b866a6df9285f9652c42c9beefd1070ec3effc13e1f";
// O design system é público e o lockfile o pede por SSH: aqui ele vem por HTTPS, sem chave.
const SEM_CHAVE = { GIT_CONFIG_COUNT: "1", GIT_CONFIG_KEY_0: "url.https://github.com/.insteadOf", GIT_CONFIG_VALUE_0: "ssh://git@github.com/" };
const basico = () => ({ PATH: process.env.PATH, HOME: process.env.HOME, SYSTEMROOT: process.env.SYSTEMROOT, TEMP: process.env.TEMP, TMP: process.env.TMP, GIT_TERMINAL_PROMPT: "0", LC_ALL: "C.UTF-8" });

/** Um comando do site no container: sem privilégio, sem rede quando não precisa, e só com a pasta pedida. */
function noContainer(pasta, comando, { variaveis = {}, rede = false, soLer = false, segundos }) {
  return spawnSync("docker", ["run", "--rm", "--cap-drop=ALL", "--security-opt=no-new-privileges", "--memory=6g", "--pids-limit=2000", ...(rede ? [] : ["--network=none"]),
    "--user", `${process.getuid()}:${process.getgid()}`, "-v", `${pasta}:/site${soLer ? ":ro" : ""}`, "-w", "/site",
    ...Object.entries({ ...variaveis, HOME: "/tmp" }).flatMap(([k, v]) => ["-e", `${k}=${v}`]),
    IMAGEM, "timeout", "-k", "10", String(segundos), ...comando], { env: basico(), encoding: "utf8", maxBuffer: 64e6, timeout: (segundos + 120) * 1000 });
}
/** O comando não acabou por conta própria: não existe, passou do tempo ou foi morto por falta de memória. */
const interrompido = (r) => Boolean(r.error || r.signal || [124, 125, 126, 127, 137].includes(r.status));

export function arquivosDe(pasta) {
  return readdirSync(pasta, { recursive: true, withFileTypes: true }).filter((f) => f.isFile()).map((f) => relative(pasta, join(f.parentPath, f.name)).split(sep).join("/"));
}

export function site({ origem, token, trabalho, construtor = "docker", limite = 840, dizer = console.log }) {
  const clone = join(trabalho, "site"), obra = join(trabalho, "obra"), pronto = join(trabalho, "pronto");
  const comToken = () => (token ? { GIT_CONFIG_COUNT: "1", GIT_CONFIG_KEY_0: `http.${origem}.extraheader`, GIT_CONFIG_VALUE_0: `AUTHORIZATION: basic ${Buffer.from(`x-access-token:${token}`).toString("base64")}` } : {});

  function git(pasta, args, { rede = false, bruto = false, aceitar = false } = {}) {
    const r = spawnSync("git", ["-c", "core.autocrlf=false", "-c", "core.quotepath=false", "-c", "core.longpaths=true", ...args], { cwd: pasta, env: { ...basico(), ...(rede ? comToken() : {}) }, encoding: bruto ? "buffer" : "utf8", maxBuffer: 256e6, timeout: 300_000 });
    if (aceitar) return r.status === 0;
    if (r.error || r.status !== 0) throw Object.assign(new Error("git"), { code: `git_${args.find((a) => /^[a-z-]+$/.test(a))}` });
    return bruto ? r.stdout : r.stdout.trimEnd();
  }

  const topo = () => git(clone, ["rev-parse", "HEAD"]);
  const ler = (caminho) => readFileSync(join(clone, caminho), "utf8");
  const existe = (caminho) => existsSync(join(clone, caminho));

  return {
    clone, topo, ler, existe,
    baixar() { git(trabalho, ["clone", "--quiet", "--single-branch", "--branch", "main", origem, clone], { rede: true }); },
    /** A main de agora, sem nada do que esta execução deixou pela metade. */
    atualizar() {
      git(clone, ["fetch", "--quiet", "origin", "main"], { rede: true });
      git(clone, ["reset", "--quiet", "--hard", "origin/main"]);
      git(clone, ["clean", "--quiet", "-fd"]);
      return topo();
    },
    /** Endereço de cada post e o sha do arquivo dele no git. */
    posts(commit = "HEAD") {
      const linhas = git(clone, ["ls-tree", commit, PASTA]).split("\n").filter(Boolean);
      return new Map(linhas.map((l) => l.match(/^\d+ blob ([0-9a-f]+)\t(.+)\.json$/)).filter(Boolean).map((m) => [m[2].slice(PASTA.length), m[1]]));
    },
    /** Os pedidos que já estão na main: o commit de cada um e os links que levou. */
    pedidosGravados() {
      const saida = git(clone, ["log", "-300", "--format=%H%x1f%B%x1e", "--extended-regexp", "--grep=^Blog-Pedido: [0-9]+$"]);
      const achados = new Map();
      for (const bloco of saida.split("\x1e")) {
        const [commit, mensagem = ""] = bloco.trim().split("\x1f");
        const pedido = mensagem.match(/^Blog-Pedido: (\d+)$/m)?.[1];
        if (!pedido) continue;
        const links = [...mensagem.matchAll(/^Blog-Link: (\d+) ([a-z0-9-]+)$/gm)].map((m) => ({ id: Number(m[1]), de: m[2] }));
        if (!achados.has(Number(pedido))) achados.set(Number(pedido), { commit, links });
      }
      return achados;
    },
    /** O índice do site, lido dos arquivos. */
    indiceDosArquivos() {
      const ler = ["--input-type=module", "-e", 'import { indiceDoSite } from "./scripts/checagem/indice.mjs"; process.stdout.write(JSON.stringify(indiceDoSite()));'];
      const r = construtor === "docker"
        ? noContainer(clone, ["node", ...ler], { soLer: true, segundos: 60 })
        : spawnSync(process.execPath, ler, { cwd: clone, env: basico(), encoding: "utf8", maxBuffer: 64e6, timeout: 60_000 });
      if (r.status !== 0) throw Object.assign(new Error("indice"), { code: "indice" });
      return JSON.parse(r.stdout);
    },
    escrever(caminho, conteudo) {
      mkdirSync(dirname(join(clone, caminho)), { recursive: true });
      writeFileSync(join(clone, caminho), conteudo);
    },
    /** Gera o site a partir do que está no clone, com a guarda de SEO e GEO. Devolve a pasta pronta e o índice. */
    construir() {
      mkdirSync(obra, { recursive: true });
      for (const nome of readdirSync(obra)) if (nome !== "node_modules") rmSync(join(obra, nome), { recursive: true, force: true });
      for (const nome of readdirSync(clone)) if (nome !== ".git") cpSync(join(clone, nome), join(obra, nome), { recursive: true });
      // Com "if", e não "||": o set -e ignora a falha dentro de uma lista, e o build seguiria sem os pacotes.
      const passos = ["if ! cmp -s package-lock.json node_modules/.pronto; then npm ci --no-audit --no-fund; mkdir -p node_modules; cp package-lock.json node_modules/.pronto; fi", "npm run build", "npm run conferir", "npm run indice -- .indice/indice.json"];
      const roteiro = `set -e\nfor n in 1 2 3 4; do echo $n > .etapa; case $n in\n${passos.map((p, i) => `${i + 1}) ${p} ;;`).join("\n")}\nesac; done\necho 5 > .etapa`;
      const dentro = { PREVIA: "1", CI: "1", ASTRO_TELEMETRY_DISABLED: "1", ...SEM_CHAVE };
      const comeco = Date.now();
      const r = construtor === "docker"
        ? noContainer(obra, ["sh", "-c", roteiro], { variaveis: dentro, rede: true, segundos: limite })
        : spawnSync("sh", ["-c", roteiro], { cwd: obra, env: { ...basico(), ...dentro }, encoding: "utf8", maxBuffer: 64e6, timeout: limite * 1000 });
      dizer(`  geração do site: ${Math.round((Date.now() - comeco) / 1000)} s`);
      const etapa = existsSync(join(obra, ".etapa")) ? Number(readFileSync(join(obra, ".etapa"), "utf8")) : 0;
      if (r.status !== 0 || etapa !== 5) {
        // A saída do build não vai ao log, que é público. O que a guarda apontou vai no motivo, que só o time lê.
        const apontou = etapa === 3 ? (r.stderr ?? "").split("erros:\n")[1]?.split("\n").slice(0, 3).map((l) => l.trim()).join("; ") : "";
        const nome = ["a preparação", "a instalação", "a geração", "a guarda de SEO e GEO", "o índice"][etapa] ?? "a geração";
        if (etapa <= 1) throw Object.assign(new Error("build"), { code: "preparo_do_build" });
        // Máquina lenta ou sem memória não é defeito do texto.
        if (interrompido(r)) throw Object.assign(new Error("build"), { code: `build_interrompido_na_etapa_${etapa}` });
        throw new Falha("build", `O site não ficou pronto com este texto: parou em ${nome}.${apontou ? ` ${apontou}` : ""}`.slice(0, 480));
      }
      const dist = join(obra, "dist");
      semAtalhos(dist);
      semAtalhos(join(obra, ".indice"));
      conferirPrevia(dist);
      return { dist, indice: JSON.parse(readFileSync(join(obra, ".indice/indice.json"), "utf8")) };
    },
    /**
     * Grava na main. Só os caminhos pedidos podem ter mudado, e só os do blog. Devolve o commit, ou null se a main andou no
     * meio: aí quem chamou recomeça da main nova.
     */
    gravar(caminhos, mensagem) {
      const fora = caminhos.find((c) => !/^src\/data\/posts\/[a-z0-9-]+\.json$/.test(c) && !/^public\/wp-content\/uploads\/20\d{2}\/\d{2}\/[a-z0-9-]+\.(jpg|png|webp|avif|gif)$/.test(c));
      if (fora) throw Object.assign(new Error("caminho"), { code: "caminho_fora_do_blog" });
      git(clone, ["add", "--", ...caminhos]);
      const mudou = git(clone, ["status", "--porcelain", "-z"]).split("\0").filter(Boolean);
      if (!mudou.length || mudou.some((l) => !/^[AM] {2}/.test(l) || !caminhos.includes(l.slice(3)))) throw Object.assign(new Error("mudanca"), { code: "mudanca_inesperada" });
      git(clone, [...AUTOR, "commit", "--quiet", "--no-verify", "--message", mensagem]);
      const commit = topo();
      if (git(clone, ["push", "--quiet", "origin", "HEAD:refs/heads/main"], { rede: true, aceitar: true })) return commit;
      // A resposta pode ter se perdido com o envio feito: quem diz é a main.
      git(clone, ["fetch", "--quiet", "origin", "main"], { rede: true });
      return git(clone, ["merge-base", "--is-ancestor", commit, "origin/main"], { aceitar: true }) ? commit : null;
    },
    lerGerado: (dist, arquivo) => (existsSync(join(dist, arquivo)) ? readFileSync(join(dist, arquivo), "utf8") : ""),
    shaDe: (commit, endereco) => git(clone, ["rev-parse", `${commit}:${caminhoDoPost(endereco)}`]),
    enderecoDaPrevia() {
      const url = ler("scripts/enderecos.mjs").match(/previa:\s*"(https:\/\/[a-z0-9.-]+)"/)?.[1];
      if (!url) throw Object.assign(new Error("previa"), { code: "endereco_da_previa" });
      return url;
    },
    /** O dist no branch da prévia, como o publicar:previa do site faz. Devolve os arquivos que mudaram. */
    publicarPrevia(dist, commit) {
      rmSync(pronto, { recursive: true, force: true });
      git(trabalho, ["clone", "--quiet", "--depth", "1", "--single-branch", "--branch", "publicar-previa", origem, pronto], { rede: true });
      for (const item of readdirSync(pronto)) if (item !== ".git") rmSync(join(pronto, item), { recursive: true, force: true });
      cpSync(dist, pronto, { recursive: true });
      git(pronto, ["add", "--all", "--force"]);
      const mudou = git(pronto, ["diff", "--cached", "--name-only", "-z", "--diff-filter=AM"]).split("\0").filter(Boolean);
      if (git(pronto, ["diff", "--cached", "--quiet"], { aceitar: true })) return [];
      git(pronto, [...AUTOR, "commit", "--quiet", "--no-verify", "--message", `Site gerado a partir de ${commit}`]);
      // Sem --force: a Hostinger atualiza com git pull e precisa de histórico em linha.
      git(pronto, ["push", "--quiet", "origin", "HEAD:refs/heads/publicar-previa"], { rede: true });
      dizer(`  prévia enviada: ${mudou.length} arquivos mudaram`);
      return mudou;
    },
  };
}

/** O build roda código de terceiros. Um atalho no que ele entrega faria o robô ler, e publicar, um arquivo da máquina. */
export function semAtalhos(pasta) {
  if (lstatSync(pasta).isSymbolicLink() || readdirSync(pasta, { recursive: true, withFileTypes: true }).some((f) => !f.isFile() && !f.isDirectory()))
    throw Object.assign(new Error("atalho"), { code: "atalho_no_site_gerado" });
}

/** A prévia não pode sair aberta aos buscadores nem com o Tag Manager ligado. As mesmas travas do publicar.mjs do site. */
export function conferirPrevia(dist) {
  const ler = (f) => readFileSync(join(dist, f), "utf8");
  const erro = (code) => { throw Object.assign(new Error("previa"), { code }); };
  if (!existsSync(join(dist, "index.html"))) erro("sem_pagina_inicial");
  if (!/X-Robots-Tag "noindex, nofollow"/.test(ler(".htaccess"))) erro("previa_sem_noindex");
  if (!/^Disallow: \/$/m.test(ler("robots.txt"))) erro("previa_sem_robots");
  if (arquivosDe(dist).some((f) => f.endsWith(".html") && ler(f).includes("googletagmanager.com/gtm"))) erro("previa_com_tag_manager");
}
