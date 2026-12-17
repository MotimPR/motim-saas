import { useState } from "react";
import { contagem, num, pct, pontos, preencher, sinalizado, ddmm } from "./numeros";
import { METRICAS, type Comparacao, type Intervalo, type ItemVisao, type Leitura, type Metrica } from "./tipos";
import type { Recorte } from "./Recorte";

// Seção 1, "As IAs falam da MOTIM?" (painel_pagina.html, presencaSecao). Todo texto vem do JSON gravado pela rodada
// (frases prontas em leitura.secoes e textos.pagina); aqui só se escolhe o recorte, formata número e desenha. Texto do
// banco entra só como texto do React (textContent), nunca como HTML.

const PASSOS_ESCALA = [0.05, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.8, 1];

export function escalaBonita(max: number): number {
  for (const p of PASSOS_ESCALA) if (max <= p) return p;
  return 1;
}

export function linhasRegua(motores: string[], motor: string): string[] {
  if (motor === "soma") return ["soma"];
  if (motor === "cada") return motores.length > 1 ? [...motores, "soma"] : [...motores];
  return [motor];
}

function chave(motor: string): string {
  return motor === "cada" ? "soma" : motor;
}

function iasDoRecorte(motores: string[], motor: string): string[] {
  return motor === "cada" || motor === "soma" ? [...motores] : [motor];
}

function eComparacao(c: unknown): c is Comparacao {
  return typeof c === "object" && c !== null && !("insuficiente" in c);
}

interface Linha {
  id: string;
  nome: string;
  iv?: Intervalo;
  item?: ItemVisao;
  sem?: string;
  soma?: boolean;
}

