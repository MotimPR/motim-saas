import { blogSupabase, type FonteDoBlog } from "./blog/fonteBlog";
import { contasSupabase, type FonteDeContas } from "./contas/fonteContas";
import { eventosSupabase, type FonteDeEventos } from "./eventos/fonteEventos";
import { relacionamentoCriado, type DadosDaAbertura, type RelacionamentoCriado } from "./cockpit/aberturas";
import { CONVERSAS_POR_VEZ, type FonteDoChat } from "./cockpit/chat";
import type { DadosDaConversa, DadosDaReuniao, DadosDoRelacionamento } from "./cockpit/edicao";
import { supabase } from "./supabase";

// De onde os módulos leem. Em produção, só as funções do banco: o Presença em IA por geo.listar_rodadas e geo.ler_painel
// (migração saas_geo_3, MOT-422), os Links de PR por clipping.listar_materias (migração saas_clipping_1, MOT-430) e, para
// escolher o cliente e gravar, clipping.listar_clientes, clipping.incluir_materia e clipping.corrigir_materia (migração
// saas_clipping_2, MOT-479), a audiência dos veículos por clipping.listar_audiencias (migração saas_clipping_6, MOT-514),
// o Cockpit
// de pré-vendas por cockpit.ler_painel_do_dia (migração cockpit_1, MOT-455) e cockpit.ler_fila_do_dia (migração cockpit_2,
// MOT-477), e os Sinais por cockpit.ler_sinais (migração saas_sinais_1, MOT-556). A conta logada não tem select direto em
// tabela nenhuma de geo, de clipping nem do banco_central. A exceção é o histórico do chat do Cockpit (MOT-552), lido das
// tabelas saas.chat_*, que o membro só pode ler (migração saas_chat_1). No modo de demonstração (npm run dev:demo), um
// arquivo local inventado.

export interface Rodada {
  marca: string;
  rodada: string;
  gravada_em: string;
  painel_gerado_em: string | null;
}

export interface Painel {
  marca: string;
  rodada: string;
  versao_calculo: string;
  gerado_em: string;
  leitura: unknown;
}

// Uma matéria do cadastro, com o veículo e a última checagem de link vivo (os quatro últimos campos, nulos se a matéria
// nunca foi checada). São as colunas de clipping.listar_materias que a tela usa; a função devolve outras, ignoradas aqui.
export interface Materia {
  id: number;
  veiculo: string;
  url_original: string;
  titulo: string | null;
  publicado_em: string;
  tipo_conteudo: string;
  checada_em: string | null;
  resultado: string | null;
  status_http: number | null;
  url_final: string | null;
}

// Uma medição de audiência de um veículo (clipping.listar_audiencias, MOT-514): o veículo é o mesmo nome de Materia.veiculo,
// e o mês de referência vem no dia 1 (AAAA-MM-01). Qual medição vale no mês do relatório é regra de links/mes.ts. site e base
// (o site medido e a base de país do Semrush) vêm da saas_clipping_7 (MOT-541); sem ela no banco, faltam.
export interface Audiencia {
  veiculo: string;
  metrica: string; // trafego_de_busca, visitantes_unicos, visitas ou circulacao
  mes_referencia: string;
  valor: number | string;
  fonte: string;
  site?: string | null;
  base?: string | null;
}

// O tier efetivo de uma matéria (clipping.listar_tiers, MOT-519), pela regra das camadas do banco: o da matéria, senão a
// exceção do cliente, senão a do setor, senão o padrão do veículo. Tudo nulo quando nenhuma camada tem tier.
export interface TierDaMateria {
  materia_id: number;
  tier: number | null;
  subtipo_tier2: string | null; // especializado ou regional_premium; nulo fora do tier 2, e no 2 que veio só da matéria
  camada: string | null; // materia, cliente, setor ou veiculo
}

