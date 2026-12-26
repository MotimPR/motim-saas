// Quem chama é o ponta_a_ponta.py. Só dados INVENTADOS, em banco descartável.
import postgres from "https://deno.land/x/postgresjs@v3.4.4/mod.js";

function igual(a: unknown, b: unknown, msg: string): void {
  const x = JSON.stringify(a), y = JSON.stringify(b);
  if (x !== y) throw new Error(`${msg}\n  veio:     ${x}\n  esperado: ${y}`);
}
const url = Deno.env.get("SUPABASE_DB_URL")!;
if (new URL(url).hostname !== "127.0.0.1") throw new Error("só em banco local e descartável");

// A function chama Deno.serve ao carregar: aqui, isso só guarda quem atende o pedido.
let atende!: (r: Request) => Promise<Response>;
Object.defineProperty(Deno, "serve", { configurable: true, value: (f: typeof atende) => { atende = f; } });
await import(Deno.env.get("ENSAIO_FUNCAO")!);

const TOKEN = "a".repeat(64);
const ABA = "Sinais CMO - Copies";
const ERRADA = "31/11/2026";
const ha = (dias: number) => new Date(Date.now() - dias * 86400000).toLocaleDateString("pt-BR", { timeZone: "America/Sao_Paulo" });
const iso = (d: string) => d.split("/").reverse().join("-");
type Pessoa = { nome: string; conexao?: string; envio?: string; data?: string; resposta?: string; dataResposta?: string };
const planilha = (inicio: string, pessoas: Pessoa[]) => ({
  "Estratégias": [["Estratégias"], ["Estratégia"], ["[Sinais] Teste", "Em andamento", "", "", "", "", "", inicio]],
  [ABA]: [
    ["Teste"], ["Contato", ...pessoas.map((p) => p.nome)], ["Empresa", ...pessoas.map((p) => `Inventada ${p.nome}`)],
    ["LinkedIn", ...pessoas.map((p) => (p.nome === "Sem Perfil" ? "" : `https://www.linkedin.com/in/${p.nome.replace(" ", "-")}`))],
    ["Conexão em", ...pessoas.map((p) => p.conexao ?? "")], ["Toque 1", ...pessoas.map(() => "Convite")], ["Copy", ...pessoas.map(() => "Olá")],
    ["Envio", ...pessoas.map((p) => p.envio ?? "")], ["Data de envio", ...pessoas.map((p) => p.data ?? "")],
    ["Resposta", ...pessoas.map((p) => p.resposta ?? "")], ["Data da resposta", ...pessoas.map((p) => p.dataResposta ?? "")],
  ],
});

