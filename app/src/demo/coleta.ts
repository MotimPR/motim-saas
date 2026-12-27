// A Coleta de notícias da demonstração (MOT-533): um banco em memória com as mesmas recusas do de verdade. Marcas, matérias,
// pessoas e preços são inventados. Recarregar a página volta ao começo.
import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import { GRUPOS, type Achado, type Estudo, type Evento, type FonteDaColeta, type GastoDoMes, type Grupo, type Leitura, type Nivel, type Pedido, type Prontidao, type ResultadoDaMarca, type Tarefa } from "../coleta/fonteColeta";
import { quantosMeses } from "../coleta/regras";

const EU = "voce@exemplo.test";
const OUTRA = "colega@exemplo.test";
const PRECO = 0.002;
const RESERVA = 0.003;
const MES = "2026-12-01";

export interface OpcoesDaColeta {
  nivel?: Nivel;
  prontidao?: Partial<Prontidao>;
  gasto?: Partial<GastoDoMes>;
  estudos?: Record<number, Partial<Estudo>>; // muda um estudo de exemplo, para os estados que a demonstração não tem
  resultados?: Record<number, ResultadoDaMarca[]>; // o resultado por marca, que também muda o resumo do estudo
}

const pedido = (marcas: string[], inicio = "2025-12-01", fim = "2026-11-30"): Pedido => ({
  titulo: marcas.length > 1 ? `${marcas[0]} e ${marcas.length - 1} ${marcas.length === 2 ? "concorrente" : "concorrentes"}` : marcas[0]!,
  inicio,
  fim,
  marcas,
  consultas: marcas.flatMap((termo, marca) => [
    { marca, termo, tipo: "nome" as const, busca: "noticias" as const, janelas: "mensal" as const, paginas: 10, excluir: marca ? [] : ["Exemplo Clube"] },
    { marca, termo, tipo: "nome" as const, busca: "geral" as const, janelas: "mensal" as const, paginas: 3, excluir: marca ? [] : ["Exemplo Clube"] },
    ...(marca ? [] : [{ marca, termo: "Pessoa Exemplo", tipo: "porta_voz" as const, busca: "noticias" as const, janelas: "unica" as const, paginas: 5, excluir: ["Exemplo Clube"] }]),
  ]),
});
const contaDe = (p: Pedido, estimativa: number) => {
  const meses = quantosMeses(p.inicio.slice(0, 7), p.fim.slice(0, 7));
  const buscas = p.consultas.reduce((s, c) => s + (c.janelas === "mensal" ? meses : 1), 0);
  const chamadas_max = p.consultas.reduce((s, c) => s + (c.janelas === "mensal" ? meses : 1) * c.paginas * 2, 0);
  return { estimativa, buscas, chamadas_max, esperado_usd: Math.round(buscas * 2.4 * PRECO * 1e4) / 1e4, maximo_usd: Math.round(chamadas_max * RESERVA * 1e4) / 1e4 };
};

