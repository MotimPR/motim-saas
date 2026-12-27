// Ciclos e metas INVENTADOS da demonstração e dos testes (MOT-515), gravados em memória: recarregar a página volta ao começo. As
// regras são as das rotas do banco que a tela precisa ver recusando; a fonte da verdade delas é a migração saas_clipping_9.
import { ErroDeGravacao, type Fonte, type LinhaDeMeta, type MudancaDeMeta } from "../fonte";

const PESSOA = "pessoa@motim.cc";
const OUTRA = "outra.pessoa@motim.cc";

interface CicloGravado {
  id: number;
  marca: string;
  inicio: string;
  fim: string;
}
interface MetaGravada {
  ciclo: number;
  indicador: string;
  valor: number;
  criado_em: string;
  atualizado_em: string;
  criado_por: string | null;
  atualizado_por: string | null;
}

const meses = (c: { inicio: string; fim: string }) =>
  (Number(c.fim.slice(0, 4)) - Number(c.inicio.slice(0, 4))) * 12 + Number(c.fim.slice(5, 7)) - Number(c.inicio.slice(5, 7)) + 1;

// agora: o relógio, trocável nos testes. comExemplo: false começa sem ciclo nenhum.
export function metasEmMemoria(comExemplo = true, agora: () => string = () => new Date().toISOString()) {
  const ciclos: CicloGravado[] = [];
  const metas: MetaGravada[] = [];
  const historico: Array<MudancaDeMeta & { marca: string }> = [];
  let proximo = 1;
  let relogio = agora;
  let autor: string | null = PESSOA;

  const anotar = (marca: string, objeto: "ciclo" | "meta", ciclo_id: number, mudanca: Partial<MudancaDeMeta>) =>
    historico.push({
      marca,
      mudado_em: relogio(),
      origem: "app",
      objeto,
      ciclo_id,
      indicador: null,
      valor_antes: null,
      valor_depois: null,
      inicio_antes: null,
      fim_antes: null,
      inicio_depois: null,
      fim_depois: null,
      motivo: null,
      mudado_por_email: autor,
      ...mudanca,
    });
  const achar = (id: number) => {
    const c = ciclos.find((x) => x.id === id);
    if (!c) throw new ErroDeGravacao("ciclo inexistente", "P0002");
    return c;
  };
  const livre = (marca: string, inicio: string, fim: string, menos?: number) => {
    const outro = ciclos.find((c) => c.marca === marca && c.id !== menos && c.inicio <= fim && inicio <= c.fim);
    if (outro) throw new ErroDeGravacao("o cliente já tem ciclo em algum mês deste período", "23505", `ciclo ${outro.id}`);
  };
  const comMotivo = (motivo: string | null) => {
    if (!motivo) throw new ErroDeGravacao("esta mudança pede o motivo", "23514");
  };

  const rotas = {
    async lerMetas(marca) {
      const linhas = ciclos
        .filter((c) => c.marca === marca)
        .sort((a, b) => a.inicio.localeCompare(b.inicio))
        .flatMap((c): LinhaDeMeta[] => {
          const n = meses(c);
          const base = { ciclo_id: c.id, inicio: c.inicio, fim: c.fim, meses: n };
          const dele = metas.filter((m) => m.ciclo === c.id).sort((a, b) => (a.indicador < b.indicador ? -1 : 1));
          if (!dele.length)
            return [{ ...base, indicador: null, valor: null, ritmo_mensal: null, em_contagem: null, criado_em: null, atualizado_em: null, criado_por_email: null, atualizado_por_email: null }];
          return dele.map((m) => ({
            ...base,
            indicador: m.indicador,
            valor: m.valor,
            ritmo_mensal: Math.round((m.valor / n) * 10_000) / 10_000,
            em_contagem: m.valor < 2 * n,
            criado_em: m.criado_em,
            atualizado_em: m.atualizado_em,
            criado_por_email: m.criado_por,
            atualizado_por_email: m.atualizado_por,
          }));
        });
      return structuredClone({ linhas, historico: historico.filter((h) => h.marca === marca) });
    },
    async definirCiclo(marca, inicio, fim) {
      livre(marca, inicio, fim);
      const id = proximo++;
      ciclos.push({ id, marca, inicio, fim });
      anotar(marca, "ciclo", id, { inicio_depois: inicio, fim_depois: fim });
      return id;
    },
    async corrigirCiclo(id, inicio, fim, motivo) {
      const c = achar(id);
      if (c.inicio === inicio && c.fim === fim) throw new ErroDeGravacao("o período já é este", "23514");
      comMotivo(motivo);
      livre(c.marca, inicio, fim, id);
      anotar(c.marca, "ciclo", id, { inicio_antes: c.inicio, fim_antes: c.fim, inicio_depois: inicio, fim_depois: fim, motivo });
      Object.assign(c, { inicio, fim });
      return id;
    },
    async definirMeta(ciclo, indicador, valor, motivo) {
      const c = achar(ciclo);
      const m = metas.find((x) => x.ciclo === ciclo && x.indicador === indicador);
      if (m) {
        if (m.valor === valor) throw new ErroDeGravacao("a meta já é esta", "23514");
        comMotivo(motivo);
        anotar(c.marca, "meta", ciclo, { indicador, valor_antes: m.valor, valor_depois: valor, motivo });
        Object.assign(m, { valor, atualizado_em: relogio(), atualizado_por: autor });
        return;
      }
      metas.push({ ciclo, indicador, valor, criado_em: relogio(), atualizado_em: relogio(), criado_por: autor, atualizado_por: null });
      anotar(c.marca, "meta", ciclo, { indicador, valor_depois: valor, motivo });
    },
    async retirarMeta(ciclo, indicador, motivo) {
      const c = achar(ciclo);
      const i = metas.findIndex((x) => x.ciclo === ciclo && x.indicador === indicador);
      if (i < 0) throw new ErroDeGravacao("não há meta deste indicador para tirar", "P0002");
      comMotivo(motivo);
      anotar(c.marca, "meta", ciclo, { indicador, valor_antes: metas[i]!.valor, motivo });
      metas.splice(i, 1);
    },
  } satisfies Pick<Fonte, "lerMetas" | "definirCiclo" | "corrigirCiclo" | "definirMeta" | "retirarMeta">;

  // O exemplo: um ciclo de 6 meses com metas em percentual e em contagem, uma corrigida, uma retirada e cadastrada de novo e
  // uma gravada sem conta. As rotas gravam antes da primeira espera, então tudo já está pronto quando a função volta.
  if (comExemplo) {
    const em = (instante: string, por: string | null) => ((relogio = () => instante), (autor = por));
    em("2026-06-29T14:00:00Z", PESSOA);
    void rotas.definirCiclo("motim", "2026-07-01", "2026-12-31");
    void rotas.definirMeta(1, "total", 12, null);
    void rotas.definirMeta(1, "tier_1", 9, null);
    void rotas.definirMeta(1, "tier_2", 15, null);
    void rotas.definirMeta(1, "backlinks", 6, null);
    em("2026-08-03T18:30:00Z", OUTRA);
    void rotas.definirMeta(1, "tier_1", 6, "Contrato revisto em agosto");
    void rotas.retirarMeta(1, "tier_2", "Lançada no ciclo errado");
    em("2026-08-04T12:00:00Z", PESSOA);
    void rotas.definirMeta(1, "tier_2", 12, null);
    em("2026-09-01T12:00:00Z", null);
    void rotas.definirMeta(1, "entrevistas", 3, null);
    relogio = agora;
    autor = PESSOA;
  }
  return rotas;
}