// Quem participou de cada matéria e de que pauta ela veio (MOT-512), com os cadastros do cliente: as três leituras que o mês
// pronto usa em Entrevistas, Por porta-voz e Por pauta.
export interface ParticipacaoDaMateria {
  materia_id: number;
  participacao: string | null; // entrevista, citacao_de_material, mencao ou artigo_assinado; nulo = não classificada
  pauta_id: number | null;
  porta_vozes: Array<{ id: number; papel: string }>; // papel: entrevistado, citado_de_material, autor ou mencionado
}
export interface PortaVoz {
  id: number;
  nome: string;
  cargo: string | null;
  ativo: boolean;
}
export interface Pauta {
  id: number;
  nome: string;
  origem: string; // proativa, reativa, oportunidade ou espontanea
  ativa: boolean;
}
export interface CadastroDoCliente {
  participacoes: ParticipacaoDaMateria[];
  portaVozes: PortaVoz[];
  pautas: Pauta[];
}

// As metas do cliente (MOT-515). Uma linha por meta de cada ciclo (clipping.listar_metas); ciclo sem meta vem numa linha só, com
// o indicador nulo. O e-mail nulo é conta apagada ou linha gravada sem conta.
export interface LinhaDeMeta {
  ciclo_id: number;
  inicio: string; // AAAA-MM-DD
  fim: string;
  meses: number;
  indicador: string | null;
  valor: number | null;
  ritmo_mensal: number | string | null; // a meta ÷ os meses do ciclo
  em_contagem: boolean | null; // ritmo abaixo de 2: a tela mostra a contagem, e não o percentual
  criado_em: string | null;
  atualizado_em: string | null;
  criado_por_email: string | null;
  atualizado_por_email: string | null;
}
// Uma mudança de ciclo ou de meta (clipping.listar_historico_de_metas), na ordem em que foi gravada. Cadastro tem os "antes"
// nulos; retirada, os "depois".
export interface MudancaDeMeta {
  mudado_em: string;
  origem: string;
  objeto: string; // ciclo ou meta
  ciclo_id: number;
  indicador: string | null;
  valor_antes: number | null;
  valor_depois: number | null;
  inicio_antes: string | null;
  fim_antes: string | null;
  inicio_depois: string | null;
  fim_depois: string | null;
  motivo: string | null;
  mudado_por_email: string | null;
}
export interface MetasDoCliente {
  linhas: LinhaDeMeta[];
  historico: MudancaDeMeta[];
}

// Um cliente atendido (clipping.listar_clientes): o slug de clipping.materias.marca, o nome da tela e quantas matérias não
// excluídas ele tem.
export interface Cliente {
  marca: string;
  nome: string;
  materias: number;
}

// O que a tela grava numa matéria (clipping.incluir_materia e clipping.corrigir_materia). A URL canônica, o veículo por
// nome, quem lançou e a recusa do link repetido são do banco.
export interface DadosDaMateria {
  veiculo: string;
  url: string;
  titulo: string;
  publicado_em: string; // AAAA-MM-DD
  tipo_conteudo: string;
  midia: string | null;
  tier: number | null;
  alcance: number | null;
  alcance_fonte: string | null;
  backlink: boolean | null;
}

// O que a Edge Function ler-pagina-materia devolve (MOT-482): o título, o nome do site e a data que a página traz, ou o
// motivo de não ter lido. "sem_acesso" e "indisponivel" são da tela: a conta não é membro, ou a função não respondeu.
export type LeituraDaPagina =
  | { ok: true; url_final: string; titulo: string | null; site: string | null; publicado_em: string | null }
  | { ok: false; motivo: string; status?: number };