Deno.test({ name: "data que não existe na planilha: a cópia grava o resto do dia e avisa a célula", sanitizeResources: false, sanitizeOps: false }, async () => {
  const dono = postgres(url, { max: 1, onnotice: () => {} });
  await dono.unsafe(`
    insert into banco_central.chaves_rotina (nome, token_sha256, ativa) values ('teste_copia_ponta', encode(sha256('${TOKEN}'::bytea), 'hex'), true) on conflict (nome) do nothing;
    insert into banco_central.empresas (chave, nome, icp, porte_faixa) select 'teste:' || n, 'Inventada ' || n, 'sim', '51-200' from unnest(array['Pessoa Um', 'Pessoa Dois', 'Pessoa Tres']) n;
    insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url)
      select 'linkedin:' || s, n, 'CMO', e.id, 'https://www.linkedin.com/in/' || s
        from (values (1, 'pessoa-um', 'Pessoa Um'), (2, 'pessoa-dois', 'Pessoa Dois'), (3, 'pessoa-tres', 'Pessoa Tres')) x(k, s, n)
        join banco_central.empresas e on e.chave = 'teste:' || n order by k;
    select banco_central.s01_registra(p.id, p.empresa_id, p.cargo, current_date - 20, 'periodo_do_cargo', 'cowork_sales_navigator', 'Assumiu como CMO (texto de teste)',
      null, null, null, 'externa', null, null) from banco_central.pessoas p where p.nome like 'Pessoa %';`);

  const registro: string[] = [];
  const copia = async (inicio: string, pessoas: Pessoa[]) => {
    const [log, erro] = [console.log, console.error];
    console.log = console.error = (t: unknown) => registro.push(String(t));
    try {
      const r = await atende(new Request("http://ensaio.invalid", { method: "POST", headers: { "x-rotina-token": TOKEN }, body: JSON.stringify({ grids: planilha(inicio, pessoas) }) }));
      return [r.status, (await r.json()).erro ?? "gravou"];
    } finally { [console.log, console.error] = [log, erro]; }
  };
  // por contato: envio, dia do envio, dia da resposta, conexão e se o S01 o chamaria hoje ("-" é sem pessoa no banco)
  const banco = async () => (await dono`
    select concat_ws(' | ', i.chave_contato, t.envio, coalesce((t.enviado_em at time zone 'America/Sao_Paulo')::date::text, 'sem data'),
             coalesce((select (r.recebida_em at time zone 'America/Sao_Paulo')::date::text from banco_central.respostas r where r.toque_id = t.id), '-'),
             coalesce(i.conexao_em::text, '-'), case when a.pessoa_id is null then '-' else coalesce(a.motivo_fora, 'elegivel') end) as linha
      from banco_central.inscricoes i join banco_central.toques t on t.inscricao_id = i.id
      left join banco_central.v_s01_avaliacao a on a.pessoa_id = i.pessoa_id order by i.id`).map((x: { linha: string }) => x.linha);
  // o que a rotina das 8h e a tela do Cockpit leem: a situação e um texto por aviso
  type Aviso = Record<string, string>;
  const emTexto = (l: Aviso[]) => l.map((x) => ["ref", "tipo", "campo", "estrategia", "enviado_em"].filter((k) => k in x).map((k) => x[k]).join(" | ")).sort();
  const carga = async () => {
    const [x] = await dono`select situacao, avisos from banco_central.v_copia_diaria_ultima`;
    return [x.situacao, ...emTexto(x.avisos)];
  };
  const inicioDaEstrategia = async () => (await dono`select inicio::text as d from banco_central.estrategias where codigo = 'sinais_novas_liderancas_marketing'`)[0].d;
  const FORA = "abordado_nos_ultimos_180_dias";
  const S = "sinais_novas_liderancas_marketing";

  const [UM, DOIS, TRES, SEM] = ["linkedin:pessoa-um", "linkedin:pessoa-dois", "linkedin:pessoa-tres", "nome:sem perfil|inventada sem perfil"];

  // dia 1: duas pessoas já foram abordadas; das outras duas, uma tem a data prevista do envio
  igual(await copia(ha(30), [{ nome: "Pessoa Um", envio: "Enviado", data: ha(2) }, { nome: "Pessoa Dois", data: ha(0) }, { nome: "Pessoa Tres" }, { nome: "Sem Perfil", envio: "Enviado", data: ha(5) }]),
    [200, "gravou"], "dia 1");
  igual(await banco(), [`${UM} | enviado | ${iso(ha(2))} | - | - | ${FORA}`, `${DOIS} | planejado | ${iso(ha(0))} | - | - | elegivel`,
    `${TRES} | planejado | sem data | - | - | elegivel`, `${SEM} | enviado | ${iso(ha(5))} | - | - | -`], "dia 1");
  igual(await carga(), ["ok"], "dia 1, a carga");

  // dia 2: a data errada nos quatro lugares. A terceira pessoa está toda certa, e é o resto do dia
  igual(await copia(ERRADA, [
    { nome: "Pessoa Um", envio: "Enviado", data: ERRADA, resposta: "Oi", dataResposta: ERRADA },
    { nome: "Pessoa Dois", envio: "Enviado", data: ERRADA, conexao: ERRADA },
    { nome: "Pessoa Tres", envio: "Enviado", data: ha(1), resposta: "Oi", dataResposta: ha(0), conexao: ha(1) },
    { nome: "Sem Perfil", envio: "Enviado", data: ERRADA },
  ]), [200, "gravou"], "dia 2, com a data errada");
  igual(await banco(), [
    `${UM} | enviado | ${iso(ha(2))} | - | - | ${FORA}`,
    `${DOIS} | enviado | sem data | - | - | elegivel`,
    `${TRES} | enviado | ${iso(ha(1))} | ${iso(ha(0))} | ${iso(ha(1))} | ${FORA}`,
    `${SEM} | enviado | ${iso(ha(5))} | - | - | -`,
  ], "dia 2: o resto do dia entra; quem já tinha data de envio continua com ela e fora do S01; a data prevista não vira data de envio");
  igual(await inicioDaEstrategia(), null, "dia 2: o início errado fica vazio");
  igual(await carga(), ["com_aviso",
    `Estratégias!H3 | data_que_nao_existe | inicio | ${S}`,
    `${ABA}!B11 | data_que_nao_existe | resposta | ${S}`,
    `${ABA}!B9 | data_que_nao_existe | envio | ${S} | ${iso(ha(2))}`,
    `${ABA}!C5 | data_que_nao_existe | conexao | ${S}`,
    `${ABA}!C9 | enviado_sem_data | envio | ${S}`,
    `${ABA}!E9 | data_que_nao_existe | envio | ${S} | ${iso(ha(5))}`,
  ], "dia 2: um aviso por célula, e o envio sem data nenhuma com tipo próprio");

  // dia 3: a planilha corrigida
  igual(await copia(ha(30), [
    { nome: "Pessoa Um", envio: "Enviado", data: ha(3), resposta: "Oi", dataResposta: ha(1) }, { nome: "Pessoa Dois", envio: "Enviado", data: ha(1), conexao: ha(2) },
    { nome: "Pessoa Tres", envio: "Enviado", data: ha(1), resposta: "Oi", dataResposta: ha(0), conexao: ha(1) }, { nome: "Sem Perfil", envio: "Enviado", data: ha(5) },
  ]), [200, "gravou"], "dia 3");
  igual((await banco()).slice(0, 2), [`${UM} | enviado | ${iso(ha(3))} | ${iso(ha(1))} | - | ${FORA}`, `${DOIS} | enviado | ${iso(ha(1))} | - | ${iso(ha(2))} | ${FORA}`], "dia 3: vale a planilha corrigida");
  igual([await carga(), await inicioDaEstrategia()], [["ok"], iso(ha(30))], "dia 3: sem aviso");

  // dia 4: no mesmo dia, duas pessoas sumiram da aba. A divergência continua sendo a situação, e o aviso entra na lista
  igual(await copia(ha(30), [{ nome: "Pessoa Um", envio: "Enviado", data: ha(3), resposta: "Oi", dataResposta: ha(1) }, { nome: "Pessoa Dois", envio: "Enviado", data: ha(1), conexao: ERRADA }]),
    [200, "gravou"], "dia 4");
  igual(await carga(), ["com_divergencia", `${ABA}!C5 | data_que_nao_existe | conexao | ${S}`], "dia 4, a carga");

  igual(registro.filter((l) => /Pessoa|Inventada|linkedin/i.test(l)), [], "nenhum nome no registro da function");
  await dono.end();
});

