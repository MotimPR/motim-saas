// O banco, pelo psql, com o papel blog_publicador. Só as funções do esquema blog_publicacao. Nenhuma mensagem do banco sai
// daqui: só o código. O endereço da conexão vai pelo ambiente do psql, e não pela linha de comando.
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

// A raiz que assina o certificado dos bancos da Supabase: a mesma para todos os projetos e para o pooler.
const RAIZ = fileURLToPath(new URL("supabase-raiz-2021.crt", import.meta.url));

export class ErroDoBanco extends Error {
  constructor(codigo) { super(`banco ${codigo}`); this.name = "ErroDoBanco"; this.code = codigo; }
}

/** Texto para dentro do SQL. Entre aspas simples, o psql não interpreta ":" nem "\". */
export function literal(v) {
  if (v === null || v === undefined) return "null";
  if (typeof v === "number") { if (!Number.isSafeInteger(v)) throw new ErroDoBanco("numero"); return String(v); }
  const s = typeof v === "string" ? v : JSON.stringify(v);
  if (s.includes("\0")) throw new ErroDoBanco("nulo_no_texto");
  return `'${s.replaceAll("'", "''")}'`;
}

export function ambienteDoBanco(url) {
  const u = new URL(url);
  if (!/^postgres(ql)?:$/.test(u.protocol) || !u.hostname || !u.username) throw new ErroDoBanco("endereco");
  // Só o banco descartável do ensaio, nesta máquina, dispensa o certificado.
  const semTls = u.hostname === "localhost" && u.searchParams.get("sslmode") === "disable";
  return {
    PGHOST: u.hostname, PGPORT: u.port || "5432", PGUSER: decodeURIComponent(u.username), PGPASSWORD: decodeURIComponent(u.password),
    PGDATABASE: u.pathname.slice(1) || "postgres", PGSSLMODE: semTls ? "disable" : "verify-full", PGSSLROOTCERT: RAIZ, PGCONNECT_TIMEOUT: "15",
    PGAPPNAME: "publicador-do-blog",
  };
}

export function banco(url, comando = ["psql"]) {
  const env = { PATH: process.env.PATH, SYSTEMROOT: process.env.SYSTEMROOT, ...ambienteDoBanco(url) };
  function chamar(funcao, args) {
    const sql = `\\set VERBOSITY sqlstate\nset standard_conforming_strings = on;\nset statement_timeout = '60s';\nselect blog_publicacao.${funcao}(${args.map(literal).join(", ")});\n`;
    const r = spawnSync(comando[0], [...comando.slice(1), "-X", "-q", "-A", "-t", "-v", "ON_ERROR_STOP=1"], { input: sql, env, encoding: "utf8", maxBuffer: 64e6, timeout: 90_000 });
    if (r.error || r.status !== 0) throw new ErroDoBanco(r.stderr?.match(/ERROR:\s+([0-9A-Z]{5})/)?.[1] ?? "sem_conexao");
    const saida = r.stdout.trim();
    return saida === "" ? null : saida === "t" ? true : saida === "f" ? false : JSON.parse(saida);
  }
  return {
    estado: () => chamar("estado_do_banco", []),
    pegarProximo: (execucao) => chamar("pegar_proximo", [execucao]),
    concluir: (pedido, commit, sha, links) => chamar("concluir_pedido", [pedido, commit, sha, links]),
    falhar: (pedido, etapa, motivo) => chamar("falhar_pedido", [pedido, etapa, motivo]),
    acertar: (endereco, campos, sha) => chamar("acertar_texto", [endereco, campos, sha]),
    confirmar: (pedido, aviso) => chamar("confirmar_no_ar", aviso ? [pedido, aviso] : [pedido]),
    gravarIndice: (indice, commit) => chamar("gravar_indice_do_site", [indice, commit]),
  };
}
