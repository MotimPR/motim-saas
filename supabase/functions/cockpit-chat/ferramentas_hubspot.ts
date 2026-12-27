// As duas ferramentas que leem o HubSpot (MOT-563): tarefas abertas e reuniões por etapa. Só leitura.
//
// A regra de LGPD, aplicada aqui, ANTES de qualquer coisa ir ao modelo:
//   1. Nome de pessoa nunca vem do HubSpot. De lá a function lê só ids, datas, tipo, dono e os sinais de bloqueio. Nome,
//      cargo e empresa vêm do banco, pela cockpit.conferir_contatos_do_hubspot, depois do filtro único.
//   2. Texto livre do HubSpot (título, nota, descrição, assunto ou corpo de e-mail, nome do negócio) não é pedido e não
//      sai daqui: PROPRIEDADES é a lista inteira do que se pede, e a saída é montada campo a campo, com valor conferido.
//   3. A tarefa de contato bloqueado sai inteira, das listas e das contagens: opt-out do HubSpot (hs_email_optout),
//      quer_conversar_com_a_motim diferente de "sim", base legal recusada na RD Station (rd_base_legal), pessoa de
//      cockpit.pessoas_bloqueadas(), chave com lápide, contato
//      que não deu para ler e tarefa com contatos demais. Na dúvida, sai. O modelo recebe o mesmo que receberia se a
//      tarefa não existisse. O contato que o HubSpot bloqueia também vai ao banco, com o sinal: é o banco que
//      tira os outros cadastros da mesma pessoa no HubSpot, e para isso todos os contatos vão numa chamada só, com os
//      que esta mesma pergunta já leu antes (se não cabem, a ferramenta não lê). O que isso não alcança: o cadastro
//      limpo que foi lido antes do bloqueado, porque o nome já foi ao modelo. Nenhum e-mail ou perfil é
//      cortado nem ignorado: se os de um contato não cabem na conferência (são muitos, ou longos demais), não vieram ou não
//      dá para ler, a ferramenta não lê. E se um dos três sinais nem vem na resposta do HubSpot (propriedade renomeada
//      ou arquivada), a ferramenta não lê.
//   4. Tarefa sem contato nenhum só soma em sem_contato. Tarefa com contato em que não achamos a pessoa no banco (ela não
//      está lá, ou o contato casa com mais de uma) só soma em sem_pessoa_no_banco. Nenhum dado do contato vai ao modelo.
//   5. Total só com leitura completa. Na leitura parcial a saída não tem total nenhum, só "lidas" e o aviso. As
//      atrasadas mostram no máximo as 200 mais recentes QUE PASSARAM no filtro, e só têm total se couberam todas: a
//      seção é a mesma com a tarefa de um bloqueado e sem ela.
//
// As reuniões são negócios do pipeline de pré-vendas, contados pela data em que entraram em três etapas (reunião
// agendada, reunião realizada e negócio perdido): só essas datas são pedidas, e a saída é só contagem, no total e por
// dia. O dia é o da mudança de etapa, e não o da reunião: a agenda não está aqui. Nenhuma propriedade de pessoa é lida, então esse número não passa pelo filtro (decisão do desenho, MOT-497),
// como o Painel.

import { ErroRpc, type Rpc } from "./banco.ts";
import { FalhaHubspot, type Hubspot } from "./hubspot.ts";

// As três etapas do pipeline de pré-vendas (930425192) que as reuniões contam (MOT-497). O HubSpot guarda, em cada
// negócio, a data de entrada em cada etapa, numa propriedade com o id da etapa no nome.
export const ETAPAS = [
  { nome: "agendadas", data: "hs_v2_date_entered_1427905129" }, // Reunião Agendada com Vendas
  { nome: "realizadas", data: "hs_v2_date_entered_1427905130" }, // Reunião Realizada com Vendas: o número oficial
  { nome: "negocios_perdidos", data: "hs_v2_date_entered_1427905134" }, // Negócio Perdido
] as const;
export type Etapa = (typeof ETAPAS)[number]["nome"];
export const DATA_DA_ETAPA = ETAPAS[1].data; // a da reunião realizada

// Os campos de onde saem as chaves do contato: é por elas que o banco acha o bloqueio e o outro cadastro da pessoa.
const CHAVES = {
  emails: ["email", "hs_additional_emails"],
  linkedin: ["hs_linkedin_url", "heyreachliurl", "lemlistlinkedinurl", "linkedin_profile_link"],
} as const;

// Tudo o que esta function pede ao HubSpot. Nenhuma propriedade de texto livre e nenhuma de e-mail enviado.
export const PROPRIEDADES = {
  tarefas: ["hs_task_type", "hs_task_status", "hs_timestamp", "hubspot_owner_id", "hs_task_sequence_id"],
  contatos: [
    ...CHAVES.emails, ...CHAVES.linkedin,
    "hs_email_optout", "quer_conversar_com_a_motim", "rd_base_legal",
  ],
  negocios: ETAPAS.map((e) => e.data),
} as const;

export const PAGINA = 200; // o máximo da busca do HubSpot
export const PAGINAS_DO_DIA = 2; // até 400 tarefas num dia; mais que isso, a ferramenta falha
export const DIAS_DE_ATRASO = 30; // atrasada há mais que isso não é lida: o mesmo corte da Fila de hoje
export const ATRASADAS_MOSTRADAS = 200; // dentro do corte, as mais recentes que passaram no filtro; mais que isso, a seção sai como parcial
export const PAGINAS_DE_ATRASADAS = 2; // lê até 400 para achar as 200: quantas o filtro tirou não muda o que a seção mostra
export const PAGINAS_DE_NEGOCIOS = 3;
export const TETO_CONTATOS_POR_TAREFA = 5;
export const LOTE_ASSOCIACOES = 1000;
export const LOTE_CONTATOS = 100;
export const TETO_DE_CONTATOS = 1000; // o teto da função do banco: todos os contatos vão numa chamada só
export const EMAILS_POR_CONTATO = 50; // também o teto da função do banco; se um contato soma mais que isso, a ferramenta não lê
export const PERFIS_POR_CONTATO = 10; // também o teto da função do banco: são 4 campos, e o que vem torto conta também o recuperado
export const LETRAS_POR_CHAVE = 500; // também o teto da função do banco, para cada e-mail e cada perfil

