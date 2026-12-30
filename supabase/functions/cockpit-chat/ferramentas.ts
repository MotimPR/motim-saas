// As ferramentas do modelo, todas só de leitura: três leem o banco (MOT-542) e duas leem o HubSpot (MOT-563, em
// ferramentas_hubspot.ts). O modelo escolhe a ferramenta e os parâmetros; o nome da função do banco e o endereço do
// HubSpot são fixos, e todo parâmetro é conferido antes. Nada do que o modelo escreve vira SQL, endereço ou nome de
// função. Os esquemas não levam dado pessoal (regra de retenção do MOT-497).

import { ErroRpc, type Rpc } from "./banco.ts";
import { type Contato, diaEmSP, FERRAMENTAS_HUBSPOT, reunioesDoHubspot, tarefasDoHubspot } from "./ferramentas_hubspot.ts";
import { FalhaHubspot, type Hubspot } from "./hubspot.ts";

// Teto do que volta ao modelo por rodada, somando as ferramentas dela.
export const TETO_RESULTADO = 40_000;

const DIA = { type: "string", description: "Dia no formato AAAA-MM-DD, no horário de São Paulo." };

export const FERRAMENTAS = [
  {
    name: "painel_do_dia",
    description:
      "Contagens do time inteiro para um dia: toques e respostas do dia, toques por canal e por estratégia, os 7 dias até ele, o funil acumulado por estratégia (com as reuniões pedidas, marcadas e realizadas) e a meta de reuniões do mês. O funil é sempre o de agora, qualquer que seja o dia pedido, conta contatos e só tem as estratégias com cadência em andamento ou em pausa. Não o apresente como o número daquele dia nem compare o funil de dois dias. Use para saber como foi o dia, a semana ou o mês. Não traz nomes. Sem o dia, usa ontem, o último dia fechado.",
    input_schema: { type: "object", properties: { dia: DIA }, additionalProperties: false },
  },
  {
    name: "fila_do_dia",
    description:
      "A lista de pessoas a abordar em um dia: quem tem o próximo toque vencendo no dia e quem está atrasado, com nome, cargo, empresa, contatos, canal, passo da cadência, dias de atraso e se já respondeu. Use para saber quem abordar ou o que está atrasado. Sem o dia, usa hoje. Dia no futuro vira hoje.",
    input_schema: { type: "object", properties: { dia: DIA }, additionalProperties: false },
  },
  {
    name: "atividades_por_estrategia",
    description:
      "Totais de toques, respostas e reuniões realizadas em um período de até 31 dias, por estratégia e canal e por dia e canal. Inclui as estratégias encerradas. O banco não guarda quando a reunião foi pedida ou marcada, então isso não dá para contar por período: o acumulado está no funil do painel_do_dia. As realizadas são as registradas na Central; o número oficial é o do HubSpot, na ferramenta hubspot_reunioes. O que está sem data vem à parte, somado de todo o histórico e não do período. Use para comparar estratégias, canais ou semanas. Não traz nomes. Para mais de 31 dias, faça mais de uma consulta.",
    input_schema: {
      type: "object",
      properties: {
        de: { ...DIA, description: "Primeiro dia do período, AAAA-MM-DD." },
        ate: { ...DIA, description: "Último dia do período, AAAA-MM-DD, incluído." },
        estrategia: { type: "string", description: "Código da estratégia, como aparece no painel_do_dia. Sem ele, todas." },
      },
      required: ["de", "ate"],
      additionalProperties: false,
    },
  },
  ...FERRAMENTAS_HUBSPOT,
] as const;

// O que as ferramentas do HubSpot precisam além do banco. hubspot nulo = a chave não está configurada. lidos = os
// contatos do HubSpot que esta pergunta já leu, para a conferência seguinte; um mapa novo a cada pergunta.
export type Extra = { hubspot: Hubspot | null; pergunta: number; agora: () => number; lidos: Map<string, Contato> };

