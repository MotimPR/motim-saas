// As seções 2 a 7 do painel (MOT-420): a forma dos dados que elas leem e dos textos que vêm prontos do Python em
// textos.pagina (painel_leitura.textos_das_secoes, versão 4 dos dados). Como na seção 1, o app só escolhe o recorte,
// formata número e desenha: frase nenhuma é escrita aqui.

import type { Filtro, Intervalo, Janela, Leitura, SecaoLida } from "./tipos";

type Par = [string, string];
type PorIa = Record<string, string>;

export interface ComoLer {
  titulo: string;
  itens: Par[];
}

export interface TextosSecoes {
  comum: { lista_e: string; e_mais: string; tabela: string; sem_dado: string };
  evolucao: {
    aba_rotulo: string;
    definicao_extra: string;
    sem_medida: PorIa;
    eventos: Record<string, string>;
    grafico_aria: string;
    setas: string;
    dica: { dia: string; valor: string; sem_valor: string; media: string; sem_media: string; recusas: string };
    legenda_mudanca: string;
    legenda_media: string;
    falta: { um: string; varios: string; fim_troca: string; fim: string };
    legenda: { ponto: string; linha: string; faixa: string; evento: string; periodo: string; vazio: string };
    tabela: { titulo: string; dia: string; sem_medida: string; valor: string; sem_resposta: string; media: string; sem_media: string };
    como_ler: ComoLer;
  };
  perguntas: {
    aba_rotulo: string;
    grupos: { todas: string; aparece: string; concorrentes: string; ninguem: string; sem_resposta: string };
    vazio: string;
    cabeca: { pergunta: string; quem: string };
    fora: string;
    lugar_sem_resposta: string;
    lugar_ninguem: string;
    celula: string;
    celula_sem: string;
    nota_ordem: string;
    nota: string;
    aspa: {
      sem_resposta: string;
      sem_texto: string;
      cabeca: string;
      sem_marca: string;
      fontes_rotulo: string;
      leu: string;
      nenhuma_pagina: string;
      sem_endereco: string;
      pesquisou_rotulo: string;
      sem_busca: string;
      frequentes_rotulo: string;
      inteira: string;
      modelo: string;
      sem_endereco_legivel: string;
      citada: string;
      lida: string;
    };
    mapa: { titulo: string; aba_rotulo: string; nota: string; nota_uma_ia: PorIa; dia: string; estados: Record<"S" | "N" | "-" | "R", string> };
    tabela: {
      titulo: string;
      nota: string;
      colunas: { pergunta: string; funcao: string; concorrentes: string };
      com_marca: string;
      valor: string;
      faixa: string;
      recusas: string;
      sem_resposta: string;
      nenhum: string;
    };
    como_ler: ComoLer;
  };
  concorrentes: {
    soma: string;
    cabeca: { marca: string; presenca: string; fatia: string; posicao: string };
    instavel: string;
    semanas: { titulo: string; nota: string; marca: string; semana: string; sem_coleta: string };
    fatia: { titulo: string; definicao: string; regua_unidade: string };
    completa: {
      titulo: string;
      cabeca: string;
      colunas: [string, string, string, string, string];
      aparicoes: string;
      faixa: string;
      posicao_instavel: string;
      posicao: string;
    };
    como_ler: ComoLer;
  };
  fontes: {
    cabeca: { tipo: string; lido: string; citado: string; lido_e_citado: string };
    tipo_aria: string;
    tipo_valor: string;
    nota: string;
    sites: { titulo: string; definicao: string; colunas: [string, string, string, string, string]; com_marca: string };
    dominios: {
      titulo: string;
      nota: string;
      nota_corte: string;
      nota_fim: string;
      nota_gemini: string;
      colunas: { dominio: string; tipo: string; respostas: string; com_marca: string };
      celula: string;
    };
    citacoes: {
      titulo: string;
      definicao: string;
      regua_unidade: string;
      sem_site: string;
      completa: string;
      completa_nota: string;
      cabeca: string;
      sem_dominio: string;
      colunas: [string, string, string, string];
      valor: string;
      sem_citacao: string;
      faixa: string;
    };
    quadrantes: {
      titulo: string;
      definicao: string;
      definicao_somadas: string;
      definicao_fim: string;
      de_cada: string;
      com: string;
      sem: string;
      conta: string;
      nota: string;
      razao: string;
      razao_corrigida: string;
      razao_sem: string;
      cabecas: { site_citado: string; site_nao_citado: string; marca_no_texto: string; marca_fora: string };
      colunas: [string, string, string];
    };
    links: {
      titulo: string;
      definicao: string;
      tabela: string;
      colunas: { link: string; tipo: string; respostas: string; com_marca: string; primeira: string; semana: string };
      citado: string;
      nunca: string;
      barras_aria: string;
      barras_dica: string;
    };
    como_ler: ComoLer;
  };
  materias: {
    sem_cadastro: string;
    sem_medida: PorIa;
    citada: string;
    lida: string;
    clipping_citada: string;
    clipping_lida: string;
    legenda_lida: string;
    legenda_citada: string;
    fora: string;
    usadas: { titulo: string; colunas: [string, string, string, string, string, string, string]; com_marca: string; vazio: string; nota: string };
    cadastro: { titulo: string; colunas: [string, string, string, string, string, string]; uso: string; nao_apareceu: string; tipos: Record<string, string> };
    como_ler: ComoLer;
  };
  confianca: {
    limites: string;
    coleta: string;
    colunas: [string, string, string, string, string, string, string, string, string, string, string, string, string, string];
    rodada_teste: string;
    teste: string;
    sem_resposta: string;
    sem_contagem: string;
    sem_estimativa: string;
    custo: string;
    custo_por_dia: string;
    custo_fim: string;
    serie: string;
  };
}

