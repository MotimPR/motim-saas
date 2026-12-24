// A gravação do uso e da resposta, pelo papel chat_registro (MOT-542, saas_chat_1). Nunca a service_role.
//
// O papel só executa duas funções, e cada uma exige a chave da pergunta. A chave e o texto vão sempre como parâmetro da
// consulta, nunca no texto do SQL, e nenhum erro daqui leva valor para o log: só o código do Postgres.
//
// A conexão é pelo pooler do Supabase em modo transação (porta 6543), que não aceita consulta preparada com nome
// (prepare: false). Uma conexão por gravação, fechada em seguida: são poucas por minuto e o papel tem teto de 20.
//
// O prazo é daqui, não do banco: um banco que aceita a conexão e se cala não derruba nada sozinho (o connect_timeout já
// passou e o statement_timeout depende de um servidor vivo). Uma gravação desiste em TETO_GRAVACAO_MS mais o fechamento.

import { connect } from "node:net";
import postgres from "postgres";
import type { Conta } from "./laco.ts";

export type Aberta = { pergunta: number; chave: string };
export type Registro = {
  resposta(a: Aberta, texto: string, c: Conta): Promise<number>;
  falha(a: Aberta, c: Conta): Promise<void>;
};

export class FalhaRegistro extends Error {
  constructor(readonly codigo: string) {
    super(`registro ${codigo}`);
  }
}

// Repetir é seguro: a função do banco devolve o mesmo resultado se a primeira tentativa já tinha gravado. Erro de regra
// (classe 22, 42 ou 55: formato, permissão, já fechada) não melhora com repetição.
const ESPERAS_MS = [0, 500, 2000];
const SEM_VOLTA = /^(22|23|42|55)/;
const TENTATIVA_MS = 8_000;
export const TETO_GRAVACAO_MS = 15_000;
export const FECHAMENTO_S = 2;

// O código do Postgres ou do sistema; sem ele, o nome do erro (é o caso do certificado recusado). Nunca a mensagem.
export function codigoDe(e: unknown): string {
  const { code, name } = (e ?? {}) as { code?: unknown; name?: unknown };
  const c = typeof code === "string" && code ? code : name;
  return typeof c === "string" && /^[\w.-]{1,40}$/.test(c) ? c : "erro";
}

type Opcoes = { ssl?: "require" | false; esperas?: number[]; tentativaMs?: number; tetoMs?: number };

export function registroPostgres(url: string, op: Opcoes = {}): Registro {
  async function gravar<T>(consulta: (sql: postgres.Sql) => Promise<T>): Promise<T> {
    let codigo = "sem_conexao";
    const ate = Date.now() + (op.tetoMs ?? TETO_GRAVACAO_MS);
    for (const espera of op.esperas ?? ESPERAS_MS) {
      if (Date.now() + espera >= ate) break;
      if (espera) await new Promise((r) => setTimeout(r, espera));
      // Uma conexão por tentativa. Se ela cai antes da primeira consulta, o driver reconecta na hora, sem pausa e sem fim
      // (milhares de conexões até o prazo), e a function morre pelo teto de CPU sem avisar ninguém.
      let abriu = false;
      const socket = ({ host, port }: { host: string[]; port: number[] }) => {
        if (abriu) throw Object.assign(new Error("caiu"), { code: "CONNECTION_CLOSED" });
        abriu = true;
        return Object.assign(connect(port[0], host[0]), { host: host[0], port: port[0] }); // o driver tira daqui o nome do TLS
      };
      const sql = postgres(url, {
        ...({ socket } as object), // o driver aceita, mas não está nos tipos dele
        max: 1, prepare: false, fetch_types: false, ssl: op.ssl ?? "require", connect_timeout: 8, idle_timeout: 5, onnotice: () => {},
      });
      let relogio: ReturnType<typeof setTimeout> | undefined;
      const prazo = new Promise<never>((_, nao) => {
        relogio = setTimeout(() => nao({ code: "prazo" }), Math.min(op.tentativaMs ?? TENTATIVA_MS, ate - Date.now()));
      });
      try {
        return await Promise.race([consulta(sql), prazo]);
      } catch (e) {
        codigo = codigoDe(e);
        if (SEM_VOLTA.test(codigo)) break;
      } finally {
        clearTimeout(relogio);
        await sql.end({ timeout: FECHAMENTO_S }).catch(() => {});
      }
    }
    throw new FalhaRegistro(codigo);
  }

  const lista = (c: Conta) => JSON.stringify(c.ferramentas);
  return {
    async resposta(a, texto, c) {
      const pessoas = `{${c.pessoas.join(",")}}`;
      const [r] = await gravar<{ id: string }[]>((sql) =>
        sql`select saas_chat.chat_gravar_resposta(${a.pergunta}::bigint, ${a.chave}::text::uuid, ${texto}::text, ${pessoas}::text::bigint[],
          ${lista(c)}::text::jsonb, ${c.uso.entrada}::bigint, ${c.uso.cacheLeitura}::bigint, ${c.uso.cacheEscrita}::bigint, ${c.uso.saida}::bigint,
          ${c.custo.toFixed(6)}::text::numeric, ${c.modelo}::text, ${c.parada}::text) as id`
      );
      return Number(r.id);
    },
    async falha(a, c) {
      await gravar((sql) =>
        sql`select saas_chat.chat_gravar_falha(${a.pergunta}::bigint, ${a.chave}::text::uuid, ${lista(c)}::text::jsonb,
          ${c.uso.entrada}::bigint, ${c.uso.cacheLeitura}::bigint, ${c.uso.cacheEscrita}::bigint, ${c.uso.saida}::bigint,
          ${c.custo.toFixed(6)}::text::numeric, ${c.modelo}::text, ${c.parada}::text)`
      );
    },
  };
}