// O resultado, com a mesma definição do banco: só o grupo nome decide o completo.
export const grupo = (buscas: number, { cortadas = 0, com_falha = 0, pendentes = 0, materias = 0, ...resto }: Partial<Grupo> = {}): Grupo => {
  const inteiras = buscas - cortadas - com_falha - pendentes;
  return { buscas, inteiras, cortadas, com_falha, pendentes, canceladas: 0, lido_ate_o_fim: buscas > 0 && inteiras === buscas, ate_a_pagina: null, materias, a_mais: materias, ...resto };
};
const leitura = (g: Record<(typeof GRUPOS)[number], Grupo>, completo: boolean): Leitura => ({
  ...g,
  completo,
  materias: completo ? g.nome.materias : null,
  materias_parciais: g.nome.materias,
  materias_total: g.nome.a_mais + g.geral.a_mais + g.porta_voz.a_mais,
  buscas_com_falha: g.nome.com_falha + g.geral.com_falha + g.porta_voz.com_falha,
});
export const marca = (marca_ordem: number, nome_da_marca: string, nome: Grupo, geral = grupo(0), porta_voz = grupo(0), sem_link = 0): ResultadoDaMarca => ({
  marca_ordem,
  marca: nome_da_marca,
  sem_link,
  ...leitura({ nome, geral, porta_voz }, nome.lido_ate_o_fim),
});
const resumo = (marcas: ResultadoDaMarca[]) => {
  const soma = (g: (typeof GRUPOS)[number]): Grupo => {
    const da = (k: "buscas" | "cortadas" | "com_falha" | "pendentes" | "materias" | "a_mais") => marcas.reduce((s, m) => s + m[g][k], 0);
    const paginas = marcas.flatMap((m) => m[g].ate_a_pagina ?? []);
    return grupo(da("buscas"), { cortadas: da("cortadas"), com_falha: da("com_falha"), pendentes: da("pendentes"), materias: da("materias"), a_mais: da("a_mais"), ate_a_pagina: paginas.length ? Math.min(...paginas) : null });
  };
  const g = { nome: soma("nome"), geral: soma("geral"), porta_voz: soma("porta_voz") };
  return {
    ...leitura(g, marcas.every((m) => m.completo)),
    buscas: g.nome.buscas + g.geral.buscas + g.porta_voz.buscas,
    buscas_com_problema: g.nome.cortadas + g.nome.com_falha + g.geral.com_falha + g.porta_voz.com_falha,
    marcas_sem_busca_por_nome: marcas.filter((m) => !m.nome.buscas).length,
  };
};
/** Todas as buscas do pedido no mesmo ponto: por fazer ou lidas até o fim. */
const marcasDo = (p: Pedido, ponto: "pendentes" | "inteiras", materias = 0): ResultadoDaMarca[] =>
  p.marcas.map((m, i) => {
    const de = (g: (typeof GRUPOS)[number], achadas = 0) => {
      const minhas = p.consultas.filter((c) => c.marca === i && (c.tipo === "porta_voz" ? "porta_voz" : c.busca === "geral" ? "geral" : "nome") === g);
      const buscas = minhas.reduce((s, c) => s + (c.janelas === "mensal" ? quantosMeses(p.inicio.slice(0, 7), p.fim.slice(0, 7)) : 1), 0);
      return grupo(buscas, { pendentes: ponto === "pendentes" ? buscas : 0, materias: achadas });
    };
    return marca(i, m, de("nome", i ? 0 : materias), de("geral"), de("porta_voz"));
  });

interface Guardado {
  e: Estudo;
  p: Pedido;
  eventos: Evento[];
  marcas: ResultadoDaMarca[];
}

function estudo(id: number, p: Pedido, parte: Partial<Estudo>, marcas: ResultadoDaMarca[] = marcasDo(p, "pendentes")): Guardado {
  const conta = contaDe(p, id * 10);
  const e: Estudo = {
    id,
    titulo: p.titulo,
    situacao: "estimado",
    parada_motivo: null,
    pedido_por_email: EU,
    pedido_em: `2026-12-${String(id - 10).padStart(2, "0")}T13:00:00Z`,
    meu: true,
    inicio: p.inicio,
    fim: p.fim,
    marcas: p.marcas,
    conta,
    conta_aprovada: false,
    precisa_de_conta_nova: false,
    autorizado_usd: null,
    gasto_usd: 0,
    ...resumo(marcas),
    buscas_encerradas: 0,
    precisa_de_ok: parte.conta !== null && !parte.conta_aprovada,
    proxima_reserva_usd: parte.conta === null || parte.situacao === "concluido" || parte.situacao === "cancelado" ? null : RESERVA,
    ...parte,
  };
  const evento = (tipo: string, detalhe: Record<string, unknown> = {}): Evento => ({ quando: e.pedido_em, tipo, detalhe, por_email: e.pedido_por_email });
  const eventos = [evento("pedido")];
  if (e.conta) eventos.push(evento("estimado", { custo_esperado_usd: conta.esperado_usd, custo_maximo_usd: conta.maximo_usd }));
  if (e.autorizado_usd !== null) eventos.push(evento("aprovado", { teto_usd: e.autorizado_usd }), evento("iniciado"));
  if (e.situacao === "parado") eventos.push(evento("parado", { motivo: e.parada_motivo }));
  if (e.situacao === "concluido" || e.situacao === "cancelado") eventos.push(evento(e.situacao));
  return { e, p, eventos, marcas };
}