export type UnidadeSecoes =
  | "resposta"
  | "resposta_valida"
  | "recusa"
  | "pagina"
  | "dia"
  | "aparicao"
  | "fonte_citada"
  | "linha_ilegivel"
  | "linha_outra_marca";
export const UNIDADES_SECOES: UnidadeSecoes[] = [
  "resposta",
  "resposta_valida",
  "recusa",
  "pagina",
  "dia",
  "aparicao",
  "fonte_citada",
  "linha_ilegivel",
  "linha_outra_marca",
];

// ---------------------------------------------------------------- dados (painel.montar_dados), só o que as seções leem

type Tripla = [number, number, number];
export type PontoDoDia = { dia: string; n: number; recusadas: number } & Record<string, unknown>;
// [x, est, baixo, alto] por dia; [est, baixo, alto, x, n] na média móvel.
export type ValorDoDia = [number, number | null, number | null, number | null];
export type ValorDaMedia = [number, number, number, number, number];

export interface Evento {
  dia: string;
  tipo: string;
  texto: string;
}

export interface SerieDaIa {
  pontos: PontoDoDia[];
  medias: Record<string, Array<ValorDaMedia | null>>;
  falta_media: number;
}

export interface IntervaloDaPergunta extends Intervalo {
  recusadas?: number;
  concorrentes_sem_marca?: Array<[string, number]>;
}

export interface FonteLida {
  url: string;
  titulo: string | null;
  dominio: string | null;
  citada: boolean;
  tipo: string;
}

export interface Recente {
  dia: string;
  modelo: string;
  desfecho: string;
  texto: string | null;
  mencionada: boolean;
  trechos_marca: Array<[number, number]>;
  consultas: string[];
  fontes: FonteLida[];
}

export interface Pergunta {
  id: string;
  texto: string;
  funcao: string | null;
  tipo: string | null;
  ativa: boolean;
  com_marca: boolean;
  por_janela: Record<Janela, Record<string, IntervaloDaPergunta | undefined>>;
  recentes: Record<string, Recente | undefined>;
  consultas_frequentes: Record<string, Array<[string, number]> | undefined>;
}

