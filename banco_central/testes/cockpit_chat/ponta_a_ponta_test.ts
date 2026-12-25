// Quem chama é o ponta_a_ponta.py. Só dados INVENTADOS, em banco descartável.
import postgres from "postgres";
import { atender, type Deps } from "../../../supabase/functions/cockpit-chat/atender.ts";
import { rpcComLogin } from "../../../supabase/functions/cockpit-chat/banco.ts";
import { MODELO } from "../../../supabase/functions/cockpit-chat/custo.ts";
import type { Bloco, Modelo, Pedido } from "../../../supabase/functions/cockpit-chat/laco.ts";
import { type Aberta, FalhaRegistro, registroPostgres } from "../../../supabase/functions/cockpit-chat/registro.ts";

function igual(a: unknown, b: unknown, msg = ""): void {
  const x = JSON.stringify(a), y = JSON.stringify(b);
  if (x !== y) throw new Error(`diferente ${msg}\n  veio:     ${x}\n  esperado: ${y}`);
}
const env = (n: string) => Deno.env.get(n)!;
const ANA = "00000000-0000-4000-8000-0000000000a1", FORA = "00000000-0000-4000-8000-0000000000f1";
const b64 = (b: Uint8Array | string) => btoa(typeof b === "string" ? b : String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=/g, "");
async function login(sub: string): Promise<string> {
  const corpo = `${b64('{"alg":"HS256","typ":"JWT"}')}.${b64(JSON.stringify({ sub, role: "authenticated", exp: Math.floor(Date.now() / 1000) + 600 }))}`;
  const k = await crypto.subtle.importKey("raw", new TextEncoder().encode(env("ENSAIO_SEGREDO")), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return `Bearer ${corpo}.${b64(new Uint8Array(await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(corpo))))}`;
}

Deno.test({ name: "ponta a ponta: PostgREST, pooler em modo transação e o papel chat_registro", sanitizeResources: false, sanitizeOps: false }, async (t) => {
  const dono = postgres(env("ENSAIO_DONO"), { max: 1, onnotice: () => {} });
  await dono.unsafe(`
    create table public.ensaio_chaves (chave text);
    insert into auth.users (id, email, email_confirmed_at) values ('${ANA}', 'ana.inventada@motim.cc', now()), ('${FORA}', 'fora@exemplo.test', now());
    insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
      select gen_random_uuid(), id, 'google', id::text, jsonb_build_object('email', email, 'email_verified', true, 'custom_claims', jsonb_build_object('hd', split_part(email, '@', 2))), now()
      from auth.users where id in ('${ANA}', '${FORA}');
    insert into banco_central.pessoas (chave, nome) values ('linkedin:inventada-1', 'Pessoa Inventada');
    insert into banco_central.estrategias (codigo, nome, situacao) values ('E-UM', 'Inventada', 'em_andamento');
    insert into banco_central.cadencias (estrategia_id, codigo, nome, quem_envia, situacao) select id, 'C-UM', 'Inventada', 'x', 'em_andamento' from banco_central.estrategias where codigo = 'E-UM';
    insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato, andamento)
      select c.id, p.id, p.chave, 'Em trabalho' from banco_central.cadencias c, banco_central.pessoas p where c.codigo = 'C-UM' and p.chave = 'linkedin:inventada-1';
    insert into banco_central.toques (inscricao_id, toque_n, canal, envio, enviado_em) select id, 1, 'LinkedIn', 'planejado', now() - interval '7 days' from banco_central.inscricoes where chave_contato = 'linkedin:inventada-1';`);
  const [{ id: pessoa }] = await dono`select id::int from banco_central.pessoas where chave = 'linkedin:inventada-1'`;

  // o /rest/v1 do Supabase na frente do PostgREST
  const porta = Deno.serve({ port: 0, hostname: "127.0.0.1", onListen: () => {} }, (r) => {
    const u = new URL(r.url);
    return fetch(env("ENSAIO_REST") + u.pathname.replace("/rest/v1", ""), { method: r.method, headers: r.headers, body: r.body });
  });
  for (let i = 0; i < 60; i++) {
    if (await fetch(env("ENSAIO_REST")).then((r) => (r.body?.cancel(), r.status < 500), () => false)) break;
    await new Promise((r) => setTimeout(r, 500));
  }

  const registro = registroPostgres(env("ENSAIO_REGISTRO")); // ssl "require", como em produção
  const abertas: Aberta[] = [];
  const pedidos: Pedido[] = [];
  let falhar = false;
  const uso = { entrada: 100, cacheLeitura: 10, cacheEscrita: 20, saida: 30 };
  const hoje = new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo" }).format(new Date());
  const modelo: Modelo = (p, aoTexto) => {
    pedidos.push(structuredClone(p));
    if (falhar) return Promise.reject(new Error("caiu"));
    const resultados = p.mensagens.at(-1)!.content as Bloco[];
    if (resultados[0].type !== "tool_result") {
      const usar = (id: string, name: string, input: unknown): Bloco => ({ type: "tool_use", id, name, input });
      return Promise.resolve({
        conteudo: [usar("a", "painel_do_dia", {}), usar("b", "fila_do_dia", {}), usar("c", "atividades_por_estrategia", { de: hoje, ate: hoje })], parada: "tool_use", uso, modelo: MODELO,
      });
    }
    aoTexto("Aborde a Pessoa Inventada, 'com aspas' e acentuação.");
    return Promise.resolve({ conteudo: [], parada: "end_turn", uso, modelo: MODELO });
  };
  const deps: Deps = {
    rpc: (a) => rpcComLogin(`http://127.0.0.1:${porta.addr.port}`, "anon", a), modelo, segundoPlano: () => {}, vivas: new Set(), agora: () => Date.now(),
    registro: {
      resposta: (a, x, c) => (abertas.push(a), registro.resposta(a, x, c)),
      falha: (a, c) => (abertas.push(a), registro.falha(a, c)),
    },
  };
  const pedir = async (sub: string, corpo: unknown) =>
    await atender(new Request("http://x/", { method: "POST", headers: { authorization: await login(sub) }, body: JSON.stringify(corpo) }), deps);
  const uso1 = (p: number) => dono`select situacao, tokens_entrada::int e, tokens_saida::int s, custo_usd::float c, modelo m from saas.chat_uso where pergunta_id = ${p}`;
  let conversa = 0;

  await t.step("pergunta, três ferramentas, resposta gravada com a pessoa da fila e o custo", async () => {
    const s = await (await pedir(ANA, { texto: "quem eu abordo?" })).text();
    if (!s.includes("event: fim")) throw new Error(s);
    const [a] = abertas;
    conversa = Number(s.match(/"conversa":(\d+)/)![1]);
    igual(await uso1(a.pergunta), [{ situacao: "respondida", e: 200, s: 60, c: (200 * 2 + 20 * 0.1 + 40 * 2.5 + 60 * 10) / 1e6, m: MODELO }]);
    igual(
      await dono`select m.texto, m.mascarada_em, array_agg(p.pessoa_id::int) pessoas from saas.chat_mensagens m join saas.chat_mensagem_pessoas p on p.mensagem_id = m.id
        where m.pergunta_id = ${a.pergunta} group by m.id`,
      [{ texto: "Aborde a Pessoa Inventada, 'com aspas' e acentuação.", mascarada_em: null, pessoas: [pessoa] }],
    );
    const r = pedidos[1].mensagens.at(-1)!.content as Bloco[];
    igual(r.map((x) => x.is_error), [false, false, false], JSON.stringify(r).slice(0, 600));
    igual([r[1].content.includes("Pessoa Inventada"), JSON.parse(r[2].content).versao], [true, "saas_chat_3"]);
  });
  await t.step("a segunda pergunta leva o histórico; o erro do modelo fecha como falha", async () => {
    falhar = true;
    const s = await (await pedir(ANA, { texto: "e depois?", conversa })).text();
    igual([s.includes("event: erro"), pedidos.at(-1)!.mensagens.slice(0, 2).map((m) => m.content)], [true, ["quem eu abordo?", "Aborde a Pessoa Inventada, 'com aspas' e acentuação."]]);
    igual((await uso1(abertas[1].pergunta))[0].situacao, "falhou");
    falhar = false;
  });
  await t.step("gravar de novo devolve o mesmo id; chave errada é recusada sem repetir", async () => {
    const conta = { uso, custo: 0.001, modelo: MODELO, parada: "end_turn", ferramentas: [], pessoas: [pessoa], rodadas: 1 };
    const [{ id }] = await dono`select id::int from saas.chat_mensagens where pergunta_id = ${abertas[0].pergunta}`;
    igual(await registro.resposta(abertas[0], "outra", conta), id);
    const inicio = Date.now();
    const erro = await registro.falha({ ...abertas[1], chave: crypto.randomUUID() }, conta).catch((x) => x);
    igual([erro instanceof FalhaRegistro, erro.codigo, Date.now() - inicio < 2000], [true, "22023", true]);
  });
  await t.step("quem não é membro recebe 403; conversa alheia 403; limite do dia 429 com o valor", async () => {
    igual((await pedir(FORA, { texto: "oi" })).status, 403);
    igual((await pedir(ANA, { texto: "oi", conversa: 999999 })).status, 403);
    await dono`update saas.chat_config set limite_diario_usd = 0.01`;
    const r = await pedir(ANA, { texto: "oi" });
    igual([r.status, (await r.json()).erro.includes("(US$ 0,01)")], [429, true]);
  });
  await t.step("o chat_registro não lê nem escreve nada fora das duas funções", async () => {
    const r = postgres(env("ENSAIO_REGISTRO"), { max: 1, prepare: false, ssl: "require" });
    for (const q of ["select 1 from saas.chat_mensagens", "select 1 from banco_central.pessoas", "select cockpit.ler_fila_do_chat()", "delete from saas.chat_uso"]) {
      igual(await r.unsafe(q).then(() => "passou", (e) => e.code), "42501", q);
    }
    // o teste do login no roteiro da PR: a gravação chega à função e só a regra a recusa
    const roteiro = "select saas_chat.chat_gravar_falha(0, gen_random_uuid(), '[]', 0, 0, 0, 0, 0, null, 'teste')";
    igual(await r.unsafe(roteiro).then(() => "passou", (e) => `${e.code} ${e.message}`), "22023 chat: pergunta 0 inexistente ou chave errada");
    await r.end();
  });
  for (const a of abertas) await dono`insert into public.ensaio_chaves values (${a.chave})`;
  await dono.end();
  await porta.shutdown();
});