// De quem é cada data quem decide é a carga (repositorio_16, 18 e 21). Cada pessoa é um caso em que o banco já tinha a data
// do envio, ou nunca teve, e a célula fica com a data errada nos dias 3 e 4. O nome diz qual é o caso.
Deno.test({ name: "a data do envio que o banco tinha não se perde com a data errada", sanitizeResources: false, sanitizeOps: false }, async () => {
  const dono = postgres(url, { max: 1, onnotice: () => {} });
  await dono`insert into banco_central.chaves_rotina (nome, token_sha256, ativa) values ('teste_copia_ponta', encode(sha256(${TOKEN}::text::bytea), 'hex'), true) on conflict (nome) do nothing`;
  const [{ com21 }] = await dono`select exists (select 1 from information_schema.columns where table_schema = 'banco_central' and table_name = 'toques' and column_name = 'envio_cockpit_em') as com21`;
  const CASOS = "Aba de casos";
  type Linha = { nome: string; empresa?: string; perfil?: string; cadencia?: string; datas: string[] };
  const copia = async (linhas: Linha[]) => {
    const aba = [["Casos"], ["Contato", ...linhas.map((l) => l.nome)], ["Empresa", ...linhas.map((l) => l.empresa ?? "")],
      ["LinkedIn", ...linhas.map((l) => (l.perfil ? `https://www.linkedin.com/in/${l.perfil}` : ""))], ["Cadência", ...linhas.map((l) => l.cadencia ?? "")]];
    for (const k of [0, 1]) {
      aba.push([`Toque ${k + 1}`, ...linhas.map(() => "Mensagem")], ["Copy", ...linhas.map((l) => (k in l.datas ? "Olá" : ""))],
        ["Envio", ...linhas.map((l) => (k in l.datas ? "Enviado" : ""))], ["Data de envio", ...linhas.map((l) => l.datas[k] ?? "")]);
    }
    const [log, erro] = [console.log, console.error];
    console.log = console.error = () => {};
    try {
      const r = await atende(new Request("http://ensaio.invalid", { method: "POST", headers: { "x-rotina-token": TOKEN }, body: JSON.stringify({ grids: { [CASOS]: aba } }) }));
      igual([r.status, (await r.json()).erro ?? "gravou"], [200, "gravou"], "a cópia");
    } finally { [console.log, console.error] = [log, erro]; }
  };
  const banco = async () => (await dono`
    select concat_ws(' | ', i.chave_contato, c.nome, 'toque ' || t.toque_n, t.envio, coalesce((t.enviado_em at time zone 'America/Sao_Paulo')::date::text, 'sem data')) as linha
      from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id join banco_central.cadencias c on c.id = i.cadencia_id
      join banco_central.estrategias e on e.id = c.estrategia_id where e.codigo = 'aba_de_casos' order by i.id, t.toque_n`).map((x: { linha: string }) => x.linha);
  const avisos = async () => {
    const [x] = await dono`select situacao, avisos from banco_central.v_copia_diaria_ultima`;
    return [x.situacao, ...x.avisos.map((a: Record<string, string>) => [a.ref.split("!")[1], a.tipo, a.enviado_em].filter(Boolean).join(" | ")).sort()];
  };
  const [{ antes }] = await dono`select count(*)::int as antes from banco_central.cargas`;

  // as datas de cada toque: a certa, e a errada no lugar dela. Vinte dias é mais que o prazo do aviso de toque antigo
  const casos = (x: { saiu?: boolean; entrou?: boolean; errada?: boolean; limpa?: boolean }): Linha[] => {
    const d = (dias: number) => (x.errada ? ERRADA : ha(dias));
    return [
      { nome: "Perfil Saiu", empresa: "Inventada A", perfil: x.saiu ? undefined : "perfil-saiu", datas: [d(4)] },
      { nome: "Perfil Entrou", empresa: "Inventada B", perfil: x.entrou ? "perfil-entrou" : undefined, datas: [d(5)] },
      { nome: "Com Acento", empresa: "Inventada C", perfil: x.errada ? "Acênto-Inventado" : "ac%C3%AAnto-inventado", datas: [d(20)] },
      { nome: "Sem Empresa", datas: [d(6)] },
      { nome: "Outra Cadencia", empresa: "Inventada D", perfil: "outra-cadencia", cadencia: "Segunda", datas: [d(7)] },
      { nome: "Outra Cadencia", empresa: "Inventada D", perfil: "outra-cadencia", datas: [ha(8)] },
      { nome: "Dois Toques", empresa: "Inventada E", perfil: "dois-toques", datas: [ha(9), d(3)] },
      { nome: "Da Fila", empresa: "Inventada F", perfil: "da-fila", datas: [x.limpa ? "" : d(2)] },
      ...(x.errada || x.limpa ? [
        { nome: "Nunca Teve", empresa: "Inventada G", perfil: "nunca-teve", datas: [x.limpa ? ha(1) : ERRADA] },
        { nome: "Duas Colunas", empresa: "Inventada H", perfil: "duas-colunas", datas: [x.limpa ? ha(1) : ERRADA] },
        { nome: "Duas Colunas", empresa: "Inventada H", perfil: "duas-colunas", datas: [ha(1)] },
      ] : []),
    ];
  };
  const esperado = (saiuDaFila = false) => [
    `linkedin:perfil-saiu | Aba de casos | toque 1 | enviado | ${iso(ha(4))}`,
    `linkedin:perfil-entrou | Aba de casos | toque 1 | enviado | ${iso(ha(5))}`,
    `linkedin:ac%c3%aanto-inventado | Aba de casos | toque 1 | enviado | ${iso(ha(20))}`,
    `nome:sem empresa| | Aba de casos | toque 1 | enviado | ${iso(ha(6))}`,
    `linkedin:outra-cadencia | Segunda | toque 1 | enviado | ${iso(ha(7))}`,
    `linkedin:outra-cadencia | Aba de casos | toque 1 | enviado | ${iso(ha(8))}`,
    `linkedin:dois-toques | Aba de casos | toque 1 | enviado | ${iso(ha(9))}`,
    `linkedin:dois-toques | Aba de casos | toque 2 | enviado | ${iso(ha(3))}`,
    `linkedin:da-fila | Aba de casos | toque 1 | enviado | ${saiuDaFila ? "sem data" : iso(ha(2))}`,
  ];

  await copia(casos({}));
  await copia(casos({ saiu: true }));   // o perfil saiu da linha num dia em que a data estava certa
  // o envio que a fila do dia gravou, antes de a Central confirmar. Às 22h de Brasília já é o dia seguinte em UTC, e aqui quem
  // guarda a data é o próprio banco: o aviso sai da data com que o toque terminou o ensaio
  await dono`update banco_central.toques t set fonte = 'central_fila', enviado_em = t.enviado_em + interval '22 hours' from banco_central.inscricoes i where i.id = t.inscricao_id and i.chave_contato = 'linkedin:da-fila'`;
  igual((await avisos())[0], "ok", "antes da data errada, nenhum aviso");
  for (const dia of ["dia 3", "dia 4, a mesma planilha"]) {
    await copia(casos({ saiu: true, entrou: true, errada: true }));   // o perfil entrou no mesmo dia da data errada
    igual(await banco(), [...esperado(), "linkedin:nunca-teve | Aba de casos | toque 1 | enviado | sem data", `linkedin:duas-colunas | Aba de casos | toque 1 | enviado | ${iso(ha(1))}`],
      `${dia}: cada toque continua com a data que tinha`);
    igual(await avisos(), ["com_aviso",
      `B9 | data_que_nao_existe | ${iso(ha(4))}`, `C9 | data_que_nao_existe | ${iso(ha(5))}`, `D9 | data_que_nao_existe | ${iso(ha(20))}`, `E9 | data_que_nao_existe | ${iso(ha(6))}`,
      `F9 | data_que_nao_existe | ${iso(ha(7))}`, `H13 | data_que_nao_existe | ${iso(ha(3))}`, `I9 | data_que_nao_existe | ${iso(ha(2))}`,
      "J9 | enviado_sem_data", `K9 | data_que_nao_existe | ${iso(ha(1))}`], `${dia}: um aviso por célula, com a data que ficou, e nenhum de toque antigo alterado`);
  }
  // a célula da fila é limpa: a data errada não contou como confirmação da Central, e a repositorio_21 segue guardando o envio
  await copia(casos({ saiu: true, entrou: true, limpa: true }));
  igual((await banco()).slice(0, 9), esperado(!com21), "dia 5: o envio da fila continua com a data enquanto a Central não confirma");
  igual((await dono`select count(*)::int as n from banco_central.cargas`)[0].n - antes, 5, "uma carga por cópia: o ensaio não fica no banco");
  await dono.end();
});

