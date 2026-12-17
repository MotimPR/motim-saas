import type { ReactNode } from "react";
import { contagem, ddmmaaaa, num, preencher } from "./numeros";
import { Bloco, Detalhe, nomeDaIa, Rolagem, Tabela, type Cabeca, type Contexto } from "./comum";

// Seção 7, "Dá para confiar nesses números?" (painel_pagina.html, confiancaSecao): a conferência da coleta, os
// limites do método e a tabela de cada rodada, com o custo.

// As colunas de texto da tabela da coleta (rodada, IA e modelos); as outras são números, alinhados à direita.
const ESQUERDA = [0, 1, 9];

export function Secao7Confianca({ ctx }: { ctx: Contexto }) {
  const { L, P, recorte } = ctx;
  const CF = P.confianca;
  const U = P.unidades;
  const dias = ctx.diasDaJanela;
  const cols: Cabeca[] = CF.colunas.map((c, i) => (ESQUERDA.includes(i) ? c : [c, "d"]));
  const moeda = (v: number) => v.toLocaleString("pt-BR", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const linhas: ReactNode[] = [];
  for (const r of L.saude.rodadas) {
    const naJanela = r.serie ? dias.includes(r.rodada) : recorte.janela === "tudo" || dias.includes(r.rodada.slice(0, 10));
    if (!naJanela) continue;
    for (const m of r.motores) {
      if (!ctx.ias.includes(m.motor)) continue;
      linhas.push(
        <tr key={r.rodada + "/" + m.motor}>
          <td>{r.serie ? ddmmaaaa(r.rodada) : preencher(CF.rodada_teste, { rodada: r.rodada })}</td>
          <td>{nomeDaIa(L, m.motor)}</td>
          <td className="d num">{m.esperadas === null ? CF.teste : num(m.esperadas)}</td>
          <td className="d num">{num(m.recebidas)}</td>
          <td className="d num">{m.sem_resposta === null ? "" : num(m.sem_resposta)}</td>
          <td className="d num">{num(m.recusadas)}</td>
          <td className="d num">{num(m.truncadas)}</td>
          <td className="d num">{num(m.sem_fonte)}</td>
          <td className="d num">{num(m.sem_busca)}</td>
          <td>{m.modelos.join(", ") || CF.sem_resposta}</td>
          <td className="d num">{num(m.consultas)}</td>
          <td className="d num">{num(m.tokens_entrada) + (m.sem_tokens ? preencher(CF.sem_contagem, { n: String(m.sem_tokens) }) : "")}</td>
          <td className="d num">{num(m.tokens_saida)}</td>
          <td className="d num">
            {m.custo_usd.toLocaleString("pt-BR", { minimumFractionDigits: 4, maximumFractionDigits: 4 }) +
              (m.sem_custo ? preencher(CF.sem_estimativa, { n: String(m.sem_custo) }) : "")}
          </td>
        </tr>,
      );
    }
    if (r.ilegiveis || r.sem_pool) {
      linhas.push(
        <tr key={r.rodada + "/linhas"}>
          <td colSpan={cols.length}>
            {r.rodada +
              ": " +
              (r.ilegiveis ? contagem(r.ilegiveis, U.linha_ilegivel) + ". " : "") +
              (r.sem_pool ? contagem(r.sem_pool, U.linha_outra_marca) + "." : "")}
          </td>
        </tr>,
      );
    }
  }
  const coleta = ctx.lida?.coleta;
  const custo = coleta?.custo_usd ?? 0;
  const porDia = dias.length ? custo / dias.length : 0;

  return (
    <Bloco ctx={ctx} id="confianca" comoLer={null}>
      <ul className="conferencia">
        {(coleta?.itens ?? []).map((it, k) => (
          <li key={k} className={it.ok ? undefined : "atencao"}>
            <div>
              <b>{it.titulo}</b>
              <span>{it.texto}</span>
            </div>
          </li>
        ))}
      </ul>
      <div className="parte">
        <h3>{CF.limites}</h3>
        <ul className="limites">
          {L.limites.map((t, k) => (
            <li key={k}>{t}</li>
          ))}
        </ul>
        <Detalhe rotulo={CF.coleta}>
          <Rolagem rotulo={P.comum.tabela}>
            <Tabela classe="larga" cabecas={cols}>
              {linhas}
            </Tabela>
          </Rolagem>
          <p className="nota">
            {preencher(CF.custo, { custo: moeda(custo) }) +
              (dias.length > 1 ? preencher(CF.custo_por_dia, { por_dia: moeda(porDia) }) : CF.custo_fim)}
          </p>
          <p className="nota">{CF.serie}</p>
        </Detalhe>
      </div>
    </Bloco>
  );
}