function estudosDeExemplo(): Guardado[] {
  const ok = { conta_aprovada: true };
  return [
    estudo(33, pedido(["Marca Exemplo", "Concorrente Um", "Concorrente Dois"]), {}),
    estudo(32, pedido(["Marca Exemplo Dois", "Concorrente Três"]), { ...ok, situacao: "rodando", autorizado_usd: 1.2, gasto_usd: 0.31, buscas_encerradas: 27, materias_parciais: 41 }),
    estudo(31, pedido(["Marca Exemplo Três"]), { ...ok, situacao: "parado", parada_motivo: "preco_mudou", precisa_de_conta_nova: true, autorizado_usd: 0.5, gasto_usd: 0.12, buscas_encerradas: 11, meu: false, pedido_por_email: OUTRA }),
    estudo(30, pedido(["Marca Exemplo Quatro", "Concorrente Quatro"]), { ...ok, situacao: "parado", parada_motivo: "pedido", autorizado_usd: 0.9, gasto_usd: 0.2, buscas_encerradas: 18 }),
    estudo(29, pedido(["Marca Exemplo Cinco"]), { situacao: "rascunho", conta: null }),
    estudo(28, pedido(["Marca Exemplo Seis", "Concorrente Cinco"]), { ...ok, situacao: "concluido", autorizado_usd: 0.6, gasto_usd: 0.27, buscas_encerradas: 49 }, RESULTADOS[28]),
    estudo(27, pedido(["Marca Exemplo Sete", "Concorrente Seis"]), { ...ok, situacao: "concluido", autorizado_usd: 0.6, gasto_usd: 0.3, buscas_encerradas: 49 }, RESULTADOS[27]),
    estudo(26, pedido(["Marca Exemplo Oito"]), { situacao: "cancelado", autorizado_usd: 0.4, gasto_usd: 0.05 }),
  ];
}

const RESULTADOS: Record<number, ResultadoDaMarca[]> = {
  28: [
    marca(0, "Marca Exemplo Seis", grupo(12, { materias: 3 }), grupo(12, { cortadas: 4, ate_a_pagina: 3, materias: 2, a_mais: 1 }), grupo(1, { cortadas: 1, ate_a_pagina: 5, materias: 1, a_mais: 0 }), 1),
    marca(1, "Concorrente Cinco", grupo(12), grupo(12, { cortadas: 1, ate_a_pagina: 3 })),
  ],
  27: [
    marca(0, "Marca Exemplo Sete", grupo(12, { materias: 3 }), grupo(12, { cortadas: 2, com_falha: 1, ate_a_pagina: 3, materias: 1, a_mais: 1 }), grupo(1), 1),
    marca(1, "Concorrente Seis", grupo(12, { cortadas: 1, com_falha: 2, materias: 1 }), grupo(12, { cortadas: 1, ate_a_pagina: 3 })),
  ],
};
const achado = (id: number, parte: Partial<Achado>): Achado => ({
  id,
  veiculo: "Jornal de Exemplo",
  titulo: "Empresa inventada abre unidade nova",
  publicado_em: "2026-10-14",
  data_texto: null,
  url: `https://jornal.exemplo.test/materia-${id}`,
  marcas: [0],
  fora_do_periodo: false,
  ...parte,
});
const DA_MARCA: Achado[] = [
  achado(1, {}),
  achado(2, { titulo: "Setor inventado cresce no trimestre", veiculo: "Portal de Exemplo", publicado_em: "2026-11-03", url: null }),
  achado(3, { titulo: "Entrevista com a direção da empresa inventada", publicado_em: null, data_texto: "há 3 semanas" }),
  achado(4, { titulo: "Notícia antiga da empresa inventada", publicado_em: "2024-05-20", fora_do_periodo: true }),
  achado(5, { titulo: "Lista de empresas inventadas para acompanhar", veiculo: "Blog de Exemplo", publicado_em: "2026-08-09" }),
];
const ACHADOS: Record<number, Achado[]> = { 28: DA_MARCA, 27: [...DA_MARCA, achado(6, { titulo: "Empresa inventada vizinha muda de sede", publicado_em: "2026-06-18", marcas: [1] })] };
const tarefa = (id: number, de: string, ate: string, desfecho: string, parte: Partial<Tarefa> = {}): Tarefa => {
  const t: Tarefa = { id, marca_ordem: 1, termo: "Concorrente Seis", de, ate, desfecho, grupo: "nome", leitura: desfecho === "lido" ? "inteira" : "falha", problema: false, ...parte };
  return { ...t, problema: t.leitura === "falha" || (t.leitura === "cortada" && t.grupo === "nome") };
};
const TAREFAS = [
  tarefa(1, "2026-02-01", "2026-02-28", "falhou"),
  tarefa(2, "2026-03-01", "2026-03-31", "falhou"),
  tarefa(3, "2026-04-01", "2026-04-30", "lido", { leitura: "cortada" }),
  tarefa(4, "2026-05-01", "2026-05-31", "lido"),
  tarefa(5, "2026-05-01", "2026-05-31", "lido", { grupo: "geral", leitura: "cortada" }),
  tarefa(6, "2026-07-01", "2026-07-31", "recusado", { marca_ordem: 0, termo: "Marca Exemplo Sete", grupo: "geral" }),
];