export interface Fonte {
  listarRodadas(): Promise<Rodada[]>;
  lerPainel(marca: string, rodada: string): Promise<Painel | null>;
  listarMaterias(marca: string): Promise<Materia[]>;
  // As medições de audiência dos veículos do cliente. Banco ainda sem a função (o app pode ser publicado antes da
  // migração): lista vazia, que a tela mostra como "sem dado". Outro erro é ErroDeLeitura.
  listarAudiencias(marca: string): Promise<Audiencia[]>;
  // O tier efetivo de cada matéria do cliente. Banco ainda sem a função é ErroDeLeitura, como qualquer outro erro: a tela
  // diz que não leu, em vez de calcular por conta própria um tier que pode divergir do banco.
  listarTiers(marca: string): Promise<TierDaMateria[]>;
  // As participações, os porta-vozes e as pautas do cliente; uma leitura que falhe derruba as três, porque uma sem as outras
  // mostraria número sem nome.
  lerCadastro(marca: string): Promise<CadastroDoCliente>;
  // As metas do cliente, com o histórico: uma leitura que falhe derruba as duas, porque quem cadastrou o ciclo e o que já foi
  // retirado só estão no histórico.
  lerMetas(marca: string): Promise<MetasDoCliente>;
  // A escrita das metas (saas_clipping_9, MOT-515), só para membro; erro do banco vira ErroDeGravacao. Datas em AAAA-MM-DD. O
  // valor nulo, no banco, tira a meta: por isso retirar é outro método, e definirMeta só aceita número.
  definirCiclo(marca: string, inicio: string, fim: string): Promise<number>;
  corrigirCiclo(id: number, inicio: string, fim: string, motivo: string): Promise<number>;
  definirMeta(ciclo: number, indicador: string, valor: number, motivo: string | null): Promise<void>;
  retirarMeta(ciclo: number, indicador: string, motivo: string): Promise<void>;
  // Os clientes, por nome; nenhum para quem não é membro.
  listarClientes(): Promise<Cliente[]>;
  // Lança uma matéria no cliente e devolve o id; erro do banco vira ErroDeGravacao, com o código.
  incluirMateria(marca: string, dados: DadosDaMateria): Promise<number>;
  // Corrige uma matéria não excluída e devolve o id.
  corrigirMateria(id: number, dados: DadosDaMateria): Promise<number>;
  // Lê a página do link para o formulário preencher (MOT-482). Não lança erro: o motivo vem na leitura. Opcional: sem
  // ela, o formulário não oferece a leitura.
  lerPaginaDaMateria?(url: string): Promise<LeituraDaPagina>;
  // O JSON do Cockpit para o dia (AAAA-MM-DD), ou para ontem em São Paulo com null; null se a função não devolveu linha
  // (quem não é membro). O formato se confere na tela (cockpit/painel.ts).
  lerCockpit(dia: string | null): Promise<unknown | null>;
  // O JSON da Fila de hoje do Cockpit para o dia (AAAA-MM-DD), ou para hoje em São Paulo com null; null se a função não
  // devolveu linha (quem não é membro). Traz nome e contato, só para membro (decisão do Felipe, 17/12/2026, MOT-477). O
  // formato se confere na tela (cockpit/fila.ts).
  lerFila(dia: string | null): Promise<unknown | null>;
  // O JSON de Relacionamentos do Cockpit (MOT-496) para o dia (AAAA-MM-DD), ou para hoje em São Paulo com null; null se
  // a função não devolver linha (quem não é membro). O formato se confere na tela (cockpit/relacionamentos.ts).
  lerRelacionamentos(dia: string | null): Promise<unknown | null>;
  // Grava os campos editáveis de um relacionamento (cockpit.gravar_relacionamento, migração cockpit_8, MOT-510) e devolve a
  // versão nova. A versão é a que a tela leu: se o registro mudou depois, o banco recusa (PT409). Erro é ErroDeGravacao.
  gravarRelacionamento(id: number, versao: number, dados: DadosDoRelacionamento): Promise<number>;
  // Registra uma conversa no relacionamento (cockpit.registrar_interacao, migração cockpit_8) e devolve o id dela.
  registrarInteracao(id: number, conversa: DadosDaConversa): Promise<number>;
  // Marca que a reunião não aconteceu e grava o próximo passo com dia no relacionamento, juntos
  // (cockpit.marcar_reuniao_nao_realizada, migração cockpit_12, MOT-569). false = a reunião foi marcada e o próximo passo
  // não foi gravado, porque o relacionamento não está mais disponível. Erro é ErroDeGravacao, e nada foi gravado.
  marcarReuniaoNaoRealizada(relacionamento: number, versao: number, dados: DadosDaReuniao): Promise<boolean>;
  // O JSON das aberturas que ainda não viraram relacionamento (cockpit.ler_aberturas, migração cockpit_9, MOT-561); null se a
  // função não devolver linha (quem não é membro). O formato se confere na tela (cockpit/aberturas.ts).
  lerAberturas(): Promise<unknown | null>;
  // Cria o relacionamento de uma abertura (cockpit.criar_relacionamento, migração cockpit_9). Se já existia, devolve o que
  // existe, com criado = false. Erro é ErroDeGravacao.
  criarRelacionamento(inscricao: number, dados: DadosDaAbertura): Promise<RelacionamentoCriado>;
  // O JSON das taxas do Cockpit (MOT-522) nos 30 dias até o dia (AAAA-MM-DD), ou até ontem em São Paulo com null; null se
  // a função não devolver linha (quem não é membro). O formato se confere na tela (cockpit/taxas.ts).
  lerTaxas(dia: string | null): Promise<unknown | null>;
  // O JSON do módulo Sinais (MOT-558): as empresas monitoradas e os sinais válidos hoje em São Paulo; null se a função não
  // devolver linha (quem não é membro). Traz nome, cargo e perfil de pessoa, só para membro. O formato se confere na tela
  // (sinais/sinais.ts).
  lerSinais(): Promise<unknown | null>;
  // O chat do Cockpit (MOT-552, contrato em cockpit/chat.ts). Opcional: sem ele, a tela não oferece o chat.
  chat?: FonteDoChat;
  // O módulo Blog (MOT-584, contrato em blog/fonteBlog.ts).
  blog?: FonteDoBlog;
  // A agenda de eventos do módulo Porta-vozes (P-MOT-28, contrato em eventos/fonteEventos.ts).
  eventos?: FonteDeEventos;
  // As contas do mesmo módulo: perfil e porta-vozes (MOT-586, contrato em contas/fonteContas.ts).
  contas?: FonteDeContas;
}

