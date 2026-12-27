import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import type { Achado, Consulta, Estudo, GastoDoMes, Leitura, Nivel, Pedido } from "./fonteColeta";
import T from "./textos.json";

// As contas e as regras da tela da Coleta (MOT-533), sem React.

export const usd = (v: number): string =>
  v > 0 && v < 0.005 ? T.menos_de_um_centavo : `US$ ${v.toLocaleString("pt-BR", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
/** O que resta no mês, para baixo no centavo: a tela nunca mostra um valor que não cabe. */
export function usdLivre(v: number): string {
  const centavos = Math.floor(v * 100 + 1e-6); // 0,21 menos 0,20 dá 0,0099999: a folga é do ponto flutuante
  return centavos > 0 || v < 1e-9 ? usd(centavos / 100) : T.menos_de_um_centavo;
}
/** Teto e pior caso, com as 4 casas do banco quando elas existem: arredondar mudaria o valor autorizado. */
export const usdExato = (v: number): string => `US$ ${v.toLocaleString("pt-BR", { minimumFractionDigits: 2, maximumFractionDigits: 4 })}`;
export const inteiro = (n: number): string => n.toLocaleString("pt-BR");
export const contar = (n: number, [um, muitos]: string[]): string => `${inteiro(n)} ${n === 1 ? um : muitos}`;

const fuso = (o: Intl.DateTimeFormatOptions) => new Intl.DateTimeFormat("pt-BR", { timeZone: "America/Sao_Paulo", ...o });
export const diaDe = (quando: string): string => fuso({ day: "2-digit", month: "2-digit", year: "numeric" }).format(new Date(quando));
export const horaDe = (quando: Date): string => fuso({ hour: "2-digit", minute: "2-digit" }).format(quando);
export const hojeEmSaoPaulo = (): string => new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo" }).format(new Date());
export const mesAno = (dia: string): string => `${T.meses[Number(dia.slice(5, 7)) - 1]!.slice(0, 3)}/${dia.slice(0, 4)}`;
export const nomeDoMes = (dia: string): string => T.meses[Number(dia.slice(5, 7)) - 1]!;
/** O dia 1 do mês seguinte, em DD/MM/AAAA. */
export const viradaDoMes = (mes: string): string => {
  const seguinte = somarMeses(mes.slice(0, 7), 1);
  return `01/${seguinte.slice(5, 7)}/${seguinte.slice(0, 4)}`;
};

// Os meses do pedido andam como AAAA-MM.
const indice = (mes: string) => Number(mes.slice(0, 4)) * 12 + Number(mes.slice(5, 7)) - 1;
export const somarMeses = (mes: string, n: number): string => {
  const i = indice(mes) + n;
  return `${Math.floor(i / 12)}-${String((i % 12) + 1).padStart(2, "0")}`;
};
export const quantosMeses = (de: string, ate: string): number => indice(ate) - indice(de) + 1;
const ultimoDia = (mes: string): string => `${mes}-${new Date(Date.UTC(Number(mes.slice(0, 4)), Number(mes.slice(5, 7)), 0)).getUTCDate()}`;

export const livreNoMes = (g: GastoDoMes): number => Math.max(g.limite_usd - g.gasto_usd - g.comprometido_usd, 0);

// Em que ponto do dinheiro o estudo está, e portanto o que a tela oferece. Quem decide é o banco: o preço que subiu, o custo
// que passou da reserva e o teto que acabou chegam juntos em precisa_de_conta_nova.
export type Fase = "sem_conta" | "conta_vencida" | "espera_ok" | "pode_comecar" | "buscando" | "encerrado";
export function faseDo(e: Estudo): Fase {
  if (e.situacao === "concluido" || e.situacao === "cancelado") return "encerrado";
  if (e.situacao === "rodando") return "buscando";
  if (!e.conta || e.situacao === "rascunho") return "sem_conta";
  if (e.precisa_de_conta_nova) return "conta_vencida";
  return e.precisa_de_ok ? "espera_ok" : "pode_comecar";
}
/** Outra pessoa mexeu no estudo depois que a tela o leu: refazer a conta agora derrubaria a parada, a conta ou o OK dela. */
export const mudou = (naTela: Estudo, agora: Estudo | undefined): boolean =>
  !agora || agora.situacao !== naTela.situacao || agora.conta?.estimativa !== naTela.conta?.estimativa || agora.conta_aprovada !== naTela.conta_aprovada;
/** Parar um estudo que não anda não faz nada no banco e não dá erro: a frase sai da situação relida, e não do pedido. */
export function reciboDeParar(agora: Estudo | null): string {
  const R = T.recibos;
  if (agora?.situacao === "concluido") return R.parar_concluido;
  if (agora?.situacao === "cancelado") return R.parar_cancelado;
  if (agora?.situacao !== "parado") return R.parar_a_conferir;
  return agora.parada_motivo === "pedido" ? R.parou : R.parar_ja_parado;
}
/** Espera uma pessoa decidir sobre dinheiro: sobe para o topo da lista. */
export const esperaDecisao = (e: Estudo): boolean => ["sem_conta", "conta_vencida", "espera_ok"].includes(faseDo(e));

export const podePedir = (n: Nivel): boolean => n >= 2;
export const podeAutorizar = (n: Nivel): boolean => n === 3;
/** Cancelar não tem volta: só o aprovador ou quem pediu. */
export const podeCancelar = (n: Nivel, e: Estudo): boolean => faseDo(e) !== "encerrado" && (n === 3 || (n === 2 && e.meu));

/** O teto que já vem no campo: o dobro do provável, para cima no centavo, sem passar do pior caso (regra do PRD). */
export const tetoSugerido = (esperado: number, maximo: number): number => Math.min(Math.ceil(esperado * 200 - 1e-7) / 100, maximo);
// O limite do mês barra o estudo parado ou autorizado: as contas das duas saídas, esperar ou refazer a conta com um valor menor
// (decisão do Felipe, 26/12/2026). O banco guarda o teto com 4 casas: o que resta arredonda para baixo, e a reserva, para cima.
export const cabeNoTeto = (livre: number): number => Math.floor(livre * 1e4 + 1e-6) / 1e4;
export const reservaDaProxima = (e: Estudo): number => Math.ceil((e.proxima_reserva_usd ?? 0) * 1e4 - 1e-6) / 1e4;
/** O que falta gastar do OK que vale agora: é isso que o banco exige que caiba no mês ao retomar. */
export const faltaGastar = (e: Estudo): number => Math.max((e.autorizado_usd ?? 0) - e.gasto_usd, 0);
/** O maior valor que ainda cabe no mês, ou nulo se ele não paga nem uma página da próxima busca: o estudo pararia de novo na hora.
 * É um piso: com mais páginas de uma vez a reserva é maior. Com reserva zero, basta sobrar algum valor, porque o OK não pode ser zero. */
export function valorMenor(e: Estudo, livre: number): number | null {
  const v = cabeNoTeto(livre);
  return e.conta && e.conta.maximo_usd > 0 && e.proxima_reserva_usd !== null && v > 0 && v >= reservaDaProxima(e) ? v : null;
}
export const escreverTeto = (v: number): string => v.toFixed(4).replace(/0{1,2}$/, "").replace(".", ",");
/** O valor digitado, ou nulo se não for um teto que o banco aceita para esta conta. */
export function lerTeto(digitado: string, maximo: number): number | null {
  const limpo = digitado.trim();
  if (!/^\d{1,4}([.,]\d{1,4})?$/.test(limpo)) return null;
  const v = Number(limpo.replace(",", "."));
  return v <= maximo && (v > 0 || maximo === 0) ? v : null; // teto zero, só na conta que não custa nada
}

// O pedido, como a pessoa preenche: as listas são um texto só, separado por vírgula.
export interface MarcaDoPedido {
  nome: string;
  variacoes: string;
  vozes: string;
  excluir: string;
}
export interface Formulario {
  marcas: MarcaDoPedido[];
  de: string; // AAAA-MM
  ate: string;
  noticias: boolean;
  geral: boolean;
}
export const MAX_MARCAS = 11;
const MAX_CONSULTAS = 200;
const MAX_TERMO = 200;
const MAX_TITULO = 120;
const PAGINAS = { noticias: 10, geral: 3, porta_voz: 5 }; // na geral, depois da página 3 a data deixa de valer (prova de 24/12/2026)

export const marcaVazia = (): MarcaDoPedido => ({ nome: "", variacoes: "", vozes: "", excluir: "" });
export const formularioVazio = (hoje: string): Formulario => ({
  marcas: [marcaVazia(), marcaVazia()],
  de: somarMeses(hoje, -12),
  ate: somarMeses(hoje, -1),
  noticias: true,
  geral: true,
});

const semRepetir = (nomes: string[]): string[] => {
  const vistos = new Set<string>();
  return nomes.filter((n) => {
    const chave = n.toLowerCase();
    return n && !vistos.has(chave) && vistos.add(chave);
  });
};
export const separar = (t: string): string[] => semRepetir(t.split(",").map((x) => x.trim()));

export type Problemas = Partial<Record<"nome" | "repetida" | "periodo" | "onde" | "termos", string>>;

/** O pedido no formato do banco, ou o que falta acertar. */
export function montarPedido(f: Formulario, hoje: string): { pedido: Pedido } | { problemas: Problemas } {
  const problemas: Problemas = {};
  // O campo de concorrente vazio não entra, mas o que foi escrito dentro dele não some calado.
  const usadas = f.marcas.map((m) => ({ ...m, nome: m.nome.trim() })).filter((m, i) => i === 0 || m.nome || (m.variacoes + m.vozes + m.excluir).trim());
  if (!usadas[0]!.nome) problemas.nome = T.pedido.problemas.nome;
  if (usadas.slice(1).some((m) => !m.nome)) problemas.repetida = T.pedido.problemas.concorrente_sem_nome;
  else if (semRepetir(usadas.map((m) => m.nome)).length !== usadas.filter((m) => m.nome).length) problemas.repetida = T.pedido.problemas.repetida;
  const meses = quantosMeses(f.de, f.ate);
  // Navegador sem o seletor de mês mostra um campo de texto: o formato se confere aqui.
  if (![f.de, f.ate].every((m) => /^20\d\d-(0[1-9]|1[0-2])$/.test(m))) problemas.periodo = T.pedido.problemas.mes;
  else if (f.ate > hoje.slice(0, 7)) problemas.periodo = T.pedido.problemas.futuro;
  else if (meses < 1) problemas.periodo = T.pedido.problemas.ordem;
  else if (meses > 12) problemas.periodo = T.pedido.problemas.longo;
  if (!f.noticias && !f.geral) problemas.onde = T.pedido.problemas.onde;

  const consultas = usadas.flatMap((m, marca) => {
    const excluir = separar(m.excluir);
    const nomes = semRepetir([m.nome, ...separar(m.variacoes)]);
    const buscas = (["noticias", "geral"] as const).filter((b) => f[b]);
    const porNome = nomes.flatMap((termo, i) =>
      buscas.map((busca): Consulta => ({ marca, termo, tipo: i === 0 ? "nome" : "variacao", busca, janelas: "mensal", paginas: PAGINAS[busca], excluir })),
    );
    // O porta-voz com o mesmo nome da marca já está sendo buscado: o banco recusa o mesmo termo duas vezes.
    const jaTem = f.noticias ? nomes.length : 0;
    const vozes = semRepetir([...nomes.slice(0, jaTem), ...separar(m.vozes)]).slice(jaTem);
    return [...porNome, ...vozes.map((termo): Consulta => ({ marca, termo, tipo: "porta_voz", busca: "noticias", janelas: "unica", paginas: PAGINAS.porta_voz, excluir }))];
  });
  if (consultas.length > MAX_CONSULTAS || consultas.some((c) => c.termo.length > MAX_TERMO)) problemas.termos = T.pedido.problemas.termos;
  if (Object.keys(problemas).length) return { problemas };

  const outras = usadas.length - 1;
  const resto = outras ? ` ${T.pedido.e} ${contar(outras, T.pedido.concorrentes_conta)}` : "";
  const nome = usadas[0]!.nome;
  const fim = ultimoDia(f.ate);
  return {
    pedido: {
      titulo: nome.slice(0, MAX_TITULO - resto.length) + resto,
      inicio: `${f.de}-01`,
      fim: fim > hoje ? hoje : fim, // no mês que ainda corre, até hoje
      marcas: usadas.map((m) => m.nome),
      consultas,
    },
  };
}

/** O caminho de volta: o pedido gravado no formulário, para corrigir ou pedir um igual. */
export function formularioDe(p: Pedido): Formulario {
  const da = (i: number, tipo: Consulta["tipo"]) => p.consultas.filter((c) => c.marca === i && c.tipo === tipo).map((c) => c.termo);
  const usa = (busca: Consulta["busca"]) => p.consultas.some((c) => c.tipo !== "porta_voz" && c.busca === busca);
  return {
    marcas: p.marcas.map((nome, i) => ({
      nome,
      variacoes: semRepetir(da(i, "variacao")).join(", "),
      vozes: semRepetir(da(i, "porta_voz")).join(", "),
      excluir: semRepetir(p.consultas.filter((c) => c.marca === i).flatMap((c) => c.excluir)).join(", "),
    })),
    de: p.inicio.slice(0, 7),
    ate: p.fim.slice(0, 7),
    noticias: usa("noticias"),
    geral: usa("geral"),
  };
}

/** Só http e https viram link: o endereço vem de fora. */
export function linkSeguro(url: string | null): string | null {
  try {
    const u = new URL(url ?? "");
    return u.protocol === "https:" || u.protocol === "http:" ? u.href : null;
  } catch {
    return null;
  }
}
/** Da mais nova para a mais antiga; sem data no fim. */
export const porData = (a: Achado, b: Achado): number => (b.publicado_em ?? "").localeCompare(a.publicado_em ?? "") || b.id - a.id;

export const codigoDe = (e: unknown): string => (e instanceof ErroDeLeitura || e instanceof ErroDeGravacao ? (e.codigo ?? "") : "");
/** O banco ainda não tem a função ou o esquema: o app foi ao ar antes da migração. */
export const naoLigado = (e: unknown): boolean => ["PGRST106", "PGRST202"].includes(codigoDe(e));
/** A frase do erro de gravação. Sem código conhecido, a tela não sabe se gravou, e diz isso. */
export function fraseDoErro(e: unknown, proprias: Record<string, string> = {}): string {
  const frases: Record<string, string> = { ...T.erros, ...proprias };
  const codigo = codigoDe(e);
  return codigo && Object.hasOwn(frases, codigo) ? frases[codigo]! : T.erros.sem_confirmacao;
}

/** A lista de matérias junta os três grupos. Ela só está fechada se o banco diz que está completo e nenhuma busca, de grupo nenhum, falhou. */
export const faltouLer = (l: Pick<Leitura, "completo" | "buscas_com_falha">): boolean => !l.completo || l.buscas_com_falha > 0;

export type Rota = { tela: "lista" } | { tela: "novo"; igual: number | null; troca: number | null } | { tela: "estudo"; id: number };
/** /coleta · /coleta/31 · /coleta/novo · /coleta/novo/31 (um igual) · /coleta/corrigir/31 */
export function rotaDo(caminho: string): Rota {
  const [, , a, b] = caminho.replace(/\/+$/, "").split("/");
  const id = (v: string | undefined) => (/^[1-9]\d{0,15}$/.test(v ?? "") ? Number(v) : null);
  if (a === "novo") return { tela: "novo", igual: id(b), troca: null };
  if (a === "corrigir" && id(b)) return { tela: "novo", igual: id(b), troca: id(b) };
  return id(a) ? { tela: "estudo", id: id(a)! } : { tela: "lista" };
}
