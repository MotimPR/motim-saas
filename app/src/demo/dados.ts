// DADOS DE DEMONSTRAÇÃO, INVENTADOS. Nenhum número, texto ou nome aqui vem de rodada real: a marca é fictícia
// ("Marca Exemplo"), os números saem de uma conta fixa abaixo e as frases imitam o formato das frases do Python.
// Só o modo de demonstração (npm run dev:demo) e os testes usam este arquivo; o build de produção não o leva.
import type { Filtro, ItemVisao, Janela, Leitura, Metrica, SecaoLida } from "../painel/tipos";

const MOTORES = ["chatgpt", "claude", "gemini", "perplexity"];
const JANELAS: Janela[] = ["ultima", "4sem", "tudo"];
const FILTROS: Filtro[] = ["sem_marca", "com_marca", "todas"];

// Taxas inventadas por IA e métrica, com um ajuste por filtro e janela, só para a tela ter variação.
const BASE: Record<string, Record<Metrica, number>> = {
  chatgpt: { mencionada: 0.18, nas_fontes: 0.09, citada: 0.05, link_pr: 0.02 },
  claude: { mencionada: 0.11, nas_fontes: 0.04, citada: 0.03, link_pr: 0.01 },
  gemini: { mencionada: 0.07, nas_fontes: 0.02, citada: 0.01, link_pr: 0 },
  perplexity: { mencionada: 0.24, nas_fontes: 0.16, citada: 0.12, link_pr: 0.04 },
};
const AJUSTE_FILTRO: Record<Filtro, number> = { sem_marca: 1, com_marca: 3.1, todas: 2 };
const N_JANELA: Record<Janela, number> = { ultima: 12, "4sem": 240, tudo: 480 };

function intervalo(taxa: number, n: number) {
  const x = Math.round(taxa * n);
  const est = n ? x / n : null;
  const margem = n ? Math.min(0.25, 1.1 / Math.sqrt(n)) * Math.max(0.15, Math.sqrt(taxa)) : 0;
  return {
    est,
    baixo: est === null ? null : Math.max(0, est - margem),
    alto: est === null ? null : Math.min(1, est + margem),
    n,
    x,
    metodo: "demonstracao",
    unidades: "respostas",
  };
}

function item(motor: string, filtro: Filtro, janela: Janela): ItemVisao {
  const n = N_JANELA[janela];
  const metricas: ItemVisao["metricas"] = {};
  for (const m of ["mencionada", "nas_fontes", "citada", "link_pr"] as Metrica[]) {
    if (motor === "gemini" && m === "link_pr") continue;
    metricas[m] = intervalo(Math.min(0.95, BASE[motor]![m] * AJUSTE_FILTRO[filtro]), n);
  }
  const comparacao: ItemVisao["comparacao"] =
    janela === "tudo"
      ? { insuficiente: "Sem período anterior a todo o período." }
      : {
          mencionada: {
            est: motor === "perplexity" ? 0.07 : motor === "claude" ? -0.06 : 0.01,
            baixo: motor === "perplexity" ? 0.02 : motor === "claude" ? -0.11 : -0.03,
            alto: motor === "perplexity" ? 0.12 : motor === "claude" ? -0.01 : 0.05,
            n: janela === "ultima" ? 12 : 60,
            significativa: motor === "perplexity" || motor === "claude",
            direcao: motor === "perplexity" ? "sobe" : motor === "claude" ? "desce" : "estavel",
            anterior: { dias: janela === "ultima" ? "2026-12-03" : "2026-10-05 a 2026-11-02", taxa: BASE[motor]!.mencionada * 0.8, rodadas: 20 },
          },
          nas_fontes: { insuficiente: "Poucas perguntas com resposta nos dois períodos.", direcao: "sem_comparacao" },
          ...(motor === "chatgpt" ? { aviso_modelo: "Modelo trocado no meio do período (demonstração)." } : {}),
        };
  return {
    respostas: n,
    recusadas: Math.round(n * 0.012),
    dias: janela === "ultima" ? 1 : janela === "4sem" ? 20 : 40,
    modelos: [motor === "chatgpt" ? "modelo-exemplo-a, modelo-exemplo-b" : `modelo-exemplo-${motor}`],
    metricas,
    sem_medida: motor === "gemini" ? ["link_pr"] : [],
    comparacao,
  };
}