export function Secao1({ leitura: L, recorte }: { leitura: Leitura; recorte: Recorte }) {
  const P = L.textos.pagina;
  const vg = L.visao_geral[recorte.janela]?.[recorte.filtro] ?? {};
  const lida = L.leitura[recorte.janela]?.[recorte.filtro]?.[chave(recorte.motor)]?.secoes.presenca;
  const disponiveis = METRICAS.filter((m) => vg.soma?.metricas[m]);
  const [escolhida, setEscolhida] = useState<Metrica>("mencionada");
  const metrica: Metrica = disponiveis.includes(escolhida) ? escolhida : "mencionada";
  const def = P.presenca.metricas[metrica];

  const nomeIa = (m: string) =>
    m === "soma"
      ? L.motores.length > 1
        ? P.regua.somadas
        : (L.textos.ias[L.motores[0]!]?.nome ?? m)
      : (L.textos.ias[m]?.nome ?? m);

  const linhas: Linha[] = linhasRegua(L.motores, recorte.motor).map((m) => {
    const item = vg[m];
    if (!item) return { id: m, nome: nomeIa(m), sem: P.regua.sem_recorte };
    if (item.sem_medida?.includes(metrica)) return { id: m, nome: nomeIa(m), sem: P.regua.sem_medida };
    const iv = item.metricas[metrica];
    if (!iv || iv.est === null || !iv.n) return { id: m, nome: nomeIa(m), sem: P.regua.sem_valida };
    return { id: m, nome: nomeIa(m), iv, item, soma: m === "soma" && recorte.motor === "cada" };
  });

  let max = 0;
  for (const l of linhas) if (l.iv && l.iv.alto !== null) max = Math.max(max, l.iv.alto);
  const escala = escalaBonita(max);

  const avisos = L.motores
    .filter((m) => vg[m]?.comparacao?.aviso_modelo && iasDoRecorte(L.motores, recorte.motor).includes(m))
    .map((m) => P.presenca.troca_modelo[m])
    .filter((t): t is string => !!t);

  const conta = vg[chave(recorte.motor)]?.metricas[metrica];

  if (!lida) {
    return (
      <section className="bloco" id="presenca" aria-labelledby="t-presenca">
        <h2 id="t-presenca">{L.textos.perguntas.presenca}</h2>
        <p className="sem-dado">{P.regua.sem_recorte}</p>
      </section>
    );
  }

  return (
    <section className="bloco" id="presenca" aria-labelledby="t-presenca">
      <h2 id="t-presenca">{L.textos.perguntas.presenca}</h2>
      <p className="resposta">{lida.resposta}</p>
      <span className="sinal" data-n={lida.sinal.barras}>
        <i aria-hidden="true">
          <b />
          <b />
          <b />
        </i>
        {lida.sinal.texto}
      </span>
      {lida.apoio ? <p className="apoio">{lida.apoio}</p> : null}
      <div className="prova">
        <div className="abas" role="group" aria-label={P.presenca.aba_rotulo}>
          {disponiveis.map((m) => (
            <button key={m} type="button" aria-pressed={m === metrica} onClick={() => setEscolhida(m)}>
              {P.presenca.metricas[m].nome}
            </button>
          ))}
        </div>
        <p className="definicao">{def.definicao}</p>
        <div>
          <div className="escala colunas-regua" aria-hidden="true">
            <span />
            <span className="marcas">
              <span>{pct(0)}</span>
              <span>{pct(escala / 2)}</span>
              <span>{pct(escala)}</span>
            </span>
            <span />
            <span />
          </div>
          {linhas.map((l) => (
            <Regua key={l.id} linha={l} escala={escala} metrica={metrica} leitura={L} />
          ))}
        </div>
        <p className="nota">{P.presenca.nota[recorte.janela]}</p>
        {avisos.length ? <p className="nota">{avisos.join(" ")}</p> : null}
        <TabelaDaConta leitura={L} linhas={linhas} metrica={metrica} vg={vg} nomeIa={nomeIa} />
      </div>
      <details className="como-ler">
        <summary>{P.presenca.como_ler.titulo}</summary>
        <div className="explica">
          <p>
            <b>{P.presenca.como_ler.mede}</b>
            <span>{def.mede}</span>
          </p>
          <p>
            <b>{P.presenca.como_ler.conta}</b>
            <span>
              {def.conta}
              {conta && conta.n ? preencher(P.presenca.como_ler.aqui, { x: num(conta.x), n: num(conta.n) }) : ""}
            </span>
          </p>
          <p>
            <b>{P.presenca.como_ler.fazer}</b>
            <span>{def.fazer}</span>
          </p>
        </div>
      </details>
    </section>
  );
}

function Regua({ linha, escala, metrica, leitura: L }: { linha: Linha; escala: number; metrica: Metrica; leitura: Leitura }) {
  const P = L.textos.pagina;
  if (linha.sem || !linha.iv || !linha.item) {
    return (
      <div className="regua colunas-regua" data-ia={linha.id}>
        <strong>{linha.nome}</strong>
        <div className="trilho" />
        <div className="sem-medida">{linha.sem}</div>
      </div>
    );
  }
  const iv = linha.iv;
  const pos = (v: number | null) => Math.max(0, Math.min(100, ((v ?? 0) / escala) * 100));
  return (
    <div className={"regua colunas-regua" + (linha.soma ? " soma" : "")} data-ia={linha.id}>
      <strong>{linha.nome}</strong>
      <div
        className="trilho"
        role="img"
        aria-label={preencher(P.regua.aria, { nome: linha.nome, est: pct(iv.est), baixo: pct(iv.baixo), alto: pct(iv.alto) })}
      >
        <span className="faixa" style={{ left: pos(iv.baixo) + "%", width: Math.max(0.5, pos(iv.alto) - pos(iv.baixo)) + "%" }} />
        <span className="ponto" style={{ left: pos(iv.est) + "%" }} />
      </div>
      <div className="valor">
        <strong className="num">{pct(iv.est)}</strong>
        <span className="num">{preencher(P.regua.unidade, { x: num(iv.x), n: num(iv.n) })}</span>
      </div>
      <Mudanca item={linha.item} metrica={metrica} leitura={L} />
    </div>
  );
}