const DIA = { type: "string", description: "Dia no formato AAAA-MM-DD, no horário de São Paulo." };

export const FERRAMENTAS_HUBSPOT = [
  {
    name: "hubspot_tarefas",
    description:
      "As tarefas abertas (não concluídas) do HubSpot, do time inteiro: as que vencem em um dia e as atrasadas dos 30 dias anteriores (venceram antes desse dia; se o dia é futuro, antes de hoje), com contagem por tipo e por dono e, quando o contato está no banco da Motim, o nome, o cargo e a empresa. Atrasada há mais de 30 dias não é lida: ao falar das atrasadas, diga que são as dos últimos 30 dias. Tarefa sem nenhum contato ligado só entra em sem_contato, e tarefa com contato em que não achamos a pessoa no banco, só em sem_pessoa_no_banco. Ficam de fora as tarefas de quem pediu para não ser abordado e as que não deu para conferir, então o número pode ser menor que o da tela do HubSpot. Não traz o título nem o texto da tarefa. Leitura parcial não tem total: diga que é parcial. Sem o dia, usa hoje.",
    input_schema: { type: "object", properties: { dia: DIA }, additionalProperties: false },
  },
  {
    name: "hubspot_reunioes",
    description:
      "As reuniões segundo o HubSpot, que é o número oficial: quantos negócios do pipeline de pré-vendas entraram em cada etapa em um período de até 31 dias, no total e por dia. As etapas: reunião agendada com Vendas (agendadas), reunião realizada com Vendas (realizadas) e negócio perdido (negocios_perdidos). O dia é o da mudança de etapa no HubSpot, e não o dia em que a reunião acontece: não é a agenda. Só contagem, sem nomes, de todos os negócios. Use quando perguntarem quantas reuniões foram agendadas ou realizadas. As pedidas, ainda sem data marcada, não estão aqui.",
    input_schema: {
      type: "object",
      properties: {
        de: { ...DIA, description: "Primeiro dia do período, AAAA-MM-DD." },
        ate: { ...DIA, description: "Último dia do período, AAAA-MM-DD, incluído." },
      },
      required: ["de", "ate"],
      additionalProperties: false,
    },
  },
] as const;

// lidos = os contatos que esta pergunta já leu no HubSpot, com o sinal de bloqueio de quando foram lidos
export type Contexto = { hubspot: Hubspot; rpc: Rpc; pergunta: number; agora: () => number; lidos: Map<string, Contato> };
export type Saida = { texto: string; pessoas: number[] };

// Datas no horário de São Paulo ---------------------------------------------------------------------------------------

const FUSO = "America/Sao_Paulo";
const DIA_MS = 86_400_000;

function partesEmSP(ms: number): Record<string, number> {
  const f = new Intl.DateTimeFormat("en-US", {
    timeZone: FUSO, hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit",
  });
  return Object.fromEntries(f.formatToParts(ms).filter((p) => p.type !== "literal").map((p) => [p.type, Number(p.value)]));
}

const dois = (n: number): string => String(n).padStart(2, "0");

export function diaEmSP(ms: number): string {
  const p = partesEmSP(ms);
  return `${p.year}-${dois(p.month)}-${dois(p.day)}`;
}

function horaEmSP(ms: number): string {
  const p = partesEmSP(ms);
  return `${dois(p.hour)}:${dois(p.minute)}`;
}

// O instante em que o dia começa em São Paulo. O desvio vem do próprio fuso, não de um -03:00 fixo.
export function inicioDoDiaSP(dia: string): number {
  const meiaNoiteUtc = Date.parse(`${dia}T00:00:00Z`);
  const desvio = (ms: number): number => {
    const p = partesEmSP(ms);
    return Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second) - Math.floor(ms / 1000) * 1000;
  };
  const palpite = meiaNoiteUtc - desvio(meiaNoiteUtc);
  return meiaNoiteUtc - desvio(palpite);
}

// O que vem do HubSpot, conferido campo a campo --------------------------------------------------------------------

const ID = /^\d{1,20}$/;
const parcial = (): FalhaHubspot => new FalhaHubspot("leitura_parcial");
const invalida = (): FalhaHubspot => new FalhaHubspot("resposta_invalida");
const contatosDemais = (): FalhaHubspot => new FalhaHubspot("contatos_demais");

const objeto = (v: unknown): Record<string, unknown> | null =>
  typeof v === "object" && v !== null && !Array.isArray(v) ? (v as Record<string, unknown>) : null;

function idDe(v: unknown): string | null {
  const s = typeof v === "number" && Number.isSafeInteger(v) ? String(v) : v;
  return typeof s === "string" && ID.test(s) ? s : null;
}

// Data e hora: o HubSpot responde em ISO 8601; aceita também o número em milissegundos.
function instante(v: unknown): number | null {
  if (typeof v !== "string" || !v || v.length > 40) return null;
  const ms = /^\d{10,14}$/.test(v) ? Number(v) : Date.parse(v);
  return Number.isFinite(ms) ? ms : null;
}

type Registro = { id: string; propriedades: Record<string, unknown> };

function registro(x: unknown): Registro | null {
  const o = objeto(x);
  const id = idDe(o?.id);
  const propriedades = objeto(o?.properties);
  return id && propriedades ? { id, propriedades } : null;
}
function registros(corpo: Record<string, unknown>): Registro[] {
  if (!Array.isArray(corpo.results)) throw invalida();
  return corpo.results.map((x) => {
    const r = registro(x);
    if (!r) throw invalida();
    return r;
  });
}

type Filtro = { propertyName: string; operator: string; value?: string; highValue?: string };
type Ordem = { propertyName: string; direction: "ASCENDING" | "DESCENDING" };
// Leitura de várias páginas ordena pelo id, que não empata: com empate, a página seguinte pode repetir ou pular item.
const PELO_ID: Ordem = { propertyName: "hs_object_id", direction: "ASCENDING" };

