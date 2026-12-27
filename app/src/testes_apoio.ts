// Peças comuns dos testes do app (App.test.tsx e Secoes.test.tsx). Só os testes importam este arquivo.
import type { Acesso, Estado } from "./acesso";
import type { DadosDaAbertura, RelacionamentoCriado } from "./cockpit/aberturas";
import type { DadosDaConversa, DadosDaReuniao, DadosDoRelacionamento } from "./cockpit/edicao";
import type { Audiencia, CadastroDoCliente, Cliente, DadosDaMateria, Fonte, Materia, MetasDoCliente, Painel, Rodada, TierDaMateria } from "./fonte";

export function acessoFixo(estado: Estado): Acesso & { saidas: number } {
  const a = {
    saidas: 0,
    observar(aoMudar: (e: Estado) => void) {
      aoMudar(estado);
      return () => {};
    },
    async entrar() {},
    async sair() {
      a.saidas++;
    },
  };
  return a;
}

export const RODADAS: Rodada[] = [
  { marca: "marca-exemplo", rodada: "2026-12-11", gravada_em: "2026-12-11T12:00:00Z", painel_gerado_em: "2026-12-11T12:30:00Z" },
  { marca: "marca-exemplo", rodada: "2026-12-10", gravada_em: "2026-12-10T12:00:00Z", painel_gerado_em: "2026-12-10T12:30:00Z" },
  { marca: "marca-exemplo", rodada: "2026-12-09", gravada_em: "2026-12-09T12:00:00Z", painel_gerado_em: null },
];

// Os clientes inventados dos testes: a MOTIM (que a tela abre) e uma marca de exemplo.
export const CLIENTES: Cliente[] = [
  { marca: "marca-exemplo", nome: "Marca Exemplo", materias: 12 },
  { marca: "motim", nome: "MOTIM", materias: 12 },
];

