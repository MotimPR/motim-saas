import { ErroDeGravacao, ErroDeLeitura, lerEmPaginas } from "../fonte";
import { supabase } from "../supabase";

// De onde a Coleta de notícias lê e onde grava (MOT-533): só as funções do esquema coleta. O estudo e o gasto são da
// migração saas_coleta_1; o resultado e as tarefas, da saas_coleta_2; a prontidão, o resumo e o pedido, da migração das
// leituras da tela. Quem pode o quê é do banco (nível 1 lê, 2 pede, 3 autoriza gasto): a tela só esconde o que ele recusaria.

export type Nivel = 0 | 1 | 2 | 3;
export type Situacao = "rascunho" | "estimado" | "aprovado" | "rodando" | "parado" | "concluido" | "cancelado";

export interface Prontidao {
  fornecedor_pronto: boolean;
  robo_ligado: boolean;
}

export interface GastoDoMes {
  mes: string; // AAAA-MM-01
  limite_usd: number;
  gasto_usd: number;
  fixos_usd: number;
  comprometido_usd: number; // o que os estudos autorizados ainda podem gastar
}

export interface Conta {
  estimativa: number;
  esperado_usd: number;
  maximo_usd: number;
  buscas: number;
  chamadas_max: number;
}

// Cada busca é de um grupo só, e quem diz é o banco. nome (notícias por nome ou por variação do nome) é o único que decide o completo;
// geral é complementar; porta_voz fica à parte. As cinco contagens depois de buscas somam buscas.
export const GRUPOS = ["nome", "geral", "porta_voz"] as const;
export interface Grupo {
  buscas: number;
  inteiras: number;
  cortadas: number;
  com_falha: number;
  pendentes: number;
  canceladas: number;
  lido_ate_o_fim: boolean;
  ate_a_pagina: number | null; // a menor última página entre as cortadas; nulo se nenhuma foi
  materias: number;
  a_mais: number; // as que os grupos anteriores não acharam
}

/** O que foi lido e achado, no estudo ou numa marca. Completo pode vir com buscas_com_falha: a falha foi na geral ou no porta-voz. */
export interface Leitura extends Record<(typeof GRUPOS)[number], Grupo> {
  completo: boolean;
  materias: number | null; // as do grupo nome; nulo se não está completo: falha nunca vira zero
  materias_parciais: number; // as mesmas, achadas até agora
  materias_total: number; // com as da geral e as de porta-voz
  buscas_com_falha: number;
}

export interface Estudo extends Leitura {
  id: number;
  titulo: string;
  situacao: Situacao;
  parada_motivo: string | null;
  pedido_por_email: string;
  pedido_em: string;
  meu: boolean;
  inicio: string;
  fim: string;
  marcas: string[]; // a primeira é a marca do estudo
  conta: Conta | null;
  conta_aprovada: boolean;
  precisa_de_conta_nova: boolean;
  precisa_de_ok: boolean; // a conta vigente espera o OK; pode ser verdadeiro com custo zero, depois de um custo acima da reserva
  autorizado_usd: number | null; // nulo se nunca houve OK
  gasto_usd: number;
  buscas: number;
  buscas_encerradas: number;
  buscas_com_problema: number; // falha em qualquer grupo, ou cortada no grupo nome
  marcas_sem_busca_por_nome: number;
  proxima_reserva_usd: number | null; // o que a próxima busca da fila reserva, por uma página; zero se segue sem reserva nova; nulo se não se sabe ou não há
}

export interface Consulta {
  marca: number;
  termo: string;
  tipo: "nome" | "variacao" | "porta_voz";
  busca: "noticias" | "geral";
  janelas: "mensal" | "unica";
  paginas: number;
  excluir: string[];
}
export interface Pedido {
  titulo: string;
  inicio: string;
  fim: string;
  marcas: string[];
  consultas: Consulta[];
}

export interface ResultadoDaMarca extends Leitura {
  marca_ordem: number;
  marca: string;
  sem_link: number;
}

export interface Achado {
  id: number;
  veiculo: string | null;
  titulo: string | null;
  publicado_em: string | null;
  data_texto: string | null;
  url: string | null;
  marcas: number[];
  fora_do_periodo: boolean;
}

export interface Tarefa {
  id: number;
  marca_ordem: number;
  termo: string;
  de: string | null;
  ate: string | null;
  desfecho: string | null;
  grupo: (typeof GRUPOS)[number];
  leitura: (typeof LEITURAS)[number];
  problema: boolean; // é o banco que diz, com a mesma regra de buscas_com_problema
}
const LEITURAS = ["inteira", "cortada", "falha", "pendente", "cancelada", "dividida"] as const;

