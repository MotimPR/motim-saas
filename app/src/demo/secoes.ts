// DADOS DE DEMONSTRAÇÃO DAS SEÇÕES 2 A 7, INVENTADOS. A marca é fictícia (Marca Exemplo), os concorrentes, as
// perguntas, os sites e as respostas também; os números saem de um sorteio com semente fixa. Os textos da página
// (textos_secoes.json) saíram do Python (painel_leitura.textos_das_secoes, MOT-420) para essa marca fictícia, com os
// dados da demonstração do repositório: nada ali vem de rodada real. Só o modo de demonstração e os testes usam isto.
import { LEITURA_DEMO } from "./dados";
import textosSecoes from "./textos_secoes.json";
// O bloco do relatório para o cliente (MOT-429), saído do Python para a mesma marca fictícia e concorrentes fictícios
// (tests/test_geo_painel_relatorio_do_app.py). Os números dele são os da demonstração do repositório, não os de cima.
import relatorioDemo from "./relatorio.json";
import type { Filtro, Janela, SecaoLida } from "../painel/tipos";
import type {
  BlocoConcorrentes,
  DadosSecoes,
  LeituraCompleta,
  LeituraDoRecorte,
  LinhaDominio,
  MateriaCadastrada,
  Pergunta,
  SerieDaIa,
  TextosSecoes,
  UnidadeSecoes,
} from "../painel/tipos_secoes";

const MOTORES = LEITURA_DEMO.motores;
const JANELAS: Janela[] = ["ultima", "4sem", "tudo"];
const FILTROS: Filtro[] = ["sem_marca", "com_marca", "todas"];
const MARCA = LEITURA_DEMO.marca.nome;
const CONCORRENTES = ["Concorrente Alfa", "Concorrente Beta", "Concorrente Gama", "Concorrente Delta", "Concorrente Épsilon"];
const MEDIA_MOVEL = 5;

// Sorteio com semente fixa (congruencial), para a demonstração e os testes verem sempre os mesmos números.
let semente = 2026;
function sorteio(): number {
  semente = (semente * 1103515245 + 12345) % 2147483648;
  return semente / 2147483648;
}
function inteiro(max: number): number {
  return Math.floor(sorteio() * (max + 1));
}

// 40 dias úteis até 11/12/2026, o último dia da demonstração da seção 1.
function diasUteis(): string[] {
  const dias: string[] = [];
  const d = new Date(Date.UTC(2026, 11, 11));
  while (dias.length < 40) {
    const s = d.getUTCDay();
    if (s !== 0 && s !== 6) dias.unshift(d.toISOString().slice(0, 10));
    d.setUTCDate(d.getUTCDate() - 1);
  }
  return dias;
}
const DIAS = diasUteis();
const JANELA_DIAS: Record<Janela, string[]> = { ultima: DIAS.slice(-1), "4sem": DIAS.slice(-20), tudo: DIAS };
const TAXA: Record<string, number> = { chatgpt: 0.18, claude: 0.11, gemini: 0.07, perplexity: 0.24 };
const AJUSTE: Record<Filtro, number> = { sem_marca: 1, com_marca: 3, todas: 2 };
const DIA_TROCA = DIAS[20]!;

function arred4(v: number): number {
  return Math.round(v * 10000) / 10000;
}
function iv(x: number, n: number) {
  const est = n ? x / n : null;
  const m = n ? Math.min(0.3, 1.2 / Math.sqrt(n)) * Math.max(0.2, Math.sqrt(est ?? 0)) : 0;
  return {
    est: est === null ? null : arred4(est),
    baixo: est === null ? null : arred4(Math.max(0, est - m)),
    alto: est === null ? null : arred4(Math.min(1, est + m)),
    n,
    x,
  };
}