// A busca, página a página. Os filtros de um grupo valem juntos; entre grupos, basta um. completa = o HubSpot disse
// que acabou. Total maior que o lido sem próxima página é resposta cortada: falha, em vez de sair como se fosse tudo.
async function buscar(
  h: Hubspot, rota: "buscarTarefas" | "buscarNegocios", grupos: Filtro[][], ordem: Ordem,
  propriedades: readonly string[], porPagina: number, paginas: number, sinal: AbortSignal,
): Promise<{ itens: Registro[]; completa: boolean }> {
  const itens = new Map<string, Registro>();
  let depois: string | undefined;
  for (let p = 0; p < paginas; p++) {
    const { corpo } = await h(rota, {
      filterGroups: grupos.map((filters) => ({ filters })), sorts: [ordem], properties: propriedades, limit: porPagina, ...(depois ? { after: depois } : {}),
    }, sinal);
    const total = corpo.total;
    if (typeof total !== "number" || !Number.isSafeInteger(total) || total < 0) throw invalida();
    for (const r of registros(corpo)) itens.set(r.id, r);
    const proxima = objeto(objeto(corpo.paging)?.next)?.after;
    if (proxima === undefined || proxima === null) {
      if (total > itens.size) throw parcial();
      return { itens: [...itens.values()], completa: true };
    }
    depois = typeof proxima === "number" ? String(proxima) : (proxima as string);
    if (typeof depois !== "string" || !/^\d{1,10}$/.test(depois)) throw invalida();
  }
  return { itens: [...itens.values()], completa: false };
}

// Os contatos ligados a cada tarefa. "demais" = mais contatos do que dá para conferir: a tarefa sai.
// Tarefa sem contato: o HubSpot a deixa de fora dos resultados (200) ou a cita num erro NO_ASSOCIATIONS_FOUND (207).
// Qualquer outro erro, ou tarefa sem explicação num 207, é leitura parcial.
export async function contatosDasTarefas(h: Hubspot, tarefas: string[], sinal: AbortSignal): Promise<Map<string, string[] | "demais">> {
  const saida = new Map<string, string[] | "demais">();
  for (let i = 0; i < tarefas.length; i += LOTE_ASSOCIACOES) {
    const lote = tarefas.slice(i, i + LOTE_ASSOCIACOES);
    const pedidas = new Set(lote);
    const { status, corpo } = await h("contatosDasTarefas", { inputs: lote.map((id) => ({ id })) }, sinal);
    if (!Array.isArray(corpo.results)) throw invalida();
    for (const x of corpo.results) {
      const o = objeto(x);
      const de = idDe(objeto(o?.from)?.id);
      if (!de || !pedidas.has(de) || !Array.isArray(o?.to)) throw invalida();
      const contatos = new Set<string>();
      for (const t of o.to) {
        const c = idDe(objeto(t)?.toObjectId);
        if (!c) throw invalida();
        contatos.add(c);
      }
      const antes = saida.get(de);
      if (o.paging !== undefined && o.paging !== null) saida.set(de, "demais");
      else if (antes !== "demais") saida.set(de, [...new Set([...(antes ?? []), ...contatos])]);
    }
    const semContato = new Set<string>();
    if (status === 207 || corpo.errors !== undefined) {
      if (!Array.isArray(corpo.errors)) throw parcial();
      for (const e of corpo.errors) {
        const o = objeto(e);
        const ids = objeto(o?.context)?.fromObjectId;
        if (o?.subCategory !== "crm.associations.NO_ASSOCIATIONS_FOUND" || !Array.isArray(ids) || ids.length === 0) throw parcial();
        for (const v of ids) {
          const id = idDe(v);
          if (!id || !pedidas.has(id)) throw parcial();
          semContato.add(id);
        }
      }
    }
    for (const id of lote) {
      if (saida.has(id)) continue;
      if (status === 207 && !semContato.has(id)) throw parcial();
      saida.set(id, []);
    }
  }
  for (const [id, c] of saida) if (c !== "demais" && c.length > TETO_CONTATOS_POR_TAREFA) saida.set(id, "demais");
  return saida;
}

// chaveIlegivel = um campo de e-mail ou perfil do contato não veio, não é texto ou tem algo que não dá para separar em
// e-mails: não se sabe que outros cadastros são da mesma pessoa.
export type Contato = { id: string; emails: string[]; linkedin: string[]; bloqueadoNoHubspot: boolean; chaveIlegivel: boolean };

const texto = (v: unknown, teto: number): string | null => {
  if (typeof v !== "string") return null;
  const t = v.replaceAll("\u0000", "").trim();
  return t && t.length <= teto ? t : null;
};

// Os três sinais de bloqueio do HubSpot. Na dúvida (valor que não é o esperado, ou sinal que nem veio), bloqueia.
// rd_base_legal é a base legal que veio da RD Station na migração: "recusado" é pedido da pessoa e bloqueia para
// sempre, como o opt-out (MOT-308). As três bases que valem e o campo vazio passam; qualquer outro valor bloqueia.
// Este sinal é lido aqui porque quase nenhum contato recusado tem pessoa no banco: sem ele o contato sairia como
// "sem par", ou casaria pelo LinkedIn com um cadastro livre.
export const SINAIS_DE_BLOQUEIO = ["hs_email_optout", "quer_conversar_com_a_motim", "rd_base_legal"] as const;
export const BASES_LEGAIS_QUE_PASSAM: readonly unknown[] = ["consentimento", "legitimo_interesse", "contrato_preexistente"];
export function bloqueadoNoHubspot(p: Record<string, unknown>): boolean {
  const optout = p.hs_email_optout;
  if (!(optout === null || optout === "" || optout === "false" || optout === false)) return true;
  const quer = p.quer_conversar_com_a_motim;
  if (!(quer === null || quer === "" || quer === "sim")) return true;
  const base = p.rd_base_legal;
  return !(base === null || base === "" || BASES_LEGAIS_QUE_PASSAM.includes(base));
}