export interface Evento {
  quando: string;
  tipo: string;
  detalhe: Record<string, unknown>;
  por_email: string | null;
}

// A resposta de aprovar e de iniciar: a recusa por dinheiro não é erro, vem com o motivo e os números do banco.
// Iniciar um estudo sem nada por buscar não começa: conclui.
export type Resposta = { ok: true; concluido?: true } | { ok: false; motivo: string; livre_usd: number | null; teto_usd: number | null };

export interface FonteDaColeta {
  nivel(): Promise<Nivel>;
  prontidao(): Promise<Prontidao>;
  gastoDoMes(): Promise<GastoDoMes>;
  listarEstudos(): Promise<Estudo[]>;
  lerPedido(id: number): Promise<Pedido>;
  listarEventos(id: number): Promise<Evento[]>;
  resultado(id: number): Promise<ResultadoDaMarca[]>;
  listarAchados(id: number): Promise<Achado[]>;
  listarTarefas(id: number): Promise<Tarefa[]>;
  pedir(p: Pedido): Promise<number>;
  planejar(id: number): Promise<void>;
  aprovar(id: number, estimativa: number, teto: number): Promise<Resposta>;
  iniciar(id: number): Promise<Resposta>;
  parar(id: number): Promise<void>;
  cancelar(id: number): Promise<void>;
}

// O formato se confere campo a campo: campo que falta ou veio com outro tipo é erro de leitura, nunca zero nem vazio.
type Linha = Record<string, unknown>;
const ruim = (campo: string): never => {
  throw new ErroDeLeitura(`coleta: ${campo} fora do formato`);
};
const objeto = (v: unknown, campo: string): Linha => (typeof v === "object" && v !== null && !Array.isArray(v) ? (v as Linha) : ruim(campo));
const lista = (v: unknown, campo: string): unknown[] => (Array.isArray(v) ? v : ruim(campo));
const texto = (l: Linha, k: string): string => (typeof l[k] === "string" ? (l[k] as string) : ruim(k));
const textoOuNulo = (l: Linha, k: string): string | null => (l[k] === null ? null : texto(l, k));
const logico = (l: Linha, k: string): boolean => (typeof l[k] === "boolean" ? (l[k] as boolean) : ruim(k));
const paraNumero = (v: unknown): number => (typeof v === "number" || (typeof v === "string" && v.trim() !== "") ? Number(v) : NaN);
const numero = (l: Linha, k: string): number => {
  const n = paraNumero(l[k]);
  return Number.isFinite(n) ? n : ruim(k);
};
const numeroOuNulo = (l: Linha, k: string): number | null => (l[k] === null ? null : numero(l, k));
const textos = (v: unknown, campo: string): string[] => lista(v, campo).map((x) => (typeof x === "string" ? x : ruim(campo)));
const dia = (l: Linha, k: string): string => (/^\d{4}-\d{2}-\d{2}$/.test(texto(l, k)) ? texto(l, k) : ruim(k));
const umDe = <V extends string>(l: Linha, k: string, aceitos: readonly V[]): V => aceitos.find((a) => a === l[k]) ?? ruim(k);

const SITUACOES = ["rascunho", "estimado", "aprovado", "rodando", "parado", "concluido", "cancelado"] as const;

export function lerGasto(v: unknown): GastoDoMes {
  const l = objeto(v, "gasto_do_mes");
  return {
    mes: dia(l, "mes"),
    limite_usd: numero(l, "limite_usd"),
    gasto_usd: numero(l, "gasto_usd"),
    fixos_usd: numero(l, "fixos_usd"),
    comprometido_usd: numero(l, "comprometido_usd"),
  };
}

function lerGrupo(l: Linha, k: string): Grupo {
  const g = objeto(l[k], k);
  return {
    buscas: numero(g, "buscas"),
    inteiras: numero(g, "inteiras"),
    cortadas: numero(g, "cortadas"),
    com_falha: numero(g, "com_falha"),
    pendentes: numero(g, "pendentes"),
    canceladas: numero(g, "canceladas"),
    lido_ate_o_fim: logico(g, "lido_ate_o_fim"),
    ate_a_pagina: numeroOuNulo(g, "ate_a_pagina"),
    materias: numero(g, "materias"),
    a_mais: numero(g, "a_mais"),
  };
}
function lerLeitura(l: Linha): Leitura {
  const completo = logico(l, "completo");
  const materias = numeroOuNulo(l, "materias");
  if (completo !== (materias !== null)) ruim("completo e materias"); // o número final só existe no completo
  return {
    completo,
    materias,
    materias_parciais: numero(l, "materias_parciais"),
    materias_total: numero(l, "materias_total"),
    buscas_com_falha: numero(l, "buscas_com_falha"),
    nome: lerGrupo(l, "nome"),
    geral: lerGrupo(l, "geral"),
    porta_voz: lerGrupo(l, "porta_voz"),
  };
}