export class ErroDeLeitura extends Error {
  // O código do PostgREST, quando veio (PGRST106 = esquema fora dos "Exposed schemas"; PGRST202 = função que não existe).
  constructor(
    message: string,
    readonly codigo?: string,
  ) {
    super(message);
  }
}

// Erro do banco ao gravar. O código é o do Postgres, que a tela traduz; nos Relacionamentos, em cockpit/edicao.ts. Na matéria: 23505 (o link já está neste cliente;
// o detalhe traz "id N"), 22023 (endereço que não serve), 42501 (quem não é membro), 23503 (cliente que não existe),
// P0002 (matéria inexistente ou excluída), 23514 (um check da tabela).
export class ErroDeGravacao extends Error {
  constructor(
    message: string,
    readonly codigo?: string,
    readonly detalhe?: string,
  ) {
    super(message);
  }
}

function argumentos(dados: DadosDaMateria) {
  return {
    p_veiculo: dados.veiculo,
    p_url: dados.url,
    p_titulo: dados.titulo,
    p_publicado_em: dados.publicado_em,
    p_tipo_conteudo: dados.tipo_conteudo,
    p_midia: dados.midia,
    p_tier: dados.tier,
    p_alcance: dados.alcance,
    p_alcance_fonte: dados.alcance_fonte,
    p_backlink: dados.backlink,
  };
}

function idGravado(nome: string, data: unknown, error: { message: string; code?: string; details?: string } | null): number {
  if (error) throw new ErroDeGravacao(error.message, error.code, error.details ?? undefined);
  if (typeof data !== "number") throw new ErroDeGravacao(`${nome} não devolveu o id`);
  return data;
}