function Mudanca({ item, metrica, leitura: L }: { item: ItemVisao; metrica: Metrica; leitura: Leitura }) {
  const T = L.textos.pagina.mudanca;
  const U = L.textos.pagina.unidades;
  const comp = item.comparacao ?? {};
  if (comp.insuficiente) return <div className="mudanca">{T.sem_anterior}</div>;
  const c = comp[metrica];
  if (!eComparacao(c)) return <div className="mudanca">{T.sem_comparacao}</div>;
  const dica = preencher(T.dica, {
    baixo: sinalizado(c.baixo, U.ponto),
    alto: sinalizado(c.alto, U.ponto),
    n_perguntas: contagem(c.n, U.pergunta),
  });
  // A direção vem pronta do Python (painel.direcao); o app só pinta.
  if (c.direcao === "sobe") {
    return (
      <div className="mudanca sobe" title={dica}>
        {preencher(T.sobe, { pontos: pontos(c.est, U.ponto) })}
      </div>
    );
  }
  if (c.direcao === "desce") {
    return (
      <div className="mudanca desce" title={dica}>
        {preencher(T.desce, { pontos: pontos(c.est, U.ponto) })}
      </div>
    );
  }
  return (
    <div className="mudanca" title={dica}>
      {T.estavel}
    </div>
  );
}

function TabelaDaConta({
  leitura: L,
  linhas,
  metrica,
  vg,
  nomeIa,
}: {
  leitura: Leitura;
  linhas: Linha[];
  metrica: Metrica;
  vg: Record<string, ItemVisao | undefined>;
  nomeIa: (m: string) => string;
}) {
  const T = L.textos.pagina.presenca.tabela;
  const U = L.textos.pagina.unidades;
  const M = L.textos.pagina.mudanca;
  const nomeMetrica = L.textos.pagina.presenca.metricas[metrica].nome;
  const numericas = new Set([2, 3, 4, 5, 6]);
  return (
    <details className="detalhe">
      <summary>{T.titulo}</summary>
      <div className="rolagem" tabIndex={0} role="group" aria-label={T.titulo}>
        <table className="larga">
          <thead>
            <tr>
              {T.colunas.map((c, i) => (
                <th key={i} className={numericas.has(i) ? "d" : undefined}>
                  {preencher(c, { metrica: nomeMetrica })}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {linhas.map((l) => {
              const item = vg[l.id];
              if (!item) return null;
              const iv = item.metricas[metrica];
              const comp = item.comparacao ?? {};
              const c = comp[metrica];
              const mudanca = comp.insuficiente
                ? M.sem_anterior
                : !eComparacao(c)
                  ? M.sem_comparacao
                  : preencher(T.mudanca, {
                      est: sinalizado(c.est, U.ponto),
                      baixo: sinalizado(c.baixo, U.ponto),
                      alto: sinalizado(c.alto, U.ponto),
                    }) + (c.direcao === "estavel" ? T.oscilacao : "");
              const anterior =
                eComparacao(c) && c.anterior
                  ? preencher(T.anterior, {
                      taxa: pct(c.anterior.taxa),
                      dias: c.anterior.dias
                        .split(" a ")
                        .map(ddmm)
                        .join(" a "),
                    })
                  : "";
              return (
                <tr key={l.id}>
                  <td>{nomeIa(l.id)}</td>
                  <td>{item.modelos.join(", ") || T.sem_modelo}</td>
                  <td className="d num">{num(item.respostas)}</td>
                  <td className="d num">{num(item.recusadas)}</td>
                  <td className="d num">
                    {iv && iv.n ? preencher(T.valor, { est: pct(iv.est), x: num(iv.x), n: num(iv.n) }) : T.sem_medida}
                  </td>
                  <td className="d num">{iv && iv.n ? preencher(T.faixa, { baixo: pct(iv.baixo), alto: pct(iv.alto) }) : ""}</td>
                  <td className="d num">{mudanca}</td>
                  <td>{anterior}</td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </details>
  );
}