export function bancoDaColeta({ nivel = 3, prontidao, gasto, estudos = {}, resultados = {} }: OpcoesDaColeta = {}): FonteDaColeta {
  const guardados = estudosDeExemplo();
  for (const g of guardados) {
    g.marcas = resultados[g.e.id] ?? g.marcas;
    Object.assign(g.e, resultados[g.e.id] && resumo(g.marcas), estudos[g.e.id]);
  }
  const mes: GastoDoMes = { mes: MES, limite_usd: 150, gasto_usd: 21.4, fixos_usd: 20, comprometido_usd: 0.89, ...gasto };
  const exigir = (n: Nivel) => {
    if (nivel < n) throw new ErroDeGravacao("coleta: sem acesso", "42501");
  };
  const achar = (id: number): Guardado => {
    if (nivel < 1) throw new ErroDeLeitura("coleta: sem acesso", "42501");
    const g = guardados.find((x) => x.e.id === id);
    if (!g) throw new ErroDeLeitura("coleta: estudo não encontrado", "22023");
    return g;
  };
  const registrar = (g: Guardado, tipo: string, detalhe: Record<string, unknown> = {}) => void g.eventos.push({ quando: new Date().toISOString(), tipo, detalhe, por_email: EU });
  const estado = () => new ErroDeGravacao("coleta: a situação do estudo não permite", "55000");
  const resta = (e: Estudo) => Math.max((e.autorizado_usd ?? 0) - e.gasto_usd, 0);
  // Só estudo autorizado ou rodando reserva valor no mês.
  const reservar = (g: Guardado, situacao: Estudo["situacao"]) => {
    const reserva = (s: string) => (s === "aprovado" || s === "rodando" ? resta(g.e) : 0);
    mes.comprometido_usd = Math.max(mes.comprometido_usd - reserva(g.e.situacao) + reserva(situacao), 0);
    g.e.situacao = situacao;
  };
  const naoCabe = (valor: number) => {
    const livre = mes.limite_usd - mes.gasto_usd - mes.comprometido_usd;
    return valor > livre + 1e-9 ? { ok: false as const, motivo: "limite_mensal", livre_usd: Math.max(livre, 0), teto_usd: valor } : null;
  };

  return {
    nivel: async () => nivel,
    prontidao: async () => ({ fornecedor_pronto: true, robo_ligado: true, ...prontidao }),
    gastoDoMes: async () => ({ ...mes }),
    listarEstudos: async () => guardados.map((g) => ({ ...g.e })).sort((a, b) => b.id - a.id),
    lerPedido: async (id) => structuredClone(achar(id).p),
    listarEventos: async (id) => [...achar(id).eventos],
    resultado: async (id) => structuredClone(achar(id).marcas),
    listarAchados: async (id) => (achar(id), ACHADOS[id] ?? []),
    listarTarefas: async (id) => (achar(id), id === 27 ? TAREFAS : []),
    async pedir(p) {
      exigir(2);
      const id = Math.max(...guardados.map((g) => g.e.id)) + 1;
      guardados.push(estudo(id, structuredClone(p), { situacao: "rascunho", conta: null, buscas: 0, pedido_em: new Date().toISOString() }));
      return id;
    },
    async planejar(id) {
      exigir(2);
      const g = achar(id);
      if (!["rascunho", "estimado", "parado"].includes(g.e.situacao)) throw estado();
      const conta = contaDe(g.p, (g.e.conta?.estimativa ?? id * 10) + 1);
      Object.assign(g.e, { conta, conta_aprovada: false, precisa_de_conta_nova: false, precisa_de_ok: conta.maximo_usd > 0, buscas: conta.buscas, proxima_reserva_usd: RESERVA });
      if (g.e.situacao === "rascunho") g.e.situacao = "estimado";
      registrar(g, "estimado", { custo_esperado_usd: conta.esperado_usd, custo_maximo_usd: conta.maximo_usd });
    },
    async aprovar(id, estimativa, teto) {
      exigir(3);
      const g = achar(id);
      if (!["estimado", "parado"].includes(g.e.situacao) || g.e.conta_aprovada) throw estado();
      if (g.e.conta?.estimativa !== estimativa || teto <= 0 || teto > g.e.conta.maximo_usd) throw new ErroDeGravacao("coleta: estimativa ou teto", "22023");
      const recusa = naoCabe(teto);
      if (recusa) return recusa;
      Object.assign(g.e, { conta_aprovada: true, precisa_de_ok: false, autorizado_usd: g.e.gasto_usd + teto });
      if (g.e.situacao === "estimado") reservar(g, "aprovado");
      registrar(g, "aprovado", { teto_usd: teto });
      return { ok: true };
    },
    async iniciar(id) {
      exigir(2);
      const g = achar(id);
      if (!["estimado", "aprovado", "parado"].includes(g.e.situacao)) throw estado();
      // Sem nada por buscar não há gasto a conferir: conclui, como no banco.
      if (g.e.conta && g.e.buscas_encerradas >= g.e.buscas) {
        reservar(g, "concluido");
        g.marcas = marcasDo(g.p, "inteiras", g.e.materias_parciais);
        Object.assign(g.e, resumo(g.marcas), { parada_motivo: null, proxima_reserva_usd: null });
        registrar(g, "concluido");
        return { ok: true, concluido: true };
      }
      if (g.e.precisa_de_ok || g.e.precisa_de_conta_nova) return { ok: false, motivo: "sem_aprovacao", livre_usd: null, teto_usd: null };
      const recusa = g.e.situacao === "parado" ? naoCabe(resta(g.e)) : null;
      if (recusa) return recusa;
      reservar(g, "rodando");
      g.e.parada_motivo = null;
      registrar(g, "iniciado");
      return { ok: true };
    },
    async parar(id) {
      exigir(2);
      const g = achar(id);
      if (!["aprovado", "rodando"].includes(g.e.situacao)) return; // o banco também não muda nada, e não dá erro
      reservar(g, "parado");
      g.e.parada_motivo = "pedido";
      registrar(g, "parado", { motivo: "pedido" });
    },
    async cancelar(id) {
      exigir(2);
      const g = achar(id);
      if (nivel < 3 && !g.e.meu) throw new ErroDeGravacao("coleta: só quem pediu ou o aprovador", "42501");
      if (g.e.situacao === "concluido" || g.e.situacao === "cancelado") throw estado();
      reservar(g, "cancelado");
      g.e.proxima_reserva_usd = null;
      g.e.parada_motivo = null;
      registrar(g, "cancelado");
    },
  };
}
