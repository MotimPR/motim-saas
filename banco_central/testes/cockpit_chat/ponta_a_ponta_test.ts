// Quem chama é o ponta_a_ponta.py. Só dados INVENTADOS, em banco descartável.
import postgres from "postgres";
import { atender, type Deps } from "../../../supabase/functions/cockpit-chat/atender.ts";
import { rpcComLogin } from "../../../supabase/functions/cockpit-chat/banco.ts";
import { MODELO } from "../../../supabase/functions/cockpit-chat/custo.ts";
import { hubspotComChave, ROTAS } from "../../../supabase/functions/cockpit-chat/hubspot.ts";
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

  // O HubSpot inventado (MOT-563). A Pessoa Dupla tem dois cadastros lá, cada um com uma tarefa que vence hoje. O 9001 tem o
  // opt-out, o e-mail que ela tem no banco e um e-mail antigo, que só o HubSpot conhece. O 9002 está limpo e tem o perfil do
  // LinkedIn. A Pessoa Livre tem um cadastro só, e a tarefa 8004 não tem contato. Amanhã vencem duas: a 8005, do 9004, outro
  // cadastro limpo da Pessoa Dupla, com o endereço dobrado, e a 8006, do 9005, que é a Pessoa Livre com um e-mail a mais.
  const HOJE_MS = Date.now();
  const diaSP = (ms: number) => new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo" }).format(new Date(ms));
  const COMECO_DE_HOJE = Date.parse(`${diaSP(HOJE_MS)}T00:00:00-03:00`);
  const contato = (id: string, p: Record<string, unknown>) => ({ id, properties: { hs_additional_emails: null, hs_linkedin_url: null, heyreachliurl: null, lemlistlinkedinurl: null, linkedin_profile_link: null, hs_email_optout: "false", quer_conversar_com_a_motim: null, rd_base_legal: null, email: null, ...p } });
  const CONTATOS = [
    contato("9001", { email: "dupla@exemplo.test", hs_additional_emails: "antigo@exemplo.test", hs_email_optout: "true" }), contato("9002", { hs_linkedin_url: "https://www.linkedin.com/in/inventada-dupla" }),
    contato("9003", { hs_linkedin_url: "https://www.linkedin.com/in/inventada-livre" }),
    contato("9004", { hs_linkedin_url: "https://www.linkedin.com/in/http://www.linkedin.com/in/inventada-dupla" }),
    contato("9005", { email: "livre@exemplo.test", hs_additional_emails: Array.from({ length: 11 }, (_, i) => `livre.${i}@exemplo.test`).join(";"), hs_linkedin_url: "https://www.linkedin.com/in/https://www.linkedin.com/in/inventada-livre" }),
  ];
  const LIGADOS: Record<string, string> = { "8001": "9001", "8002": "9002", "8003": "9003", "8005": "9004", "8006": "9005" };
  // o que o modelo lê em cada pergunta sobre o HubSpot: os dias, na ordem
  const AMANHA = diaSP(HOJE_MS + 86_400_000);
  const LEITURAS_HS: Record<string, (string | null)[]> = { "e no HubSpot?": [null], "e no HubSpot, hoje e amanhã?": [null, AMANHA], "e no HubSpot, amanhã e hoje?": [AMANHA, null] };
  const semSinal = { ligado: false }; // ligado = o 9001 também vem sem o opt-out
  // ligado = hoje vencem mais 120 tarefas, cada uma com o seu contato, e o 2º lote de contatos de hoje volta 502
  const doisLotes = { ligado: false }, OUTROS = Array.from({ length: 120 }, (_, i) => String(9101 + i));
  for (const id of OUTROS) LIGADOS[id.replace("9", "8")] = id;
  // ligado = o 9001 também vence amanhã (a 8007), e nessa leitura o HubSpot já o devolve sem e-mail nenhum
  const mudou = { ligado: false };
  LIGADOS["8007"] = "9001";
  // quantos e-mails o 9001 traz, quando não é zero. O último é o que ele tem no banco, o único que o liga à Pessoa Dupla
  const cheio = { emails: 0 };
  // o que muda nos campos do 9001. Campo com undefined nem vem na resposta, porque o JSON não o leva
  const torto: { campos: Record<string, unknown> } = { campos: {} };
  const pedidosHs: string[] = [];
  const hs = Deno.serve({ port: 0, hostname: "127.0.0.1", onListen: () => {} }, async (r) => {
    const u = new URL(r.url), corpo = r.method === "POST" ? await r.json() : null;
    pedidosHs.push(`${r.method} ${u.pathname}`);
    if (r.headers.get("authorization") !== "Bearer chave-inventada") return Response.json({}, { status: 401 });
    if (u.pathname === "/crm/v3/owners") return Response.json({ results: [{ id: "501", firstName: "Dona", lastName: "Inventada" }] });
    if (u.pathname === ROTAS.buscarTarefas.caminho) {
      // a primeira busca é a do dia, pelo id; a segunda, a das atrasadas, pela data: aqui não há nenhuma
      const doDia = corpo.sorts[0].propertyName === "hs_object_id";
      const ehHoje = JSON.stringify(corpo.filterGroups).includes(String(COMECO_DE_HOJE));
      const results = doDia ? (ehHoje ? ["8001", "8002", "8003", "8004", ...(doisLotes.ligado ? OUTROS.map((id) => id.replace("9", "8")) : [])] : ["8005", "8006", ...(mudou.ligado ? ["8007"] : [])]).map((id) => ({ id, properties: { hs_task_type: "CALL", hs_task_status: "NOT_STARTED", hs_timestamp: new Date(ehHoje ? HOJE_MS : HOJE_MS + 86_400_000).toISOString(), hubspot_owner_id: "501", hs_task_sequence_id: null } })) : [];
      return Response.json({ total: results.length, results });
    }
    if (u.pathname === ROTAS.contatosDasTarefas.caminho) {
      const com = corpo.inputs.filter((x: { id: string }) => LIGADOS[x.id]);
      return Response.json({ results: com.map((x: { id: string }) => ({ from: { id: x.id }, to: [{ toObjectId: Number(LIGADOS[x.id]) }] })) });
    }
    if (u.pathname === ROTAS.lerContatos.caminho) {
      const pedidos = new Set(corpo.inputs.map((x: { id: string }) => x.id));
      if (pedidos.has(OUTROS.at(-1)!)) return Response.json({}, { status: 502 });
      const muitos = (id: string) => cheio.emails && id === "9001" ? { email: "cheio@exemplo.test", hs_additional_emails: [...Array.from({ length: cheio.emails - 2 }, (_, i) => `cheio.${i}@exemplo.test`), "dupla@exemplo.test"].join(";") } : {};
      const semEmail = (id: string) => mudou.ligado && id === "9001" && pedidos.has("9004") ? { email: null, hs_additional_emails: null } : {}; // o 9004 só vem amanhã
      return Response.json({ results: [...CONTATOS, ...OUTROS.map((id) => contato(id, {}))].filter((x) => pedidos.has(x.id)).map((x) => ({ ...x, properties: { ...x.properties, ...(semSinal.ligado ? { hs_email_optout: "false" } : {}), ...semEmail(x.id), ...muitos(x.id), ...(x.id === "9001" ? torto.campos : {}) } })) });
    }
    return Response.json({}, { status: 404 });
  });

  const registro = registroPostgres(env("ENSAIO_REGISTRO")); // ssl "require", como em produção
  const abertas: Aberta[] = [];
  const pedidos: Pedido[] = [];
  let falhar = false;
  const uso = { entrada: 100, cacheLeitura: 10, cacheEscrita: 20, saida: 30 };
  const hoje = new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo" }).format(new Date());
  const modelo: Modelo = (p, aoTexto) => {
    pedidos.push(structuredClone(p));
    if (falhar) return Promise.reject(new Error("caiu"));
    // a última mensagem: os resultados das ferramentas ou a pergunta, que vem em dois blocos (o contexto e o texto dela)
    const resultados = p.mensagens.at(-1)!.content as Bloco[];
    const dias = LEITURAS_HS[resultados.at(-1)!.text as string];
    if (dias) {
      return Promise.resolve({ conteudo: dias.map((dia, i) => ({ type: "tool_use", id: `h${i}`, name: "hubspot_tarefas", input: dia ? { dia } : {} })), parada: "tool_use", uso, modelo: MODELO });
    }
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
    hubspot: hubspotComChave("chave-inventada", fetch, `http://127.0.0.1:${hs.addr.port}`),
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
  // uma pergunta sobre o HubSpot: o que o modelo recebeu de cada leitura, e as pessoas gravadas com a resposta
  const perguntarHs = async (texto: string, erros = LEITURAS_HS[texto].map(() => false)) => {
    const antes = abertas.length;
    const s = await (await pedir(ANA, { texto })).text();
    const rs = pedidos.at(-1)!.mensagens.at(-1)!.content as Bloco[];
    igual([s.includes("event: fim"), rs.map((r) => r.is_error), abertas.length], [true, erros, antes + 1], `${s}\n${JSON.stringify(rs)}`);
    const gravadas = await dono`select coalesce(array_agg(p.pessoa_id::int order by p.pessoa_id), '{}') v from saas.chat_mensagens m join saas.chat_mensagem_pessoas p on p.mensagem_id = m.id where m.pergunta_id = ${abertas.at(-1)!.pergunta}`;
    return { dias: rs.map((r) => JSON.parse(r.content as string).vencem_no_dia), cru: s + JSON.stringify(pedidos.at(-1)), pessoas: gravadas[0].v };
  };
  const nomes = (d: { com_pessoa: { pessoas: { nome: string }[] }[] }) => d.com_pessoa.flatMap((l) => l.pessoas.map((p) => p.nome));
  const pessoaHs = async (chave: string) => (await dono`select id::int from banco_central.pessoas where chave = ${chave}`)[0].id;
  await t.step("HubSpot: a pessoa com dois cadastros, um bloqueado, não aparece na resposta nem no registro (MOT-563)", async () => {
    await dono.unsafe(`
      insert into banco_central.pessoas (chave, nome, cargo) values ('linkedin:inventada-dupla', 'Pessoa Dupla Inventada', 'Cargo da Dupla'), ('linkedin:inventada-livre', 'Pessoa Livre Inventada', null);
      insert into banco_central.contatos (pessoa_id, tipo, valor, origem) select id, 'email', 'dupla@exemplo.test', 'inventada' from banco_central.pessoas where chave = 'linkedin:inventada-dupla';`);
    const livre = await pessoaHs("linkedin:inventada-livre"), dupla = await pessoaHs("linkedin:inventada-dupla");
    const pergunta = async () => {
      const { dias, ...x } = await perguntarHs("e no HubSpot?");
      return { dia: dias[0], ...x };
    };
    // o controle: sem bloqueio nenhum, os dois cadastros casam com a Pessoa Dupla, e ela aparece nas duas tarefas
    semSinal.ligado = true;
    const antes = await pergunta();
    igual([nomes(antes.dia), antes.dia.total, antes.dia.sem_pessoa_no_banco, antes.dia.sem_contato, antes.pessoas],
      [["Pessoa Dupla Inventada", "Pessoa Dupla Inventada", "Pessoa Livre Inventada"], 4, 0, 1, [dupla, livre].sort((a, b) => a - b)]);
    const conferir = async (caso: string) => {
      const x = await pergunta();
      igual([nomes(x.dia), x.dia.total, x.dia.sem_pessoa_no_banco, x.dia.sem_contato, x.pessoas], [["Pessoa Livre Inventada"], 2, 0, 1, [livre]], caso);
      for (const proibido of ["Dupla", "dupla", "antigo", "9001", "9002"]) if (x.cru.includes(proibido)) throw new Error(`${caso}: ${proibido} saiu\n${x.cru}`);
    };
    // agora o bloqueio do 9001, dos três jeitos: nos três, a tarefa do 9002 também sai
    semSinal.ligado = false;
    await conferir("só o sinal do HubSpot");
    // o histórico tem o bloqueio no e-mail antigo. O banco não o liga à Pessoa Dupla, que não está em pessoas_bloqueadas():
    // só o cadastro 9001, que tem os dois e-mails, mostra que são a mesma pessoa
    await dono`insert into banco_central.historico_contatos (fonte, id_na_fonte, emails, bloqueio) values ('apollo', 'inventado-1', array['antigo@exemplo.test'], 'descadastro')`;
    igual((await dono`select count(*)::int n from cockpit.pessoas_bloqueadas()`)[0].n, 0);
    await conferir("o sinal e o histórico");
    semSinal.ligado = true;
    await conferir("só o histórico");
    igual([...new Set(pedidosHs)].sort(), ["GET /crm/v3/owners", "POST /crm/v3/objects/contacts/batch/read", "POST /crm/v3/objects/tasks/search", "POST /crm/v4/associations/tasks/contacts/batch/read"]);
  });
  await t.step("HubSpot: o bloqueado lido hoje tira o outro cadastro da pessoa amanhã, na mesma pergunta (MOT-563)", async () => {
    const livre = await pessoaHs("linkedin:inventada-livre"), dupla = await pessoaHs("linkedin:inventada-dupla");
    const D = "Pessoa Dupla Inventada", L = "Pessoa Livre Inventada", as2 = [dupla, livre].sort((a, b) => a - b);
    const ler = async (texto: string) => {
      const x = await perguntarHs(texto);
      return { cru: x.cru, saiu: [x.dias.map(nomes), x.dias.map((d) => d.total), x.pessoas] };
    };
    // o controle, sem bloqueio nenhum: os endereços dobrados do 9004 e do 9005 valem pelo de dentro, e as duas aparecem
    semSinal.ligado = true;
    await dono`delete from banco_central.historico_contatos where id_na_fonte = 'inventado-1'`;
    igual((await ler("e no HubSpot, hoje e amanhã?")).saiu, [[[D, D, L], [D, L]], [4, 2], as2]);
    const conferir = async (caso: string) => {
      // o 9001, bloqueado, só tem tarefa hoje: a Pessoa Dupla não sai em nenhuma das duas leituras
      const x = await ler("e no HubSpot, hoje e amanhã?");
      igual(x.saiu, [[[L], [L]], [2, 1], [livre]], caso);
      for (const proibido of ["Dupla", "dupla", "antigo", "9001", "9002", "9004"]) if (x.cru.includes(proibido)) throw new Error(`${caso}: ${proibido} saiu\n${x.cru}`);
      // na outra ordem, o limite declarado: na primeira leitura ninguém sabe ainda do bloqueio
      igual((await ler("e no HubSpot, amanhã e hoje?")).saiu, [[[D, L], [L]], [2, 2], as2], `${caso}, na outra ordem`);
    };
    semSinal.ligado = false;
    await conferir("só o sinal do HubSpot");
    semSinal.ligado = true;
    await dono`insert into banco_central.historico_contatos (fonte, id_na_fonte, emails, bloqueio) values ('apollo', 'inventado-2', array['antigo@exemplo.test'], 'descadastro')`;
    await conferir("só o histórico");
  });
  await t.step("HubSpot: a leitura de hoje cai no 2º lote de contatos, e o bloqueado do 1º tira o outro cadastro amanhã (MOT-563)", async () => {
    const livre = await pessoaHs("linkedin:inventada-livre"), dupla = await pessoaHs("linkedin:inventada-dupla");
    doisLotes.ligado = true;
    const ler = async () => {
      const antes = pedidosHs.length, x = await perguntarHs("e no HubSpot, hoje e amanhã?", [true, false]);
      // hoje pede dois lotes, e o segundo cai; amanhã pede um
      igual(pedidosHs.slice(antes).filter((p) => p.endsWith("/contacts/batch/read") && p.includes("/objects/")).length, 3);
      return { cru: x.cru, saiu: [nomes(x.dias[1]), x.dias[1].total, x.pessoas] };
    };
    const conferir = async (caso: string) => {
      const x = await ler();
      igual(x.saiu, [["Pessoa Livre Inventada"], 1, [livre]], caso);
      for (const proibido of ["Dupla", "dupla", "antigo", "9001", "9002", "9004"]) if (x.cru.includes(proibido)) throw new Error(`${caso}: ${proibido} saiu\n${x.cru}`);
    };
    await conferir("só o histórico"); // o que o passo anterior deixou
    await dono`delete from banco_central.historico_contatos where id_na_fonte = 'inventado-2'`;
    semSinal.ligado = false;
    await conferir("só o sinal do HubSpot");
    // o controle: a mesma falha, sem bloqueio nenhum, e as duas aparecem
    semSinal.ligado = true;
    igual((await ler()).saiu, [["Pessoa Dupla Inventada", "Pessoa Livre Inventada"], 2, [dupla, livre].sort((a, b) => a - b)]);
    doisLotes.ligado = false;
  });
  await t.step("HubSpot: o bloqueado é lido de novo amanhã, já sem os e-mails, e ainda tira o outro cadastro da pessoa (MOT-563)", async () => {
    const livre = await pessoaHs("linkedin:inventada-livre"), dupla = await pessoaHs("linkedin:inventada-dupla");
    const D = "Pessoa Dupla Inventada", L = "Pessoa Livre Inventada";
    mudou.ligado = true;
    const ler = async () => {
      const x = await perguntarHs("e no HubSpot, hoje e amanhã?");
      return { cru: x.cru, saiu: [x.dias.map(nomes), x.dias.map((d) => d.total), x.pessoas] };
    };
    const conferir = async (caso: string) => {
      const x = await ler();
      igual(x.saiu, [[[L], [L]], [2, 1], [livre]], caso);
      for (const proibido of ["Dupla", "dupla", "antigo", "9001", "9002", "9004"]) if (x.cru.includes(proibido)) throw new Error(`${caso}: ${proibido} saiu\n${x.cru}`);
    };
    semSinal.ligado = false;
    await conferir("só o sinal do HubSpot");
    semSinal.ligado = true;
    await dono`insert into banco_central.historico_contatos (fonte, id_na_fonte, emails, bloqueio) values ('apollo', 'inventado-3', array['antigo@exemplo.test'], 'descadastro')`;
    await conferir("só o histórico");
    // o controle: sem bloqueio nenhum, o 9001 sem e-mail ainda casa com a Pessoa Dupla pelos que vieram hoje
    await dono`delete from banco_central.historico_contatos where id_na_fonte = 'inventado-3'`;
    igual((await ler()).saiu, [[[D, D, L], [D, L, D]], [4, 3], [dupla, livre].sort((a, b) => a - b)]);
    mudou.ligado = false;
  });
  await t.step("HubSpot: o bloqueado com e-mails demais para conferir para a leitura, em vez de deixar o outro cadastro aparecer (MOT-563)", async () => {
    const livre = await pessoaHs("linkedin:inventada-livre"), dupla = await pessoaHs("linkedin:inventada-dupla");
    const D = "Pessoa Dupla Inventada", L = "Pessoa Livre Inventada", TEXTO = "e no HubSpot, hoje e amanhã?";
    semSinal.ligado = false;
    // 50 e-mails é o teto da função do banco: vão todos, e o bloqueio do 9001 chega ao 9002 e ao 9004 pelo último
    cheio.emails = 50;
    const cabe = await perguntarHs(TEXTO);
    igual([cabe.dias.map(nomes), cabe.pessoas, cabe.cru.includes("Dupla")], [[[L], [L]], [livre], false]);
    // 51: nem hoje nem amanhã, porque o 9001 já lido conta na pergunta inteira. A resposta diz que o HubSpot está no ar
    cheio.emails = 51;
    const passa = await perguntarHs(TEXTO, [true, true]);
    igual([passa.pessoas, passa.cru.split("porque não deu para conferir um dos contatos").length - 1], [[], 2]);
    for (const proibido of ["Dupla", "dupla", "cheio", "Livre", "9001", "9002", "9004"]) if (passa.cru.includes(proibido)) throw new Error(`${proibido} saiu\n${passa.cru}`);
    // o controle: com 50 e sem o opt-out, a Pessoa Dupla aparece
    cheio.emails = 50, semSinal.ligado = true;
    const solto = await perguntarHs(TEXTO);
    igual([solto.dias.map(nomes), solto.pessoas], [[[D, D, L], [D, L]], [dupla, livre].sort((a, b) => a - b)]);
    cheio.emails = 0;
  });
  await t.step("HubSpot: o e-mail do bloqueado que não veio, que não dá para ler ou que veio numa lista não deixa o outro cadastro aparecer (MOT-563)", async () => {
    const livre = await pessoaHs("linkedin:inventada-livre"), dupla = await pessoaHs("linkedin:inventada-dupla");
    const D = "Pessoa Dupla Inventada", L = "Pessoa Livre Inventada", TEXTO = "e no HubSpot, hoje e amanhã?", E = "dupla@exemplo.test";
    const LISTAS: Record<string, unknown>[] = [
      { email: `antigo@exemplo.test, ${E}`, hs_additional_emails: null }, { email: null, hs_additional_emails: `antigo@exemplo.test, ${E}` }, { email: `Antiga <antigo@exemplo.test>; Dupla <${E}>` },
    ];
    // a lista num campo só vai separada: o banco acha a pessoa pelo e-mail dela, e as leituras saem sem ela
    for (const campos of LISTAS) {
      torto.campos = campos, semSinal.ligado = false;
      const x = await perguntarHs(TEXTO);
      igual([x.dias.map(nomes), x.pessoas, /Dupla|dupla|antigo|9001|9002|9004/.test(x.cru)], [[[L], [L]], [livre], false], JSON.stringify(campos));
      semSinal.ligado = true; // o controle: sem o opt-out, ela aparece
      igual((await perguntarHs(TEXTO)).pessoas, [dupla, livre].sort((a, b) => a - b), JSON.stringify(campos));
    }
    // o e-mail que a liga ao banco se perdeu: nem hoje nem amanhã, e a segunda leitura não gasta chamada do HubSpot
    semSinal.ligado = false;
    for (const campos of [{ email: undefined }, { email: [E] }, { email: `antigo@exemplo.test/${E}` }, { hs_additional_emails: undefined }]) {
      torto.campos = campos;
      const antes = pedidosHs.length, x = await perguntarHs(TEXTO, [true, true]);
      igual([x.pessoas, x.cru.split("porque não deu para conferir um dos contatos").length - 1, pedidosHs.length - antes], [[], 2, 5], JSON.stringify(campos));
      for (const proibido of ["Dupla", "dupla", "antigo", "Livre", "9001", "9002", "9004"]) if (x.cru.includes(proibido)) throw new Error(`${proibido} saiu\n${x.cru}`);
    }
    torto.campos = {}, semSinal.ligado = true;
    igual((await perguntarHs(TEXTO)).pessoas, [dupla, livre].sort((a, b) => a - b));
  });
  await t.step("HubSpot: o perfil do bloqueado que o banco não lê não deixa o outro cadastro aparecer (MOT-563)", async () => {
    const livre = await pessoaHs("linkedin:inventada-livre"), dupla = await pessoaHs("linkedin:inventada-dupla"), L = "Pessoa Livre Inventada", TEXTO = "e no HubSpot, hoje e amanhã?";
    // só o perfil a liga ao outro cadastro, e o banco não o lê como veio: ele vai também recuperado, e ela não aparece
    for (const perfil of ["inventada-dupla", "https://www.linkedin.com/in/inventada-dupla,", "https://www.linkedin.com/in/www.linkedin.com/in/inventada-dupla", "https://www.linkedin.com/in/(inventada-dupla)", "https://www.linkedin.com/in/inventada-dupla\ufeff/", "https://www.linkedin.com/in/inventada-antiga|https://www.linkedin.com/in/inventada-dupla"]) {
      for (const ligado of [false, true]) { // sem o opt-out também: o contato com um perfil que não dá para ler já saía
        torto.campos = { email: null, hs_additional_emails: null, linkedin_profile_link: perfil }, semSinal.ligado = ligado;
        const x = await perguntarHs(TEXTO);
        igual([x.dias.map(nomes), x.pessoas, /Dupla|dupla|inventada-antiga|9001|9002|9004/.test(x.cru)], [[[L], [L]], [livre], false], perfil);
      }
    }
    // o controle: com o perfil certo e sem o opt-out, ela aparece
    torto.campos = { email: null, hs_additional_emails: null, linkedin_profile_link: "https://www.linkedin.com/in/inventada-dupla" }, semSinal.ligado = true;
    igual((await perguntarHs(TEXTO)).pessoas, [dupla, livre].sort((a, b) => a - b));
    torto.campos = {};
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
  await hs.shutdown();
});
