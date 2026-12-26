// Leitor da planilha Central de Controle para o banco central (schema banco_central).
// Recebe as abas já lidas (nome da aba -> matriz de células como texto, como sai do
// getDisplayValues do Apps Script) e monta o payload que a função SQL grava.
// Função pura, sem dependências: roda no Deno (Edge Function) e no Node (teste de paridade).
// Reproduz o leitor em Python das duas primeiras cargas (monta_payload.py); onde o Python
// pararia com erro (estratégia sem mapa, aba de cadência fora da lista), aqui há regra explícita.

export type Grids = Record<string, string[][]>;

type Json = string | number | boolean | null | Json[] | { [k: string]: Json };

// ---------------------------------------------------------------------------
// Utilitários que imitam o comportamento do Python
// ---------------------------------------------------------------------------

// str.strip() do Python: o conjunto de espaços é diferente do trim() do JS
// (o Python tira \x1c-\x1f e \x85 e não tira ﻿).
const ESPACO = "[\\t\\n\\x0b\\x0c\\r\\x1c-\\x1f \\x85\\xa0\\u1680\\u2000-\\u200a\\u2028\\u2029\\u202f\\u205f\\u3000]";
const RE_STRIP = new RegExp(`^${ESPACO}+|${ESPACO}+$`, "g");
function strip(s: unknown): string {
  return String(s ?? "").replace(RE_STRIP, "");
}

// Célula que a cópia não consegue usar: vira aviso na carga, e o resto do dia entra (MOT-580). O aviso não leva nome de
// ninguém. A data que não existe no calendário (31/11, 29/02 fora de ano bissexto) e a escrita em outro formato entram
// como vazias. A situação que não está na lista fica por preencher: quem chama põe a que o banco tem, ou tira a linha.
export type AvisoDeCelula = { tipo: string; estrategia?: string; ref: string; campo: "situacao" | "inicio" | "envio" | "resposta" | "conexao"; enviado_em?: string };
// O toque que ficou sem a data de envio, feita ou prevista: sem ela, a pessoa contaria como nunca abordada, ou sairia da Fila.
export type EnvioSemData = { aviso: AvisoDeCelula; toque: { ref: string; envio: string; enviado_em: string | null } };
export type Celulas = { avisos: AvisoDeCelula[]; envios: EnvioSemData[]; semSituacao: Array<Record<string, Json>> };
export const semCelulas = (): Celulas => ({ avisos: [], envios: [], semSituacao: [] });

function existe(dia: number, mes: number, ano: number): boolean {
  const bissexto = ano % 4 === 0 && (ano % 100 !== 0 || ano % 400 === 0);
  const dias = [31, bissexto ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][mes - 1] ?? 0;
  return ano >= 1 && dia >= 1 && dia <= dias;   // o Postgres também não tem o ano 0
}

// Data: dd/mm/aaaa ou número de série do Sheets com 5 dígitos (dias desde 30/12/1899, sempre uma data que existe).
// Qualquer outro texto não é lido como data, nem quando parece uma: "1/2/2026" pode ser 1º de fevereiro ou 2 de janeiro.
function dt(s: unknown, avisa: (tipo: string) => void): string | null {
  const v = strip(s);
  if (!v) return null;
  let m = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(v);
  if (m) {
    if (existe(Number(m[1]), Number(m[2]), Number(m[3]))) return `${m[3]}-${m[2]}-${m[1]}`;
    avisa("data_que_nao_existe");
    return null;
  }
  m = /^\d{5}$/.exec(v);
  if (m) {
    const base = Date.UTC(1899, 11, 30);
    const d = new Date(base + Number(v) * 86400000);
    const a = String(d.getUTCFullYear()).padStart(4, "0");
    const mm = String(d.getUTCMonth() + 1).padStart(2, "0");
    const dd = String(d.getUTCDate()).padStart(2, "0");
    return `${a}-${mm}-${dd}`;
  }
  avisa("data_em_outro_formato");
  return null;
}

// Letra da coluna (0 -> A, 26 -> AA).
function colL(j: number): string {
  let s = "";
  let n = j + 1;
  while (n) {
    const r = (n - 1) % 26;
    n = Math.floor((n - 1) / 26);
    s = String.fromCharCode(65 + r) + s;
  }
  return s;
}

// Código a partir de um nome: minúsculas, sem acento, só [a-z0-9_].
export function slug(nome: string): string {
  const s = strip(nome)
    .normalize("NFD")
    .replace(/\p{M}+/gu, "")
    .toLowerCase()
    .replace(/[^a-z0-9_]+/g, "_")
    .replace(/^_+|_+$/g, "");
  return s || "sem_nome";
}