// ---------------------------------------------------------------- 2. evolução
function serie(motor: string, filtro: Filtro): SerieDaIa {
  const metricas = ["mencionada", "nas_fontes", "citada", "link_pr"];
  const pontos = DIAS.map((dia, i) => {
    const n = i === 12 ? 0 : 20 + inteiro(5);
    const p: SerieDaIa["pontos"][number] = { dia, n, recusadas: i % 9 === 4 ? 1 : 0 };
    metricas.forEach((m, k) => {
      if (motor === "gemini" && m === "link_pr") return;
      const taxa = Math.min(0.9, TAXA[motor]! * AJUSTE[filtro] * (1 - k * 0.25) * (1 + (i - 20) / 80));
      const x = Math.round(n * taxa * (0.7 + sorteio() * 0.6));
      const c = iv(Math.min(x, n), n);
      p[m] = n ? [Math.min(x, n), c.est, c.baixo, c.alto] : [0, null, null, null];
    });
    return p;
  });
  const medias: SerieDaIa["medias"] = {};
  for (const m of metricas) {
    if (motor === "gemini" && m === "link_pr") continue;
    medias[m] = DIAS.map((dia, i) => {
      // A média recomeça na troca de modelo do ChatGPT.
      const inicio = motor === "chatgpt" && dia >= DIA_TROCA ? DIAS.indexOf(DIA_TROCA) : 0;
      if (i - inicio < MEDIA_MOVEL - 1) return null;
      let x = 0;
      let n = 0;
      for (let j = i - MEDIA_MOVEL + 1; j <= i; j++) {
        const v = pontos[j]![m] as number[];
        x += v[0]!;
        n += pontos[j]!.n;
      }
      const c = iv(x, n);
      return [c.est ?? 0, c.baixo ?? 0, c.alto ?? 0, x, n];
    });
  }
  return { pontos, medias, falta_media: MEDIA_MOVEL - 1 };
}

// ---------------------------------------------------------------- 3. perguntas
const PERGUNTAS_TEXTO = [
  "Qual a melhor empresa de exemplo para uma startup?",
  "Quem são as principais empresas de exemplo no Brasil?",
  "Vale a pena contratar uma empresa de exemplo?",
  "Como escolher uma empresa de exemplo?",
  "Quanto custa uma empresa de exemplo?",
  "A Marca Exemplo é confiável?",
  "O que a Marca Exemplo faz?",
  "Marca Exemplo ou Concorrente Alfa?",
];
const IDS = PERGUNTAS_TEXTO.map((_, i) => `exemplo-${String(i + 1).padStart(2, "0")}`);
const COM_MARCA = new Set(IDS.slice(5));
const GRUPOS: Record<Filtro, string[]> = {
  sem_marca: IDS.filter((id) => !COM_MARCA.has(id)),
  com_marca: IDS.filter((id) => COM_MARCA.has(id)),
  todas: IDS,
};

function textoDeResposta(pergunta: string, comMarca: boolean): { texto: string; trechos: Array<[number, number]> } {
  const antes = `[DEMONSTRAÇÃO] Resposta inventada para: ${pergunta} Algumas opções citadas neste texto fictício: ${CONCORRENTES[0]}, `;
  if (!comMarca) return { texto: antes + `${CONCORRENTES[1]} e ${CONCORRENTES[2]}.`, trechos: [] };
  const texto = antes + `${MARCA} e ${CONCORRENTES[2]}. Nada aqui foi escrito por uma IA.`;
  return { texto, trechos: [[antes.length, antes.length + MARCA.length]] };
}