async function gravarMeta(ciclo: number, indicador: string, valor: number | null, motivo: string | null): Promise<void> {
  const { error } = await supabase()
    .schema("clipping")
    .rpc("definir_meta", { p_ciclo_id: ciclo, p_indicador: indicador, p_valor: valor, p_motivo: motivo });
  if (error) throw new ErroDeGravacao(error.message, error.code, error.details ?? undefined);
}

// A API do Supabase corta toda resposta no max_rows do projeto (1000 por padrão), sem erro nem aviso (MOT-468). Por isso
// a leitura de uma lista que pode crescer vai em páginas até vir uma página vazia. O próximo pedido começa depois das
// linhas que de fato chegaram, não depois do tamanho pedido: se o teto do projeto for menor que a página, nenhuma linha
// se perde. A ordem tem de ser estável na função do banco (clipping.listar_materias ordena por publicado_em e id). O teto
// de páginas só existe para não girar para sempre se o servidor ignorar o intervalo: estourou, é erro, nunca lista
// cortada em silêncio.
export const TAMANHO_DA_PAGINA = 1000;
export const TETO_DE_PAGINAS = 200;

type Pagina = PromiseLike<{ data: unknown; error: { message: string; code?: string } | null }>;

export async function lerEmPaginas<T>(nome: string, pedir: (de: number, ate: number) => Pagina): Promise<T[]> {
  const linhas: T[] = [];
  for (let pagina = 0; pagina < TETO_DE_PAGINAS; pagina++) {
    const { data, error } = await pedir(linhas.length, linhas.length + TAMANHO_DA_PAGINA - 1);
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (data !== null && !Array.isArray(data)) throw new ErroDeLeitura(`${nome} não devolveu uma lista`);
    const lote = (data ?? []) as T[];
    if (!lote.length) return linhas;
    linhas.push(...lote);
  }
  throw new ErroDeLeitura(`${nome} passou de ${TETO_DE_PAGINAS} páginas de leitura`);
}

// A resposta da função conferida campo a campo: o que não tiver o formato vira "indisponivel", nunca texto estranho no
// formulário.
export function leituraConferida(data: unknown): LeituraDaPagina {
  const texto = (v: unknown, max: number) => (typeof v === "string" && v.trim() ? v.trim().slice(0, max) : null);
  if (data === null || typeof data !== "object") return { ok: false, motivo: "indisponivel" };
  const d = data as Record<string, unknown>;
  if (d.ok === true && typeof d.url_final === "string") {
    // Segunda defesa (o servidor já confere): só AAAA-MM-DD exato e que existe no calendário.
    const bruto = typeof d.publicado_em === "string" ? d.publicado_em.trim() : "";
    const data = /^\d{4}-\d{2}-\d{2}$/.test(bruto) ? new Date(bruto + "T12:00:00Z") : null;
    const dia = data && !Number.isNaN(data.getTime()) && data.toISOString().slice(0, 10) === bruto ? bruto : null;
    return {
      ok: true,
      url_final: d.url_final,
      titulo: texto(d.titulo, 1000),
      site: texto(d.site, 200),
      publicado_em: dia,
    };
  }
  if (d.ok === false && typeof d.motivo === "string") {
    return typeof d.status === "number" ? { ok: false, motivo: d.motivo, status: d.status } : { ok: false, motivo: d.motivo };
  }
  return { ok: false, motivo: "indisponivel" };
}