export interface MarcaNoRanking {
  nome: string;
  papel: string;
  aparicoes: number;
  respostas: number;
  fatia_de_mencoes: Intervalo;
  posicao: { insuficiente?: string; media: number | null; n: number; primeiro: number };
}

export interface BlocoConcorrentes {
  respostas: number;
  aparicoes_total: number;
  marcas: MarcaNoRanking[];
}

export interface LinhaDominio {
  dominio: string;
  tipo: string;
  motores: Record<string, Tripla | undefined>;
  respostas: number;
  com_marca: number;
}

export interface LinhaCitacao {
  nome: string;
  papel: string;
  dominios: string[];
  fatia_de_citacoes: Intervalo;
}

export interface Quadrante {
  razao: number | null;
  baixo: number | null;
  alto: number | null;
  n: number;
  corrigida: boolean;
  tabela: [number, number, number, number];
}

export interface LinhaLink {
  url: string;
  titulo: string | null;
  // O domínio e, quando o link é uma matéria do cadastro, o cadastro dela (painel.py, _links). Opcionais: o app não
  // depende deles para desenhar a linha.
  dominio?: string | null;
  cadastro?: { veiculo: string; publicado: string; titulo: string };
  tipo: string;
  motores: Record<string, number | undefined>;
  respostas: number;
  com_marca: number;
  primeira_vez: string;
  primeira_citacao: string | null;
  semanas?: number[];
}

export interface MateriaCadastrada {
  veiculo: string;
  tipo: string;
  publicado: string;
  titulo: string;
  tempo: string;
  url: string;
  ano: number;
  dias_ate_citacao?: number;
}

// [índice no cadastro, respostas, citada (0/1), IAs, respostas com a marca]
export type UsoDeMateria = [number, number, number, string[], number];

export interface MotorDaRodada {
  motor: string;
  esperadas: number | null;
  recebidas: number;
  sem_resposta: number | null;
  recusadas: number;
  truncadas: number;
  sem_fonte: number;
  sem_busca: number;
  modelos: string[];
  consultas: number;
  tokens_entrada: number;
  tokens_saida: number;
  sem_tokens: number;
  custo_usd: number;
  sem_custo: number;
}

type PorRecorte<T> = Record<Janela, Record<Filtro, Record<string, T | undefined>>>;

export interface DadosSecoes {
  dias: string[];
  eventos: { por_motor: Record<string, Evento[] | undefined>; gerais: Evento[] };
  evolucao: Record<Filtro, Record<string, SerieDaIa | undefined>>;
  metricas_evolucao: string[];
  parametros: { media_movel: number };
  grupos: Record<Filtro, string[]>;
  perguntas: Pergunta[];
  mapa: Record<string, Record<string, string> | undefined>;
  concorrentes: PorRecorte<BlocoConcorrentes>;
  concorrentes_semanas: {
    semanas: string[];
    nomes: string[];
    por: Record<Filtro, Record<string, { respostas: number[]; marcas: number[][] } | undefined>>;
  };
  fontes: {
    mix: PorRecorte<{ tipos: Record<string, [number, number]>; total: [number, number]; respostas: number }>;
    dominios: Record<Janela, Record<Filtro, { total: number; nao_classificados: number; linhas: LinhaDominio[] }>>;
    fatias_de_citacoes: PorRecorte<{ citacoes: number; sem_dominio: number; linhas: LinhaCitacao[] }>;
    quadrantes: PorRecorte<Quadrante>;
    links: { total: number; linhas: LinhaLink[]; inicio_semanas: string[] };
  };
  materias: {
    cadastro: MateriaCadastrada[];
    recortes: PorRecorte<{ sem_medida?: boolean; usos: UsoDeMateria[] }>;
    sem_url?: string[];
  };
  saude: { rodadas: Array<{ rodada: string; serie: boolean; ilegiveis: number; sem_pool: number; motores: MotorDaRodada[] }> };
  limites: string[];
}