function soma(filtro: Filtro, janela: Janela): ItemVisao {
  const n = N_JANELA[janela] * MOTORES.length;
  const metricas: ItemVisao["metricas"] = {};
  for (const m of ["mencionada", "nas_fontes", "citada", "link_pr"] as Metrica[]) {
    const media = MOTORES.reduce((s, mo) => s + BASE[mo]![m], 0) / MOTORES.length;
    metricas[m] = intervalo(Math.min(0.95, media * AJUSTE_FILTRO[filtro]), n);
  }
  return { ...item("claude", filtro, janela), respostas: n, modelos: [], metricas, sem_medida: [], comparacao: { insuficiente: janela === "tudo" ? "x" : undefined } };
}

function secao(filtro: Filtro, janela: Janela): SecaoLida {
  return {
    resposta:
      filtro === "sem_marca"
        ? "Pouco: a Marca Exemplo aparece em cerca de 1 em cada 7 respostas (demonstração)."
        : "Sim, quando a pergunta já cita a marca (demonstração).",
    sinal:
      janela === "ultima"
        ? { nivel: "cedo", rotulo: "cedo para dizer", barras: 1, texto: "Cedo para dizer: uma rodada só (demonstração)." }
        : { nivel: "indicativo", rotulo: "indicativo", barras: 2, texto: "Indicativo: 20 rodadas, margem de 6 pontos (demonstração)." },
    apoio: "Frase de apoio inventada, só para mostrar onde ela aparece.",
  };
}

const DEFS = {
  mencionada: {
    nome: "Presença no texto",
    definicao: "Presença no texto: respostas em que a Marca Exemplo aparece pelo nome.",
    mede: "Em quantas respostas a Marca Exemplo aparece pelo nome.",
    conta: "Respostas em que a marca aparece, divididas pelas respostas válidas.",
    fazer: "Compare as IAs (texto de demonstração).",
  },
  nas_fontes: {
    nome: "Site consultado",
    definicao: "Site consultado: respostas em que o site da Marca Exemplo estava entre as páginas lidas.",
    mede: "Texto de demonstração.",
    conta: "Texto de demonstração.",
    fazer: "Texto de demonstração.",
  },
  citada: {
    nome: "Site citado",
    definicao: "Site citado: respostas em que a IA mostrou o site da Marca Exemplo como fonte.",
    mede: "Texto de demonstração.",
    conta: "Texto de demonstração.",
    fazer: "Texto de demonstração.",
  },
  link_pr: {
    nome: "Com matéria de PR",
    definicao: "Com matéria de PR: respostas com uma matéria do cadastro entre as fontes.",
    mede: "Texto de demonstração.",
    conta: "Texto de demonstração.",
    fazer: "Texto de demonstração.",
  },
};

const NOMES_IA: Record<string, string> = { chatgpt: "ChatGPT", claude: "Claude", gemini: "Gemini", perplexity: "Perplexity" };

function porJanelaEFiltro<T>(f: (filtro: Filtro, janela: Janela) => T): Record<Janela, Record<Filtro, T>> {
  const saida = {} as Record<Janela, Record<Filtro, T>>;
  for (const j of JANELAS) {
    saida[j] = {} as Record<Filtro, T>;
    for (const fi of FILTROS) saida[j][fi] = f(fi, j);
  }
  return saida;
}