const SEM_HUBSPOT = "o HubSpot não está ligado ao chat; diga que não conseguiu ler o HubSpot e responda com o que as outras ferramentas trazem do banco";
const HUBSPOT_FALHOU = "não deu para fazer esta leitura do HubSpot agora; diga qual leitura do HubSpot não conseguiu fazer (o dia ou o período) e responda com o que as outras leituras do HubSpot trouxeram, se alguma deu certo, sem tratar isso como o total, e com o que as outras ferramentas trazem do banco";
const HUBSPOT_CONTATOS_DEMAIS = "o HubSpot respondeu, mas há tarefas abertas demais para conferir numa pergunta só, e por isso esta leitura não foi feita; diga que o HubSpot está no ar, responda com o que as leituras anteriores trouxeram, se houve alguma, diga que não deu para ler estas tarefas porque são muitas para uma pergunta só e que a lista completa está no HubSpot; não diga que o HubSpot falhou nem que está fora do ar";
const HUBSPOT_SEM_CONFERIR = "o HubSpot respondeu, mas não deu para conferir se um dos contatos pode aparecer (os e-mails ou perfis dele são demais, são longos demais ou não vieram de um jeito que dê para ler), e por isso esta leitura não foi feita; diga que o HubSpot está no ar, responda com o que as leituras anteriores trouxeram, se houve alguma, diga que não deu para ler estas tarefas porque não deu para conferir um dos contatos e que a lista completa está no HubSpot; não diga que o HubSpot falhou nem que está fora do ar";
const HUBSPOT_CHAMADAS_DEMAIS = "o HubSpot está no ar, mas são leituras demais para uma pergunta só, e esta não foi feita; diga que o HubSpot está no ar, responda com o que as leituras anteriores trouxeram, diga o que ficou sem ler e peça para perguntar essa parte em outra mensagem; não diga que o HubSpot falhou nem que está fora do ar";
const HUBSPOT_NAO_COUBE = "resultado grande demais para caber junto com o das outras ferramentas; chame esta ferramenta de novo, sozinha";
const HUBSPOT_PARCIAL = "o HubSpot tem mais itens do que dá para ler de uma vez, e leitura parcial não vale como total; diga que não conseguiu ler o HubSpot para esse pedido e, se fizer sentido, sugira um dia ou um período menor";

export type Resultado = { texto: string; ok: boolean; pessoas: number[] };

class EntradaInvalida extends Error {}

function dia(v: unknown, nome: string): string {
  if (typeof v !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(v)) throw new EntradaInvalida(`${nome} tem de ser um dia AAAA-MM-DD`);
  const d = new Date(`${v}T00:00:00Z`);
  if (Number.isNaN(d.getTime()) || d.toISOString().slice(0, 10) !== v) throw new EntradaInvalida(`${nome} não é um dia do calendário`);
  return v;
}

function campos(entrada: unknown, aceitos: string[]): Record<string, unknown> {
  if (typeof entrada !== "object" || entrada === null || Array.isArray(entrada)) throw new EntradaInvalida("os parâmetros têm de ser um objeto");
  const sobra = Object.keys(entrada).find((k) => !aceitos.includes(k));
  if (sobra !== undefined) throw new EntradaInvalida(`parâmetro que não existe; aceitos: ${aceitos.join(", ")}`);
  return entrada as Record<string, unknown>;
}

function linha(v: unknown): Record<string, unknown> {
  // zero linhas = o banco não reconheceu o membro
  if (!Array.isArray(v) || v.length !== 1 || typeof v[0] !== "object" || v[0] === null) throw new ErroRpc(200, "sem_linha");
  return v[0] as Record<string, unknown>;
}

export function idsDePessoas(v: unknown): number[] {
  if (!Array.isArray(v) || !v.every((x) => Number.isSafeInteger(x) && x > 0)) throw new ErroRpc(200, "pessoas_fora_do_formato");
  return v as number[];
}

// A lista longa demais perde o fim das atrasadas, e depois o das de hoje, e o modelo fica sabendo de quantas são.
function filaQueCabe(fila: Record<string, unknown>, teto: number): string {
  const hoje = Array.isArray(fila.vence_hoje) ? [...fila.vence_hoje] : [];
  const atrasadas = Array.isArray(fila.atrasadas) ? [...fila.atrasadas] : [];
  const total = hoje.length + atrasadas.length;
  let texto = JSON.stringify(fila);
  while (texto.length > teto && hoje.length + atrasadas.length > 0) {
    const lista = atrasadas.length > 0 ? atrasadas : hoje;
    lista.splice(Math.floor(lista.length * 0.8));
    texto = JSON.stringify({
      ...fila,
      vence_hoje: hoje,
      atrasadas,
      lista_cortada: `mostrando ${hoje.length + atrasadas.length} de ${total}; use as contagens para os totais`,
    });
  }
  return texto;
}

const falhou = (erro: string): Resultado => ({ texto: JSON.stringify({ erro }), ok: false, pessoas: [] });