export interface LeituraDoRecorte {
  secoes: Record<"presenca" | "evolucao" | "perguntas" | "concorrentes" | "fontes" | "materias" | "confianca", SecaoLida>;
  grupos_perguntas: Record<string, string[]>;
  coleta: { custo_usd: number; itens: Array<{ ok: boolean; titulo: string; texto: string }> };
}

// O painel com as seções 2 a 7: a leitura da seção 1, mais os dados e os textos acima.
export type LeituraCompleta = Omit<Leitura, "leitura" | "textos"> &
  DadosSecoes & {
    marca: { nome: string; slug: string };
    textos: Leitura["textos"] & {
      tipos: Record<string, string>;
      perguntas: Record<keyof LeituraDoRecorte["secoes"], string>;
      pagina: Leitura["textos"]["pagina"] & TextosSecoes & {
        unidades: Leitura["textos"]["pagina"]["unidades"] & Record<UnidadeSecoes, [string, string]>;
      };
    };
    leitura: Record<Janela, Record<Filtro, Record<string, LeituraDoRecorte | undefined>>>;
  };

// ---------------------------------------------------------------- conferência

// O molde de textos.pagina das seções 2 a 7: "t" é texto, "par" um par de textos, "ia" um texto por IA, "dic" um
// dicionário de textos, "como_ler" o título e os itens do "Como ler", um número a lista de textos com esse tamanho.
// O tipo Molde<TextosSecoes> obriga o molde a ter toda chave da interface: chave nova que uma seção passe a ler e
// falte aqui não compila.
type Molde<T> = T extends string
  ? "t"
  : T extends ComoLer
    ? "como_ler"
    : T extends unknown[]
      ? number
      : string extends keyof T
        ? "ia" | "dic"
        : { [K in keyof T]-?: Molde<T[K]> };