// Primeiros n caracteres por ponto de código, como a fatia do Python.
function primeiros(s: string, n: number): string {
  return Array.from(s).slice(0, n).join("");
}

// ---------------------------------------------------------------------------
// Mapas
// ---------------------------------------------------------------------------

const SIT: Record<string, string> = {
  "Em andamento": "em_andamento",
  "Em pausa": "em_pausa",
  "Planejada": "planejada",
  "Encerrado": "encerrada",
  "Encerrada": "encerrada",
};

// Linha da aba Estratégias (por prefixo do nome) -> código, aba da cadência e lista.
const EST_MAP: Array<[string, string, string, string | null]> = [
  ["[APAS] -  Alimentos", "apas_alimentos", "APAS Alimentos", null],
  ["[APAS] -Tech", "apas_tech", "APAS Tech", null],
  ["[Superminas]", "superminas", "Superminas", null],
  ["[RH]", "rh_recrutamento_selecao", "Rec e Sel - Copies", null],
  ["[Sinais]", "sinais_novas_liderancas_marketing", "Sinais CMO - Copies", null],
  ["[SOV] - BaaS", "sov_baas_pagamentos", "SoV - BaaS e pagamentos", null],
  ["[USP]", "usp_piloto", "USP", "piloto_usp"],
  ["[NotCo] \u2014 Lista", "notco_copies_1", "NotCo - Copies 1", null],
  ["[NotCo] \u2014 Complementar", "notco_copies_2", "NotCo - Copies 2", null],
  ["[SOV] - Dados e IA", "sov_dados_ia", "Dados e IA", null],
  ["[Consultorias TI]", "consultorias_ti", "Consultorias TI", null],
];

// Aba de cadência -> estratégia, cadência das inscrições e aba principal da estratégia.
// Uma aba secundária (Fora da cadência) soma as inscrições na entrada da estratégia,
// com a própria cadência, sem mudar a cadência padrão da estratégia.
type MapaAba = { estrategia: string; cadencia: string; principal: string; padrao: string };
const ABA_MAP: Record<string, MapaAba> = {
  "USP": { estrategia: "usp_piloto", cadencia: "Piloto Direito USP", principal: "USP", padrao: "Piloto Direito USP" },
  "Dados e IA": { estrategia: "sov_dados_ia", cadencia: "[SOV] Dados e IA", principal: "Dados e IA", padrao: "[SOV] Dados e IA" },
  "SoV - BaaS e pagamentos": {
    estrategia: "sov_baas_pagamentos", cadencia: "[SOV] BaaS e pagamentos",
    principal: "SoV - BaaS e pagamentos", padrao: "[SOV] BaaS e pagamentos",
  },
  "NotCo - Copies 1": { estrategia: "notco_copies_1", cadencia: "Copies 1", principal: "NotCo - Copies 1", padrao: "Copies 1" },
  "NotCo - Copies 2": { estrategia: "notco_copies_2", cadencia: "Copies 2", principal: "NotCo - Copies 2", padrao: "Copies 2" },
  "APAS Alimentos": { estrategia: "apas_alimentos", cadencia: "APAS Alimentos", principal: "APAS Alimentos", padrao: "APAS Alimentos" },
  "APAS Tech": { estrategia: "apas_tech", cadencia: "APAS Tech", principal: "APAS Tech", padrao: "APAS Tech" },
  "Superminas": { estrategia: "superminas", cadencia: "Superminas", principal: "Superminas", padrao: "Superminas" },
  "Consultorias TI": { estrategia: "consultorias_ti", cadencia: "Consultorias TI", principal: "Consultorias TI", padrao: "Consultorias TI" },
  "Rec e Sel - Copies": {
    estrategia: "rh_recrutamento_selecao", cadencia: "Recrutamento e Seleção",
    principal: "Rec e Sel - Copies", padrao: "Recrutamento e Seleção",
  },
  "Sinais CMO - Copies": {
    estrategia: "sinais_novas_liderancas_marketing", cadencia: "Novas lideranças de marketing",
    principal: "Sinais CMO - Copies", padrao: "Novas lideranças de marketing",
  },
  "Fora da cadência": { estrategia: "apas_alimentos", cadencia: "Fora da cadência", principal: "APAS Alimentos", padrao: "APAS Alimentos" },
};

// Abas de outra frente, fora da cópia.
function abaIgnorada(nome: string): boolean {
  return nome === "Copies por pessoa" || nome === "USP novembro - cadencia" || nome.startsWith("SEQ");
}