export function lerEstudo(v: unknown): Estudo {
  const l = objeto(v, "resumo_dos_estudos");
  const estimativa = numeroOuNulo(l, "estimativa_id");
  return {
    id: numero(l, "id"),
    titulo: texto(l, "titulo"),
    situacao: umDe(l, "situacao", SITUACOES),
    parada_motivo: textoOuNulo(l, "parada_motivo"),
    pedido_por_email: texto(l, "pedido_por_email"),
    pedido_em: texto(l, "pedido_em"),
    meu: logico(l, "meu"),
    inicio: dia(l, "inicio"),
    fim: dia(l, "fim"),
    marcas: textos(l.marcas, "marcas"),
    conta:
      estimativa === null
        ? null
        : {
            estimativa,
            esperado_usd: numero(l, "custo_esperado_usd"),
            maximo_usd: numero(l, "custo_maximo_usd"),
            buscas: numero(l, "tarefas_da_conta"),
            chamadas_max: numero(l, "chamadas_max"),
          },
    conta_aprovada: logico(l, "estimativa_aprovada"),
    precisa_de_conta_nova: logico(l, "precisa_de_conta_nova"),
    precisa_de_ok: logico(l, "precisa_de_ok"),
    autorizado_usd: numeroOuNulo(l, "autorizado_usd"),
    gasto_usd: numero(l, "gasto_usd"),
    buscas: numero(l, "buscas"),
    buscas_encerradas: numero(l, "buscas_encerradas"),
    buscas_com_problema: numero(l, "buscas_com_problema"),
    marcas_sem_busca_por_nome: numero(l, "marcas_sem_busca_por_nome"),
    ...lerLeitura(l),
    proxima_reserva_usd: l.proxima_reserva_usd === undefined ? null : numeroOuNulo(l, "proxima_reserva_usd"), // sem ele, a tela só deixa de oferecer o valor menor
  };
}

export function lerPedido(v: unknown): Pedido {
  const l = objeto(v, "ler_pedido");
  return {
    titulo: texto(l, "titulo"),
    inicio: dia(l, "inicio"),
    fim: dia(l, "fim"),
    marcas: textos(l.marcas, "marcas"),
    consultas: lista(l.consultas, "consultas").map((x) => {
      const c = objeto(x, "consultas");
      return {
        marca: numero(c, "marca"),
        termo: texto(c, "termo"),
        tipo: umDe(c, "tipo", ["nome", "variacao", "porta_voz"]),
        busca: umDe(c, "busca", ["noticias", "geral"]),
        janelas: umDe(c, "janelas", ["mensal", "unica"]),
        paginas: numero(c, "paginas"),
        excluir: textos(c.excluir, "excluir"),
      };
    }),
  };
}

export function lerResultado(v: unknown): ResultadoDaMarca {
  const l = objeto(v, "resultado");
  return {
    marca_ordem: numero(l, "marca_ordem"),
    marca: texto(l, "marca"),
    sem_link: numero(l, "sem_link"),
    ...lerLeitura(l),
  };
}

export function lerAchado(v: unknown): Achado {
  const l = objeto(v, "listar_achados");
  return {
    id: numero(l, "id"),
    veiculo: textoOuNulo(l, "veiculo"),
    titulo: textoOuNulo(l, "titulo"),
    publicado_em: l.publicado_em === null ? null : dia(l, "publicado_em"),
    data_texto: textoOuNulo(l, "data_texto"),
    url: textoOuNulo(l, "url"),
    marcas: lista(l.marcas, "marcas").map((x) => (typeof x === "number" ? x : ruim("marcas"))),
    fora_do_periodo: logico(l, "fora_do_periodo"),
  };
}

function lerTarefa(v: unknown): Tarefa {
  const l = objeto(v, "listar_tarefas");
  return {
    id: numero(l, "id"),
    marca_ordem: numero(l, "marca_ordem"),
    termo: texto(l, "termo"),
    de: textoOuNulo(l, "de"),
    ate: textoOuNulo(l, "ate"),
    desfecho: textoOuNulo(l, "desfecho"),
    grupo: umDe(l, "grupo", GRUPOS),
    leitura: umDe(l, "leitura", LEITURAS),
    problema: logico(l, "problema"),
  };
}