export const MOLDE_SECOES: Molde<TextosSecoes> = {
  comum: { lista_e: "t", e_mais: "t", tabela: "t", sem_dado: "t" },
  evolucao: {
    aba_rotulo: "t",
    definicao_extra: "t",
    sem_medida: "ia",
    eventos: "dic",
    grafico_aria: "t",
    setas: "t",
    dica: { dia: "t", valor: "t", sem_valor: "t", media: "t", sem_media: "t", recusas: "t" },
    legenda_mudanca: "t",
    legenda_media: "t",
    falta: { um: "t", varios: "t", fim_troca: "t", fim: "t" },
    legenda: { ponto: "t", linha: "t", faixa: "t", evento: "t", periodo: "t", vazio: "t" },
    tabela: { titulo: "t", dia: "t", sem_medida: "t", valor: "t", sem_resposta: "t", media: "t", sem_media: "t" },
    como_ler: "como_ler",
  },
  perguntas: {
    aba_rotulo: "t",
    grupos: { todas: "t", aparece: "t", concorrentes: "t", ninguem: "t", sem_resposta: "t" },
    vazio: "t",
    cabeca: { pergunta: "t", quem: "t" },
    fora: "t",
    lugar_sem_resposta: "t",
    lugar_ninguem: "t",
    celula: "t",
    celula_sem: "t",
    nota_ordem: "t",
    nota: "t",
    aspa: {
      sem_resposta: "t",
      sem_texto: "t",
      cabeca: "t",
      sem_marca: "t",
      fontes_rotulo: "t",
      leu: "t",
      nenhuma_pagina: "t",
      sem_endereco: "t",
      pesquisou_rotulo: "t",
      sem_busca: "t",
      frequentes_rotulo: "t",
      inteira: "t",
      modelo: "t",
      sem_endereco_legivel: "t",
      citada: "t",
      lida: "t",
    },
    mapa: { titulo: "t", aba_rotulo: "t", nota: "t", nota_uma_ia: "ia", dia: "t", estados: { S: "t", N: "t", "-": "t", R: "t" } },
    tabela: {
      titulo: "t",
      nota: "t",
      colunas: { pergunta: "t", funcao: "t", concorrentes: "t" },
      com_marca: "t",
      valor: "t",
      faixa: "t",
      recusas: "t",
      sem_resposta: "t",
      nenhum: "t",
    },
    como_ler: "como_ler",
  },
  concorrentes: {
    soma: "t",
    cabeca: { marca: "t", presenca: "t", fatia: "t", posicao: "t" },
    instavel: "t",
    semanas: { titulo: "t", nota: "t", marca: "t", semana: "t", sem_coleta: "t" },
    fatia: { titulo: "t", definicao: "t", regua_unidade: "t" },
    completa: { titulo: "t", cabeca: "t", colunas: 5, aparicoes: "t", faixa: "t", posicao_instavel: "t", posicao: "t" },
    como_ler: "como_ler",
  },
  fontes: {
    cabeca: { tipo: "t", lido: "t", citado: "t", lido_e_citado: "t" },
    tipo_aria: "t",
    tipo_valor: "t",
    nota: "t",
    sites: { titulo: "t", definicao: "t", colunas: 5, com_marca: "t" },
    dominios: {
      titulo: "t",
      nota: "t",
      nota_corte: "t",
      nota_fim: "t",
      nota_gemini: "t",
      colunas: { dominio: "t", tipo: "t", respostas: "t", com_marca: "t" },
      celula: "t",
    },
    citacoes: {
      titulo: "t",
      definicao: "t",
      regua_unidade: "t",
      sem_site: "t",
      completa: "t",
      completa_nota: "t",
      cabeca: "t",
      sem_dominio: "t",
      colunas: 4,
      valor: "t",
      sem_citacao: "t",
      faixa: "t",
    },
    quadrantes: {
      titulo: "t",
      definicao: "t",
      definicao_somadas: "t",
      definicao_fim: "t",
      de_cada: "t",
      com: "t",
      sem: "t",
      conta: "t",
      nota: "t",
      razao: "t",
      razao_corrigida: "t",
      razao_sem: "t",
      cabecas: { site_citado: "t", site_nao_citado: "t", marca_no_texto: "t", marca_fora: "t" },
      colunas: 3,
    },
    links: {
      titulo: "t",
      definicao: "t",
      tabela: "t",
      colunas: { link: "t", tipo: "t", respostas: "t", com_marca: "t", primeira: "t", semana: "t" },
      citado: "t",
      nunca: "t",
      barras_aria: "t",
      barras_dica: "t",
    },
    como_ler: "como_ler",
  },
  materias: {
    sem_cadastro: "t",
    sem_medida: "ia",
    citada: "t",
    lida: "t",
    clipping_citada: "t",
    clipping_lida: "t",
    legenda_lida: "t",
    legenda_citada: "t",
    fora: "t",
    usadas: { titulo: "t", colunas: 7, com_marca: "t", vazio: "t", nota: "t" },
    cadastro: { titulo: "t", colunas: 6, uso: "t", nao_apareceu: "t", tipos: "dic" },
    como_ler: "como_ler",
  },
  confianca: {
    limites: "t",
    coleta: "t",
    colunas: 14,
    rodada_teste: "t",
    teste: "t",
    sem_resposta: "t",
    sem_contagem: "t",
    sem_estimativa: "t",
    custo: "t",
    custo_por_dia: "t",
    custo_fim: "t",
    serie: "t",
  },
};

function objeto(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}
function textos(v: unknown): boolean {
  return objeto(v) && Object.values(v).every((x) => typeof x === "string");
}