function pergunta(id: string, i: number): Pergunta {
  const texto = PERGUNTAS_TEXTO[i]!;
  const por_janela = {} as Pergunta["por_janela"];
  for (const j of JANELAS) {
    por_janela[j] = {};
    const n = j === "ultima" ? 1 : j === "4sem" ? 20 : 40;
    for (const m of MOTORES) {
      if (i === 4 && m === "gemini") continue;
      const taxa = Math.min(0.95, TAXA[m]! * (COM_MARCA.has(id) ? 3.5 : 1) * (0.4 + (i % 4) * 0.4));
      const x = j === "ultima" ? (sorteio() < taxa ? 1 : 0) : Math.round(n * taxa);
      const outros = CONCORRENTES.slice(0, 1 + (i % 3)).map((nome, k): [string, number] => [nome, Math.max(1, n - k * 3 - x)]);
      por_janela[j][m] = { ...iv(x, n), recusadas: m === "claude" && i === 2 ? 1 : 0, concorrentes_sem_marca: i === 3 ? [] : outros };
    }
  }
  const recentes: Pergunta["recentes"] = {};
  const consultas_frequentes: Pergunta["consultas_frequentes"] = {};
  for (const m of MOTORES) {
    if (i === 4 && m === "gemini") continue;
    const mencionada = COM_MARCA.has(id) || (m === "perplexity" && i < 3);
    const r = textoDeResposta(texto, mencionada);
    recentes[m] = {
      dia: DIAS[DIAS.length - 1]!,
      modelo: `modelo-exemplo-${m}`,
      desfecho: m === "claude" && i === 2 ? "recusada" : "recebida",
      texto: r.texto,
      mencionada,
      trechos_marca: r.trechos,
      consultas: [`busca de exemplo ${i + 1}`],
      fontes: [
        { url: `https://portal-${i + 1}.example/materia`, titulo: `Página fictícia ${i + 1}`, dominio: `portal-${i + 1}.example`, citada: true, tipo: "jornalismo" },
        { url: "https://marca-exemplo.example/", titulo: "Site fictício da Marca Exemplo", dominio: "marca-exemplo.example", citada: mencionada, tipo: "site_proprio" },
        { url: "javascript:alert(1)", titulo: null, dominio: null, citada: false, tipo: "nao_classificado" },
      ],
    };
    consultas_frequentes[m] = [
      [`busca de exemplo ${i + 1}`, 12],
      [`outra busca de exemplo ${i + 1}`, 4],
    ];
  }
  return { id, texto, funcao: i < 5 ? "placar" : "reputacao", tipo: "indicacao", ativa: i !== 7, com_marca: COM_MARCA.has(id), por_janela, recentes, consultas_frequentes };
}

function mapa(): DadosSecoes["mapa"] {
  const saida: DadosSecoes["mapa"] = {};
  for (const m of MOTORES) {
    const linhas: Record<string, string> = {};
    IDS.forEach((id, i) => {
      linhas[id] = DIAS.map((_, j) => (j === 12 ? "-" : m === "claude" && i === 2 && j % 7 === 0 ? "R" : sorteio() < TAXA[m]! * 2 ? "S" : "N")).join("");
    });
    saida[m] = linhas;
  }
  return saida;
}

// ---------------------------------------------------------------- 4. concorrentes
function concorrentes(motor: string, janela: Janela, filtro: Filtro): BlocoConcorrentes {
  const respostas = (janela === "ultima" ? 8 : janela === "4sem" ? 160 : 320) * (motor === "soma" ? MOTORES.length : 1);
  const nomes = [MARCA, ...CONCORRENTES];
  const aparicoes = nomes.map((_, k) => Math.round(respostas * Math.max(0.02, (motor === "soma" ? 0.15 : TAXA[motor]!) * AJUSTE[filtro] * (1.6 - k * 0.25))));
  const total = aparicoes.reduce((a, b) => a + b, 0);
  return {
    respostas,
    aparicoes_total: total,
    marcas: nomes.map((nome, k) => ({
      nome,
      papel: k === 0 ? "marca" : "concorrente",
      aparicoes: aparicoes[k]!,
      respostas,
      fatia_de_mencoes: iv(aparicoes[k]!, total),
      posicao: janela === "ultima" && k > 2 ? { insuficiente: "Poucas respostas com a marca.", media: null, n: 0, primeiro: 0 } : { media: 1.4 + k * 0.5, n: aparicoes[k]!, primeiro: Math.round(aparicoes[k]! / (k + 2)) },
    })),
  };
}

// ---------------------------------------------------------------- 5. fontes
const TIPOS_DE_SITE = ["site_proprio", "concorrente", "jornalismo", "lista_ranking", "reputacao", "forum", "video", "nao_classificado"];
const DOMINIOS: Array<[string, string]> = [
  ["marca-exemplo.example", "site_proprio"],
  ["concorrente-alfa.example", "concorrente"],
  ["portal-de-noticias.example", "jornalismo"],
  ["revista-de-negocios.example", "jornalismo"],
  ["ranking-de-empresas.example", "lista_ranking"],
  ["reclamacoes.example", "reputacao"],
  ["forum-de-exemplo.example", "forum"],
  ["videos-de-exemplo.example", "video"],
  ["outro-site.example", "nao_classificado"],
];

