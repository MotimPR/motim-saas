// A agenda de eventos do modo de demonstração e dos testes (P-MOT-28): eventos INVENTADOS, em domínio reservado (exemplo.test), com a
// gravação em memória. Imita do banco (saas_eventos_1) só o que a tela percebe: o repetido, o teto de acompanhados, o que sai junto
// com a porta e com o dia, a exclusão que guarda e o histórico. As datas saem do dia de hoje, para a agenda não envelhecer.
import type { DadosDoEvento, FonteDeEventos } from "../eventos/fonteEventos";
import { FORMATOS, SEGMENTOS, TETO_DE_ACOMPANHADOS, type Evento, type Mudanca } from "../eventos/regras";
import { ErroDeGravacao } from "../fonte";
import { hojeEmSaoPaulo } from "../links/lancamento";

export const somarDias = (dia: string, n: number) => new Date(Date.parse(`${dia}T12:00:00Z`) + n * 86_400_000).toISOString().slice(0, 10);

const VAZIO: Omit<Evento, "id"> = {
  nome: "", link: "", inicio: null, fim: null, previsto: null, cidade: null, uf: null, local: null, modalidade: null, segmento: null, outros_segmentos: [],
  formato: null, perfil: "mercado", organizador: null, data_origem: null, fontes: [], observacao: null, porta: null, porta_situacao: null, porta_link: null,
  prazo: null, porta_conferida_em: null, acompanhado: false, excluido_em: null, motivo_exclusao: null,
};
export const eventoDe = (id: number, x: Partial<Evento>): Evento => ({ ...VAZIO, id, nome: `Evento Exemplo ${id}`, link: `https://exemplo.test/evento-${id}`, ...x });

const CIDADES: Array<[string, string]> = [["São Paulo", "SP"], ["Rio de Janeiro", "RJ"], ["Belo Horizonte", "MG"], ["Brasília", "DF"], ["Fortaleza", "CE"], ["Curitiba", "PR"], ["Recife", "PE"]];

/** Os primeiros mostram cada situação da tela; os outros dão à lista o tamanho da base de verdade. */
export function eventosDeExemplo(hoje: string, quantos = 1850): Evento[] {
  const em = (n: number) => somarDias(hoje, n);
  const mes = (n: number) => em(n).slice(0, 7);
  const base: Array<Partial<Evento>> = [
    { nome: "Congresso Exemplo de Tecnologia", inicio: em(75), fim: em(77), cidade: "São Paulo", uf: "SP", local: "Centro de Convenções Exemplo", modalidade: "presencial", segmento: "Tecnologia e software", outros_segmentos: ["IA e dados"], formato: FORMATOS[0], organizador: "Associação Exemplo", data_origem: "site oficial do evento", fontes: ["Agenda Exemplo", "Site do evento"], porta: "candidatura", porta_situacao: "aberta", porta_link: "https://exemplo.test/chamada-de-palestras", prazo: em(20), porta_conferida_em: em(-3), acompanhado: true },
    { nome: "Fórum Exemplo de Marketing", inicio: em(110), cidade: "Rio de Janeiro", uf: "RJ", modalidade: "hibrido", segmento: "Marketing, vendas e comunicação", formato: FORMATOS[2], organizador: "Instituto Exemplo", porta: "conversa", porta_conferida_em: em(-10), acompanhado: true },
    { nome: "Feira Exemplo do Varejo", inicio: em(140), fim: em(142), cidade: "São Paulo", uf: "SP", modalidade: "presencial", segmento: "Varejo e e-commerce", formato: FORMATOS[1], porta: "cota", porta_situacao: "ainda_nao_abriu", porta_conferida_em: em(-10) },
    { nome: "Conversas Exemplo", inicio: em(33), modalidade: "online", segmento: "RH e liderança", formato: FORMATOS[6], porta: "podcast", porta_link: "https://exemplo.test/podcast", porta_conferida_em: em(-1) },
    { nome: "Encontro Exemplo de Finanças", previsto: mes(150), cidade: "Curitiba", uf: "PR", segmento: "Finanças e fintech", porta_conferida_em: em(-5), observacao: "O site ainda não traz os dias." },
    { nome: "Prêmio Exemplo de Inovação", previsto: em(400).slice(0, 4), segmento: "IA e dados", formato: FORMATOS[5] },
    { nome: "Semana Exemplo da Indústria", cidade: "Joinville", uf: "SC", segmento: "Indústria, energia e logística" },
    { nome: "Jornada Exemplo de Cardiologia", inicio: em(60), fim: em(62), cidade: "Salvador", uf: "BA", modalidade: "presencial", segmento: "Saúde", formato: FORMATOS[0], perfil: "academico" },
    { nome: "Encerrado Exemplo", inicio: em(-20), fim: em(-19), cidade: "Recife", uf: "PE", segmento: "Educação", porta: "candidatura", porta_situacao: "encerrada", prazo: em(-60) },
  ];
  for (let n = base.length; n < quantos; n++) {
    const segmento = SEGMENTOS[(n * 7) % SEGMENTOS.length]!;
    const inicio = em((n * 37) % 520);
    const cidade = n % 5 ? CIDADES[(n * 3) % CIDADES.length]! : null;
    base.push({
      nome: `${FORMATOS[(n * 5) % FORMATOS.length]!.split(/[ ,]/)[0]} Exemplo ${n} de ${segmento}`,
      inicio, fim: n % 3 ? somarDias(inicio, 1) : null, cidade: cidade?.[0] ?? null, uf: cidade?.[1] ?? null,
      modalidade: cidade ? "presencial" : n % 10 ? null : "online", segmento, formato: FORMATOS[(n * 5) % FORMATOS.length], perfil: n % 4 ? "mercado" : "academico",
      data_origem: "agenda do setor", fontes: ["Agenda Exemplo"],
    });
  }
  return base.slice(0, quantos).map((x, i) => eventoDe(i + 1, x));
}