// Os testes daqui para baixo usam abas com uma coluna por contato e um toque
type Coluna = { nome: string; data?: string; envio?: string; copy?: string; conexao?: string; resposta?: string };
const abaDe = (linhas: Coluna[]) => [["Teste"], ["Contato", ...linhas.map((l) => l.nome)], ["Empresa", ...linhas.map((l) => `Inventada ${l.nome}`)],
  ["LinkedIn", ...linhas.map((l) => `https://www.linkedin.com/in/${l.nome.toLowerCase().replaceAll(" ", "-")}`)], ["Conexão em", ...linhas.map((l) => l.conexao ?? "")],
  ["Toque 1", ...linhas.map(() => "Mensagem")], ["Copy", ...linhas.map((l) => l.copy ?? "Olá")], ["Envio", ...linhas.map((l) => l.envio ?? (l.data ? "Enviado" : ""))],
  ["Data de envio", ...linhas.map((l) => l.data ?? "")], ["Resposta", ...linhas.map((l) => (l.resposta ? "Oi" : ""))], ["Data da resposta", ...linhas.map((l) => l.resposta ?? "")]];
const enviar = async (corpo: unknown) => {
  const r = await atende(new Request("http://ensaio.invalid", { method: "POST", headers: { "x-rotina-token": TOKEN }, body: JSON.stringify(corpo) }));
  return [r.status, (await r.json()).erro ?? "gravou"];
};
const semRegistro = async <T>(f: () => Promise<T>): Promise<T> => {
  const [log, erro] = [console.log, console.error];
  console.log = console.error = () => {};
  try { return await f(); } finally { [console.log, console.error] = [log, erro]; }
};
const ligarChave = (dono: ReturnType<typeof postgres>) =>
  dono`insert into banco_central.chaves_rotina (nome, token_sha256, ativa) values ('teste_copia_ponta', encode(sha256(${TOKEN}::text::bytea), 'hex'), true) on conflict (nome) do nothing`;
