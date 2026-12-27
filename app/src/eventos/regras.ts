import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import { ddmmaaaa, doDicionario, preencher } from "../painel/numeros";
import type { DadosDoEvento } from "./fonteEventos";
import T from "./textos.json";

// As regras da agenda de eventos, sem React: a conferência do que veio do banco, a ordem, os filtros, o que mudou numa correção
// e a tradução dos erros. As frases ficam em textos.json. Nulo é sempre "não encontrado", e nunca zero.

export interface Evento extends DadosDoEvento {
  id: number;
  fontes: string[];
  acompanhado: boolean;
  excluido_em: string | null;
  motivo_exclusao: string | null;
}

export interface Mudanca {
  quando: string;
  tipo: string;
  campos: Record<string, { de: unknown; para: unknown }>;
  por_email: string | null; // nulo: carga, robô ou SQL do dono
}

export const TETO_DE_ACOMPANHADOS = 30; // o mesmo de eventos.acompanhar_evento

// As listas fechadas do banco (os checks de eventos.eventos), na ordem em que aparecem no formulário.
export const SEGMENTOS = [
  "Agro e alimentos", "Cibersegurança", "Construção, imóveis e arquitetura", "Educação", "Empreendedorismo e negócios", "ESG e sustentabilidade",
  "Finanças e fintech", "IA e dados", "Indústria, energia e logística", "Jurídico e setor público", "Marketing, vendas e comunicação",
  "RH e liderança", "Saúde", "Tecnologia e software", "Turismo, eventos e hospitalidade", "Varejo e e-commerce",
];
export const FORMATOS = [
  "Congresso, summit ou conferência", "Feira ou exposição", "Fórum, seminário ou simpósio", "Meetup ou networking", "Palestra ou workshop",
  "Premiação", "Webinar ou live", "Outro",
];
export const UFS = "AC AL AM AP BA CE DF ES GO MA MG MS MT PA PB PE PI PR RJ RN RO RR RS SC SE SP TO".split(" ");

// 1. O que veio do banco -----------------------------------------------------------------------------------------------

/** O banco respondeu, mas não com o formato combinado. A tela avisa em vez de mostrar pela metade. */
export class FormatoInesperado extends Error {}

const DATAS = ["inicio", "fim", "prazo", "porta_conferida_em"];
const TEXTOS_OU_NULO = [
  "previsto", "cidade", "uf", "local", "modalidade", "segmento", "formato", "organizador", "data_origem", "observacao", "porta", "porta_situacao",
  "porta_link", "excluido_em", "motivo_exclusao",
];
const objeto = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const ehDia = (v: unknown) => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v);
const deTextos = (v: unknown) => Array.isArray(v) && v.every((x) => typeof x === "string");

/** Confere linha a linha. Coluna que não veio (undefined) é erro de formato: só o null do banco quer dizer "não encontrado". */
export function conferirEventos(linhas: unknown[]): Evento[] {
  for (const l of linhas) {
    const certo =
      objeto(l) &&
      typeof l.id === "number" &&
      [l.nome, l.link, l.perfil].every((v) => typeof v === "string" && v !== "") &&
      typeof l.acompanhado === "boolean" &&
      deTextos(l.fontes) &&
      deTextos(l.outros_segmentos) &&
      DATAS.every((c) => l[c] === null || ehDia(l[c])) &&
      TEXTOS_OU_NULO.every((c) => l[c] === null || typeof l[c] === "string");
    if (!certo) throw new FormatoInesperado("listar_eventos");
  }
  return linhas as Evento[];
}

export function conferirHistorico(linhas: unknown[]): Mudanca[] {
  for (const l of linhas) {
    const certo =
      objeto(l) &&
      typeof l.quando === "string" &&
      !Number.isNaN(Date.parse(l.quando)) &&
      typeof l.tipo === "string" &&
      (l.por_email === null || typeof l.por_email === "string") &&
      objeto(l.campos) &&
      Object.values(l.campos).every((c) => objeto(c) && "de" in c && "para" in c);
    if (!certo) throw new FormatoInesperado("listar_mudancas");
  }
  return linhas as Mudanca[];
}