function lerEvento(v: unknown): Evento {
  const l = objeto(v, "listar_eventos");
  return { quando: texto(l, "quando"), tipo: texto(l, "tipo"), detalhe: objeto(l.detalhe ?? {}, "detalhe"), por_email: textoOuNulo(l, "por_email") };
}

/** A recusa do banco, com os números que ele mandou: quanto resta no mês e quanto o estudo pede (em aprovar, o teto pedido; em
 * iniciar, o que falta gastar do OK). Com o mês já acima do limite ele não manda o comprometido. Fora do formato é erro, nunca "ok". */
export function lerResposta(v: unknown): Resposta {
  const l = objeto(v, "resposta");
  if (l.ok === true) return l.concluido === true ? { ok: true, concluido: true } : { ok: true };
  if (l.ok !== false) return ruim("ok");
  const n = (k: string) => (Number.isFinite(paraNumero(l[k])) ? paraNumero(l[k]) : null);
  const [limite, gasto, comprometido] = [n("limite_usd"), n("gasto_do_mes_usd"), n("comprometido_usd")];
  return {
    ok: false,
    motivo: texto(l, "motivo"),
    livre_usd: limite === null || gasto === null || (comprometido === null && gasto <= limite) ? null : Math.max(limite - gasto - (comprometido ?? 0), 0),
    teto_usd: n("teto_pedido_usd") ?? n("falta_gastar_usd"),
  };
}

const banco = () => supabase().schema("coleta");

async function ler(funcao: string, args?: Linha): Promise<unknown> {
  const { data, error } = await banco().rpc(funcao, args);
  if (error) throw new ErroDeLeitura(error.message, error.code);
  return data;
}
async function gravar(funcao: string, args: Linha): Promise<unknown> {
  const { data, error } = await banco().rpc(funcao, args);
  if (error) throw new ErroDeGravacao(error.message, error.code, error.details ?? undefined);
  return data;
}
// Lista vazia só com a lista vazia do banco: resposta sem corpo não é lista, e o leitor de páginas a recusa.
const emPaginas = async <T>(funcao: string, conferir: (v: unknown) => T, args?: Linha): Promise<T[]> =>
  (await lerEmPaginas<unknown>(`coleta.${funcao}`, async (de, ate) => {
    const { data, error } = await banco().rpc(funcao, args).range(de, ate);
    return { data: data ?? false, error };
  })).map(conferir);

export const coletaSupabase: FonteDaColeta = {
  async nivel() {
    const n = await ler("nivel_de_acesso");
    return n === 0 || n === 1 || n === 2 || n === 3 ? n : ruim("nivel_de_acesso");
  },
  async prontidao() {
    const l = objeto(await ler("prontidao"), "prontidao");
    return { fornecedor_pronto: logico(l, "fornecedor_pronto"), robo_ligado: logico(l, "robo_ligado") };
  },
  gastoDoMes: async () => lerGasto(await ler("gasto_do_mes")),
  listarEstudos: () => emPaginas("resumo_dos_estudos", lerEstudo),
  lerPedido: async (id) => lerPedido(await ler("ler_pedido", { p_estudo: id })),
  listarEventos: (id) => emPaginas("listar_eventos", lerEvento, { p_estudo: id }),
  resultado: (id) => emPaginas("resultado", lerResultado, { p_estudo: id }),
  listarAchados: (id) => emPaginas("listar_achados", lerAchado, { p_estudo: id }),
  listarTarefas: (id) => emPaginas("listar_tarefas", lerTarefa, { p_estudo: id }),
  async pedir(p) {
    const id = await gravar("pedir_estudo", {
      p_tipo: "por_nome",
      p_titulo: p.titulo,
      p_inicio: p.inicio,
      p_fim: p.fim,
      p_marcas: p.marcas,
      p_consultas: p.consultas,
    });
    if (typeof id !== "number") throw new ErroDeGravacao("coleta.pedir_estudo não devolveu o id");
    return id;
  },
  async planejar(id) {
    await gravar("planejar", { p_estudo: id });
  },
  aprovar: async (id, estimativa, teto) => lerResposta(await gravar("aprovar", { p_estudo: id, p_estimativa: estimativa, p_teto_usd: teto })),
  iniciar: async (id) => lerResposta(await gravar("iniciar", { p_estudo: id })),
  async parar(id) {
    await gravar("parar", { p_estudo: id });
  },
  async cancelar(id) {
    await gravar("cancelar", { p_estudo: id });
  },
};