// O mesmo contato lido de novo na pergunta. Vale o sinal de qualquer uma das leituras, e vão ao banco os e-mails e perfis
// das duas: é por eles que o banco acha o bloqueio e o outro cadastro da pessoa. Se só os de agora valessem, bastava o
// HubSpot mudar ou perder o e-mail do bloqueado no meio da pergunta para o outro cadastro dele aparecer.
// Nada é cortado aqui: se a soma passa do teto do banco, a conferência não é feita (exigirChaves).
function unir(antes: Contato | undefined, k: Contato): Contato {
  if (!antes) return k;
  return {
    id: k.id, emails: [...new Set([...k.emails, ...antes.emails])], linkedin: [...new Set([...k.linkedin, ...antes.linkedin])],
    bloqueadoNoHubspot: k.bloqueadoNoHubspot || antes.bloqueadoNoHubspot, chaveIlegivel: k.chaveIlegivel || antes.chaveIlegivel,
  };
}

// Os e-mails de um campo. O HubSpot separa os adicionais por ";", mas alguém pode ter colado uma lista de outro jeito. O
// banco lê cada valor como um e-mail só, e uma lista não casa com ninguém. Separa no que um e-mail não pode ter (RFC 5322)
// e nas aspas em volta dele, e fica com os pedaços que têm "@". null = um deles não tem a forma de um e-mail só ("a@x/b@y").
const UM_EMAIL = /^[\p{L}\p{N}.!#$%&'*+/=?^_`{|}~-]+@[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)+$/u;
function emailsDe(t: string): string[] | null {
  // a aspa só sai das pontas: no meio, o UM_EMAIL recusa a curva. A simples na frente vai dos dois jeitos, porque um e-mail
  // pode começar assim, e pode ser só a aspa de quem copiou
  const pedacos = t.split(/[\s()<>[\]:;,\\"]+/).filter((v) => v.includes("@")).map((v) => v.replace(/^[“”‘’]+|(?<!['“”‘’])['“”‘’]+$/g, ""));
  return pedacos.every((v) => UM_EMAIL.test(v)) ? pedacos.flatMap((v) => [v, v.replace(/^'+/, "")]) : null;
}

// Os perfis de um campo. O banco só lê o primeiro /in/ de cada valor, então dois endereços colados viram dois valores. Só
// separa onde começa outro endereço do LinkedIn, porque o nome do perfil pode ter vírgula. O pedaço com /in/, ou o campo
// inteiro se não há nenhum, vai como veio: o que o banco não lê como perfil bloqueia o contato. Junto vai cada perfil que
// está ali e o banco não leria ("…/in/ana,", "…/in/www.linkedin.com/in/ana", "ana" sozinho): é por ele que o bloqueio
// passa ao outro cadastro da pessoa. O que nem assim dá para achar ("linkedin.com/pub/ana/1/2/3") bloqueia só o contato.
const LETRA_DO_PERFIL = String.raw`(?:[a-z0-9_-]|[^\x00-\x7f\s\p{C}\p{P}])`;
const PRIMEIRAS_LETRAS = new RegExp(`${LETRA_DO_PERFIL}+`, "iu");
const DA_PRIMEIRA_A_ULTIMA = new RegExp(`${LETRA_DO_PERFIL}(?:[^/\\s]*${LETRA_DO_PERFIL})?`, "iu");
const NOME_QUE_O_BANCO_LE = /^(?:[a-z0-9_-]|[^\x00-\x7f\s\p{C}]|%[89a-f][0-9a-f])+$/iu; // "maria–silva" e "jo%E3o" também são nomes
const PERFIL_SOLTO = new RegExp(String.raw`^(?:(?:https?://)?(?:[a-z]{1,10}\.)?linkedin\.com/)?(?:in/)?@?(${LETRA_DO_PERFIL}+)/?(?:[?#].*)?$`, "iu");
const temPerfil = (v: string): boolean => /\/in\//i.test(v);
// "%C3%A3" vira "ã"; o código quebrado fica como está
const semCodigo = (v: string): string => v.replace(/(?:%[0-9a-f]{2})+/gi, (c) => { try { return decodeURIComponent(c); } catch { return c; } });
function perfisQueOBancoNaoLe(v: string): string[] {
  const inteiro = semCodigo(v).replace(/\p{Cf}/gu, "");
  if (!temPerfil(inteiro)) return (inteiro.trim().match(PERFIL_SOLTO) ?? []).slice(1, 2).map((nome) => `/in/${nome}`);
  // o que o banco lê: o primeiro /in/, depois do último /in/http:, até uma barra, "?", "#" ou espaço (só o ASCII, porque
  // os outros dependem do banco), sem símbolo codificado
  const cru = v.replace(/^[^]*\/in\/(?=https?:)/i, "").match(/\/in\/([^/?#\t-\r ]+)/i)?.[1] ?? "";
  const lido = /%[0-7]/.test(cru) ? null : semCodigo(cru).toLowerCase();
  // sem o endereço do site, o que vem depois de cada /in/ é o nome de um perfil, com ou sem sinal em volta. Se tem no meio
  // algo que o banco não lê, fica o começo
  const trechos = inteiro.replace(/(?:https?:?\/{0,2})?(?:(?:www|[a-z]{2})\.)?linkedin\.com/gi, " ").split(/\/in(?=\/)/i).slice(1);
  return trechos.flatMap((trecho) => {
    const nome = trecho.split(/[?#]/, 1)[0].match(DA_PRIMEIRA_A_ULTIMA)?.[0] ?? "";
    const perfil = NOME_QUE_O_BANCO_LE.test(nome) ? nome : nome.match(PRIMEIRAS_LETRAS)?.[0] ?? "";
    return perfil === "" || perfil.toLowerCase() === lido ? [] : [`/in/${perfil}`];
  });
}
function perfisDe(t: string): string[] {
  const pedacos = t.split(/[\s;,]{1,20}(?=(?:https?:\/\/)?(?:[a-z]{1,10}\.)?linkedin\.com\/)/i);
  if (!pedacos.some(temPerfil)) return [t, ...pedacos.flatMap(perfisQueOBancoNaoLe)];
  // o texto solto perto de um perfil ("Perfil: https://…") não é nome de ninguém
  return pedacos.filter((v) => /linkedin\.com\/|\/in\//i.test(v)).flatMap((v) => [...(temPerfil(v) ? [v] : []), ...perfisQueOBancoNaoLe(v)]);
}

// Os contatos, com o que serve para casar e para bloquear. Contato pedido que não voltou fica fora do mapa, e quem usa
// o mapa trata a falta como bloqueio. A normalização do e-mail e do perfil é do banco: aqui o valor vai como veio.
// lidos = os contatos que a pergunta já leu, guardados até o fim dela. Cada contato entra ali assim que é lido, e não no
// fim: se o lote seguinte falha, ou se outro contato do mesmo lote veio fora do formato, a leitura cai, mas o bloqueio
// que já chegou vale na leitura seguinte. O contato lido de novo fica com o sinal e as chaves das duas leituras (unir).
export async function lerContatos(h: Hubspot, ids: string[], sinal: AbortSignal, lidos: Map<string, Contato>): Promise<Map<string, Contato>> {
  const saida = new Map<string, Contato>();
  for (let i = 0; i < ids.length; i += LOTE_CONTATOS) {
    const lote = ids.slice(i, i + LOTE_CONTATOS);
    const pedidos = new Set(lote);
    const { corpo } = await h("lerContatos", { properties: PROPRIEDADES.contatos, propertiesWithHistory: [], inputs: lote.map((id) => ({ id })) }, sinal);
    if (!Array.isArray(corpo.results)) throw invalida();
    let serve = true;
    const ausentes = new Set<string>(), ilegiveis = new Set<string>();
    for (const x of corpo.results) {
      const r = registro(x);
      if (!r) serve = false;
      if (!r || !pedidos.has(r.id)) continue; // contato que ninguém pediu não entra
      const p = r.propriedades;
      // Os três sinais têm de vir na resposta, nem que vazios. Propriedade que sumiu do HubSpot (renomeada, arquivada)
      // não é "sem bloqueio": é resposta que não serve, e a ferramenta não lê. O contato fica guardado como bloqueado.
      if (!SINAIS_DE_BLOQUEIO.every((s) => s in p)) serve = false;
      for (const campo of PROPRIEDADES.contatos) if (!(campo in p)) ausentes.add(campo);
      // As chaves. Campo vazio (null) é contato sem aquela chave. Campo que não veio, que não é texto ou que não dá para
      // separar é chave perdida, e ela podia ser a que liga o bloqueado ao outro cadastro: só marcar o contato como
      // bloqueado não basta, e a exigirChaves para a leitura. O que é texto fica inteiro, mesmo que não caiba na conferência.
      let chaveIlegivel = false;
      const chaves = (campos: readonly string[], separar: (t: string) => string[] | null): string[] => [...new Set(campos.flatMap((campo) => {
        const v = p[campo];
        if (v === null) return [];
        const t = typeof v === "string" ? v.replaceAll("\u0000", "").trim() : null;
        const vs = t === null ? null : t === "" ? [] : separar(t);
        if (vs === null) chaveIlegivel = true;
        if (vs === null && v !== undefined) ilegiveis.add(`${campo}:${t === null ? "nao_e_texto" : "nao_separa"}`);
        return vs ?? [];
      }))];
      const emails = chaves(CHAVES.emails, emailsDe), linkedin = chaves(CHAVES.linkedin, perfisDe);
      const k: Contato = { id: r.id, emails, linkedin, bloqueadoNoHubspot: bloqueadoNoHubspot(p), chaveIlegivel };
      saida.set(r.id, k);
      lidos.set(r.id, unir(lidos.get(r.id), k));
    }
    // o nome do campo e o que há com ele, e mais nada do contato: é o que diz o que consertar na chave de leitura ou no HubSpot
    if (ausentes.size > 0) console.error(JSON.stringify({ hubspot: "lerContatos", erro: "campo_ausente", campos: [...ausentes] }));
    if (ilegiveis.size > 0) console.error(JSON.stringify({ hubspot: "lerContatos", erro: "chave_ilegivel", campos: [...ilegiveis] }));
    if (!serve) throw invalida();
  }
  return saida;
}

export type Pessoa = { id: number; nome: string; cargo: string | null; empresa: string | null };
export type Conferido = { situacao: "pode"; pessoa: Pessoa } | { situacao: "bloqueada" } | { situacao: "sem_par" };

const CASAMENTO = ["por_hubspot_id", "por_email", "por_linkedin", "por_email_e_linkedin", "sem_par", "mais_de_uma_pessoa"] as const;
const foraDoFormato = (): ErroRpc => new ErroRpc(200, "conferencia_fora_do_formato");

// As chaves do contato cabem inteiras na conferência? Contato com mais e-mails ou perfis do que o banco aceita, ou com um
// longo demais, não vai pela metade: a chave que ficasse de fora podia ser a que liga o bloqueado ao outro cadastro da
// pessoa, e o nome dela apareceria.
const cabe = (c: Contato): boolean =>
  c.emails.length <= EMAILS_POR_CONTATO && c.linkedin.length <= PERFIS_POR_CONTATO && [...c.emails, ...c.linkedin].every((v) => v.length <= LETRAS_POR_CHAVE);

// Sem as chaves inteiras de todos os contatos da pergunta não há conferência que valha: a ferramenta não lê.
function exigirChaves(contatos: Contato[]): void {
  if (contatos.some((c) => c.chaveIlegivel)) throw new FalhaHubspot("chave_ilegivel");
  if (!contatos.every(cabe)) throw new FalhaHubspot("chaves_demais");
}

// O banco diz, de cada contato, se pode aparecer (e quem é, no banco), se está bloqueado ou se não tem par. A resposta
// tem de trazer exatamente os contatos mandados; qualquer coisa fora disso derruba a ferramenta.
// Vai tudo numa chamada só, com o sinal do HubSpot de cada contato: é o banco que passa o bloqueio de um cadastro para
// o outro cadastro da mesma pessoa, e ele só enxerga os contatos da mesma chamada. Por isso não há lotes: o que não
// cabe numa chamada, em contatos ou nas chaves de um deles, não é lido. E o contato mandado com o sinal tem de voltar bloqueado: se não volta, o banco não é
// o que esta function espera, e a ferramenta não lê.
export async function conferir(
  rpc: Rpc, pergunta: number, contatos: Contato[], sinal: AbortSignal,
): Promise<{ por: Map<string, Conferido>; casamento: Record<string, number> }> {
  if (contatos.length > TETO_DE_CONTATOS) throw contatosDemais();
  exigirChaves(contatos);
  const por = new Map<string, Conferido>();
  const casamento: Record<string, number> = Object.fromEntries(CASAMENTO.map((k) => [k, 0]));
  if (contatos.length === 0) return { por, casamento };
  const v = await rpc("cockpit", "conferir_contatos_do_hubspot", {
    p_pergunta: pergunta,
    p_contatos: contatos.map((c) => ({ id: c.id, emails: c.emails, linkedin: c.linkedin, bloqueado: c.bloqueadoNoHubspot })),
  }, sinal);
  // zero linhas = o banco não reconheceu o membro ou a pergunta
  const linha = Array.isArray(v) && v.length === 1 ? objeto(objeto(v[0])?.conferencia) : null;
  if (!linha || !Array.isArray(linha.contatos) || linha.contatos.length !== contatos.length) throw foraDoFormato();
  const mandados = new Map(contatos.map((c) => [c.id, c]));
  for (const x of linha.contatos) {
    const o = objeto(x);
    const id = typeof o?.id === "string" ? o.id : null;
    const mandado = id === null ? undefined : mandados.get(id);
    if (!id || !mandado || por.has(id)) throw foraDoFormato();
    if (mandado.bloqueadoNoHubspot && o?.situacao !== "bloqueada") throw foraDoFormato();
    if (o?.situacao === "bloqueada" || o?.situacao === "sem_par") {
      por.set(id, { situacao: o.situacao });
      continue;
    }
    const p = objeto(o?.pessoa);
    const nome = texto(p?.nome, 200);
    if (o?.situacao !== "pode" || !p || !Number.isSafeInteger(p.id) || (p.id as number) <= 0 || !nome) throw foraDoFormato();
    por.set(id, { situacao: "pode", pessoa: { id: p.id as number, nome, cargo: texto(p.cargo, 200), empresa: texto(p.empresa, 200) } });
  }
  const c = objeto(linha.casamento);
  for (const k of CASAMENTO) {
    const n = c?.[k];
    if (typeof n !== "number" || !Number.isSafeInteger(n) || n < 0) throw foraDoFormato();
    casamento[k] = n;
  }
  return { por, casamento };
}

// As tarefas ------------------------------------------------------------------------------------------------------------

const TIPOS = new Map([
  ["CALL", "ligação"], ["EMAIL", "e-mail"], ["TODO", "a fazer"], ["MEETING", "reunião"],
  ["LINKED_IN", "LinkedIn"], ["LINKED_IN_MESSAGE", "LinkedIn"], ["LINKED_IN_CONNECT", "LinkedIn"],
]);

type Tarefa = { id: string; tipo: string; vence: number | null; dono: string | null; deSequencia: boolean };

function tarefaDe(r: Registro): Tarefa {
  const p = r.propriedades;
  const t = p.hs_task_type;
  return {
    id: r.id,
    tipo: typeof t === "string" && t ? (TIPOS.get(t) ?? "outro") : "sem tipo",
    vence: instante(p.hs_timestamp),
    dono: idDe(p.hubspot_owner_id),
    deSequencia: idDe(p.hs_task_sequence_id) !== null,
  };
}

// O nome do dono é de alguém do time, escrito por quem administra a conta. Entra só se for curto e só de letras.
const NOME_DE_DONO = /^\p{L}[\p{L}\p{M} .'-]{0,39}$/u;

async function donos(h: Hubspot, sinal: AbortSignal): Promise<Map<string, string>> {
  const { corpo } = await h("donos", null, sinal);
  if (!Array.isArray(corpo.results)) throw invalida();
  const saida = new Map<string, string>();
  for (const x of corpo.results) {
    const o = objeto(x);
    const id = idDe(o?.id);
    const nome = [o?.firstName, o?.lastName].filter((s): s is string => typeof s === "string").join(" ").replace(/\s+/g, " ").trim();
    if (id && NOME_DE_DONO.test(nome)) saida.set(id, nome);
  }
  return saida;
}

export type Item = { tarefa: Tarefa; pessoas: Pessoa[]; semPar: number };

// O filtro. Devolve só as tarefas que podem ir ao modelo; a que tem qualquer contato bloqueado, sem leitura ou sem
// conferência não volta. O outro cadastro da mesma pessoa no HubSpot já chega aqui como bloqueado: quem faz isso é o
// banco, na conferência. Quantas saíram vai só para o log.
export function filtrar(
  tarefas: Tarefa[], ligados: Map<string, string[] | "demais">, contatos: Map<string, Contato>, conferidos: Map<string, Conferido>,
): { ficam: Item[]; fora: number } {
  const ficam: Item[] = [];
  let fora = 0;
  proxima: for (const tarefa of tarefas) {
    const ids = ligados.get(tarefa.id);
    if (ids === undefined || ids === "demais") {
      fora++;
      continue;
    }
    const pessoas = new Map<number, Pessoa>();
    let semPar = 0;
    for (const id of ids) {
      const contato = contatos.get(id);
      const c = conferidos.get(id);
      if (!contato || contato.bloqueadoNoHubspot || !c || c.situacao === "bloqueada") {
        fora++;
        continue proxima;
      }
      if (c.situacao === "pode") pessoas.set(c.pessoa.id, c.pessoa);
      else semPar++;
    }
    ficam.push({ tarefa, pessoas: [...pessoas.values()], semPar });
  }
  return { ficam, fora };
}

type Linha = { tipo: string; vence: string; dono: string; de_sequencia: boolean; pessoas: { nome: string; cargo: string | null; empresa: string | null }[]; outros_contatos_fora_do_banco?: number };
type Secao = {
  leitura: "completa" | "parcial"; total?: number; lidas?: number; aviso?: string;
  por_tipo: { tipo: string; tarefas: number }[]; por_dono: { dono: string; tarefas: number }[]; de_sequencia: number;
  com_pessoa: Linha[]; sem_pessoa_no_banco: number; sem_contato: number; lista_cortada?: string;
};

const AVISO_PARCIAL = "leitura parcial: só as atrasadas mais recentes dentro dos 30 dias. Não é o total, e não dá para dizer quantas são ao todo. O total está no HubSpot.";

function secao(itens: Item[], completa: boolean, nomes: Map<string, string>, vence: (ms: number) => string): Secao {
  const contar = (chave: (i: Item) => string) => {
    const m = new Map<string, number>();
    for (const i of itens) m.set(chave(i), (m.get(chave(i)) ?? 0) + 1);
    return [...m.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]));
  };
  const dono = (i: Item): string => i.tarefa.dono === null ? "sem dono" : (nomes.get(i.tarefa.dono) ?? "outro dono");
  return {
    leitura: completa ? "completa" : "parcial",
    ...(completa ? { total: itens.length } : { lidas: itens.length, aviso: AVISO_PARCIAL }),
    por_tipo: contar((i) => i.tarefa.tipo).map(([tipo, tarefas]) => ({ tipo, tarefas })),
    por_dono: contar(dono).map(([d, tarefas]) => ({ dono: d, tarefas })),
    de_sequencia: itens.filter((i) => i.tarefa.deSequencia).length,
    com_pessoa: itens.filter((i) => i.pessoas.length > 0).map((i) => ({
      tipo: i.tarefa.tipo, vence: i.tarefa.vence === null ? "sem data" : vence(i.tarefa.vence), dono: dono(i), de_sequencia: i.tarefa.deSequencia,
      pessoas: i.pessoas.map((p) => ({ nome: p.nome, cargo: p.cargo, empresa: p.empresa })),
      ...(i.semPar > 0 ? { outros_contatos_fora_do_banco: i.semPar } : {}),
    })),
    // com_pessoa, sem_pessoa_no_banco e sem_contato somam todas as tarefas da seção, uma vez cada
    sem_pessoa_no_banco: itens.filter((i) => i.pessoas.length === 0 && i.semPar > 0).length,
    sem_contato: itens.filter((i) => i.pessoas.length === 0 && i.semPar === 0).length,
  };
}

// A lista longa demais perde o fim das atrasadas, e depois o das do dia. As contagens ficam inteiras.
function queCabe(saida: { vencem_no_dia: Secao; atrasadas: Secao } & Record<string, unknown>, teto: number): string {
  const totais = { vencem_no_dia: saida.vencem_no_dia.com_pessoa.length, atrasadas: saida.atrasadas.com_pessoa.length };
  let t = JSON.stringify(saida);
  while (t.length > teto && saida.vencem_no_dia.com_pessoa.length + saida.atrasadas.com_pessoa.length > 0) {
    const nome = saida.atrasadas.com_pessoa.length > 0 ? "atrasadas" : "vencem_no_dia";
    const s = saida[nome];
    s.com_pessoa = s.com_pessoa.slice(0, Math.floor(s.com_pessoa.length * 0.8));
    s.lista_cortada = `mostrando ${s.com_pessoa.length} de ${totais[nome]} com pessoa; as contagens não mudam`;
    t = JSON.stringify(saida);
  }
  return t;
}

export async function tarefasDoHubspot(dia: string | null, c: Contexto, teto: number, sinal: AbortSignal): Promise<Saida> {
  // O contato já lido nesta pergunta segue na conferência até o fim dela. Se as chaves dele não servem, nenhuma leitura
  // de tarefas serve mais: para aqui, sem gastar chamada do HubSpot.
  exigirChaves([...c.lidos.values()]);
  const hoje = diaEmSP(c.agora());
  const oDia = dia ?? hoje;
  const inicio = inicioDoDiaSP(oDia);
  // atrasada = venceu antes do dia pedido, ou antes de hoje se o dia pedido é futuro: as duas seções nunca se repetem
  const corte = oDia < hoje ? oDia : hoje;
  // e só as dos 30 dias antes do corte: as mais antigas são muitas, afogariam a resposta e não são lidas
  const desde = new Date(Date.parse(`${corte}T00:00:00Z`) - DIAS_DE_ATRASO * DIA_MS).toISOString().slice(0, 10);
  const aberta: Filtro = { propertyName: "hs_task_status", operator: "NEQ", value: "COMPLETED" };

  const nomes = await donos(c.hubspot, sinal);
  const doDia = await buscar(
    c.hubspot, "buscarTarefas",
    [[aberta, { propertyName: "hs_timestamp", operator: "BETWEEN", value: String(inicio), highValue: String(inicio + DIA_MS - 1) }]],
    PELO_ID, PROPRIEDADES.tarefas, PAGINA, PAGINAS_DO_DIA, sinal,
  );
  if (!doDia.completa) throw parcial(); // o dia tem de vir inteiro
  const atrasadas = await buscar(
    c.hubspot, "buscarTarefas",
    [[aberta, { propertyName: "hs_timestamp", operator: "BETWEEN", value: String(inicioDoDiaSP(desde)), highValue: String(inicioDoDiaSP(corte) - 1) }]],
    { propertyName: "hs_timestamp", direction: "DESCENDING" }, PROPRIEDADES.tarefas, PAGINA, PAGINAS_DE_ATRASADAS, sinal,
  );

  const tarefasDoDia = doDia.itens.map(tarefaDe).sort((x, y) => (x.vence ?? 0) - (y.vence ?? 0) || x.id.localeCompare(y.id));
  const tarefasAtrasadas = atrasadas.itens.map(tarefaDe);
  const ligados = await contatosDasTarefas(c.hubspot, [...new Set([...tarefasDoDia, ...tarefasAtrasadas].map((t) => t.id))], sinal);
  const idsDeContato = [...new Set([...ligados.values()].flatMap((v) => (v === "demais" ? [] : v)))];
  // Mais contatos do que cabem numa conferência, contando os que a pergunta já leu: a ferramenta não lê, e nem pede
  // esses contatos ao HubSpot.
  const aConferir = new Set([...c.lidos.keys(), ...idsDeContato]).size;
  if (aConferir > TETO_DE_CONTATOS) {
    console.error(JSON.stringify({ ferramenta: "hubspot_tarefas", erro: "contatos_demais", contatos: aConferir, teto: TETO_DE_CONTATOS }));
    throw contatosDemais();
  }
  const contatos = await lerContatos(c.hubspot, idsDeContato, sinal, c.lidos);
  // Todos vão ao banco numa chamada só, também os que o HubSpot bloqueou, e com o sinal: é o banco que tira o outro
  // cadastro da mesma pessoa no HubSpot (a mesma pessoa duas vezes lá, uma com o opt-out e outra sem). Os que a pergunta
  // já leu vão junto: "as tarefas de hoje e as de amanhã" são duas leituras, e o cadastro bloqueado pode estar na outra.
  const { por, casamento } = await conferir(c.rpc, c.pergunta, [...c.lidos.values()], sinal);

  const a = filtrar(tarefasDoDia, ligados, contatos, por);
  const b = filtrar(tarefasAtrasadas, ligados, contatos, por);
  // As atrasadas: a seção mostra as 200 mais recentes que passaram no filtro, e só tem total se couberam todas. Para
  // dizer "parcial" sem o HubSpot ter acabado é preciso ter a 201ª na mão: sem ela não dá para saber, e a ferramenta não lê.
  const cabem = b.ficam.length <= ATRASADAS_MOSTRADAS;
  if (!atrasadas.completa && cabem) throw parcial();
  const mostradas = b.ficam.slice(0, ATRASADAS_MOSTRADAS);
  console.log(JSON.stringify({
    ferramenta: "hubspot_tarefas", lidas: tarefasDoDia.length + tarefasAtrasadas.length, fora: a.fora + b.fora,
    atrasadas_completa: cabem, contatos: idsDeContato.length, conferidos: c.lidos.size, casamento,
  }));

  const saida = {
    fonte: "HubSpot",
    escopo: "time inteiro; tarefas abertas (não concluídas); sem as de quem pediu para não ser abordado e sem as que não deu para conferir",
    dia: oDia,
    vencem_no_dia: secao(a.ficam, true, nomes, horaEmSP),
    atrasadas: {
      venceram_de: desde, venceram_antes_de: corte,
      janela: `só as atrasadas dos últimos ${DIAS_DE_ATRASO} dias; as mais antigas não foram lidas e não entram em número nenhum`,
      ...secao(mostradas, cabem, nomes, diaEmSP),
    },
  };
  const pessoas = [...new Set([...a.ficam, ...mostradas].flatMap((i) => i.pessoas.map((p) => p.id)))];
  return { texto: queCabe(saida, teto), pessoas };
}

// As reuniões, por etapa -------------------------------------------------------------------------------------------------

export async function reunioesDoHubspot(de: string, ate: string, c: Contexto, sinal: AbortSignal): Promise<Saida> {
  const hoje = diaEmSP(c.agora());
  const fim = ate > hoje ? hoje : ate; // como nas atividades: o futuro vira hoje
  const inicio = inicioDoDiaSP(de);
  const final = inicioDoDiaSP(fim) + DIA_MS - 1;
  // um grupo de filtro por etapa: volta o negócio que entrou em qualquer uma das três no período
  const lido = await buscar(
    c.hubspot, "buscarNegocios",
    ETAPAS.map((e) => [{ propertyName: e.data, operator: "BETWEEN", value: String(inicio), highValue: String(final) }]),
    PELO_ID, PROPRIEDADES.negocios, PAGINA, PAGINAS_DE_NEGOCIOS, sinal,
  );
  if (!lido.completa) throw parcial(); // sem a leitura inteira não há total
  const zero = (): Record<Etapa, number> => ({ agendadas: 0, realizadas: 0, negocios_perdidos: 0 });
  const total = zero();
  const porDia = new Map<string, Record<Etapa, number>>();
  for (const r of lido.itens) {
    let noPeriodo = 0;
    for (const e of ETAPAS) {
      const v = r.propriedades[e.data];
      if (v === undefined || v === null || v === "") continue; // o negócio não passou por essa etapa
      const quando = instante(v);
      if (quando === null) throw invalida();
      if (quando < inicio || quando > final) continue; // passou pela etapa, mas fora do período pedido
      noPeriodo++;
      total[e.nome]++;
      const d = diaEmSP(quando);
      const doDia = porDia.get(d) ?? zero();
      doDia[e.nome]++;
      porDia.set(d, doDia);
    }
    if (noPeriodo === 0) throw invalida(); // negócio que o período pedido não explica
  }
  console.log(JSON.stringify({ ferramenta: "hubspot_reunioes", lidas: lido.itens.length }));
  return {
    texto: JSON.stringify({
      fonte: "HubSpot",
      o_que_conta: "negócios do pipeline de pré-vendas, pela data em que entraram em cada etapa: reunião agendada com Vendas (agendadas), reunião realizada com Vendas (realizadas, o número oficial) e negócio perdido (negocios_perdidos); todos os negócios, sem filtro de pessoa",
      sobre_o_dia: "é o dia em que o negócio mudou de etapa no HubSpot, e não o dia em que a reunião acontece; não é a agenda",
      de, ate: fim,
      ...total,
      por_dia: [...porDia.entries()].sort((x, y) => x[0].localeCompare(y[0])).map(([dia, n]) => ({ dia, ...n })),
    }),
    pessoas: [],
  };
}