// 2. Como cada coisa aparece -------------------------------------------------------------------------------------------

/** O nome de um código do banco. Código que a tela ainda não conhece aparece como veio, em vez de sumir. */
const nome = (dic: Record<string, string>, v: string) => doDicionario(dic, v) ?? v;
export const nomeDaPorta = (v: string) => nome(T.portas, v);
export const nomeDaSituacao = (v: string) => nome(T.situacoes, v);
export const nomeDaModalidade = (v: string) => nome(T.modalidades, v);
export const nomeDoPerfil = (v: string) => nome(T.perfis, v);

/** 2027 vira "2027"; 2027-04 vira "abril de 2027". */
export function mesPorExtenso(v: string): string {
  const mes = T.meses[Number(v.slice(5, 7)) - 1];
  return mes ? preencher(T.mes_do_ano, { mes, ano: v.slice(0, 4) }) : v.slice(0, 4);
}

/** A data do evento, ou null quando não foi encontrada nenhuma. */
export function quandoE(e: Pick<Evento, "inicio" | "fim" | "previsto">): string | null {
  if (e.inicio) return e.fim && e.fim !== e.inicio ? preencher(T.periodo, { de: ddmmaaaa(e.inicio), ate: ddmmaaaa(e.fim) }) : ddmmaaaa(e.inicio);
  return e.previsto ? preencher(T.sem_dia_certo, { quando: mesPorExtenso(e.previsto) }) : null;
}

/** A cidade com a UF. O evento online não tem cidade para procurar: aparece como online, e não como "não encontrada". */
export function ondeE(e: Pick<Evento, "cidade" | "uf" | "modalidade">): string | null {
  if (e.cidade) return e.uf ? `${e.cidade}, ${e.uf}` : e.cidade;
  return e.uf ?? (e.modalidade === "online" ? T.modalidades.online : null);
}

/** Só vira link o endereço http ou https sem usuário nem senha: o que vem antes do @ engana. */
export function linkSeguro(url: string | null): string | null {
  try {
    const u = new URL(url ?? "");
    return (u.protocol === "https:" || u.protocol === "http:") && !u.username && !u.password ? u.href : null;
  } catch {
    return null;
  }
}

const relogio = new Intl.DateTimeFormat("pt-BR", {
  timeZone: "America/Sao_Paulo", day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit",
});
export const diaEHora = (quando: string) => relogio.format(new Date(quando)).replace(",", "");

/** O valor de um campo do histórico em português. */
export function valorDoHistorico(campo: string, v: unknown): string {
  if (v === null || v === undefined || v === "" || (Array.isArray(v) && !v.length)) return T.vazio;
  if (Array.isArray(v)) return v.join(", ");
  if (typeof v === "boolean") return v ? T.sim : T.nao;
  const t = String(v);
  if (campo === "excluido_em") return diaEHora(t);
  if (ehDia(v)) return ddmmaaaa(t);
  if (campo === "previsto") return mesPorExtenso(t);
  const dic = { porta: T.portas, porta_situacao: T.situacoes, modalidade: T.modalidades, perfil: T.perfis }[campo];
  return dic ? nome(dic, t) : t;
}

const ORDEM_DOS_CAMPOS = Object.keys(T.campos);
/** O que uma linha do histórico conta. Excluir e restaurar mexem em dois campos do banco, e aparecem como uma ação só. */
export function linhasDaMudanca(m: Mudanca): string[] {
  const H = T.historico;
  const { excluido_em, motivo_exclusao, ...campos } = m.campos;
  const saida = m.tipo === "inclusao" ? [H.inclusao] : [];
  if (excluido_em) saida.push(excluido_em.para === null ? H.restauracao : preencher(H.exclusao, { motivo: valorDoHistorico("motivo_exclusao", motivo_exclusao?.para) }));
  for (const [campo, { de, para }] of Object.entries(campos).sort((a, b) => ORDEM_DOS_CAMPOS.indexOf(a[0]) - ORDEM_DOS_CAMPOS.indexOf(b[0])))
    saida.push(preencher(H.mudanca, { campo: nome(T.campos, campo), de: valorDoHistorico(campo, de), para: valorDoHistorico(campo, para) }));
  return saida;
}