const APROV: Record<string, string> = {
  "aprovado": "aprovado",
  "aguardando": "aguardando",
  "aguardando aprovação": "aguardando",
  "em elaboração": "em_elaboracao",
  "ajustar": "ajustar",
  "cortar": "cortar",
  "suspenso": "suspenso",
};
const ENVIO: Record<string, string> = { "enviado": "enviado", "não enviado": "nao_enviado", "suspenso": "suspenso" };

function interesse(analise: string | null): string | null {
  const a = (analise || "").toLowerCase();
  if (a.startsWith("indicou") || primeiros(a, 40).includes("indicou")) return "indicou";
  if (a.startsWith("sem interesse")) return "nao";
  const positivos = [
    "reunião confirmada", "aceitou", "interesse explícito", "pediu opções",
    "disponível", "abriu espaço", "pediu portfólio",
  ];
  if (positivos.some((k) => a.startsWith(k))) return "interessado";
  return null;
}

// ---------------------------------------------------------------------------
// Aba Estratégias
// ---------------------------------------------------------------------------

// Chave do ref para a coluna D (atividade do responsável): vem do cabeçalho da coluna
// (o texto depois do último travessão, que é o nome do responsável), para manter as chaves das cargas anteriores.
function chaveAtividadeD(cabecalho: string): string {
  const partes = strip(cabecalho).split("\u2014");
  const fim = partes.length > 1 ? strip(partes[partes.length - 1]) : "";
  return fim ? "atividade_" + slug(fim) : "atividade_responsavel";
}

function lerEstrategias(rows: string[][], celulas: Celulas): Array<Record<string, Json>> {
  const est: Array<Record<string, Json>> = [];
  const chaveD = chaveAtividadeD((rows[1] || [])[3] ?? "");
  for (const [i, linha] of rows.slice(2).entries()) {
    if (!linha || linha.length === 0) continue;
    const r: string[] = linha.map((x) => String(x ?? ""));
    if (r[0] === "TOTAL" || !strip(r[0])) continue;
    for (let k = 0; k < 20; k++) if (r[k] === undefined) r[k] = "";
    const m = EST_MAP.find((x) => r[0].startsWith(x[0]));
    const nome = strip(r[0]);
    const cod = m ? m[1] : slug(nome);
    const aba = m ? m[2] : null;
    const lista = m ? m[3] : null;
    const situacao = SIT[strip(r[1])] ?? null;
    const usa = strip(r[5]);
    const linhaLida: Record<string, Json> = {
      codigo: cod,
      nome,
      situacao,
      aba_central: aba,
      lista,
      inicio: dt(r[7], (tipo) => celulas.avisos.push({ tipo, estrategia: cod, ref: `Estratégias!H${i + 3}`, campo: "inicio" })),
      usa_hs: usa === "Sim" ? true : usa === "Não" ? false : null,
      link_hs: strip(r[6]) || null,
      ref: {
        empresas: r[8], contatos: r[9], touches_previstos: r[10], touches_realizados: r[11],
        responderam: r[12], pct_resposta: r[13], emails: r[14], pct_email: r[15],
        suporte: r[2], [chaveD]: r[3], atividade_ceo: r[4],
      },
    };
    est.push(linhaLida);
    if (situacao === null) {
      // sem o código da estratégia: na linha fora do mapa, ele é o próprio nome dela
      celulas.avisos.push({ tipo: "situacao_nao_reconhecida", ref: `Estratégias!B${i + 3}`, campo: "situacao" });
      celulas.semSituacao.push(linhaLida);
    }
  }
  return est;
}

// ---------------------------------------------------------------------------
// Aba de cadência
// ---------------------------------------------------------------------------

export function ehAbaDeCadencia(rows: string[][]): boolean {
  if (!rows || rows.length < 2 || !rows[1] || rows[1].length === 0) return false;
  if (!String(rows[1][0] ?? "").startsWith("Contato")) return false;
  return rows.some((r) => r && r.length > 0 && String(r[0] ?? "").startsWith("Toque"));
}

type Entrada = { estrategia: string; cadencia_padrao: string; copies: Json[]; inscricoes: Json[] };