export const LEITURA_DEMO: Leitura = {
  versao: 3,
  gerado_em: "2026-12-11T12:30:00+00:00",
  aviso: "Dados de demonstração, inventados. Não são resultado real.",
  marca: { nome: "Marca Exemplo" },
  cobertura: { rodadas: 40, ultima: "2026-12-11" },
  motores: MOTORES,
  janelas: {
    ultima: { dias: ["2026-12-11"] },
    "4sem": { dias: ["2026-11-13", "2026-12-11"] },
    tudo: { dias: ["2026-10-16", "2026-12-11"] },
  },
  visao_geral: porJanelaEFiltro((filtro, janela) => {
    const linha: Record<string, ItemVisao> = {};
    for (const m of MOTORES) linha[m] = item(m, filtro, janela);
    linha.soma = soma(filtro, janela);
    return linha;
  }),
  leitura: porJanelaEFiltro((filtro, janela) => {
    const linha: Record<string, { secoes: { presenca: SecaoLida } }> = {};
    for (const m of [...MOTORES, "soma"]) linha[m] = { secoes: { presenca: secao(filtro, janela) } };
    return linha;
  }),
  textos: {
    perguntas: { presenca: "As IAs falam da Marca Exemplo?" },
    ias: Object.fromEntries(MOTORES.map((m) => [m, { nome: NOMES_IA[m]! }])),
    pagina: {
      recorte: {
        frase: "Você está vendo {janela}, nas perguntas {filtro}, {motor}.",
        rotulos: { janela: "Período", filtro: "Perguntas", motor: "IA" },
        opcoes: {
          janela: [
            ["ultima", "a última rodada (11/12)"],
            ["4sem", "as últimas 4 semanas"],
            ["tudo", "todo o período"],
          ],
          filtro: [
            ["sem_marca", "que não citam a Marca Exemplo (12)"],
            ["com_marca", "que citam a Marca Exemplo (8)"],
            ["todas", "todas (20)"],
          ],
          motor: [
            ["cada", "em cada IA, lado a lado"],
            ["chatgpt", "no ChatGPT"],
            ["claude", "no Claude"],
            ["gemini", "no Gemini"],
            ["perplexity", "no Perplexity"],
            ["soma", "nas quatro IAs somadas"],
          ],
        },
        periodo: {
          ultima: " (rodada de 11/12)",
          "4sem": " (20 dias de coleta, de 13/11 a 11/12)",
          tudo: " (40 dias de coleta, de 16/10 a 11/12)",
        },
        padrao: { janela: "4sem", filtro: "sem_marca", motor: "cada" },
        por_que: { titulo: "Por que separar as perguntas?", texto: "Texto de demonstração sobre separar as perguntas." },
      },
      presenca: {
        aba_rotulo: "Métrica",
        metricas: DEFS,
        nota: {
          ultima: "A faixa lilás mostra onde o número provavelmente está. A última coluna compara com a rodada anterior (demonstração).",
          "4sem": "A faixa lilás mostra onde o número provavelmente está. A última coluna compara com as 4 semanas anteriores (demonstração).",
          tudo: "A faixa lilás mostra onde o número provavelmente está. A última coluna compara com o período anterior (demonstração).",
        },
        troca_modelo: { chatgpt: "O ChatGPT trocou de modelo entre os dois períodos: a mudança mistura modelos." },
        como_ler: { titulo: "Como ler este número", mede: "O que mede", conta: "Como é contado", fazer: "O que fazer com isso", aqui: " Aqui: {x} de {n}." },
        tabela: {
          titulo: "A conta de cada IA",
          colunas: ["IA", "Modelo", "Respostas válidas", "Recusas, fora da conta", "{metrica}", "Faixa provável", "Mudança", "Período anterior"],
          sem_modelo: "sem resposta",
          sem_medida: "sem medida",
          oscilacao: ", cabe na oscilação",
          valor: "{est} ({x} de {n})",
          faixa: "{baixo} a {alto}",
          mudanca: "{est} (de {baixo} a {alto})",
          anterior: "{taxa}, em {dias}",
        },
      },
      regua: {
        unidade: "{x} de {n} respostas",
        aria: "{nome}: {est}, faixa provável de {baixo} a {alto}",
        sem_recorte: "Sem resposta neste recorte.",
        sem_medida: "Sem medida: esta IA não mostra o endereço das páginas que lê.",
        sem_valida: "Sem resposta válida neste recorte.",
        somadas: "Somadas",
      },
      mudanca: {
        sobe: "subiu {pontos}",
        desce: "caiu {pontos}",
        estavel: "sem mudança clara",
        sem_anterior: "sem período anterior",
        sem_comparacao: "sem comparação",
        dica: "faixa da diferença: de {baixo} a {alto}, em {n_perguntas} com resposta nos dois períodos",
      },
      unidades: { ponto: ["ponto", "pontos"], pergunta: ["pergunta", "perguntas"] },
    },
  },
};