// 3. Ordem e filtros ---------------------------------------------------------------------------------------------------

export const semAcento = (t: string) => t.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();

/** O evento com o que os filtros precisam já calculado: a lista inteira é varrida a cada tecla. */
export interface Item {
  e: Evento;
  ordem: string; // o dia; sem dia certo, depois dos dias do mesmo mês ou ano; sem data nenhuma, no fim
  de: string | null; // o primeiro e o último dia possíveis; nulos sem data nenhuma
  ate: string | null;
  texto: string;
  cidade: string;
  segmentos: string[];
  porta: string;
}

// Valores dos filtros que não são nome de nada do banco (nenhum texto do banco começa com espaço).
export const NAO_ENCONTRADO = " nao";
export const ONLINE = " online";
export const SEM_DATA = "9999";

const alfabetica = new Intl.Collator("pt-BR", { sensitivity: "base", numeric: true });

export function preparar(eventos: Evento[]): Item[] {
  return eventos
    .map((e): Item => {
      const p = e.previsto;
      const mes = p !== null && p.length > 4;
      return {
        e,
        ordem: e.inicio ?? (p === null ? SEM_DATA : `${p}-99`),
        de: e.inicio ?? (p === null ? null : mes ? `${p}-01` : `${p}-01-01`),
        ate: e.fim ?? e.inicio ?? (p === null ? null : mes ? `${p}-31` : `${p}-12-31`),
        texto: semAcento([e.nome, e.organizador, e.cidade, e.local].filter(Boolean).join("\n")),
        cidade: e.cidade ? semAcento(e.cidade) : e.modalidade === "online" ? ONLINE : NAO_ENCONTRADO,
        segmentos: e.segmento || e.outros_segmentos.length ? [...new Set([...(e.segmento ? [e.segmento] : []), ...e.outros_segmentos])] : [NAO_ENCONTRADO],
        porta: e.porta ?? NAO_ENCONTRADO,
      };
    })
    .sort((a, b) => (a.ordem < b.ordem ? -1 : a.ordem > b.ordem ? 1 : alfabetica.compare(a.e.nome, b.e.nome) || a.e.id - b.e.id));
}

/** O grupo do evento na agenda: "2027-04", "2027" (só o ano) ou SEM_DATA. */
export const grupoDe = (i: Item) => (i.ordem === SEM_DATA ? SEM_DATA : i.ordem.length === 7 ? i.ordem.slice(0, 4) : i.ordem.slice(0, 7));
export const nomeDoGrupo = (g: string) => (g === SEM_DATA ? T.sem_data : g.length === 4 ? preencher(T.sem_mes, { ano: g }) : mesPorExtenso(g));

export type Quando = keyof typeof T.filtros.quando_opcoes;
export interface Filtros {
  busca: string;
  quando: Quando;
  de: string;
  ate: string;
  cidade: string;
  segmento: string;
  porta: string;
  acompanhados: boolean;
}
export const SEM_FILTRO: Filtros = { busca: "", quando: "futuros", de: "", ate: "", cidade: "", segmento: "", porta: "", acompanhados: false };
export const temFiltro = (f: Filtros) => (Object.keys(SEM_FILTRO) as (keyof Filtros)[]).some((k) => f[k] !== SEM_FILTRO[k]);
/** O intervalo pedido ao contrário não acha nada: a tela diz isso em vez de "nenhum evento". */
export const intervaloInvertido = (f: Filtros) => f.quando === "entre" && f.de !== "" && f.ate !== "" && f.de > f.ate;

function passaNaData(i: Item, f: Filtros, hoje: string): boolean {
  switch (f.quando) {
    case "todos":
      return true;
    case "futuros": // sem data nenhuma fica: pode ser do futuro
      return i.ate === null || i.ate >= hoje;
    case "passados":
      return i.ate !== null && i.ate < hoje;
    case "sem_dia":
      return i.e.inicio === null;
    case "entre": // basta um dia do evento cair no intervalo
      return i.ate !== null && (!f.de || i.ate >= f.de) && (!f.ate || i.de! <= f.ate);
  }
}

