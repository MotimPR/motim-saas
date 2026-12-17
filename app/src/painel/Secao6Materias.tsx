import { contagem, ddmmaaaa, doDicionario, num, preencher } from "./numeros";
import { Bloco, Detalhe, LinkSeguro, lista, nomeDaIa, Rolagem, Tabela, type Contexto } from "./comum";
import type { UsoDeMateria } from "./tipos_secoes";

// Seção 6, "O trabalho de PR chega às respostas?" (painel_pagina.html, materiasSecao): o clipping por ano, com cada
// matéria lida ou citada pelas IAs, as matérias usadas e o cadastro inteiro.

export function Secao6Materias({ ctx }: { ctx: Contexto }) {
  const { L, P, recorte } = ctx;
  const MT = P.materias;
  const Mt = L.materias;
  const U = P.unidades;
  const rec = Mt.recortes[recorte.janela]?.[recorte.filtro]?.[ctx.chave];
  if (!Mt.cadastro.length) {
    return (
      <Bloco ctx={ctx} id="materias" comoLer={MT.como_ler}>
        <p className="sem-dado">{MT.sem_cadastro}</p>
      </Bloco>
    );
  }
  if (!rec || rec.sem_medida) {
    return (
      <Bloco ctx={ctx} id="materias" comoLer={MT.como_ler}>
        <p className="sem-dado">{rec ? (MT.sem_medida[recorte.motor] ?? P.regua.sem_medida) : P.regua.sem_recorte}</p>
      </Bloco>
    );
  }
  const uso = new Map<number, UsoDeMateria>();
  for (const u of rec.usos) uso.set(u[0], u);
  const anos = new Map<number, number[]>();
  Mt.cadastro.forEach((c, i) => anos.set(c.ano, [...(anos.get(c.ano) ?? []), i]));
  const usadas = [...rec.usos].sort((a, b) => b[2] - a[2] || b[1] - a[1]);
  const fora = (Mt.sem_url ?? []).filter((m) => L.motores.includes(m));
  const todas = recorte.motor === "cada" || recorte.motor === "soma";

  return (
    <Bloco ctx={ctx} id="materias" comoLer={MT.como_ler}>
      <div className="clipping">
        {[...anos.keys()]
          .sort()
          .map((ano) => [
            <span key={"a" + ano} className="ano num">
              {String(ano)}
            </span>,
            <div key={"p" + ano} className="pontos">
              {anos.get(ano)!.map((i) => {
                const c = Mt.cadastro[i]!;
                const u = uso.get(i);
                return (
                  <i
                    key={i}
                    className={u ? (u[2] ? "citada" : "lida") : undefined}
                    title={
                      c.titulo + " (" + c.veiculo + ", " + ddmmaaaa(c.publicado) + ")" + (u ? (u[2] ? MT.clipping_citada : MT.clipping_lida) : "")
                    }
                  />
                );
              })}
            </div>,
          ])}
      </div>
      <p className="nota">
        <span className="chave lida" />
        {MT.legenda_lida}
        <span className="chave citada" />
        {MT.legenda_citada +
          (fora.length && todas ? preencher(MT.fora, { ias: lista(P, fora.map((m) => nomeDaIa(L, m))) }) : "")}
      </p>
      <div className="parte">
        <h3>{MT.usadas.titulo}</h3>
        {usadas.length ? (
          <Rolagem rotulo={P.comum.tabela}>
            <Tabela classe="larga" cabecas={MT.usadas.colunas.map((c, i) => (i === 4 ? ([c, "d"] as [string, string]) : c))}>
              {usadas.map((u) => {
                const c = Mt.cadastro[u[0]]!;
                return (
                  <tr key={u[0]}>
                    <td>
                      <LinkSeguro url={c.url} texto={c.titulo || c.veiculo || c.url} />
                    </td>
                    <td>{c.veiculo}</td>
                    <td className="num">{ddmmaaaa(c.publicado)}</td>
                    <td>{lista(P, u[3].map((m) => nomeDaIa(L, m)))}</td>
                    <td className="d num">
                      {num(u[1])}
                      <span className="pequeno">{preencher(MT.usadas.com_marca, { n: num(u[4]) })}</span>
                    </td>
                    <td>
                      <span className={"etiqueta" + (u[2] ? " pr" : "")}>{u[2] ? MT.citada : MT.lida}</span>
                    </td>
                    <td>{c.dias_ate_citacao !== undefined ? contagem(c.dias_ate_citacao, U.dia) : c.tempo}</td>
                  </tr>
                );
              })}
            </Tabela>
          </Rolagem>
        ) : (
          <p className="sem-dado">{MT.usadas.vazio}</p>
        )}
        <p className="nota">{MT.usadas.nota}</p>
        <Detalhe rotulo={preencher(MT.cadastro.titulo, { n: String(Mt.cadastro.length) })}>
          <Rolagem rotulo={P.comum.tabela}>
            <Tabela classe="larga" cabecas={MT.cadastro.colunas}>
              {Mt.cadastro.map((c, i) => {
                const u = uso.get(i);
                return (
                  <tr key={i}>
                    <td>
                      <LinkSeguro url={c.url} texto={c.titulo || c.veiculo || c.url} />
                    </td>
                    <td>{c.veiculo}</td>
                    <td>{doDicionario(MT.cadastro.tipos, c.tipo) || c.tipo}</td>
                    <td className="num">{ddmmaaaa(c.publicado)}</td>
                    <td>
                      {u
                        ? preencher(MT.cadastro.uso, { uso: u[2] ? MT.citada : MT.lida, respostas: contagem(u[1], U.resposta) })
                        : MT.cadastro.nao_apareceu}
                    </td>
                    <td>{c.tempo}</td>
                  </tr>
                );
              })}
            </Tabela>
          </Rolagem>
        </Detalhe>
      </div>
    </Bloco>
  );
}
