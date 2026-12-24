// A gravação do uso e da resposta, pelo papel chat_registro (MOT-542, saas_chat_1). Nunca a service_role.
//
// O papel só executa duas funções, e cada uma exige a chave da pergunta. A chave e o texto vão sempre como parâmetro da
// consulta, nunca no texto do SQL, e nenhum erro daqui leva valor para o log: só o código do Postgres.
//
// A conexão é pelo pooler do Supabase em modo transação (porta 6543), que não aceita consulta preparada com nome
// (prepare: false). Uma conexão por gravação, fechada em seguida: são poucas por minuto e o papel tem teto de 20.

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

export function registroPostgres(url: string, op: { ssl?: "require" | false; esperas?: number[] } = {}): Registro {
  async function gravar<T>(consulta: (sql: postgres.Sql) => Promise<T>): Promise<T> {
    let codigo = "sem_conexao";
    for (const espera of op.esperas ?? ESPERAS_MS) {
      if (espera) await new Promise((r) => setTimeout(r, espera));
      const sql = postgres(url, {
        max: 1, prepare: false, fetch_types: false, ssl: op.ssl ?? "require", connect_timeout: 8, idle_timeout: 5, onnotice: () => {},
      });
      try {
        return await consulta(sql);
      } catch (e) {
        codigo = String((e as { code?: unknown }).code ?? "erro").slice(0, 40);
        if (SEM_VOLTA.test(codigo)) break;
      } finally {
        await sql.end({ timeout: 2 }).catch(() => {});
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