function porRecorte<T>(f: (janela: Janela, filtro: Filtro, motor: string) => T | undefined) {
  const saida = {} as Record<Janela, Record<Filtro, Record<string, T | undefined>>>;
  for (const j of JANELAS) {
    saida[j] = {} as Record<Filtro, Record<string, T | undefined>>;
    for (const fi of FILTROS) {
      saida[j][fi] = {};
      for (const m of [...MOTORES, "soma"]) saida[j][fi][m] = f(j, fi, m);
    }
  }
  return saida;
}

function escalaDe(janela: Janela, motor: string): number {
  return (janela === "ultima" ? 1 : janela === "4sem" ? 20 : 40) * (motor === "soma" ? MOTORES.length : 1);
}

function dominios(janela: Janela): { total: number; nao_classificados: number; linhas: LinhaDominio[] } {
  const k = escalaDe(janela, "chatgpt");
  const linhas = DOMINIOS.map(([dominio, tipo], i): LinhaDominio => {
    const motores: LinhaDominio["motores"] = {};
    for (const m of MOTORES) {
      const lidas = Math.max(0, Math.round(k * (9 - i) * (m === "perplexity" ? 1.4 : 1) * 0.6));
      if (lidas) motores[m] = [lidas, Math.round(lidas * 0.6), Math.round(lidas * 0.3)];
    }
    const respostas = Object.values(motores).reduce((a, t) => a + (t ? t[0] : 0), 0);
    return { dominio, tipo, motores, respostas, com_marca: Math.round(respostas * 0.3) };
  });
  return { total: linhas.length + 4, nao_classificados: 1, linhas };
}

const LINKS = DOMINIOS.slice(1, 6).map(([dominio, tipo], i) => ({
  url: `https://${dominio}/pagina-de-exemplo`,
  titulo: i === 2 ? null : `Página de exemplo ${i + 1}`,
  dominio,
  ...(i === 1 ? { cadastro: { veiculo: "Portal de Notícias (fictício)", publicado: "2025-05-12", titulo: "Matéria fictícia antiga" } } : {}),
  tipo,
  motores: { chatgpt: 10 - i, claude: 6 - i, perplexity: 14 - i },
  respostas: 30 - i * 4,
  com_marca: 8 - i,
  primeira_vez: DIAS[i * 3]!,
  primeira_citacao: i === 4 ? null : DIAS[i * 3 + 1]!,
  semanas: [1, 3, 2, 4, 0, 5, 3, 2].map((v) => Math.max(0, v - i)),
}));
const INICIO_SEMANAS = DIAS.filter((_, i) => i % 5 === 0);

// ---------------------------------------------------------------- 6. matérias
const CADASTRO: MateriaCadastrada[] = [
  { veiculo: "Portal de Notícias (fictício)", tipo: "materia", publicado: "2025-05-12", titulo: "Matéria fictícia antiga", tempo: "já era citada quando a medição começou", url: "https://portal-de-noticias.example/materia-antiga", ano: 2025 },
  { veiculo: "Revista de Negócios (fictícia)", tipo: "materia", publicado: "2026-03-02", titulo: "Matéria fictícia do ano", tempo: "citada 9 dias depois de entrar no cadastro", url: "https://revista-de-negocios.example/materia", ano: 2026, dias_ate_citacao: 9 },
  { veiculo: "Blog de Exemplo (fictício)", tipo: "artigo", publicado: "2026-10-20", titulo: "Artigo fictício recente", tempo: "ainda não apareceu", url: "https://blog-de-exemplo.example/artigo", ano: 2026 },
];

// ---------------------------------------------------------------- 7. confiança
function saude(): DadosSecoes["saude"] {
  const rodadas: DadosSecoes["saude"]["rodadas"] = DIAS.map((dia, i) => ({
    rodada: dia,
    serie: true,
    ilegiveis: i === 30 ? 1 : 0,
    sem_pool: 0,
    motores: MOTORES.map((m) => ({
      motor: m,
      esperadas: IDS.length,
      recebidas: i === 12 ? 0 : IDS.length - (m === "gemini" ? 1 : 0),
      sem_resposta: i === 12 ? IDS.length : m === "gemini" ? 1 : 0,
      recusadas: m === "claude" && i % 9 === 4 ? 1 : 0,
      truncadas: 0,
      sem_fonte: m === "gemini" ? 2 : 0,
      sem_busca: 0,
      modelos: i === 12 ? [] : [m === "chatgpt" && dia >= DIA_TROCA ? "modelo-exemplo-chatgpt-b" : `modelo-exemplo-${m}`],
      consultas: IDS.length * 2,
      tokens_entrada: 41000 + i * 10,
      tokens_saida: 3900,
      sem_tokens: 0,
      custo_usd: 0.1234,
      sem_custo: 0,
    })),
  }));
  rodadas.push({ ...rodadas[rodadas.length - 1]!, rodada: DIAS[DIAS.length - 1]! + "-b", serie: false, ilegiveis: 0, motores: rodadas[0]!.motores.map((m) => ({ ...m, esperadas: null, sem_resposta: null })) });
  return { rodadas };
}