export const fonteSupabase: Fonte = {
  async listarRodadas() {
    const { data, error } = await supabase().schema("geo").rpc("listar_rodadas");
    if (error) throw new ErroDeLeitura(error.message);
    return (data ?? []) as Rodada[];
  },
  async lerPainel(marca, rodada) {
    const { data, error } = await supabase().schema("geo").rpc("ler_painel", { p_marca: marca, p_rodada: rodada });
    if (error) throw new ErroDeLeitura(error.message);
    const linhas = (data ?? []) as Painel[];
    return linhas[0] ?? null;
  },
  async listarMaterias(marca) {
    return lerEmPaginas<Materia>("clipping.listar_materias", (de, ate) =>
      supabase().schema("clipping").rpc("listar_materias", { p_marca: marca }).range(de, ate),
    );
  },
  async listarAudiencias(marca) {
    try {
      return await lerEmPaginas<Audiencia>("clipping.listar_audiencias", (de, ate) =>
        supabase().schema("clipping").rpc("listar_audiencias", { p_marca: marca }).range(de, ate),
      );
    } catch (e) {
      if (e instanceof ErroDeLeitura && e.codigo === "PGRST202") return [];
      throw e;
    }
  },
  async listarTiers(marca) {
    return lerEmPaginas<TierDaMateria>("clipping.listar_tiers", (de, ate) =>
      supabase().schema("clipping").rpc("listar_tiers", { p_marca: marca }).range(de, ate),
    );
  },
  async lerCadastro(marca) {
    const ler = <T>(funcao: string) =>
      lerEmPaginas<T>("clipping." + funcao, (de, ate) => supabase().schema("clipping").rpc(funcao, { p_marca: marca }).range(de, ate));
    const [participacoes, portaVozes, pautas] = await Promise.all([
      ler<ParticipacaoDaMateria>("listar_participacoes"),
      ler<PortaVoz>("listar_porta_vozes"),
      ler<Pauta>("listar_pautas"),
    ]);
    return { participacoes, portaVozes, pautas };
  },
  async lerMetas(marca) {
    const ler = <T>(funcao: string) =>
      lerEmPaginas<T>("clipping." + funcao, (de, ate) => supabase().schema("clipping").rpc(funcao, { p_marca: marca }).range(de, ate));
    const [linhas, historico] = await Promise.all([ler<LinhaDeMeta>("listar_metas"), ler<MudancaDeMeta>("listar_historico_de_metas")]);
    return { linhas, historico };
  },
  async definirCiclo(marca, inicio, fim) {
    const { data, error } = await supabase().schema("clipping").rpc("definir_ciclo", { p_marca: marca, p_inicio: inicio, p_fim: fim });
    return idGravado("clipping.definir_ciclo", data, error);
  },
  async corrigirCiclo(id, inicio, fim, motivo) {
    const { data, error } = await supabase()
      .schema("clipping")
      .rpc("corrigir_ciclo", { p_id: id, p_inicio: inicio, p_fim: fim, p_motivo: motivo });
    return idGravado("clipping.corrigir_ciclo", data, error);
  },
  async definirMeta(ciclo, indicador, valor, motivo) {
    await gravarMeta(ciclo, indicador, valor, motivo);
  },
  async retirarMeta(ciclo, indicador, motivo) {
    await gravarMeta(ciclo, indicador, null, motivo);
  },
  async listarClientes() {
    const { data, error } = await supabase().schema("clipping").rpc("listar_clientes");
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (data !== null && !Array.isArray(data)) throw new ErroDeLeitura("clipping.listar_clientes não devolveu uma lista");
    return ((data ?? []) as Array<{ marca: string; nome: string; materias: number | string }>).map((c) => ({
      marca: c.marca,
      nome: c.nome,
      materias: Number(c.materias),
    }));
  },
  async incluirMateria(marca, dados) {
    const { data, error } = await supabase()
      .schema("clipping")
      .rpc("incluir_materia", { p_marca: marca, ...argumentos(dados) });
    return idGravado("clipping.incluir_materia", data, error);
  },
  async corrigirMateria(id, dados) {
    const { data, error } = await supabase()
      .schema("clipping")
      .rpc("corrigir_materia", { p_id: id, ...argumentos(dados) });
    return idGravado("clipping.corrigir_materia", data, error);
  },
  async lerPaginaDaMateria(url) {
    try {
      const { data, error } = await supabase().functions.invoke("ler-pagina-materia", { body: { url } });
      if (error) {
        const status = (error as { context?: { status?: unknown } }).context?.status;
        return { ok: false, motivo: status === 401 || status === 403 ? "sem_acesso" : "indisponivel" };
      }
      return leituraConferida(data);
    } catch {
      return { ok: false, motivo: "indisponivel" };
    }
  },
  async lerCockpit(dia) {
    const { data, error } = await supabase().schema("cockpit").rpc("ler_painel_do_dia", { p_dia: dia });
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (data !== null && !Array.isArray(data)) throw new ErroDeLeitura("cockpit.ler_painel_do_dia não devolveu uma lista");
    const linhas = (data ?? []) as Array<{ painel: unknown }>;
    return linhas[0]?.painel ?? null;
  },
  async lerFila(dia) {
    const { data, error } = await supabase().schema("cockpit").rpc("ler_fila_do_dia", { p_dia: dia });
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (data !== null && !Array.isArray(data)) throw new ErroDeLeitura("cockpit.ler_fila_do_dia não devolveu uma lista");
    const linhas = (data ?? []) as Array<{ fila: unknown }>;
    return linhas[0]?.fila ?? null;
  },
  async lerRelacionamentos(dia) {
    const { data, error } = await supabase().schema("cockpit").rpc("ler_relacionamentos", { p_dia: dia });
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (data !== null && !Array.isArray(data)) throw new ErroDeLeitura("cockpit.ler_relacionamentos não devolveu uma lista");
    const linhas = (data ?? []) as Array<{ relacionamentos: unknown }>;
    return linhas[0]?.relacionamentos ?? null;
  },
  async gravarRelacionamento(id, versao, dados) {
    const { data, error } = await supabase().schema("cockpit").rpc("gravar_relacionamento", {
      p_id: id,
      p_versao: versao,
      p_situacao: dados.situacao,
      p_proximo_passo: dados.proximo_passo,
      p_prometido: dados.prometido,
      p_responsavel: dados.responsavel,
      p_retomar_em: dados.retomar_em,
      p_retomar_mes: dados.retomar_mes,
    });
    return idGravado("cockpit.gravar_relacionamento", data, error);
  },
  async registrarInteracao(id, conversa) {
    const { data, error } = await supabase()
      .schema("cockpit")
      .rpc("registrar_interacao", { p_id: id, p_dia: conversa.dia, p_canal: conversa.canal, p_resumo: conversa.resumo });
    return idGravado("cockpit.registrar_interacao", data, error);
  },
  async marcarReuniaoNaoRealizada(relacionamento, versao, dados) {
    const { data, error } = await supabase().schema("cockpit").rpc("marcar_reuniao_nao_realizada", {
      p_reuniao: dados.reuniao,
      p_situacao_lida: dados.situacao_lida,
      p_motivo: dados.motivo,
      p_relacionamento: relacionamento,
      p_versao: versao,
      p_proximo_passo: dados.proximo_passo,
      p_retomar_em: dados.retomar_em,
    });
    if (error) throw new ErroDeGravacao(error.message, error.code, error.details ?? undefined);
    if (typeof data !== "boolean") throw new ErroDeGravacao("cockpit.marcar_reuniao_nao_realizada não disse se gravou");
    return data;
  },
  async lerAberturas() {
    const { data, error } = await supabase().schema("cockpit").rpc("ler_aberturas");
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (data !== null && !Array.isArray(data)) throw new ErroDeLeitura("cockpit.ler_aberturas não devolveu uma lista");
    const linhas = (data ?? []) as Array<{ aberturas: unknown }>;
    return linhas[0]?.aberturas ?? null;
  },
  async criarRelacionamento(inscricao, dados) {
    const { data, error } = await supabase()
      .schema("cockpit")
      .rpc("criar_relacionamento", { p_inscricao: inscricao, p_situacao: dados.situacao, p_motivo: dados.motivo });
    if (error) throw new ErroDeGravacao(error.message, error.code, error.details ?? undefined);
    return relacionamentoCriado(data);
  },
  async lerTaxas(dia) {
    const { data, error } = await supabase().schema("cockpit").rpc("ler_taxas", { p_dia: dia });
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (data !== null && !Array.isArray(data)) throw new ErroDeLeitura("cockpit.ler_taxas não devolveu uma lista");
    const linhas = (data ?? []) as Array<{ taxas: unknown }>;
    return linhas[0]?.taxas ?? null;
  },
  async lerSinais() {
    const { data, error } = await supabase().schema("cockpit").rpc("ler_sinais");
    if (error) throw new ErroDeLeitura(error.message, error.code);
    if (data !== null && !Array.isArray(data)) throw new ErroDeLeitura("cockpit.ler_sinais não devolveu uma lista");
    const linhas = (data ?? []) as Array<{ sinais: unknown }>;
    return linhas[0]?.sinais ?? null;
  },
  // Leitura tardia: fonteBlog.ts usa os erros deste arquivo, e um dos dois termina de carregar depois.
  get blog() {
    return blogSupabase;
  },
  get eventos() {
    return eventosSupabase;
  },
  get contas() {
    return contasSupabase;
  },
  chat: {
    async perguntar(texto, conversa, sinal) {
      // Com text/event-stream, o supabase-js devolve a resposta sem ler o corpo.
      const { data, error, response } = await supabase().functions.invoke("cockpit-chat", {
        body: conversa === null ? { texto } : { texto, conversa },
        signal: sinal,
      });
      if (!error && data instanceof Response && data.body) return { tipo: "fluxo", corpo: data.body };
      if (!response) return { tipo: "sem_conexao" };
      return { tipo: "recusa", status: response.status, corpo: await response.json().catch(() => null) };
    },
    async listarConversas(antesDe) {
      let pedido = supabase()
        .schema("saas")
        .from("chat_conversas")
        .select("id, criada_por, criada_em, titulo, chat_mensagens(autor_email)");
      if (antesDe !== null) pedido = pedido.lt("id", antesDe);
      const { data, error } = await pedido
        .order("id", { ascending: false })
        .limit(CONVERSAS_POR_VEZ)
        .order("id", { referencedTable: "chat_mensagens" }) // a primeira mensagem é sempre a pergunta de quem começou
        .limit(1, { referencedTable: "chat_mensagens" });
      if (error) throw new ErroDeLeitura(error.message, error.code);
      return data;
    },
    async listarMensagens(conversa) {
      return lerEmPaginas("saas.chat_mensagens", (de, ate) =>
        supabase()
          .schema("saas")
          .from("chat_mensagens")
          .select("id, papel, pergunta_id, autor_email, texto, criada_em, mascarada_em, chat_uso(situacao)")
          .eq("conversa_id", conversa)
          .order("id")
          .range(de, ate),
      );
    },
    async minhaConta() {
      const { data } = await supabase().auth.getSession();
      return data.session?.user.id ?? null;
    },
  },
};