const toquesDe = async (dono: ReturnType<typeof postgres>, codigo: string) => (await dono`
  select concat_ws(' | ', i.chave_contato, t.envio, coalesce(to_char(t.enviado_em at time zone 'America/Sao_Paulo', 'YYYY-MM-DD HH24:MI'), 'sem data')) as linha
    from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id join banco_central.cadencias c on c.id = i.cadencia_id
    join banco_central.estrategias e on e.id = c.estrategia_id where e.codigo = ${codigo} order by i.id`).map((x: { linha: string }) => x.linha);
const ultimaCarga = async (dono: ReturnType<typeof postgres>) => {
  const [x] = await dono`select situacao, avisos from banco_central.v_copia_diaria_ultima`;
  return [x.situacao, ...x.avisos.map((a: Record<string, string>) => [a.ref, a.tipo, a.campo, a.enviado_em].filter(Boolean).join(" | ")).sort()];
};

Deno.test({ name: "uma célula errada, de qualquer tipo, não derruba o dia", sanitizeResources: false, sanitizeOps: false }, async () => {
  const dono = postgres(url, { max: 1, onnotice: () => {} });
  await ligarChave(dono);
  const ABA_ERROS = "Aba de erros";
  const situacoes = async () => (await dono`
    select nome || ': ' || situacao as s from banco_central.estrategias where codigo in ('com_pausa', 'com_andamento', 'criada_agora', 'duas_linhas') order by id`).map((x: { s: string }) => x.s);
  const copia = (estrategias: string[][], linhas: Coluna[]) => semRegistro(() => enviar({ grids: { "Estratégias": [["Estratégias"], ["Estratégia"], ...estrategias], [ABA_ERROS]: abaDe(linhas) } }));

  igual(await copia([["Com Pausa", "Em pausa"], ["Com Andamento", "Em andamento", "", "", "", "", "", ha(30)], ["Duas Linhas", "Em andamento"], ["Duas Linhas", "Encerrada"]],
    [{ nome: "De Noite", data: ha(3) }, { nome: "Outro Formato", data: ha(4), conexao: ha(9), resposta: ha(2) }, { nome: "Certa Ao Lado", data: ha(20) }, { nome: "Certa Ao Lado", data: ha(20) },
      { nome: "Duas Erradas", data: ha(21) }, { nome: "Duas Erradas", data: ha(21) }, { nome: "Texto Sujo", data: ha(1) },
      { nome: "Certa Antes", data: ha(22) }, { nome: "Certa Antes", data: ha(22) }, { nome: "Nao Vale", data: ha(6) },
      { nome: "Prevista", data: ha(-3), envio: "" }, { nome: "Virou Envio", data: ha(-3), envio: "" }, { nome: "Virou Previsao", data: ha(2) },
      { nome: "Sem Texto", data: ha(-3), envio: "", copy: "" }]), [200, "gravou"], "dia 1");
  // às 22h de Brasília já é o dia seguinte em UTC
  await dono`update banco_central.toques t set enviado_em = t.enviado_em + interval '22 hours' from banco_central.inscricoes i where i.id = t.inscricao_id and i.chave_contato = 'linkedin:de-noite'`;
  const noBanco = [`linkedin:de-noite | enviado | ${iso(ha(3))} 22:00`, `linkedin:outro-formato | enviado | ${iso(ha(4))} 00:00`, `linkedin:certa-ao-lado | enviado | ${iso(ha(20))} 00:00`,
    `linkedin:duas-erradas | enviado | ${iso(ha(21))} 00:00`, `linkedin:texto-sujo | enviado | ${iso(ha(1))} 00:00`, `linkedin:certa-antes | enviado | ${iso(ha(22))} 00:00`];
  igual([await toquesDe(dono, "aba_de_erros"), await ultimaCarga(dono)], [[...noBanco, `linkedin:nao-vale | enviado | ${iso(ha(6))} 00:00`, `linkedin:prevista | planejado | ${iso(ha(-3))} 00:00`,
    `linkedin:virou-envio | planejado | ${iso(ha(-3))} 00:00`, `linkedin:virou-previsao | enviado | ${iso(ha(2))} 00:00`, `linkedin:sem-texto | planejado | ${iso(ha(-3))} 00:00`], ["ok"]], "dia 1, o banco");

  for (const dia of ["dia 2", "dia 3, a mesma planilha"]) {
    igual(await copia([["Com Pausa", ""], ["Com Andamento", "em pausa", "", "", "", "", "", "a combinar"], ["Criada Agora", ""], ["Duas Linhas", "Em andamento"], ["Duas Linhas", "Encerado"]],
      [{ nome: "De Noite", data: ERRADA }, { nome: "Outro Formato", data: "1/2/2026", conexao: "1/2/2026", resposta: "1/2/2026" }, { nome: "Certa Ao Lado", data: ERRADA }, { nome: "Certa Ao Lado", data: ha(20) },
        { nome: "Duas Erradas", data: ERRADA }, { nome: "Duas Erradas", data: "ontem" }, { nome: "Texto Sujo", data: ha(1), copy: "Ol\u0000á\ud83d, tudo \ud83d\ude00\ude00" },
        { nome: "Certa Antes", data: ha(22) }, { nome: "Certa Antes", data: ERRADA }, { nome: "Nao Vale", data: ERRADA }, { nome: "Nao Vale", envio: "Não enviado" }, { nome: "Resto Do Dia", data: ha(0) },
        { nome: "Prevista", data: "5/1/2027", envio: "" }, { nome: "Virou Envio", data: ERRADA }, { nome: "Virou Previsao", data: ERRADA, envio: "" },
        { nome: "Sem Texto", data: ERRADA, envio: "", copy: "" }]),
      [200, "gravou"], `${dia}: a cópia grava`);
    igual(await situacoes(), ["Com Pausa: em_pausa", "Com Andamento: em_andamento", "Duas Linhas: encerrada"], `${dia}: a situação que não está na lista não muda nada, e a estratégia nova fica de fora`);
    igual(await toquesDe(dono, "aba_de_erros"), [...noBanco, "linkedin:nao-vale | nao_enviado | sem data", `linkedin:prevista | planejado | ${iso(ha(-3))} 00:00`,
      "linkedin:virou-envio | enviado | sem data", "linkedin:virou-previsao | planejado | sem data", `linkedin:sem-texto | planejado | ${iso(ha(-3))} 00:00`, `linkedin:resto-do-dia | enviado | ${iso(ha(0))} 00:00`], `${dia}: as datas de envio ficam, feitas e previstas, e o resto do dia entra`);
    igual(await ultimaCarga(dono), ["com_aviso", `${ABA_ERROS}!B9 | data_que_nao_existe | envio | ${iso(ha(3))}`, `${ABA_ERROS}!C11 | data_em_outro_formato | resposta`,
      `${ABA_ERROS}!C5 | data_em_outro_formato | conexao`, `${ABA_ERROS}!C9 | data_em_outro_formato | envio | ${iso(ha(4))}`, `${ABA_ERROS}!D9 | data_que_nao_existe | envio | ${iso(ha(20))}`,
      `${ABA_ERROS}!F9 | data_que_nao_existe | envio | ${iso(ha(21))}`, `${ABA_ERROS}!G9 | data_em_outro_formato | envio | ${iso(ha(21))}`,
      `${ABA_ERROS}!J9 | data_que_nao_existe | envio | ${iso(ha(22))}`, `${ABA_ERROS}!K9 | data_que_nao_existe | envio`,
      `${ABA_ERROS}!N9 | data_em_outro_formato | envio | ${iso(ha(-3))}`, `${ABA_ERROS}!O9 | enviado_sem_data | envio`, `${ABA_ERROS}!P9 | data_que_nao_existe | envio`,
      `${ABA_ERROS}!Q9 | data_que_nao_existe | envio`,   // sem texto nem data, o toque não vai na carga, e o banco fica com o que tinha
      ...["B3", "B4", "B5", "B7"].map((ref) => `Estratégias!${ref} | situacao_nao_reconhecida | situacao`), "Estratégias!H4 | data_em_outro_formato | inicio"],
    `${dia}: um aviso por célula, com o dia de Brasília, e nenhum de toque antigo alterado`);
  }
  // a "Nao Vale" fica fora: as duas colunas dela discordam do envio, e a carga grava uma e depois a outra
  igual((await dono`select a.depois ->> 'fonte_ref' as ref from banco_central.auditoria a join banco_central.toques t on t.id = (a.depois ->> 'id')::bigint
    join banco_central.inscricoes i on i.id = t.inscricao_id where a.tabela = 'toques' and a.carga_id = (select max(id) from banco_central.cargas) and i.chave_contato <> 'linkedin:nao-vale'`)
    .map((x: { ref: string }) => x.ref), [], "dia 3: nenhum toque regravado");
  igual((await dono`select t.texto from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id where i.chave_contato = 'linkedin:texto-sujo'`)[0].texto, "Olá, tudo \ud83d\ude00",
    "o caractere nulo e o meio emoji saem, e o resto do texto fica");

  // as abas de fila: a de seleção grava a observação, e a de cadência (aqui desligada) confere a linha
  const [{ aba: selecao }] = await dono`select aba from banco_central.abas_fila where tipo = 'selecao' order by aba limit 1`;
  await dono`insert into banco_central.abas_fila (aba, tipo, cadencia_id, passos, ligada)
    select 'Fila | Teste de erros', 'cadencia', c.id, '[{"rotulo": "Convite", "toque_n": 0}]'::jsonb, false
      from banco_central.cadencias c join banco_central.estrategias e on e.id = c.estrategia_id where e.codigo = 'aba_de_erros'`;
  const [{ id }] = await dono`select id from banco_central.pessoas where chave = 'linkedin:texto-sujo'`;
  igual(await semRegistro(() => enviar({ filas: {
    [selecao]: [{ id: String(id), campos: { "Observação do time": "Obs\u0000ervação \ud83dlimpa" } }],
    "Fila | Teste de erros": [{ id: "", campos: { "LinkedIn": "https://www.linkedin.com/in/texto-sujo", "Fulana: andamento": "a fazer", "Fulana: data do 1º toque": "", "Fulana: observação": "Nota \ud83d\u0000" } }],
  } })), [200, "gravou"], "as abas de fila, com os mesmos caracteres");
  igual((await dono`select observacao_time as o from banco_central.selecao_campanha where pessoa_id = ${id}`).map((x: { o: string }) => x.o), ["Observação limpa"], "aba de seleção: a observação entra limpa");
  await dono.end();
});