// Devolve o caminho da primeira chave que falta (ou que veio com o tipo errado), ou null se o molde inteiro está lá.
export function faltaNoMolde(valor: unknown, molde: unknown, caminho: string, motores: string[]): string | null {
  if (molde === "t") return typeof valor === "string" ? null : caminho;
  if (molde === "dic") return textos(valor) ? null : caminho;
  if (molde === "ia") {
    if (!textos(valor)) return caminho;
    const faltando = motores.find((m) => typeof (valor as Record<string, unknown>)[m] !== "string");
    return faltando ? `${caminho}.${faltando}` : null;
  }
  if (molde === "como_ler") {
    if (!objeto(valor) || typeof valor.titulo !== "string") return `${caminho}.titulo`;
    const itens = valor.itens;
    const ok = Array.isArray(itens) && itens.every((i) => Array.isArray(i) && i.length === 2 && i.every((x) => typeof x === "string"));
    return ok ? null : `${caminho}.itens`;
  }
  if (typeof molde === "number") {
    return Array.isArray(valor) && valor.length === molde && valor.every((x) => typeof x === "string") ? null : caminho;
  }
  if (!objeto(molde)) return caminho;
  if (!objeto(valor)) return caminho;
  for (const [k, m] of Object.entries(molde)) {
    const falta = faltaNoMolde(valor[k], m, `${caminho}.${k}`, motores);
    if (falta) return falta;
  }
  return null;
}

const DADOS_DAS_SECOES = [
  "dias",
  "eventos",
  "evolucao",
  "metricas_evolucao",
  "parametros",
  "grupos",
  "perguntas",
  "mapa",
  "concorrentes",
  "concorrentes_semanas",
  "fontes",
  "materias",
  "saude",
  "limites",
] as const;

const SECOES = ["evolucao", "perguntas", "concorrentes", "fontes", "materias", "confianca"] as const;

// Confere, antes de desenhar as seções 2 a 7, os textos (pelo molde), as unidades e as chaves de dados de cima, e a
// leitura de cada recorte. Como na seção 1, número que falta no meio vira "sem dado" na tela; o que escapar daqui e
// quebrar no desenho fica preso no limite de erro da seção.
export function conferirSecoes(bruta: Record<string, unknown>, motores: string[]): string | null {
  const textosDoPainel = bruta.textos as Record<string, unknown> | undefined;
  const pagina = objeto(textosDoPainel) ? textosDoPainel.pagina : undefined;
  const falta = faltaNoMolde(pagina, MOLDE_SECOES, "textos.pagina", motores);
  if (falta) return falta;
  const unidades = (pagina as Record<string, unknown>).unidades as Record<string, unknown>;
  for (const u of UNIDADES_SECOES) {
    const par = unidades[u];
    if (!Array.isArray(par) || par.length !== 2 || par.some((x) => typeof x !== "string")) return `textos.pagina.unidades.${u}`;
  }
  if (!objeto(textosDoPainel) || !textos(textosDoPainel.tipos)) return "textos.tipos";
  for (const s of SECOES) if (typeof (textosDoPainel.perguntas as Record<string, unknown>)[s] !== "string") return `textos.perguntas.${s}`;
  if (!objeto(bruta.marca) || typeof bruta.marca.slug !== "string") return "marca.slug";
  for (const chave of DADOS_DAS_SECOES) if (!(chave in bruta)) return chave;
  const leitura = bruta.leitura as Record<string, Record<string, Record<string, unknown>>>;
  for (const [janela, porFiltro] of Object.entries(leitura)) {
    for (const [filtro, porMotor] of Object.entries(porFiltro ?? {})) {
      for (const [motor, recorte] of Object.entries(porMotor ?? {})) {
        const base = `leitura.${janela}.${filtro}.${motor}`;
        if (!objeto(recorte) || !objeto(recorte.secoes)) return `${base}.secoes`;
        for (const s of SECOES) if (!objeto(recorte.secoes[s])) return `${base}.secoes.${s}`;
        if (!objeto(recorte.grupos_perguntas)) return `${base}.grupos_perguntas`;
        if (!objeto(recorte.coleta) || !Array.isArray(recorte.coleta.itens)) return `${base}.coleta`;
      }
    }
  }
  return null;
}