type Lista = "cidade" | "segmento" | "porta";
function passa(i: Item, f: Filtros, hoje: string, busca: string[], fora?: Lista): boolean {
  return (
    (!f.acompanhados || i.e.acompanhado) &&
    (fora === "cidade" || !f.cidade || i.cidade === f.cidade) &&
    (fora === "segmento" || !f.segmento || i.segmentos.includes(f.segmento)) &&
    (fora === "porta" || !f.porta || i.porta === f.porta) &&
    passaNaData(i, f, hoje) &&
    busca.every((p) => i.texto.includes(p))
  );
}
const palavras = (t: string) => semAcento(t).split(/\s+/).filter(Boolean);

export function filtrar(itens: Item[], f: Filtros, hoje: string): Item[] {
  const busca = palavras(f.busca);
  return itens.filter((i) => passa(i, f, hoje, busca));
}

/** As opções de um filtro com quantos eventos cada uma traria, contando os outros filtros. A opção escolhida nunca some. */
export function opcoes(itens: Item[], f: Filtros, hoje: string, lista: Lista): Array<{ valor: string; nome: string; n: number }> {
  const busca = palavras(f.busca);
  const n = new Map<string, number>();
  const nomes = new Map<string, string>();
  for (const i of itens) {
    const valores = lista === "segmento" ? i.segmentos : [i[lista]];
    for (const v of valores) if (!nomes.has(v)) nomes.set(v, nomeDaOpcao(lista, v, i.e));
    if (passa(i, f, hoje, busca, lista)) for (const v of valores) n.set(v, (n.get(v) ?? 0) + 1);
  }
  if (f[lista] && !n.has(f[lista])) n.set(f[lista], 0);
  const especial = (v: string) => v.startsWith(" ");
  return [...n]
    .map(([valor, quantos]) => ({ valor, nome: nomes.get(valor) ?? valor, n: quantos }))
    .sort((a, b) => Number(especial(a.valor)) - Number(especial(b.valor)) || alfabetica.compare(a.nome, b.nome));
}
function nomeDaOpcao(lista: Lista, v: string, e: Evento): string {
  if (v === ONLINE) return T.filtros.online_sem_cidade;
  if (v === NAO_ENCONTRADO) return lista === "segmento" ? T.vazio : T.vazia;
  return lista === "cidade" ? e.cidade! : lista === "porta" ? nomeDaPorta(v) : v;
}

// 4. Incluir e corrigir ------------------------------------------------------------------------------------------------

export type TipoDeData = "dia" | "previsto" | "nenhuma";
/** O formulário, tudo em texto. O previsto vai em ano e mês separados. */
export interface Rascunho extends Record<Exclude<keyof DadosDoEvento, "outros_segmentos" | "previsto">, string> {
  data: TipoDeData;
  ano: string;
  mes: string; // "" = mês não encontrado
  outros_segmentos: string[];
}
export type CampoDoRascunho = keyof Rascunho;

export function rascunhoDe(e: Evento | null): Rascunho {
  const t = (v: string | null | undefined) => v ?? "";
  return {
    nome: t(e?.nome), link: t(e?.link), cidade: t(e?.cidade), uf: t(e?.uf), local: t(e?.local), modalidade: t(e?.modalidade), segmento: t(e?.segmento),
    formato: t(e?.formato), perfil: e?.perfil ?? "mercado", organizador: t(e?.organizador), data_origem: t(e?.data_origem), observacao: t(e?.observacao),
    porta: t(e?.porta), porta_situacao: t(e?.porta_situacao), porta_link: t(e?.porta_link), prazo: t(e?.prazo), porta_conferida_em: t(e?.porta_conferida_em),
    data: e && !e.inicio ? (e.previsto ? "previsto" : "nenhuma") : "dia",
    inicio: t(e?.inicio), fim: t(e?.fim), ano: t(e?.previsto).slice(0, 4), mes: t(e?.previsto).slice(5, 7),
    outros_segmentos: [...(e?.outros_segmentos ?? [])],
  };
}

const LIMITES = { nome: 300, link: 2000, cidade: 100, local: 200, organizador: 200, data_origem: 100, observacao: 1000, porta_link: 2000 } as const;
export const limiteDe = (campo: string): number | undefined => (LIMITES as Record<string, number>)[campo];

