import { useState } from "react";
import type { Estudo, GastoDoMes } from "./fonteColeta";
import { Aviso, Ligacao, motivoDe, preencher, quemPediu, Selo, Tentar, usd, usdLivre, type Contexto } from "./pecas";
import { contar, diaDe, esperaDecisao, inteiro, livreNoMes, mesAno, nomeDoMes, podePedir } from "./regras";
import T from "./textos.json";

// A primeira tela da Coleta: o gasto do mês e os estudos, com o que espera uma decisão em cima.

export function Mes({ gasto: g, aoTentar }: { gasto: GastoDoMes | null; aoTentar: () => void }) {
  const M = T.mes;
  if (!g) return <Aviso tipo="falha" {...M.falha} alerta><Tentar aoTentar={aoTentar} /></Aviso>;
  const v = { limite: usd(g.limite_usd), gasto: usd(g.gasto_usd), reserva: usd(g.comprometido_usd), livre: usdLivre(livreNoMes(g)), fixos: usd(g.fixos_usd) };
  // Limite zero não divide, e o que passa do limite não estoura a barra.
  const parte = (n: number) => `${g.limite_usd > 0 ? Math.min((n / g.limite_usd) * 100, 100) : 0}%`;
  return (
    <section className="coleta-mes" aria-labelledby="coleta-mes">
      <div className="livre">
        <h2 id="coleta-mes">{preencher(M.livre, { mes: nomeDoMes(g.mes) })}</h2>
        <strong className="num">{v.livre}</strong>
      </div>
      <div>
        <div className="barra" role="img" aria-label={preencher(M.barra, v)}>
          {g.gasto_usd > 0 ? <i className="gasto" style={{ width: parte(g.gasto_usd) }} /> : null}
          {g.comprometido_usd > 0 ? <i className="reserva" style={{ width: parte(g.comprometido_usd) }} /> : null}
        </div>
        <div className="chaves num">
          <span className="gasto">{preencher(M.gasto, v)}</span>
          <span className="reserva">{preencher(M.reserva, v)}</span>
          <span>{preencher(M.limite, v)}</span>
        </div>
      </div>
    </section>
  );
}

const GRUPOS = {
  todos: (e: Estudo) => e.situacao !== "cancelado",
  precisa: esperaDecisao,
  andamento: (e: Estudo) => ["aprovado", "rodando", "parado"].includes(e.situacao),
  prontos: (e: Estudo) => e.situacao === "concluido",
  cancelados: (e: Estudo) => e.situacao === "cancelado",
};
type Grupo = keyof typeof GRUPOS;

export function Lista({ ctx, estudos, recibo }: { ctx: Contexto; estudos: Estudo[]; recibo: string }) {
  const [grupo, setGrupo] = useState<Grupo>("todos");
  const L = T.lista;
  const visiveis = estudos.filter(GRUPOS[grupo]).sort((a, b) => Number(esperaDecisao(b)) - Number(esperaDecisao(a)) || b.id - a.id);
  const pedir =
    podePedir(ctx.nivel) && ctx.prontidao.fornecedor_pronto ? (
      <Ligacao para="/coleta/novo" ir={ctx.ir} className="botao">
        {L.pedir}
      </Ligacao>
    ) : null;
  return (
    <>
      <Mes gasto={ctx.gasto} aoTentar={() => void ctx.recarregar()} />
      <p className="coleta-recibo" role="status">
        {recibo}
      </p>
      {!ctx.prontidao.fornecedor_pronto ? <Aviso tipo="espera" {...T.portas.sem_fornecedor} /> : !ctx.prontidao.robo_ligado ? <Aviso tipo="espera" {...T.portas.sem_robo_lista} /> : null}
      <div className="coleta-barra">
        <h2>{L.titulo}</h2>
        {pedir}
      </div>
      {!estudos.length ? (
        <Aviso tipo="vazio" {...T.portas.vazio} nivel="h3" />
      ) : (
        <>
          <div className="abas" role="group" aria-label={L.mostrar}>
            {(Object.keys(GRUPOS) as Grupo[]).map((g) => (
              <button key={g} type="button" aria-pressed={g === grupo} onClick={() => setGrupo(g)}>
                {preencher(L.aba, { nome: L.filtros[g], n: inteiro(estudos.filter(GRUPOS[g]).length) })}
              </button>
            ))}
          </div>
          {visiveis.length ? (
            <>
              <div className="cabeca-estudos" aria-hidden="true">
                {L.colunas.map((c) => (
                  <span key={c}>{c}</span>
                ))}
              </div>
              <ul className="estudos">
                {visiveis.map((e) => (
                  <Linha key={e.id} e={e} ctx={ctx} />
                ))}
              </ul>
            </>
          ) : (
            <p className="sem-dado">{L.nada}</p>
          )}
        </>
      )}
    </>
  );
}