function lerAba(nome: string, rows: string[][], estCod: string, cadPadrao: string, celulas: Celulas): Entrada {
  const W = rows.reduce((mx, r) => Math.max(mx, r ? r.length : 0), 0);
  // c(i, j): célula sem espaços nas pontas; linha nula ou fora da matriz dá vazio.
  const c = (i: number | null, j: number): string => {
    if (i === null || i < 0 || i >= rows.length) return "";
    const r = rows[i] || [];
    return j < r.length ? strip(r[j]) : "";
  };
  const primeiro = (r: string[] | undefined): string => (r && r.length > 0 ? String(r[0] ?? "") : "");

  // Rótulo da coluna A -> primeira linha (o teste de repetição usa o texto sem strip, como no Python).
  const lab = new Map<string, number>();
  rows.forEach((r, i) => {
    const p = primeiro(r);
    if (p && !lab.has(p)) lab.set(strip(p), i);
  });
  const L = (rotulo: string): number | null => (lab.has(rotulo) ? lab.get(rotulo)! : null);

  const blocks: number[] = [];
  rows.forEach((r, i) => {
    if (primeiro(r).startsWith("Toque")) blocks.push(i);
  });
  // Linha de um rótulo dentro do bloco do toque (até 9 linhas abaixo, sem passar do próximo toque).
  const bl = (b: number, rotulo: string): number | null => {
    for (let k = b + 1; k < Math.min(b + 10, rows.length); k++) {
      const p = primeiro(rows[k]);
      if (rows[k] && rows[k].length > 0 && strip(p) === rotulo) return k;
      if (rows[k] && rows[k].length > 0 && p.startsWith("Toque")) return null;
    }
    return null;
  };

  const copies: Json[] = [];
  const insc: Json[] = [];
  const seen = new Map<string, number>();
  for (let j = 1; j < W; j++) {
    const nomeCol = c(1, j);
    const emp = c(2, j);
    if (!nomeCol) continue;

    if (emp === "Uso geral") {
      // Coluna de modelo: vira copies da cadência.
      seen.set(nomeCol, (seen.get(nomeCol) || 0) + 1);
      let repetidas = 0;
      for (let jj = 1; jj < W; jj++) if (c(1, jj) === nomeCol) repetidas++;
      const n0 = seen.get(nomeCol)!;
      const variacao = nomeCol + (n0 > 1 || repetidas > 1 ? ` (${n0})` : "");
      blocks.forEach((b, idx) => {
        const ic = bl(b, "Copy");
        const t = ic ? c(ic, j) : "";
        if (!t) return;
        const a = c(bl(b, "Aprovação"), j).toLowerCase();
        copies.push({
          cadencia: cadPadrao,
          toque_n: idx + 1,
          variacao,
          nome_toque: c(b, j),
          canal: c(bl(b, "Canal"), j) || null,
          texto: t,
          aprovacao: APROV[a] ?? "pendente",
          ref: `${nome}!${colL(j)}${ic! + 1}`,
        });
      });
      continue;
    }

    // Coluna de contato: vira inscrição com os toques.
    const cad = L("Cadência") !== null ? c(L("Cadência"), j) : "";
    // a data da linha i desta coluna; a que não dá para ler vira aviso com a célula dela
    const data = (i: number | null, campo: AvisoDeCelula["campo"]): string | null =>
      dt(c(i, j), (tipo) => celulas.avisos.push({ tipo, estrategia: estCod, ref: `${nome}!${colL(j)}${i! + 1}`, campo }));
    const toques: Json[] = [];
    blocks.forEach((b, idx) => {
      const ic = bl(b, "Copy");
      const ie = bl(b, "Envio");
      const idt = bl(b, "Data de envio");
      const t = ic ? c(ic, j) : "";
      const e = ie ? c(ie, j).toLowerCase() : "";
      const antes = celulas.avisos.length;
      const d = data(idt, "envio");
      const envioInvalido = celulas.avisos[antes];
      if (!(t || e === "enviado" || e === "suspenso" || d)) return;
      const ir = bl(b, "Resposta");
      const resp = ir ? c(ir, j) : "";
      const iand = bl(b, "Análise da resposta");
      const an = iand ? c(iand, j) : "";
      const idr = bl(b, "Data da resposta");
      const dr = data(idr, "resposta");
      const toque = {
        toque_n: idx + 1,
        nome: c(b, j) || null,
        canal: c(bl(b, "Canal"), j) || null,
        texto: t || null,
        aprovacao: c(bl(b, "Aprovação"), j) || null,
        envio: ENVIO[e] ?? "planejado",
        enviado_em: d,
        ref: `${nome}!${colL(j)}${b + 1}`,
        resposta: resp ? { texto: resp, data: dr, analise: an || null, interesse: interesse(an) } : null,
      };
      toques.push(toque);
      if (envioInvalido) celulas.envios.push({ aviso: envioInvalido, toque });
    });
    const li = c(L("LinkedIn"), j);
    const m = /^https?:\/\/(?:[a-z]+\.)?linkedin\.com\/in\/([^/?#]+)/.exec(li || "");
    insc.push({
      cadencia: cad || cadPadrao,
      nome: nomeCol,
      empresa: emp || null,
      cargo: c(L("Cargo"), j) || null,
      linkedin_url: li || null,
      slug: m ? m[1] : null,
      andamento: c(L("Andamento"), j) || null,
      gerou_reuniao: c(L("Gerou reunião?"), j) || null,
      conexao_em: data(L("Conexão em"), "conexao"),
      conexao_linkedin: c(L("Conexão LinkedIn"), j) || null,
      ref: `${nome}!${colL(j)}`,
      toques,
    });
  }
  return { estrategia: estCod, cadencia_padrao: cadPadrao, copies, inscricoes: insc };
}

// ---------------------------------------------------------------------------
// Payload
// ---------------------------------------------------------------------------

export type Payload = {
  estrategias: Array<Record<string, Json>>;
  abas: Entrada[];
  abas_lidas: string[];
  fotos: Array<{ aba: string; linhas: number; conteudo: string[][] }>;
  lida_em?: string;
};

/**
 * Monta o payload da cópia diária.
 * grids: nome da aba -> matriz de células (texto).
 * hoje: data ou instante da leitura (opcional); quando vier, entra como lida_em.
 * celulas: recebe as células que não deu para usar (fora do payload: quem chama põe na carga do dia) e as estratégias que
 * ficaram sem situação, que quem chama tem de preencher ou tirar.
 */
export function montarPayload(grids: Grids, hoje?: string, celulas: Celulas = semCelulas()): Payload {
  const nomes = Object.keys(grids).filter((n) => !abaIgnorada(n));
  const usadas = new Set<string>();

  const estrategias = grids["Estratégias"] ? lerEstrategias(grids["Estratégias"], celulas) : [];
  if (grids["Estratégias"]) usadas.add("Estratégias");
  const codigos = new Set(estrategias.map((e) => String(e.codigo)));

  // Abas de cadência, com o mapa ou com a regra para aba nova.
  type Plano = { aba: string; mapa: MapaAba };
  const planos: Plano[] = [];
  for (const n of nomes) {
    if (n === "Estratégias") continue;
    const rows = grids[n];
    if (!Array.isArray(rows) || !ehAbaDeCadencia(rows)) continue;
    const mapa = ABA_MAP[n] ?? { estrategia: slug(n), cadencia: n, principal: n, padrao: n };
    planos.push({ aba: n, mapa });
  }
  // Abas principais primeiro (na ordem da planilha), depois as secundárias.
  const ordenados = [
    ...planos.filter((p) => p.aba === p.mapa.principal),
    ...planos.filter((p) => p.aba !== p.mapa.principal),
  ];

  const porEstrategia = new Map<string, Entrada>();
  const abas: Entrada[] = [];
  for (const p of ordenados) {
    const lida = lerAba(p.aba, grids[p.aba], p.mapa.estrategia, p.mapa.cadencia, celulas);
    usadas.add(p.aba);
    let ent = porEstrategia.get(p.mapa.estrategia);
    if (!ent) {
      ent = { estrategia: p.mapa.estrategia, cadencia_padrao: p.mapa.padrao, copies: [], inscricoes: [] };
      porEstrategia.set(p.mapa.estrategia, ent);
      abas.push(ent);
    }
    ent.copies.push(...lida.copies);
    ent.inscricoes.push(...lida.inscricoes);

    // Estratégia sem linha na aba Estratégias entra como planejada.
    if (!codigos.has(p.mapa.estrategia)) {
      codigos.add(p.mapa.estrategia);
      estrategias.push({
        codigo: p.mapa.estrategia,
        nome: `[${p.mapa.principal}]`,
        situacao: "planejada",
        aba_central: p.mapa.principal,
        lista: null,
        inicio: null,
        usa_hs: null,
        link_hs: null,
        ref: { observacao: "aba sem linha na aba Estratégias" },
      });
    }
  }

  const abasLidas = nomes.filter((n) => usadas.has(n));
  const fotos = abasLidas.map((n) => ({ aba: n, linhas: grids[n].length, conteudo: grids[n] }));
  const payload: Payload = { estrategias, abas, abas_lidas: abasLidas, fotos };
  if (hoje) payload.lida_em = hoje;
  return payload;
}