export type Problema = keyof typeof T.formulario.problemas;
export type Problemas = Partial<Record<CampoDoRascunho, Problema>>;
export type Conferencia = { ok: true; dados: DadosDoEvento } | { ok: false; problemas: Problemas };

/** O banco junta os espaços e as quebras de linha: comparar sem isto mandaria correção que não corrige nada. */
const limpo = (t: string) => t.replace(/\s+/g, " ").trim();

/** Confere antes de mandar. "digitados" são os campos de data preenchidos pela metade: o navegador os entrega vazios, e sem isto a
 * data de um evento seria apagada em silêncio. "antes" é o evento na correção: o link que já estava gravado não trava os outros campos. */
export function conferir(r: Rascunho, digitados: readonly string[] = [], antes: Evento | null = null): Conferencia {
  const problemas: Problemas = {};
  const texto = (c: keyof typeof LIMITES): string | null => {
    const v = limpo(r[c]);
    if (v.length > LIMITES[c]) problemas[c] = "longo";
    return v || null;
  };
  const dia = (c: "inicio" | "fim" | "prazo" | "porta_conferida_em"): string | null => {
    if (digitados.includes(c) || (r[c] && (r[c] < "2020-01-01" || r[c] > "2039-12-31" || !ehDia(r[c])))) problemas[c] = "data";
    return r[c] || null;
  };
  const endereco = (c: "link" | "porta_link"): string | null => {
    const v = texto(c);
    // a primeira parte é o check do banco; "https:exemplo.test" e "HTTPS://" passam no navegador, e não nele
    if (v && v !== antes?.[c] && !problemas[c] && (!/^https?:\/\/\S+$/.test(v) || !linkSeguro(v))) problemas[c] = "link";
    return v;
  };
  const nomeDele = texto("nome");
  if (!nomeDele) problemas.nome = "nome";
  const link = endereco("link");
  if (!link) problemas.link = "link";
  let inicio: string | null = null;
  let fim: string | null = null;
  let previsto: string | null = null;
  if (r.data === "dia") {
    inicio = dia("inicio");
    fim = dia("fim");
    if (!inicio && !problemas.inicio) problemas.inicio = "inicio";
    if (inicio && fim && fim < inicio && !problemas.fim) problemas.fim = "fim";
  } else if (r.data === "previsto") {
    if (!r.ano) problemas.ano = "ano";
    previsto = r.mes ? `${r.ano}-${r.mes}` : r.ano;
  }
  const comPorta = r.porta !== "";
  const dados: DadosDoEvento = {
    nome: nomeDele ?? "",
    link: link ?? "",
    inicio,
    fim,
    previsto,
    cidade: texto("cidade"),
    uf: r.uf || null,
    local: texto("local"),
    modalidade: r.modalidade || null,
    segmento: r.segmento || null,
    outros_segmentos: r.outros_segmentos.filter((s) => s !== r.segmento),
    formato: r.formato || null,
    perfil: r.perfil,
    organizador: texto("organizador"),
    data_origem: texto("data_origem"),
    observacao: texto("observacao"),
    porta: r.porta || null,
    // sem porta, o formulário esconde estes três, e o banco também não os aceita
    porta_situacao: comPorta ? r.porta_situacao || null : null,
    porta_link: comPorta ? endereco("porta_link") : null,
    prazo: comPorta ? dia("prazo") : null,
    porta_conferida_em: dia("porta_conferida_em"),
  };
  return Object.keys(problemas).length ? { ok: false, problemas } : { ok: true, dados };
}

/** "a" é o que está gravado, e "b" o que sai do formulário, já limpo. A carga
 * pode gravar texto com espaço sobrando, e isso não é correção de ninguém. */
const igual = (a: unknown, b: unknown) =>
  Array.isArray(a) && Array.isArray(b) ? [...a].sort().join("\n") === [...b].sort().join("\n") : (typeof a === "string" ? limpo(a) || null : a) === b;

