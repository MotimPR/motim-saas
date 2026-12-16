// A forma de geo.paineis.leitura que o app lê: o objeto de painel.montar_dados() com os textos da página em
// textos.pagina (contrato com o MOT-418, registrado no corpo da PR do MOT-419). Só as partes que a seção 1 e os
// seletores usam estão tipadas aqui.

export type Janela = "ultima" | "4sem" | "tudo";
export type Filtro = "sem_marca" | "com_marca" | "todas";
export type Metrica = "mencionada" | "nas_fontes" | "citada" | "link_pr";
export const METRICAS: Metrica[] = ["mencionada", "nas_fontes", "citada", "link_pr"];

export interface Intervalo {
  est: number | null;
  baixo: number | null;
  alto: number | null;
  n: number;
  x: number;
}

export interface Comparacao {
  est: number;
  baixo: number;
  alto: number;
  n: number;
  significativa: boolean;
  anterior?: { dias: string; taxa: number | null; rodadas: number };
}

export interface ItemVisao {
  respostas: number;
  recusadas: number;
  dias: number;
  modelos: string[];
  metricas: Partial<Record<Metrica, Intervalo>>;
  sem_medida?: Metrica[];
  comparacao?: { insuficiente?: string; aviso_modelo?: string } & Partial<Record<Metrica, Comparacao | { insuficiente: string }>>;
}

export interface Sinal {
  nivel: string;
  rotulo: string;
  barras: number;
  texto: string;
}

export interface SecaoLida {
  resposta: string;
  sinal: Sinal;
  apoio?: string;
}

type Par = [string, string];

export interface TextosPagina {
  recorte: {
    frase: string;
    rotulos: Record<"janela" | "filtro" | "motor", string>;
    opcoes: { janela: Par[]; filtro: Par[]; motor: Par[] };
    periodo: Record<Janela, string>;
    padrao: { janela: Janela; filtro: Filtro; motor: string };
    por_que: { titulo: string; texto: string };
  };
  presenca: {
    aba_rotulo: string;
    metricas: Record<Metrica, { nome: string; definicao: string; mede: string; conta: string; fazer: string }>;
    nota: Record<Janela, string>;
    troca_modelo: Record<string, string>;
    como_ler: { titulo: string; mede: string; conta: string; fazer: string; aqui: string };
    tabela: {
      titulo: string;
      colunas: string[];
      sem_modelo: string;
      sem_medida: string;
      oscilacao: string;
      valor: string;
      faixa: string;
      mudanca: string;
      anterior: string;
    };
  };
  regua: {
    unidade: string;
    aria: string;
    sem_recorte: string;
    sem_medida: string;
    sem_valida: string;
    somadas: string;
  };
  mudanca: {
    sobe: string;
    desce: string;
    estavel: string;
    sem_anterior: string;
    sem_comparacao: string;
    dica: string;
  };
  unidades: { ponto: [string, string]; pergunta: [string, string] };
}

export interface Leitura {
  versao: number;
  gerado_em: string;
  aviso: string | null;
  marca: { nome: string };
  cobertura: { rodadas: number; ultima?: string };
  motores: string[];
  janelas: Record<Janela, { dias: string[] }>;
  visao_geral: Record<Janela, Record<Filtro, Record<string, ItemVisao | undefined>>>;
  textos: {
    perguntas: { presenca: string };
    ias: Record<string, { nome: string }>;
    pagina: TextosPagina;
  };
  leitura: Record<Janela, Record<Filtro, Record<string, { secoes: { presenca: SecaoLida } } | undefined>>>;
}

// As versões da leitura que este app sabe desenhar. Versão nova do cálculo que mude a forma sobe o número, e o app
// recusa com aviso em vez de desenhar errado.
export const VERSOES_CONHECIDAS = [3];

export type Conferencia = { ok: true; leitura: Leitura } | { ok: false; motivo: string };

function objeto(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

// Confere o mínimo que a seção 1 precisa antes de desenhar. Não confere número por número: o que falta no meio vira
// "sem dado" na tela, como no painel estático.
export function conferirLeitura(bruta: unknown): Conferencia {
  if (!objeto(bruta)) return { ok: false, motivo: "O painel gravado não é um objeto." };
  const versao = bruta.versao;
  if (typeof versao !== "number" || !VERSOES_CONHECIDAS.includes(versao)) {
    return { ok: false, motivo: `O painel gravado está na versão ${String(versao)}, que este app ainda não sabe mostrar.` };
  }
  const textos = bruta.textos;
  if (!objeto(textos) || !objeto(textos.pagina) || !objeto(textos.perguntas) || !objeto(textos.ias)) {
    return { ok: false, motivo: "O painel gravado não traz os textos da página." };
  }
  for (const chave of ["janelas", "visao_geral", "leitura", "marca", "cobertura"]) {
    if (!objeto(bruta[chave])) return { ok: false, motivo: `O painel gravado não traz "${chave}".` };
  }
  if (!Array.isArray(bruta.motores) || bruta.motores.some((m) => typeof m !== "string")) {
    return { ok: false, motivo: 'O painel gravado não traz a lista de IAs ("motores").' };
  }
  return { ok: true, leitura: bruta as unknown as Leitura };
}
