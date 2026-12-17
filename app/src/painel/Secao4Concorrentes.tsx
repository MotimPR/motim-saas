import { contagem, ddmm, pct, preencher } from "./numeros";
import { Bloco, decimal, Detalhe, Reguas, Rolagem, Tabela, type Contexto, type LinhaRegua } from "./comum";
import type { MarcaNoRanking } from "./tipos_secoes";

// Seção 4, "Quem aparece no lugar dela?" (painel_pagina.html, concorrentesSecao): o ranking das marcas acompanhadas,
// a presença por semana, a fatia de menções da marca por IA e a tabela completa.

function ordenarMarcas(marcas: MarcaNoRanking[]): MarcaNoRanking[] {
  return [...marcas].sort(
    (a, b) => b.aparicoes - a.aparicoes || (a.papel === "marca" ? -1 : b.papel === "marca" ? 1 : a.nome < b.nome ? -1 : 1),
  );
}

export function Secao4Concorrentes({ ctx }: { ctx: Contexto }) {
  const { L, P, recorte } = ctx;
  const CO = P.concorrentes;
  const vg = L.concorrentes[recorte.janela]?.[recorte.filtro] ?? {};
  const bl = vg[ctx.chave];
  if (!bl) {
    return (
      <Bloco ctx={ctx} id="concorrentes" comoLer={CO.como_ler}>
        <p className="sem-dado">{P.regua.sem_recorte}</p>
      </Bloco>
    );
  }
  const posicao = (mc: MarcaNoRanking) => (mc.posicao.insuficiente ? CO.instavel : decimal(mc.posicao.media, 1));
  const marcas = ordenarMarcas(bl.marcas);
  let max = 0;
  for (const mc of marcas) if (mc.respostas) max = Math.max(max, mc.aparicoes / mc.respostas);

  const S = L.concorrentes_semanas;
  const porSemana = S.por[recorte.filtro]?.[ctx.chave];
  const ordem = marcas.map((mc) => S.nomes.indexOf(mc.nome)).filter((i) => i >= 0);

  const fatias: LinhaRegua[] = ctx.linhas.map((m) => {
    const nossa = vg[m]?.marcas.find((mc) => mc.papel === "marca");
    return { id: m, nome: ctx.nomeIa(m), iv: nossa ? nossa.fatia_de_mencoes : null, soma: m === "soma" && recorte.motor === "cada" };
  });
  const TC = CO.completa;
  const col = TC.colunas;

  return (
    <Bloco ctx={ctx} id="concorrentes" comoLer={CO.como_ler}>
      {recorte.motor === "cada" && L.motores.length > 1 ? <p className="definicao">{CO.soma}</p> : null}
      <div className="cabeca-ranking" aria-hidden="true">
        <span />
        <span>{CO.cabeca.marca}</span>
        <span>{CO.cabeca.presenca}</span>
        <span />
        <span className="d extra">{CO.cabeca.fatia}</span>
        <span className="d extra">{CO.cabeca.posicao}</span>
      </div>
      <div>
        {marcas.map((mc, i) => {
          const pres = mc.respostas ? mc.aparicoes / mc.respostas : 0;
          const largura = max ? Math.max(pres > 0 ? 1 : 0, (pres / max) * 100) : 0;
          return (
            <div key={mc.nome} className={"rank" + (mc.papel === "marca" ? " nossa" : "")}>
              <span className="pos num">{String(i + 1)}</span>
              <span className="nome">{mc.nome}</span>
              <span className="trilho-barra">
                <span className="barra" style={{ width: largura + "%" }} />
              </span>
              <span className="pct d num">{pct(pres)}</span>
              <span className="d num extra">{pct(mc.fatia_de_mencoes.est)}</span>
              <span className="d num extra" title={mc.posicao.insuficiente || ""}>
                {posicao(mc)}
              </span>
            </div>
          );
        })}
      </div>
      <Detalhe rotulo={CO.semanas.titulo}>
        <p className="nota">{CO.semanas.nota}</p>
        <Rolagem rotulo={P.comum.tabela}>
          <Tabela
            classe="larga"
            cabecas={[CO.semanas.marca, ...S.semanas.map((s) => [preencher(CO.semanas.semana, { dia: ddmm(s) }), "d"] as [string, string])]}
          >
            {ordem.map((i) => (
              <tr key={i} className={S.nomes[i] === L.marca.nome ? "nossa" : undefined}>
                <td>{S.nomes[i]}</td>
                {S.semanas.map((s, w) => {
                  const n = porSemana?.respostas[w];
                  const x = porSemana?.marcas[i]?.[w];
                  return (
                    <td key={s} className="d num">
                      {n && x !== undefined ? pct(x / n) : CO.semanas.sem_coleta}
                    </td>
                  );
                })}
              </tr>
            ))}
          </Tabela>
        </Rolagem>
      </Detalhe>
      <div className="parte">
        <h3>{CO.fatia.titulo}</h3>
        <p className="definicao">{preencher(CO.fatia.definicao, { n: String(marcas.length) })}</p>
        <Reguas P={P} linhas={fatias} molde={CO.fatia.regua_unidade} />
        <Detalhe rotulo={TC.titulo}>
          {ctx.linhas.map((m) => {
            const b = vg[m];
            if (!b) return null;
            return (
              <div key={m}>
                <h4 className="ia">
                  {preencher(TC.cabeca, {
                    nome: ctx.nomeIa(m),
                    respostas: contagem(b.respostas, P.unidades.resposta_valida),
                    aparicoes: contagem(b.aparicoes_total, P.unidades.aparicao),
                  })}
                </h4>
                <Rolagem rotulo={P.comum.tabela}>
                  <Tabela classe="larga" cabecas={[col[0], [col[1], "d"], [col[2], "d"], [col[3], "d"], col[4]]}>
                    {ordenarMarcas(b.marcas).map((mc) => {
                      const f = mc.fatia_de_mencoes;
                      return (
                        <tr key={mc.nome} className={mc.papel === "marca" ? "nossa" : undefined}>
                          <td>{mc.nome}</td>
                          <td className="d num">{preencher(TC.aparicoes, { x: String(mc.aparicoes), n: String(mc.respostas) })}</td>
                          <td className="d num">{pct(f.est)}</td>
                          <td className="d num">{f.est === null ? "" : preencher(TC.faixa, { baixo: pct(f.baixo), alto: pct(f.alto) })}</td>
                          <td>
                            {mc.posicao.insuficiente
                              ? preencher(TC.posicao_instavel, { motivo: mc.posicao.insuficiente })
                              : preencher(TC.posicao, {
                                  media: decimal(mc.posicao.media, 1),
                                  respostas: contagem(mc.posicao.n, P.unidades.resposta),
                                  primeiro: String(mc.posicao.primeiro),
                                })}
                          </td>
                        </tr>
                      );
                    })}
                  </Tabela>
                </Rolagem>
              </div>
            );
          })}
        </Detalhe>
      </div>
    </Bloco>
  );
}