function Linha({ e, ctx }: { e: Estudo; ctx: Contexto }) {
  const L = T.lista;
  return (
    <li className="estudo">
      <div>
        <Ligacao para={`/coleta/${e.id}`} ir={ctx.ir} className="abrir">
          {e.titulo}
        </Ligacao>
        <span className="pequeno">{preencher(L.pedido_por, { de: mesAno(e.inicio), ate: mesAno(e.fim), quem: quemPediu(e), dia: diaDe(e.pedido_em) })}</span>
      </div>
      <div>
        <Selo e={e} robo={ctx.prontidao.robo_ligado} />
        {e.situacao === "parado" ? <span className="pequeno">{motivoDe(e.parada_motivo)}</span> : null}
      </div>
      <div className="num">
        <span className="nome-coluna">{L.colunas[2]}: </span>
        {e.autorizado_usd !== null ? (
          <>
            <strong>{usd(e.gasto_usd)}</strong> <span className="pequeno">{preencher(L.de_ate, { teto: usd(e.autorizado_usd) })}</span>
          </>
        ) : e.conta ? (
          <>
            <strong>{usd(e.conta.esperado_usd)}</strong> <span className="pequeno">{L.previsto}</span>
          </>
        ) : (
          <span className="apagado">{L.sem_conta}</span>
        )}
      </div>
      <div className="num">
        <span className="nome-coluna">{L.colunas[3]}: </span>
        <ResultadoCurto e={e} />
      </div>
    </li>
  );
}

function ResultadoCurto({ e }: { e: Estudo }) {
  const L = T.lista;
  if (e.situacao === "cancelado") return <span className="apagado">{L.cancelado}</span>;
  if (e.situacao === "concluido") {
    // Nada achado com busca que falhou não é zero: o número só aparece quando há o que contar, ou com a falha escrita ao lado.
    const [numero, nota] =
      e.materias === null
        ? e.materias_parciais
          ? [preencher(L.ate_agora, { n: inteiro(e.materias_parciais) }), L.incompleta]
          : [T.resultado.incompleto, T.resultado.nada_ainda]
        : [e.materias || !(e.materias_total || e.buscas_com_falha) ? contar(e.materias, L.materias_conta) : L.zero_por_nome, ""];
    const outras = e.materias_total - e.materias_parciais;
    const notas = [nota, outras ? preencher(L.a_mais, { n: inteiro(outras) }) : "", e.buscas_com_falha ? contar(e.buscas_com_falha, T.resultado.falharam) : ""].filter(Boolean);
    return (
      <>
        <strong>{numero}</strong>
        {notas.length ? <span className="pequeno"> {notas.join(", ")}</span> : null}
      </>
    );
  }
  if (!e.buscas_encerradas && e.situacao !== "rodando") return <span className="apagado">{L.nao_buscou}</span>;
  return <>{preencher(L.buscas, { n: inteiro(e.buscas_encerradas), total: inteiro(e.buscas) })}</>;
}