// Nunca lança, fora o cancelamento: o erro volta ao modelo como resultado, sem a mensagem do banco.
export async function executar(nome: string, entrada: unknown, rpc: Rpc, teto: number, sinal: AbortSignal, extra?: Extra): Promise<Resultado> {
  try {
    let texto: string;
    let pessoas: number[] = [];
    switch (nome) {
      case "painel_do_dia": {
        const c = campos(entrada, ["dia"]);
        const r = linha(await rpc("cockpit", "ler_painel_do_dia", { p_dia: c.dia === undefined ? null : dia(c.dia, "dia") }, sinal));
        texto = JSON.stringify(r.painel);
        break;
      }
      case "fila_do_dia": {
        const c = campos(entrada, ["dia"]);
        const r = linha(await rpc("cockpit", "ler_fila_do_chat", { p_dia: c.dia === undefined ? null : dia(c.dia, "dia") }, sinal));
        pessoas = idsDePessoas(r.pessoas);
        texto = filaQueCabe(r.fila as Record<string, unknown>, teto);
        break;
      }
      case "atividades_por_estrategia": {
        const c = campos(entrada, ["de", "ate", "estrategia"]);
        if (c.estrategia !== undefined && (typeof c.estrategia !== "string" || c.estrategia.length > 60)) {
          throw new EntradaInvalida("estrategia tem de ser o código, com até 60 caracteres");
        }
        const args = { p_de: dia(c.de, "de"), p_ate: dia(c.ate, "ate"), p_estrategia: c.estrategia ?? null };
        texto = JSON.stringify(linha(await rpc("cockpit", "ler_atividades_por_estrategia", args, sinal)).atividades);
        break;
      }
      case "hubspot_tarefas": {
        const c = campos(entrada, ["dia"]);
        const d = c.dia === undefined ? null : dia(c.dia, "dia");
        if (!extra?.hubspot) return falhou(SEM_HUBSPOT);
        ({ texto, pessoas } = await tarefasDoHubspot(d, { ...extra, hubspot: extra.hubspot, rpc }, teto, sinal));
        break;
      }
      case "hubspot_reunioes": {
        const c = campos(entrada, ["de", "ate"]);
        const de = dia(c.de, "de"), ate = dia(c.ate, "ate");
        if (de > ate || (Date.parse(ate) - Date.parse(de)) / 86_400_000 > 30) throw new EntradaInvalida("o período vai de 1 a 31 dias, e o começo não pode ser depois do fim");
        // o fim no futuro vira hoje; o começo no futuro deixaria o período de trás para frente
        if (extra && de > diaEmSP(extra.agora())) throw new EntradaInvalida("o período não pode começar no futuro");
        if (!extra?.hubspot) return falhou(SEM_HUBSPOT);
        ({ texto, pessoas } = await reunioesDoHubspot(de, ate, { ...extra, hubspot: extra.hubspot, rpc }, sinal));
        break;
      }
      default:
        return falhou("ferramenta que não existe");
    }
    if (typeof texto !== "string") throw new ErroRpc(200, "sem_dado");
    if (texto.length > teto) return falhou(nome.startsWith("hubspot_") ? HUBSPOT_NAO_COUBE : "resultado grande demais; peça um período menor ou uma estratégia só");
    return { texto, ok: true, pessoas };
  } catch (e) {
    sinal.throwIfAborted();
    if (e instanceof EntradaInvalida) return falhou(e.message);
    if (nome.startsWith("hubspot_")) {
      // O HubSpot falhou, ou a conferência no banco falhou, e sem ela nada do HubSpot pode sair. O motivo fica no log
      // (o hubspot.ts já gravou o status); o modelo só sabe que não leu.
      const motivo = e instanceof FalhaHubspot ? `hubspot ${e.motivo}` : e instanceof ErroRpc ? `${e.status} ${e.codigo}` : "rede";
      console.error(JSON.stringify({ ferramenta: nomeParaRegistro(nome), erro: motivo }));
      if (e instanceof FalhaHubspot && e.motivo === "contatos_demais") return falhou(HUBSPOT_CONTATOS_DEMAIS);
      if (e instanceof FalhaHubspot && (e.motivo === "chaves_demais" || e.motivo === "chave_ilegivel")) return falhou(HUBSPOT_SEM_CONFERIR);
      if (e instanceof FalhaHubspot && e.motivo === "chamadas_demais") return falhou(HUBSPOT_CHAMADAS_DEMAIS);
      return falhou(e instanceof FalhaHubspot && e.motivo === "leitura_parcial" ? HUBSPOT_PARCIAL : HUBSPOT_FALHOU);
    }
    if (e instanceof ErroRpc && e.codigo === "22023") return falhou("período inválido: de 1 a 31 dias, sem começar no futuro");
    console.error(JSON.stringify({ ferramenta: nomeParaRegistro(nome), erro: e instanceof ErroRpc ? `${e.status} ${e.codigo}` : "rede" }));
    return falhou("a consulta falhou; diga que o dado não veio");
  }
}

// O nome que vai para o registro: só os conhecidos. O modelo pode inventar qualquer texto.
export function nomeParaRegistro(nome: string): string {
  return FERRAMENTAS.some((f) => f.name === nome) ? nome : "desconhecida";
}