// A cadência nasce com a situação da estratégia, e a carga não a muda depois. Por isso a estratégia nova só entra com a situação certa
Deno.test({ name: "estratégia nova com a situação errada: fica de fora até a correção, e então entra inteira, na Fila", sanitizeResources: false, sanitizeOps: false }, async () => {
  const dono = postgres(url, { max: 1, onnotice: () => {} });
  await ligarChave(dono);
  const MEMBRO = "00000000-0000-4000-8000-0000000c0227";
  await dono`insert into auth.users (id, email, email_confirmed_at) values (${MEMBRO}, 'copia.ponta@motim.cc', now()) on conflict do nothing`;
  await dono`insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
    values (gen_random_uuid(), ${MEMBRO}, 'google', ${MEMBRO}, '{"email":"copia.ponta@motim.cc","email_verified":true,"custom_claims":{"hd":"motim.cc"}}', now()) on conflict do nothing`;
  // a Fila só mostra quem está em trabalho, e isso vem da linha Andamento, antes dos toques
  const emTrabalho = (nome: string) => abaDe([{ nome, data: ha(20) }]).flatMap((linha) => (linha[0] === "Toque 1" ? [["Andamento", "Em trabalho"], linha] : [linha]));
  const copia = (situacao: string) => semRegistro(() => enviar({ grids: { "Estratégias": [["Estratégias"], ["Estratégia"], ["Aba da nova", situacao], ["Aba vizinha", "Em andamento"]],
    "Aba da nova": emTrabalho("Pessoa Nova"), "Aba vizinha": emTrabalho("Pessoa Vizinha") } }));
  // a estratégia, a cadência e a Fila de quem abre o Cockpit
  const banco = async () => [
    ...(await dono`select concat_ws(' | ', e.codigo, e.situacao, c.situacao) as s from banco_central.estrategias e left join banco_central.cadencias c on c.estrategia_id = e.id
      where e.codigo in ('aba_da_nova', 'aba_vizinha') order by 1`).map((x: { s: string }) => x.s),
    ...await dono.begin(async (tx: ReturnType<typeof postgres>) => {
      await tx`select set_config('request.jwt.claims', ${JSON.stringify({ sub: MEMBRO })}, true)`;
      await tx`set local role authenticated`;
      const [{ fila }] = await tx`select fila from cockpit.ler_fila_do_dia()`;
      return [...fila.vence_hoje, ...fila.atrasadas].filter((x) => ["aba_da_nova", "aba_vizinha"].includes(x.estrategia)).map((x) => `na Fila: ${x.nome}`).sort();
    }),
  ];
  const divergencias = async () => (await dono`select divergencias as n from banco_central.v_copia_diaria_ultima`)[0].n;
  const VIZINHA = ["aba_vizinha | em_andamento | em_andamento", "na Fila: Pessoa Vizinha"];
  for (const [dia, situacao] of [["dia 1", ""], ["dia 2", "em andamento"]]) {
    igual(await copia(situacao), [200, "gravou"], `${dia}: a cópia grava`);
    igual(await banco(), VIZINHA, `${dia}: a estratégia nova fica de fora, e a vizinha entra`);
    igual([await ultimaCarga(dono), await divergencias()], [["com_divergencia", "Estratégias!B3 | situacao_nao_reconhecida | situacao"], 1], `${dia}: o aviso da célula, e a aba sem estratégia como divergência`);
  }
  igual(await copia("Em andamento"), [200, "gravou"], "dia 3, a célula corrigida");
  igual(await banco(), ["aba_da_nova | em_andamento | em_andamento", VIZINHA[0], "na Fila: Pessoa Nova", VIZINHA[1]], "dia 3: a estratégia e a cadência entram em andamento, e a pessoa está na Fila");
  igual([await ultimaCarga(dono), await divergencias()], [["ok"], 0], "dia 3: nenhum aviso e nenhuma divergência");
  await dono.end();
});

