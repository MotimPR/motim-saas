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

// Para onde a métrica foi entre os dois períodos, decidido no Python (painel.direcao). O app não recalcula.
export type Direcao = "sobe" | "desce" | "estavel" | "sem_comparacao";
export const DIRECOES: Direcao[] = ["sobe", "desce", "estavel", "sem_comparacao"];

export interface Comparacao {
  est: number;
  baixo: number;
  alto: number;
  n: number;
  significativa: boolean;
  direcao: Direcao;
  anterior?: { dias: string; taxa: number | null; rodadas: number };
}

export interface ItemVisao {
  respostas: number;
  recusadas: number;
  dias: number;
  modelos: string[];
  metricas: Partial<Record<Metrica, Intervalo>>;
  sem_medida?: Metrica[];
  comparacao?: { insuficiente?: string; aviso_modelo?: string } & Partial<Record<Metrica, Comparacao | { insuficiente: string; direcao?: Direcao }>>;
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
// recusa com aviso em vez de desenhar errado. A 4 (MOT-420) só acrescenta os textos das seções 2 a 7 em
// textos.pagina; tudo o que a seção 1 lê tem a mesma forma da 3. A 5 (MOT-429) só acrescenta o bloco `relatorio`,
// do PDF para o cliente; o painel desenha uma 5 como uma 4.
export const VERSOES_CONHECIDAS = [3, 4, 5];

export type Conferencia = { ok: true; leitura: Leitura } | { ok: false; motivo: string };

function objeto(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

const JANELAS: Janela[] = ["ultima", "4sem", "tudo"];
const FILTROS: Filtro[] = ["sem_marca", "com_marca", "todas"];

class Falta extends Error {}

// Lê um caminho do JSON e exige o tipo; a falta vira Falta com o caminho, nunca uma exceção na hora de desenhar.
function em(raiz: unknown, caminho: string): unknown {
  let v: unknown = raiz;
  for (const parte of caminho.split(".")) {
    if (!objeto(v) || !(parte in v)) throw new Falta(caminho);
    v = v[parte];
  }
  return v;
}
function texto(raiz: unknown, caminho: string): void {
  if (typeof em(raiz, caminho) !== "string") throw new Falta(caminho);
}
function textos(raiz: unknown, base: string, chaves: readonly string[]): void {
  for (const c of chaves) texto(raiz, `${base}.${c}`);
}
function obj(raiz: unknown, caminho: string): Record<string, unknown> {
  const v = em(raiz, caminho);
  if (!objeto(v)) throw new Falta(caminho);
  return v;
}
function listaDeTextos(raiz: unknown, caminho: string, tamanho?: number): void {
  const v = em(raiz, caminho);
  if (!Array.isArray(v) || v.some((x) => typeof x !== "string") || (tamanho !== undefined && v.length !== tamanho)) {
    throw new Falta(caminho);
  }
}
function pares(raiz: unknown, caminho: string): void {
  const v = em(raiz, caminho);
  if (!Array.isArray(v) || !v.length || v.some((x) => !Array.isArray(x) || x.length !== 2 || x.some((y) => typeof y !== "string"))) {
    throw new Falta(caminho);
  }
}

// As métricas que aparecem em algum recorte da visão geral (na conta ou no "sem medida"): para cada uma, a seção 1 lê
// o nome e os textos de textos.pagina.presenca.metricas.
function metricasUsadas(vg: Record<string, unknown>): Set<Metrica> {
  const usadas = new Set<Metrica>(["mencionada"]);
  for (const porFiltro of Object.values(vg)) {
    if (!objeto(porFiltro)) continue;
    for (const porMotor of Object.values(porFiltro)) {
      if (!objeto(porMotor)) continue;
      for (const item of Object.values(porMotor)) {
        if (!objeto(item)) continue;
        const nomes = [...(objeto(item.metricas) ? Object.keys(item.metricas) : []), ...(Array.isArray(item.sem_medida) ? item.sem_medida : [])];
        for (const m of nomes) if ((METRICAS as string[]).includes(m as string)) usadas.add(m as Metrica);
      }
    }
  }
  return usadas;
}

// Cada comparação com número precisa trazer a direção pronta do Python (painel.direcao, combinado com a MOT-418 3b):
// o app pinta a mudança por ela e não decide sozinho.
function conferirDirecoes(vg: Record<string, unknown>): void {
  for (const [janela, porFiltro] of Object.entries(vg)) {
    if (!objeto(porFiltro)) continue;
    for (const [filtro, porMotor] of Object.entries(porFiltro)) {
      if (!objeto(porMotor)) continue;
      for (const [motor, item] of Object.entries(porMotor)) {
        if (!objeto(item) || !objeto(item.comparacao)) continue;
        for (const m of METRICAS) {
          const c = item.comparacao[m];
          if (!objeto(c) || "insuficiente" in c) continue;
          if (!DIRECOES.includes(c.direcao as Direcao)) throw new Falta(`visao_geral.${janela}.${filtro}.${motor}.comparacao.${m}.direcao`);
        }
      }
    }
  }
}

// Confere, antes de desenhar, toda chave que os seletores e a seção 1 leem. Não confere número por número: número que
// falta no meio vira "sem dado" na tela, como no painel estático. Texto que falta vira aviso, nunca tela em branco
// (revisão da #66, achado 1). O que escapar daqui e quebrar no desenho fica preso no limite de erro da seção que
// quebrou: os seletores e as outras seções ficam de pé (revisão da #66, A1).
export function conferirLeitura(bruta: unknown): Conferencia {
  if (!objeto(bruta)) return { ok: false, motivo: "O painel gravado não é um objeto." };
  const versao = bruta.versao;
  if (versao === undefined) return { ok: false, motivo: "O painel gravado não diz a versão do formato." };
  if (typeof versao !== "number" || !VERSOES_CONHECIDAS.includes(versao)) {
    return { ok: false, motivo: `O painel gravado está na versão ${String(versao)}, que este app ainda não sabe mostrar.` };
  }
  try {
    for (const chave of ["janelas", "visao_geral", "leitura", "cobertura"]) obj(bruta, chave);
    texto(bruta, "marca.nome");
    if (!Array.isArray(bruta.motores) || bruta.motores.some((m) => typeof m !== "string")) throw new Falta("motores");
    texto(bruta, "textos.perguntas.presenca");
    obj(bruta, "textos.ias");

    const R = "textos.pagina.recorte";
    texto(bruta, `${R}.frase`);
    textos(bruta, `${R}.rotulos`, ["janela", "filtro", "motor"]);
    for (const c of ["janela", "filtro", "motor"]) pares(bruta, `${R}.opcoes.${c}`);
    textos(bruta, `${R}.periodo`, JANELAS);
    const janela = em(bruta, `${R}.padrao.janela`);
    const filtro = em(bruta, `${R}.padrao.filtro`);
    if (!JANELAS.includes(janela as Janela)) throw new Falta(`${R}.padrao.janela`);
    if (!FILTROS.includes(filtro as Filtro)) throw new Falta(`${R}.padrao.filtro`);
    texto(bruta, `${R}.padrao.motor`);
    textos(bruta, `${R}.por_que`, ["titulo", "texto"]);

    const P = "textos.pagina.presenca";
    texto(bruta, `${P}.aba_rotulo`);
    conferirDirecoes(obj(bruta, "visao_geral"));
    for (const m of metricasUsadas(obj(bruta, "visao_geral"))) {
      textos(bruta, `${P}.metricas.${m}`, ["nome", "definicao", "mede", "conta", "fazer"]);
    }
    textos(bruta, `${P}.nota`, JANELAS);
    const troca = obj(bruta, `${P}.troca_modelo`);
    for (const [ia, t] of Object.entries(troca)) if (typeof t !== "string") throw new Falta(`${P}.troca_modelo.${ia}`);
    textos(bruta, `${P}.como_ler`, ["titulo", "mede", "conta", "fazer", "aqui"]);
    textos(bruta, `${P}.tabela`, ["titulo", "sem_modelo", "sem_medida", "oscilacao", "valor", "faixa", "mudanca", "anterior"]);
    listaDeTextos(bruta, `${P}.tabela.colunas`, 8);

    textos(bruta, "textos.pagina.regua", ["unidade", "aria", "sem_recorte", "sem_medida", "sem_valida", "somadas"]);
    textos(bruta, "textos.pagina.mudanca", ["sobe", "desce", "estavel", "sem_anterior", "sem_comparacao", "dica"]);
    listaDeTextos(bruta, "textos.pagina.unidades.ponto", 2);
    listaDeTextos(bruta, "textos.pagina.unidades.pergunta", 2);
  } catch (e) {
    if (e instanceof Falta) {
      return { ok: false, motivo: `O painel gravado veio num formato que este app não sabe mostrar (falta "${e.message}").` };
    }
    throw e;
  }
  return { ok: true, leitura: bruta as unknown as Leitura };
}
