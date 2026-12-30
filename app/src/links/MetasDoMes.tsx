import type { ReactNode } from "react";
import { num, preencher } from "../painel/numeros";
import type { Textos } from "./materias";
import type { Coberto, IndicadoresDoMes } from "./mes";
import { alcancado, cicloDoMes, ciclosDe, INDICADORES, percentualDoRitmo, type Indicador, type MetasDoCliente } from "./metas";
import { rotuloDoCiclo, rotuloDoMes } from "./rotulos";

// O alcançado do mês ao lado do ritmo da meta (MOT-515), dentro do mês pronto. Mês fora de ciclo, ciclo sem meta e indicador sem
// meta dizem "meta não cadastrada", nunca 0% nem 100%. Leitura que não terminou ou falhou é outro estado, com texto próprio.

export type CargaDasMetas = { tipo: "carregando" } | { tipo: "erro" } | { tipo: "pronto"; valor: MetasDoCliente };
// Como está a leitura de que o alcançado depende, além das matérias: a dos tiers e a do cadastro.
export type EstadoDaLeitura = "carregando" | "erro" | "pronto";

export function MetasDoMes({
  T,
  metas,
  ind,
  hoje,
  tiers,
  cadastro,
}: {
  T: Textos;
  metas: CargaDasMetas;
  ind: IndicadoresDoMes;
  hoje: string; // AAAA-MM-DD
  tiers: { estado: EstadoDaLeitura; relendo: boolean };
  cadastro: EstadoDaLeitura;
}) {
  const M = T.metas;
  const moldura = (conteudo: ReactNode) => (
    <div className="metas-do-mes">
      <h3>{M.mes.titulo}</h3>
      {conteudo}
    </div>
  );
  if (metas.tipo === "carregando") return moldura(<p role="status">{M.carregando}</p>);
  if (metas.tipo === "erro") return moldura(<p role="alert">{M.erro}</p>);

  const ciclo = cicloDoMes(ciclosDe(metas.valor.linhas), ind.mes);
  if (!ciclo || !ciclo.metas.length) return moldura(<p>{preencher(M.mes.sem_meta, { mes: rotuloDoMes(T.mes, ind.mes) })}</p>);

  // O que vai no lugar do número quando ele não existe, e o número quando existe. As mesmas regras das linhas do mês pronto.
  const ler = (i: Indicador, c: Coberto<number>): { n: number } | { texto: string } => {
    const doTier = i.startsWith("tier_");
    const estado = doTier ? tiers.estado : i === "entrevistas" ? cadastro : "pronto";
    if (estado === "carregando") return { texto: T.mes.carregando };
    if (estado === "erro") return { texto: T.mes.nao_lido };
    if (doTier && ind.tiers.naoLidas > 0 && !c.valor) return { texto: tiers.relendo ? T.mes.carregando : T.mes.nao_lido };
    return c.valor === null ? { texto: T.mes.sem_dado } : { n: c.valor };
  };
  const faltam = INDICADORES.filter((i) => !ciclo.metas.some((m) => m.indicador === i)).map((i) => M.indicadores[i]);
  return moldura(
    <>
      <p>
        {preencher(M.mes.explica, { ciclo: rotuloDoCiclo(T.mes, ciclo) })}
        {ind.mes === hoje.slice(0, 7) ? " " + M.mes.em_andamento : ""}
      </p>
      <table className="tabela-metas" aria-label={M.mes.tabela}>
        <thead>
          <tr>
            {M.mes.colunas.map((c, i) => (
              <th key={c} scope="col" className={i ? "num" : undefined}>
                {c}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {ciclo.metas.map((m) => {
            const c = alcancado(ind, m.indicador);
            const lido = ler(m.indicador, c);
            const temNumero = "n" in lido;
            const ritmo = numeroDoRitmo(m.ritmo);
            const semSubtipo = m.indicador === "tier_2_especializado" || m.indicador === "tier_2_regional" ? (ind.tiers.semSubtipo.valor ?? 0) : 0;
            const falta =
              temNumero && c.preenchidas < c.total
                ? preencher(T.mes.cobertura, { n: num(c.preenchidas), total: num(c.total) })
                : !temNumero && lido.texto === T.mes.sem_dado && c.total === 0 && m.indicador !== "backlinks"
                  ? T.mes.notas.sem_materia
                  : "";
            // Sem o aviso, o 0% do subtipo parece falta de matéria, quando o que falta é o subtipo dela.
            const nota = [falta, temNumero && semSubtipo ? preencher(M.mes.sem_subtipo, { n: num(semSubtipo) }) : ""].filter(Boolean).join(". ");
            return (
              <tr key={m.indicador} data-meta={m.indicador}>
                <th scope="row">
                  {M.indicadores[m.indicador]}
                  {nota ? <span className="pequeno">{nota}</span> : null}
                </th>
                <td className={temNumero ? "num" : "num sem-dado-celula"}>{temNumero ? num(lido.n) : lido.texto}</td>
                <td className="num">{ritmo}</td>
                <td className={temNumero ? "num resultado" : "num sem-dado-celula"}>
                  {!temNumero
                    ? M.mes.sem_conta
                    : m.emContagem
                      ? preencher(M.mes.contagem, { n: num(lido.n), ritmo })
                      : preencher(M.mes.percentual, { p: num(percentualDoRitmo(lido.n, m, ciclo.meses)) })}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
      {faltam.length ? <p className="pequeno">{preencher(M.mes.faltam, { lista: faltam.join("; ") })}</p> : null}
    </>,
  );
}

export function numeroDoRitmo(v: number): string {
  return v.toLocaleString("pt-BR", { maximumFractionDigits: 2 });
}