Deno.test({ name: "duas cópias ao mesmo tempo: a segunda espera, e vale a planilha corrigida", sanitizeResources: false, sanitizeOps: false }, async () => {
  const dono = postgres(url, { max: 1, onnotice: () => {} });
  await ligarChave(dono);
  const copia = (linhas: Coluna[]) => enviar({ grids: { "Aba de corrida": abaDe(linhas) } });
  await semRegistro(() => copia([{ nome: "Ja Estava", data: ha(5) }]));
  // cada toque gravado demora um pouco, para a segunda cópia chegar no meio do ensaio da primeira
  await dono.unsafe(`create function banco_central.zz_devagar() returns trigger language plpgsql as $$ begin perform pg_sleep(0.4); return null; end $$;
    create trigger zzz_devagar after insert or update on banco_central.toques for each row execute function banco_central.zz_devagar()`);
  try {
    const respostas = await semRegistro(async () => {
      const primeira = copia([{ nome: "Ja Estava", data: ERRADA }, { nome: "Chegou Hoje", data: ERRADA }]);
      for (let i = 0; ; i++) {
        const [{ n }] = await dono`select count(*)::int as n from pg_stat_activity where datname = current_database() and application_name = 'copia-central' and state = 'active' and query like '%carga_central_diaria%'`;
        if (n) break;
        if (i > 200) throw new Error("a primeira cópia não começou");
        await new Promise((r) => setTimeout(r, 25));
      }
      return await Promise.all([primeira, copia([{ nome: "Ja Estava", data: ha(5) }, { nome: "Chegou Hoje", data: ha(1) }])]);
    });
    igual(respostas, [[200, "gravou"], [200, "gravou"]], "as duas cópias");
  } finally {
    await dono.unsafe("drop trigger zzz_devagar on banco_central.toques; drop function banco_central.zz_devagar()");
  }
  igual([await toquesDe(dono, "aba_de_corrida"), await ultimaCarga(dono)],
    [[`linkedin:ja-estava | enviado | ${iso(ha(5))} 00:00`, `linkedin:chegou-hoje | enviado | ${iso(ha(1))} 00:00`], ["ok"]], "no fim, o banco e a última carga são os da planilha corrigida");
  await dono.end();
});