export function bancoDeEventos(eventos: Evento[] = eventosDeExemplo(hojeEmSaoPaulo())): FonteDeEventos {
  const linhas = structuredClone(eventos);
  const historia = new Map<number, Mudanca[]>(linhas.map((e) => [e.id, [{ quando: new Date().toISOString(), tipo: "inclusao", campos: {}, por_email: null }]]));
  const eu = "pessoa@motim.cc";
  const achar = (id: number, excluido = false): Evento => {
    const e = linhas.find((l) => l.id === id && (l.excluido_em !== null) === excluido);
    if (!e) throw new ErroDeGravacao("eventos: evento inexistente", "P0002");
    return e;
  };
  const minusculo = (t: string | null) => t?.toLowerCase() ?? null;
  const recusarRepetido = (v: Evento) => {
    const outro = linhas.find((e) => !e.excluido_em && e.id !== v.id && minusculo(e.nome) === minusculo(v.nome) && e.inicio === v.inicio && e.previsto === v.previsto && (!e.cidade || !v.cidade || minusculo(e.cidade) === minusculo(v.cidade)));
    if (outro) throw new ErroDeGravacao("eventos: este evento já está na base", "23505", `id ${outro.id}`);
  };
  /** Os checks que olham mais de um campo: só aparecem quando outra pessoa mudou o evento no meio da correção. */
  const recusarCombinacao = (v: Evento) => {
    const semPorta = !v.porta && (v.porta_situacao || v.porta_link || v.prazo);
    if (semPorta || (v.inicio && v.previsto) || (v.fim && (!v.inicio || v.fim < v.inicio))) throw new ErroDeGravacao("eventos: violates check constraint", "23514");
  };
  /** Grava por cima e conta no histórico o que mudou, como o gatilho do banco. */
  const mudar = (e: Evento, x: Partial<Evento>) => {
    const campos = Object.fromEntries((Object.keys(x) as (keyof Evento)[]).filter((k) => JSON.stringify(e[k]) !== JSON.stringify(x[k])).map((k) => [k, { de: e[k], para: x[k] }]));
    Object.assign(e, x);
    if (Object.keys(campos).length) historia.get(e.id)!.push({ quando: new Date().toISOString(), tipo: "mudanca", campos, por_email: eu });
    return e.id;
  };
  const comDependentes = (d: Partial<DadosDoEvento>): Partial<DadosDoEvento> => ({
    ...(d.porta === null ? { porta_situacao: null, porta_link: null, prazo: null } : {}),
    ...(d.inicio === null ? { fim: null } : d.inicio ? { previsto: null } : {}),
    ...d,
  });
  return {
    listar: async (excluidos) => structuredClone(linhas.filter((e) => (e.excluido_em !== null) === excluidos)),
    historico: async (id) => structuredClone(historia.get(id) ?? []),
    async incluir(dados) {
      const novo = eventoDe(Math.max(0, ...linhas.map((e) => e.id)) + 1, comDependentes(dados));
      recusarRepetido(novo);
      recusarCombinacao(novo);
      linhas.push(novo);
      historia.set(novo.id, [{ quando: new Date().toISOString(), tipo: "inclusao", campos: {}, por_email: eu }]);
      return novo.id;
    },
    async corrigir(id, dados) {
      const e = achar(id);
      const x = comDependentes(dados);
      if (["nome", "inicio", "previsto", "cidade"].some((k) => k in x)) recusarRepetido({ ...e, ...x });
      recusarCombinacao({ ...e, ...x });
      return mudar(e, x);
    },
    async acompanhar(id, sim) {
      const e = achar(id);
      if (sim && linhas.filter((l) => l.acompanhado && l.id !== id).length >= TETO_DE_ACOMPANHADOS) throw new ErroDeGravacao("eventos: já são 30", "54000");
      return mudar(e, { acompanhado: sim });
    },
    excluir: async (id, motivo) => mudar(achar(id), { excluido_em: new Date().toISOString(), motivo_exclusao: motivo.trim(), acompanhado: false }),
    async restaurar(id) {
      const e = achar(id, true);
      recusarRepetido(e);
      return mudar(e, { excluido_em: null, motivo_exclusao: null });
    },
  };
}