/** Só o que mudou vai ao banco: assim duas pessoas corrigem campos diferentes sem uma apagar o que a outra escreveu. */
export function oQueMudou(evento: Evento, dados: DadosDoEvento): Partial<DadosDoEvento> {
  // o formulário nunca repete o segmento principal entre os outros; se a base repete, isso não é correção de ninguém
  const antes = { ...evento, outros_segmentos: evento.outros_segmentos.filter((s) => s !== evento.segmento) };
  return Object.fromEntries(Object.entries(dados).filter(([k, v]) => !igual(antes[k as keyof DadosDoEvento], v)));
}

/** No evento novo, só o que foi preenchido. */
export const preenchidos = (dados: DadosDoEvento): Partial<DadosDoEvento> =>
  Object.fromEntries(Object.entries(dados).filter(([, v]) => v !== null && !(Array.isArray(v) && !v.length)));

// Palavras que não distinguem um evento do outro: sem elas, "Congresso Brasileiro de Saúde" pareceria com todo congresso.
const COMUNS = new Set(["congresso", "brasileiro", "brasileira", "brasil", "nacional", "internacional", "evento", "encontro", "forum", "feira", "summit", "conferencia", "seminario", "semana", "edicao"]);
const distintas = (t: string) =>
  new Set(semAcento(t).split(/[^\p{L}\p{N}]+/u).filter((p) => p.length > 2 && !/^\d+$/.test(p) && !COMUNS.has(p)));

/** Eventos de nome parecido com o digitado: todas as palavras próprias do nome mais curto estão no outro. O banco só recusa o nome
 * igual, na mesma data e cidade; isto avisa antes, e não impede de gravar. */
export function parecidos(eventos: Evento[], digitado: string, menos?: number): Evento[] {
  const a = distintas(digitado);
  if (!a.size) return [];
  return eventos
    .filter((e) => {
      if (e.id === menos) return false;
      const b = distintas(e.nome);
      const [menor, maior] = a.size <= b.size ? [a, b] : [b, a];
      return menor.size > 0 && (menor.size > 1 || maior.size === 1) && [...menor].every((p) => maior.has(p));
    })
    .slice(0, 5);
}

// 5. Erros -------------------------------------------------------------------------------------------------------------

export type EstadoDeErro = "nao_ligado" | "sem_acesso" | "formato" | "falhou";
export function erroDeLeitura(e: unknown): EstadoDeErro {
  if (e instanceof FormatoInesperado) return "formato";
  const codigo = e instanceof ErroDeLeitura ? e.codigo : undefined;
  // o esquema fora dos "Exposed schemas", ou a função que ainda não existe
  if (codigo === "PGRST106" || codigo === "PGRST202") return "nao_ligado";
  return codigo === "42501" ? "sem_acesso" : "falhou";
}

/** O erro da gravação em português. O id vem no evento repetido, para a tela levar até ele; "reler" diz que a lista na tela está velha.
 * "corrigindo" muda a frase do check: o formulário já conferiu cada campo, e o que sobra é a combinação com o que outra pessoa gravou
 * no meio. Código que a tela não conhece vira a frase geral, e nunca o texto do banco. */
export function erroDeGravacao(e: unknown, corrigindo = false): { frase: string; id?: number; reler?: true } {
  const E = T.erros;
  const codigo = e instanceof ErroDeGravacao ? e.codigo : undefined;
  switch (codigo) {
    case "23505": {
      const id = /^id (\d+)$/.exec((e as ErroDeGravacao).detalhe ?? "")?.[1];
      return id ? { frase: E.repetido, id: Number(id) } : { frase: E.repetido_agora, reler: true };
    }
    case "42501":
      return { frase: E.sem_acesso };
    case "P0002":
      return { frase: E.sumiu, reler: true };
    case "54000":
      return { frase: preencher(E.teto, { n: String(TETO_DE_ACOMPANHADOS) }) };
    case "22007":
    case "22008":
      return { frase: E.data };
    case "23502":
      return { frase: E.falta };
    case "22P02":
      return { frase: E.regra };
    case "23514":
      return { frase: corrigindo ? E.regra_na_correcao : E.regra, reler: true };
    case "PGRST106":
    case "PGRST202":
      return { frase: E.nao_ligado };
    default:
      return { frase: E.geral };
  }
}