export function fonteCom(
  leitura: unknown,
  rodadas = RODADAS,
  materias: Materia[] = [],
  cockpit: unknown = null,
  fila: unknown = null,
  relacionamentos: unknown = null,
  clientes: Cliente[] = CLIENTES,
  taxas: unknown = null,
  audiencias: Audiencia[] = [],
  tiers: TierDaMateria[] = [],
  cadastro: CadastroDoCliente = { participacoes: [], portaVozes: [], pautas: [] },
  metas: MetasDoCliente = { linhas: [], historico: [] },
): Fonte & {
  pedidos: string[];
  pedidosAudiencias: string[];
  pedidosTiers: string[];
  pedidosCadastro: string[];
  pedidosFila: string[];
  pedidosRelacionamentos: string[];
  pedidosTaxas: string[];
  gravacoes: Array<[string, unknown]>;
} {
  const f = {
    // As gravações dos Links de PR (MOT-481), na ordem: ["incluir <marca>" | "corrigir <id>", dados].
    gravacoes: [] as Array<[string, unknown]>,
    pedidos: [] as string[],
    // As audiências (MOT-514) têm a lista delas, para os testes da lista de matérias não mudarem com elas.
    pedidosAudiencias: [] as string[],
    // Os tiers (MOT-519) também.
    pedidosTiers: [] as string[],
    pedidosCadastro: [] as string[],
    // A Fila de hoje (MOT-477) tem a lista dela, para os testes do Painel não mudarem com ela.
    pedidosFila: [] as string[],
    // Relacionamentos (MOT-496) também: os testes da Fila e do Painel não mudam com ela.
    pedidosRelacionamentos: [] as string[],
    // As taxas (MOT-522) também.
    pedidosTaxas: [] as string[],
    async listarRodadas() {
      f.pedidos.push("listar");
      return rodadas;
    },
    async lerPainel(marca: string, rodada: string): Promise<Painel> {
      f.pedidos.push(`ler ${marca} ${rodada}`);
      return { marca, rodada, versao_calculo: "teste", gerado_em: "2026-12-11T12:30:00Z", leitura };
    },
    async listarMaterias(marca: string): Promise<Materia[]> {
      f.pedidos.push(`materias ${marca}`);
      return materias;
    },
    async listarAudiencias(marca: string): Promise<Audiencia[]> {
      f.pedidosAudiencias.push(marca);
      return audiencias;
    },
    async listarTiers(marca: string): Promise<TierDaMateria[]> {
      f.pedidosTiers.push(marca);
      return tiers;
    },
    async lerCadastro(marca: string): Promise<CadastroDoCliente> {
      f.pedidosCadastro.push(marca);
      return cadastro;
    },
    // As metas (MOT-515): quem testa a gravação delas usa a demonstração em memória (demo/metas.ts).
    async lerMetas(): Promise<MetasDoCliente> {
      return metas;
    },
    async definirCiclo(marca: string, inicio: string, fim: string): Promise<number> {
      f.gravacoes.push([`ciclo ${marca}`, { inicio, fim }]);
      return 6000 + f.gravacoes.length;
    },
    async corrigirCiclo(id: number, inicio: string, fim: string, motivo: string): Promise<number> {
      f.gravacoes.push([`corrigir ciclo ${id}`, { inicio, fim, motivo }]);
      return id;
    },
    async definirMeta(ciclo: number, indicador: string, valor: number, motivo: string | null): Promise<void> {
      f.gravacoes.push([`meta ${indicador} do ciclo ${ciclo}`, { valor, motivo }]);
    },
    async retirarMeta(ciclo: number, indicador: string, motivo: string): Promise<void> {
      f.gravacoes.push([`retirar ${indicador} do ciclo ${ciclo}`, { motivo }]);
    },
    async listarClientes(): Promise<Cliente[]> {
      return clientes;
    },
    async incluirMateria(marca: string, dados: DadosDaMateria): Promise<number> {
      f.gravacoes.push([`incluir ${marca}`, dados]);
      return 9000 + f.gravacoes.length;
    },
    async corrigirMateria(id: number, dados: DadosDaMateria): Promise<number> {
      f.gravacoes.push([`corrigir ${id}`, dados]);
      return id;
    },
    async lerCockpit(dia: string | null): Promise<unknown> {
      f.pedidos.push(`cockpit ${dia ?? "padrão"}`);
      return cockpit;
    },
    async lerFila(dia: string | null): Promise<unknown> {
      f.pedidosFila.push(`fila ${dia ?? "padrão"}`);
      return fila;
    },
    async lerRelacionamentos(dia: string | null): Promise<unknown> {
      f.pedidosRelacionamentos.push(`relacionamentos ${dia ?? "padrão"}`);
      return relacionamentos;
    },
    async gravarRelacionamento(id: number, versao: number, dados: DadosDoRelacionamento): Promise<number> {
      f.gravacoes.push([`relacionamento ${id} versão ${versao}`, dados]);
      return versao + 1;
    },
    async registrarInteracao(id: number, conversa: DadosDaConversa): Promise<number> {
      f.gravacoes.push([`conversa ${id}`, conversa]);
      return 7000 + f.gravacoes.length;
    },
    async marcarReuniaoNaoRealizada(relacionamento: number, versao: number, dados: DadosDaReuniao): Promise<boolean> {
      f.gravacoes.push([`reunião de ${relacionamento} versão ${versao}`, dados]);
      return true;
    },
    // As aberturas (MOT-561): os testes delas trocam os dois métodos pela demonstração em memória.
    async lerAberturas(): Promise<unknown> {
      return null;
    },
    async criarRelacionamento(inscricao: number, dados: DadosDaAbertura): Promise<RelacionamentoCriado> {
      f.gravacoes.push([`abertura ${inscricao}`, dados]);
      return { relacionamento: 8000 + f.gravacoes.length, situacao: dados.situacao, criado: true };
    },
    async lerTaxas(dia: string | null): Promise<unknown> {
      f.pedidosTaxas.push(`taxas ${dia ?? "padrão"}`);
      return taxas;
    },
    // Os Sinais (MOT-558): os testes deles trocam este método pelo que precisam.
    async lerSinais(): Promise<unknown> {
      return null;
    },
  };
  return f;
}

// Troca cada texto de um objeto de moldes pela marca do caminho dele, mantendo os marcadores {x}. Os valores que são
// chave (o valor de cada opção do recorte e o recorte padrão) ficam. Devolve os pedaços do texto original, com 6 letras
// ou mais, para conferir que nenhum aparece na tela.
export function marcarTodos(raiz: object): string[] {
  const pedacos: string[] = [];
  const chave = (caminho: string) => /^recorte\.padrao\./.test(caminho) || /^recorte\.opcoes\.\w+\.\d+\.0$/.test(caminho);
  const andar = (no: Record<string, unknown> | unknown[], base: string) => {
    for (const [k, v] of Object.entries(no)) {
      const caminho = base ? `${base}.${k}` : k;
      if (typeof v === "string") {
        if (chave(caminho)) continue;
        pedacos.push(...v.split(/\{[a-z_]+\}/).map((p) => p.trim()).filter((p) => p.length >= 6));
        (no as Record<string, unknown>)[k] = `⟦${caminho}⟧` + (v.match(/\{[a-z_]+\}/g) ?? []).join("");
      } else if (typeof v === "object" && v !== null) {
        andar(v as Record<string, unknown>, caminho);
      }
    }
  };
  andar(raiz as Record<string, unknown>, "");
  return [...new Set(pedacos)];
}
