import { arred, contagem, ddmmaaaa, doDicionario, num, pct, preencher } from "./numeros";
import { Bloco, decimal, Detalhe, Etiqueta, LinkSeguro, nomeDaIa, Reguas, Rolagem, Tabela, type Contexto, type LinhaRegua, type Pagina } from "./comum";
import type { LinhaDominio, LinhaLink, Quadrante } from "./tipos_secoes";

// Seção 5, "De onde as IAs tiram as respostas?" (painel_pagina.html, fontesSecao e barrasSemana).

export function Secao5Fontes({ ctx }: { ctx: Contexto }) {
  const { L, P, recorte } = ctx;
  const FT = P.fontes;
  const F = L.fontes;
  const mx = F.mix[recorte.janela]?.[recorte.filtro]?.[ctx.chave];
  const dom = F.dominios[recorte.janela]?.[recorte.filtro];
  const fc = F.fatias_de_citacoes[recorte.janela]?.[recorte.filtro] ?? {};
  const qs = F.quadrantes[recorte.janela]?.[recorte.filtro] ?? {};
  const q = qs[ctx.chave];
  if (!mx || !dom || !q) {
    return (
      <Bloco ctx={ctx} id="fontes" comoLer={FT.como_ler}>
        <p className="sem-dado">{P.regua.sem_recorte}</p>
      </Bloco>
    );
  }

  const tipos = Object.keys(mx.tipos)
    .map((k) => {
      const [lido, citado] = mx.tipos[k]!;
      return { k, lido: mx.total[0] ? lido / mx.total[0] : 0, citado: mx.total[1] ? citado / mx.total[1] : 0 };
    })
    .filter((t) => t.lido || t.citado)
    .sort((a, b) => b.lido - a.lido);
  let maxT = 0;
  for (const t of tipos) maxT = Math.max(maxT, t.lido, t.citado);

  const somaDominio = (l: LinhaDominio) => {
    const r = [0, 0, 0];
    for (const m of ctx.ias) {
      const t = l.motores[m];
      if (t) {
        r[0]! += t[0];
        r[1]! += t[1];
        r[2]! += t[2];
      }
    }
    return r as [number, number, number];
  };
  const top = dom.linhas
    .map((l) => ({ l, s: somaDominio(l) }))
    .filter((x) => x.s[0])
    .sort((a, b) => b.s[0] - a.s[0] || (a.l.dominio < b.l.dominio ? -1 : 1))
    .slice(0, 10);
  const cs = FT.sites.colunas;
  const FD = FT.dominios;

  const temSite = !!fc.soma?.linhas.some((l) => l.papel === "marca");
  const fatias: LinhaRegua[] = ctx.linhas.map((m) => {
    const nossa = fc[m]?.linhas.find((l) => l.papel === "marca");
    return { id: m, nome: ctx.nomeIa(m), iv: nossa ? nossa.fatia_de_citacoes : null, soma: m === "soma" && recorte.motor === "cada" };
  });
  const FC = FT.citacoes;

  const tb = q.tabela;
  const com = tb[0] + tb[2] ? tb[0] / (tb[0] + tb[2]) : null;
  const sem = tb[1] + tb[3] ? tb[1] / (tb[1] + tb[3]) : null;
  const FQ = FT.quadrantes;
  const deCada = (v: number | null) => (v === null ? P.comum.sem_dado : preencher(FQ.de_cada, { n: String(arred(v * 10)) }));
  const razao = (x: Quadrante) =>
    x.razao === null
      ? FQ.razao_sem
      : preencher(FQ.razao, { razao: decimal(x.razao, 1), baixo: decimal(x.baixo, 1), alto: decimal(x.alto, 1) }) +
        (x.corrigida ? FQ.razao_corrigida : "");

  const LK = F.links;
  let maxSemana = 1;
  for (const l of LK.linhas) for (const v of l.semanas ?? []) if (v > maxSemana) maxSemana = v;
  const motoresUrl = L.motores.filter((m) => !(L.materias.sem_url ?? []).includes(m));
  const FL = FT.links;
  const U = P.unidades;

  return (
    <Bloco ctx={ctx} id="fontes" comoLer={FT.como_ler}>
      <div className="cabeca-tipos" aria-hidden="true">
        <span>{FT.cabeca.tipo}</span>
        <span>
          <span className="chave lido" />
          {FT.cabeca.lido}
          <span className="chave citado" />
          {FT.cabeca.citado}
        </span>
        <span className="d">{FT.cabeca.lido_e_citado}</span>
      </div>
      <div>
        {tipos.map((t) => (
          <div key={t.k} className={"tipo" + (t.k === "jornalismo" ? " destaque" : "")}>
            <span className="nome">{doDicionario(L.textos.tipos, t.k) || t.k}</span>
            <span className="par" role="img" aria-label={preencher(FT.tipo_aria, { lido: pct(t.lido), citado: pct(t.citado) })}>
              <span className="lido" style={{ width: (maxT ? (t.lido / maxT) * 100 : 0) + "%" }} />
              <span className="citado" style={{ width: (maxT ? (t.citado / maxT) * 100 : 0) + "%" }} />
            </span>
            <span className="d num">{preencher(FT.tipo_valor, { lido: pct(t.lido), citado: pct(t.citado) })}</span>
          </div>
        ))}
      </div>
      <p className="nota">
        {preencher(FT.nota, { lidas: num(mx.total[0]), citadas: num(mx.total[1]), respostas: contagem(mx.respostas, U.resposta_valida) })}
      </p>
      <div className="parte">
        <h3>{FT.sites.titulo}</h3>
        <p className="definicao">{FT.sites.definicao}</p>
        <Rolagem rotulo={P.comum.tabela}>
          <Tabela cabecas={[cs[0], cs[1], [cs[2], "d"], [cs[3], "d"], [cs[4], "d"]]}>
            {top.map(({ l, s }) => (
              <tr key={l.dominio}>
                <td className="url">
                  <b>{l.dominio}</b>
                </td>
                <td>
                  <Etiqueta L={L} tipo={l.tipo} />
                </td>
                <td className="d num">{contagem(s[0], U.resposta)}</td>
                <td className="d num">{contagem(s[1], U.resposta)}</td>
                <td className="d num" title={preencher(FT.sites.com_marca, { x: String(s[2]), n: String(s[0]) })}>
                  {pct(s[2] / s[0])}
                </td>
              </tr>
            ))}
          </Tabela>
        </Rolagem>
        <Detalhe rotulo={preencher(FD.titulo, { n: String(dom.linhas.length) })}>
          <p className="nota">
            {preencher(FD.nota, { total: num(dom.total), sem_tipo: num(dom.nao_classificados) }) +
              (dom.total > dom.linhas.length ? preencher(FD.nota_corte, { n: String(dom.linhas.length) }) : FD.nota_fim) +
              FD.nota_gemini}
          </p>
          <Rolagem rotulo={P.comum.tabela}>
            <Tabela
              classe="larga"
              cabecas={[
                FD.colunas.dominio,
                FD.colunas.tipo,
                ...L.motores.map((m) => [nomeDaIa(L, m), "d"] as [string, string]),
                [FD.colunas.respostas, "d"],
                [FD.colunas.com_marca, "d"],
              ]}
            >
              {dom.linhas.map((l) => (
                <tr key={l.dominio}>
                  <td className="url">{l.dominio}</td>
                  <td>
                    <Etiqueta L={L} tipo={l.tipo} />
                  </td>
                  {L.motores.map((m) => {
                    const p = l.motores[m];
                    return (
                      <td key={m} className="d num">
                        {p ? preencher(FD.celula, { lidas: String(p[0]), citadas: String(p[1]) }) : "0"}
                      </td>
                    );
                  })}
                  <td className="d num">{num(l.respostas)}</td>
                  <td className="d num">{num(l.com_marca)}</td>
                </tr>
              ))}
            </Tabela>
          </Rolagem>
        </Detalhe>
      </div>
      <div className="parte">
        <h3>{FC.titulo}</h3>
        <p className="definicao">{FC.definicao}</p>
        {temSite ? <Reguas P={P} linhas={fatias} molde={FC.regua_unidade} /> : <p className="sem-dado">{FC.sem_site}</p>}
        <Detalhe rotulo={FC.completa}>
          <p className="nota">{FC.completa_nota}</p>
          {ctx.linhas.map((m) => {
            const b = fc[m];
            if (!b) return null;
            const cc = FC.colunas;
            return (
              <div key={m}>
                <h4 className="ia">
                  {preencher(FC.cabeca, { nome: ctx.nomeIa(m), citacoes: contagem(b.citacoes, U.fonte_citada) }) +
                    (b.sem_dominio ? preencher(FC.sem_dominio, { n: String(b.sem_dominio) }) : "")}
                </h4>
                <Rolagem rotulo={P.comum.tabela}>
                  <Tabela cabecas={[cc[0], cc[1], [cc[2], "d"], [cc[3], "d"]]}>
                    {b.linhas.map((l) => {
                      const f = l.fatia_de_citacoes;
                      return (
                        <tr key={l.nome} className={l.papel === "marca" ? "nossa" : undefined}>
                          <td>{l.nome}</td>
                          <td className="url">{l.dominios.join(", ")}</td>
                          <td className="d num">
                            {f.est === null ? FC.sem_citacao : preencher(FC.valor, { est: pct(f.est), x: String(f.x), n: String(f.n) })}
                          </td>
                          <td className="d num">{f.est === null ? "" : preencher(FC.faixa, { baixo: pct(f.baixo), alto: pct(f.alto) })}</td>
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
      <div className="parte">
        <h3>{FQ.titulo}</h3>
        <p className="definicao">
          {FQ.definicao + (recorte.motor === "cada" && L.motores.length > 1 ? FQ.definicao_somadas : FQ.definicao_fim)}
        </p>
        <div className="dois">
          <div>
            <strong>{deCada(com)}</strong>
            <p>{preencher(FQ.com, { x: num(tb[0]), n: num(tb[0] + tb[2]) })}</p>
            <div className="fio">
              <span style={{ width: (com || 0) * 100 + "%" }} />
            </div>
          </div>
          <div className="sem">
            <strong>{deCada(sem)}</strong>
            <p>{preencher(FQ.sem, { x: num(tb[1]), n: num(tb[1] + tb[3]) })}</p>
            <div className="fio">
              <span style={{ width: (sem || 0) * 100 + "%" }} />
            </div>
          </div>
        </div>
        <Detalhe rotulo={FQ.conta}>
          <p className="nota">{preencher(FQ.nota, { razao: razao(q) })}</p>
          <div className="quadrantes">
            <div className="cab" />
            <div className="cab">{FQ.cabecas.site_citado}</div>
            <div className="cab">{FQ.cabecas.site_nao_citado}</div>
            <div className="cab">{FQ.cabecas.marca_no_texto}</div>
            <div>{contagem(tb[0], U.resposta)}</div>
            <div>{contagem(tb[1], U.resposta)}</div>
            <div className="cab">{FQ.cabecas.marca_fora}</div>
            <div>{contagem(tb[2], U.resposta)}</div>
            <div>{contagem(tb[3], U.resposta)}</div>
          </div>
          <Rolagem rotulo={P.comum.tabela}>
            <Tabela cabecas={[FQ.colunas[0], FQ.colunas[1], [FQ.colunas[2], "d"]]}>
              {ctx.linhas.map((m) => {
                const x = qs[m];
                if (!x) return null;
                return (
                  <tr key={m}>
                    <td>{ctx.nomeIa(m)}</td>
                    <td>{razao(x)}</td>
                    <td className="d num">{num(x.n)}</td>
                  </tr>
                );
              })}
            </Tabela>
          </Rolagem>
        </Detalhe>
      </div>
      <div className="parte">
        <h3>{FL.titulo}</h3>
        <p className="definicao">{FL.definicao}</p>
        <Detalhe rotulo={preencher(FL.tabela, { n: String(LK.linhas.length), total: num(LK.total) })}>
          <Rolagem rotulo={P.comum.tabela}>
            <Tabela
              classe="larga"
              cabecas={[
                FL.colunas.link,
                FL.colunas.tipo,
                ...motoresUrl.map((m) => [nomeDaIa(L, m), "d"] as [string, string]),
                [FL.colunas.respostas, "d"],
                [FL.colunas.com_marca, "d"],
                FL.colunas.primeira,
                FL.colunas.semana,
              ]}
            >
              {LK.linhas.map((l) => (
                <tr key={l.url}>
                  <td>
                    <LinkDaFonte l={l} />
                  </td>
                  <td>
                    <Etiqueta L={L} tipo={l.tipo} />
                  </td>
                  {motoresUrl.map((m) => (
                    <td key={m} className="d num">
                      {num(l.motores[m] || 0)}
                    </td>
                  ))}
                  <td className="d num">{num(l.respostas)}</td>
                  <td className="d num">{num(l.com_marca)}</td>
                  <td>
                    {ddmmaaaa(l.primeira_vez) + (l.primeira_citacao ? preencher(FL.citado, { dia: ddmmaaaa(l.primeira_citacao) }) : FL.nunca)}
                  </td>
                  <td>
                    <BarrasSemana P={P} semanas={l.semanas ?? []} maximo={maxSemana} inicios={LK.inicio_semanas} />
                  </td>
                </tr>
              ))}
            </Tabela>
          </Rolagem>
        </Detalhe>
      </div>
    </Bloco>
  );
}

function BarrasSemana({ P, semanas, maximo, inicios }: { P: Pagina; semanas: number[]; maximo: number; inicios: string[] }) {
  const w = 6;
  return (
    <svg
      width={semanas.length * (w + 2)}
      height={22}
      role="img"
      aria-label={preencher(P.fontes.links.barras_aria, { valores: semanas.join(", ") })}
    >
      {semanas.map((v, i) => {
        const h = v ? Math.max(2, (20 * v) / maximo) : 0;
        return (
          <rect key={i} x={i * (w + 2)} y={21 - h} width={w} height={h} style={{ fill: "var(--roxo-motim)" }}>
            <title>
              {preencher(P.fontes.links.barras_dica, {
                dia: inicios[i] ? ddmmaaaa(inicios[i]) : "",
                respostas: contagem(v, P.unidades.resposta),
              })}
            </title>
          </rect>
        );
      })}
      <line x1={0} x2={semanas.length * (w + 2)} y1={21.5} y2={21.5} style={{ stroke: "var(--cinza-claro)", strokeWidth: 1 }} />
    </svg>
  );
}

// O texto do link é o título da matéria (o do cadastro, se o link é uma matéria cadastrada; senão o da página), com o
// veículo ao lado; a data fica na coluna "Primeira vez". Sem título, o texto é o veículo (ou o domínio) e, sem os dois,
// o endereço: nunca texto vazio. O endereço aparece ao passar o mouse (MOT-457).
export function LinkDaFonte({ l }: { l: LinhaLink }) {
  const titulo = l.cadastro?.titulo || l.titulo;
  const veiculo = l.cadastro?.veiculo || l.dominio;
  return (
    <>
      <LinkSeguro url={l.url} texto={titulo || veiculo || l.url} />
      {titulo && veiculo ? <span className="pequeno">{veiculo}</span> : null}
    </>
  );
}