// A ordem das rodadas, a mesma do Python (leitura.ultima_rodada) e de geo.listar_rodadas: dia mais novo primeiro; no
// mesmo dia, a sem sufixo (AAAA-MM-DD, a oficial) antes das de sufixo (conferência); entre as de sufixo, o texto em
// ordem decrescente, como o max do Python. A primeira da lista é a que o app abre.
export function compararRodadas(a: string, b: string): number {
  const da = a.slice(0, 10);
  const db = b.slice(0, 10);
  if (da !== db) return da < db ? 1 : -1;
  const oa = a.length === 10;
  const ob = b.length === 10;
  if (oa !== ob) return oa ? -1 : 1;
  return a < b ? 1 : a > b ? -1 : 0;
}

// As rodadas que têm painel, agrupadas por marca, cada lista na ordem de compararRodadas.
export function rodadasComPainel(rodadas: Rodada[]): Map<string, Rodada[]> {
  const porMarca = new Map<string, Rodada[]>();
  for (const r of rodadas) {
    if (!r.painel_gerado_em) continue;
    const lista = porMarca.get(r.marca) ?? [];
    lista.push(r);
    porMarca.set(r.marca, lista);
  }
  for (const lista of porMarca.values()) lista.sort((a, b) => compararRodadas(a.rodada, b.rodada));
  return porMarca;
}