// ---------------------------------------------------------------- leitura de cada recorte
const SINAL: SecaoLida["sinal"] = { nivel: "indicativo", rotulo: "indicativo", barras: 2, texto: "Indicativo: margem de exemplo (demonstração)." };
function secaoLida(resposta: string): SecaoLida {
  return { resposta: resposta + " (demonstração)", sinal: SINAL, apoio: "Frase de apoio inventada, só para mostrar onde ela aparece." };
}
function leituraDoRecorte(janela: Janela, filtro: Filtro, motor: string): LeituraDoRecorte {
  const ids = GRUPOS[filtro];
  return {
    secoes: {
      presenca: LEITURA_DEMO.leitura[janela][filtro][motor]!.secoes.presenca,
      evolucao: secaoLida("Estável nas últimas semanas"),
      perguntas: secaoLida("Aparece em poucas perguntas"),
      concorrentes: secaoLida("O Concorrente Alfa aparece mais"),
      fontes: secaoLida("De portais de notícia e rankings"),
      materias: secaoLida("Uma matéria chega às respostas"),
      confianca: { ...secaoLida("Sim, com ressalvas"), sinal: { ...SINAL, nivel: "firme", rotulo: "firme", barras: 3 } },
    },
    grupos_perguntas: {
      aparece: ids.filter((_, i) => i % 3 === 0),
      concorrentes: ids.filter((_, i) => i % 3 === 1),
      ninguem: ids.filter((_, i) => i % 3 === 2),
      sem_resposta: [],
    },
    coleta: {
      custo_usd: JANELA_DIAS[janela].length * 0.4936,
      itens: [
        { ok: true, titulo: "Coleta completa (demonstração)", texto: "Todas as respostas esperadas chegaram, menos as de um dia sem coleta." },
        { ok: false, titulo: "Um dia sem rodada (demonstração)", texto: "Um dia útil ficou sem coleta e fica fora das contas." },
      ],
    },
  };
}

const DADOS: DadosSecoes = {
  dias: DIAS,
  eventos: {
    por_motor: { chatgpt: [{ dia: DIA_TROCA, tipo: "modelo", texto: "modelo: modelo-exemplo-chatgpt para modelo-exemplo-chatgpt-b" }] },
    gerais: [],
  },
  evolucao: Object.fromEntries(FILTROS.map((f) => [f, Object.fromEntries(MOTORES.map((m) => [m, serie(m, f)]))])) as DadosSecoes["evolucao"],
  metricas_evolucao: ["mencionada", "nas_fontes", "citada", "link_pr"],
  parametros: { media_movel: MEDIA_MOVEL },
  grupos: GRUPOS,
  perguntas: IDS.map(pergunta),
  mapa: mapa(),
  concorrentes: porRecorte((j, f, m) => concorrentes(m, j, f)),
  concorrentes_semanas: {
    semanas: INICIO_SEMANAS,
    nomes: [MARCA, ...CONCORRENTES],
    por: Object.fromEntries(
      FILTROS.map((f) => [
        f,
        Object.fromEntries(
          [...MOTORES, "soma"].map((m) => [
            m,
            {
              respostas: INICIO_SEMANAS.map((_, w) => (w === 2 ? 0 : 40)),
              marcas: [MARCA, ...CONCORRENTES].map((_, k) => INICIO_SEMANAS.map((_, w) => Math.max(0, 14 - k * 2 + (w % 3)))),
            },
          ]),
        ),
      ]),
    ) as DadosSecoes["concorrentes_semanas"]["por"],
  },
  fontes: {
    mix: porRecorte((j, _f, m) => {
      const k = escalaDe(j, m);
      const tipos = Object.fromEntries(TIPOS_DE_SITE.map((t, i) => [t, [k * (8 - i), Math.round(k * (8 - i) * (t === "jornalismo" ? 0.7 : 0.4))] as [number, number]]));
      const total = Object.values(tipos).reduce((a, t) => [a[0] + t[0], a[1] + t[1]] as [number, number], [0, 0] as [number, number]);
      return { tipos, total, respostas: k * IDS.length };
    }),
    dominios: Object.fromEntries(JANELAS.map((j) => [j, Object.fromEntries(FILTROS.map((f) => [f, dominios(j)]))])) as DadosSecoes["fontes"]["dominios"],
    fatias_de_citacoes: porRecorte((j, _f, m) => {
      const k = escalaDe(j, m);
      const linhas = [MARCA, CONCORRENTES[0]!, CONCORRENTES[1]!].map((nome, i) => ({
        nome,
        papel: i === 0 ? "marca" : "concorrente",
        dominios: [i === 0 ? "marca-exemplo.example" : `concorrente-${i}.example`],
        fatia_de_citacoes: iv(Math.round(k * (3 - i) * (m === "gemini" ? 0.5 : 1)), k * 20),
      }));
      return { citacoes: k * 20, sem_dominio: m === "gemini" ? 3 : 0, linhas };
    }),
    quadrantes: porRecorte((j, _f, m) => {
      const k = escalaDe(j, m);
      return { razao: m === "gemini" ? null : 3.2, baixo: m === "gemini" ? null : 2.1, alto: m === "gemini" ? null : 4.6, n: k * IDS.length, corrigida: m === "claude", tabela: [k * 2, k, k, k * 4] };
    }),
    links: { total: 12, linhas: LINKS, inicio_semanas: INICIO_SEMANAS },
  },
  materias: {
    cadastro: CADASTRO,
    recortes: porRecorte((_j, _f, m) =>
      m === "gemini"
        ? { sem_medida: true, usos: [] }
        : {
            usos: [
              [0, 12, 1, MOTORES.filter((x) => x !== "gemini"), 5],
              [1, 4, 0, ["perplexity"], 1],
            ],
          },
    ),
    sem_url: ["gemini"],
  },
  saude: saude(),
  limites: [
    "A coleta é feita pelas APIs, com a busca na web ligada (texto de demonstração).",
    "Cada IA responde de um jeito a cada vez: os números são estimativas com faixa (texto de demonstração).",
  ],
};

const TEXTOS = textosSecoes as unknown as {
  pagina: TextosSecoes & { unidades: Record<UnidadeSecoes, [string, string]> };
  tipos: Record<string, string>;
  perguntas: Record<string, string>;
};

// O painel de demonstração na versão 5: a seção 1 de LEITURA_DEMO (inalterada), as seções 2 a 7 acima e o relatório.
export const PAINEL_DEMO: LeituraCompleta & { relatorio: unknown } = {
  ...LEITURA_DEMO,
  versao: 5,
  relatorio: relatorioDemo,
  marca: { nome: MARCA, slug: "marca-exemplo" },
  janelas: { ultima: { dias: JANELA_DIAS.ultima }, "4sem": { dias: JANELA_DIAS["4sem"] }, tudo: { dias: JANELA_DIAS.tudo } },
  ...DADOS,
  textos: {
    ...LEITURA_DEMO.textos,
    tipos: TEXTOS.tipos,
    perguntas: { ...TEXTOS.perguntas, presenca: LEITURA_DEMO.textos.perguntas.presenca } as LeituraCompleta["textos"]["perguntas"],
    pagina: {
      ...LEITURA_DEMO.textos.pagina,
      ...TEXTOS.pagina,
      unidades: { ...LEITURA_DEMO.textos.pagina.unidades, ...TEXTOS.pagina.unidades },
    },
  },
  leitura: Object.fromEntries(
    JANELAS.map((j) => [j, Object.fromEntries(FILTROS.map((f) => [f, Object.fromEntries([...MOTORES, "soma"].map((m) => [m, leituraDoRecorte(j, f, m)]))]))]),
  ) as LeituraCompleta["leitura"],
};
