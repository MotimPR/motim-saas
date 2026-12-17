import { useState, type ReactNode } from "react";
import { contagem, ddmm, ddmmaaaa, num, pct, preencher } from "./numeros";
import { Abas, Bloco, Detalhe, eMais, Etiqueta, LinkSeguro, lista, nomeDaIa, Rolagem, Tabela, type Contexto } from "./comum";
import type { IntervaloDaPergunta, Pergunta } from "./tipos_secoes";

// Seção 3, "Em quais perguntas ela aparece?" (painel_pagina.html, perguntasSecao, linhaPergunta, aspa e mapaDiaADia).
// O texto das respostas coletadas entra só como texto do React, nunca como HTML; o nome da marca vem destacado pelos
// trechos que o Python marcou.

type Grupo = "todas" | "aparece" | "concorrentes" | "ninguem" | "sem_resposta";

function nivel(iv: IntervaloDaPergunta | undefined): number | "sem" {
  if (!iv || !iv.n) return "sem";
  if (!iv.est) return 0;
  return iv.est < 1 / 3 ? 1 : iv.est < 2 / 3 ? 2 : 3;
}

function concorrentesDaPergunta(ctx: Contexto, p: Pergunta): Array<[string, number]> {
  const conta = new Map<string, number>();
  for (const m of ctx.ias) {
    const iv = p.por_janela[ctx.recorte.janela]?.[m];
    for (const [nome, n] of iv?.concorrentes_sem_marca ?? []) conta.set(nome, (conta.get(nome) ?? 0) + n);
  }
  return [...conta.entries()].sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1));
}

// Texto da resposta com o nome da marca destacado. Os trechos vêm do Python, em índices do JavaScript.
function comMarcas(texto: string, trechos: Array<[number, number]>, inicio: number, fim: number): ReactNode[] {
  const nos: ReactNode[] = [];
  let pos = inicio;
  trechos.forEach(([t0, t1], k) => {
    const a = Math.max(t0, inicio);
    const b = Math.min(t1, fim);
    if (b <= a || a < pos) return;
    if (a > pos) nos.push(texto.slice(pos, a));
    nos.push(<mark key={k}>{texto.slice(a, b)}</mark>);
    pos = b;
  });
  if (pos < fim) nos.push(texto.slice(pos, fim));
  return nos;
}

export function Secao3Perguntas({ ctx }: { ctx: Contexto }) {
  const { L, P, recorte } = ctx;
  const PG = P.perguntas;
  const ids = L.grupos[recorte.filtro] ?? [];
  const todas = L.perguntas.filter((p) => ids.includes(p.id));
  const G = ctx.lida?.grupos_perguntas ?? {};
  const tamanho = (k: string) => (G[k] ?? []).length;
  const [escolhido, setEscolhido] = useState<Grupo>("todas");
  const opcoes: Array<[Grupo, string]> = (["todas", "aparece", "concorrentes", "ninguem"] as Grupo[]).map((k) => [
    k,
    preencher(PG.grupos[k], { n: String(k === "todas" ? todas.length : tamanho(k)) }),
  ]);
  if (tamanho("sem_resposta")) opcoes.push(["sem_resposta", preencher(PG.grupos.sem_resposta, { n: String(tamanho("sem_resposta")) })]);
  const grupo: Grupo = escolhido === "todas" || G[escolhido] ? escolhido : "todas";
  const escolhidas = grupo === "todas" ? todas : todas.filter((p) => (G[grupo] ?? []).includes(p.id));
  const motores = ctx.ias;
  const TB = PG.tabela;

  return (
    <Bloco ctx={ctx} id="perguntas" comoLer={PG.como_ler}>
      <Abas rotulo={PG.aba_rotulo} opcoes={opcoes} atual={grupo} aoEscolher={setEscolhido} />
      <div className="cabeca-perguntas" aria-hidden="true">
        <span>{PG.cabeca.pergunta}</span>
        <span className="ias">
          {motores.map((m) => (
            <span key={m} title={nomeDaIa(L, m)}>
              {nomeDaIa(L, m).slice(0, 2)}
            </span>
          ))}
        </span>
        <span>{PG.cabeca.quem}</span>
        <span />
      </div>
      <div>
        {escolhidas.map((p) => (
          <LinhaPergunta key={p.id} ctx={ctx} p={p} />
        ))}
        {!escolhidas.length ? <p className="sem-dado">{PG.vazio}</p> : null}
      </div>
      <p className="nota">
        {(motores.length > 1 ? preencher(PG.nota_ordem, { ias: lista(P, motores.map((m) => nomeDaIa(L, m))) }) : "") + PG.nota}
      </p>
      <Detalhe rotulo={PG.mapa.titulo}>
        <MapaDiaADia ctx={ctx} perguntas={todas} />
      </Detalhe>
      <Detalhe rotulo={TB.titulo}>
        <p className="nota">{TB.nota}</p>
        <Rolagem rotulo={P.comum.tabela}>
          <Tabela
            classe="larga"
            cabecas={[
              TB.colunas.pergunta,
              TB.colunas.funcao,
              ...motores.map((m) => [nomeDaIa(L, m), "d"] as [string, string]),
              TB.colunas.concorrentes,
            ]}
          >
            {todas.map((p) => {
              const nos = concorrentesDaPergunta(ctx, p);
              return (
                <tr key={p.id}>
                  <td>
                    <strong>{p.texto}</strong>
                    {p.ativa ? null : <span className="pequeno">{PG.fora}</span>}
                  </td>
                  <td>{(p.funcao || "?") + ", " + (p.tipo || "?") + (p.com_marca ? TB.com_marca : "")}</td>
                  {motores.map((m) => {
                    const iv = p.por_janela[recorte.janela]?.[m];
                    return (
                      <td key={m} className="d num">
                        {iv && iv.n ? (
                          <>
                            {preencher(TB.valor, { est: pct(iv.est), x: String(iv.x), n: String(iv.n) })}
                            <span className="pequeno">
                              {preencher(TB.faixa, { baixo: pct(iv.baixo), alto: pct(iv.alto) }) +
                                (iv.recusadas ? preencher(TB.recusas, { recusas: contagem(iv.recusadas, P.unidades.recusa) }) : "")}
                            </span>
                          </>
                        ) : (
                          TB.sem_resposta
                        )}
                      </td>
                    );
                  })}
                  <td>{nos.length ? nos.map(([nome, n]) => nome + " (" + n + ")").join(", ") : TB.nenhum}</td>
                </tr>
              );
            })}
          </Tabela>
        </Rolagem>
      </Detalhe>
    </Bloco>
  );
}

function LinhaPergunta({ ctx, p }: { ctx: Contexto; p: Pergunta }) {
  const { L, P, recorte } = ctx;
  const PG = P.perguntas;
  // As respostas só entram no DOM na primeira vez que a linha abre (a página estática faz igual).
  const [aberta, setAberta] = useState(false);
  const nos = concorrentesDaPergunta(ctx, p);
  const ivDe = (m: string) => p.por_janela[recorte.janela]?.[m];
  const algum = ctx.ias.some((m) => !!ivDe(m)?.n);
  const lugar = nos.length
    ? lista(P, nos.slice(0, 3).map(([nome]) => nome)) + (nos.length > 3 ? eMais(P, nos.length - 3) : "")
    : !algum
      ? PG.lugar_sem_resposta
      : ctx.ias.some((m) => {
            const iv = ivDe(m);
            return !!iv && iv.x < iv.n;
          })
        ? PG.lugar_ninguem
        : "";
  return (
    <details className="pergunta-linha" onToggle={(e) => e.currentTarget.open && setAberta(true)}>
      <summary>
        <span className="texto">
          {p.texto}
          {p.ativa ? null : <span className="etiqueta">{PG.fora}</span>}
        </span>
        <span className="celulas">
          {ctx.ias.map((m) => {
            const iv = ivDe(m);
            const n = nivel(iv);
            return (
              <span
                key={m}
                data-n={n}
                title={
                  n === "sem" || !iv
                    ? preencher(PG.celula_sem, { nome: nomeDaIa(L, m) })
                    : preencher(PG.celula, { nome: nomeDaIa(L, m), x: String(iv.x), respostas: contagem(iv.n, P.unidades.resposta) })
                }
              />
            );
          })}
        </span>
        <span className="lugar">{lugar}</span>
        <span className="seta" aria-hidden="true" />
      </summary>
      {aberta ? (
        <div className="aspas">
          {ctx.ias.map((m) => (
            <Aspa key={m} ctx={ctx} p={p} m={m} />
          ))}
        </div>
      ) : null}
    </details>
  );
}

function Aspa({ ctx, p, m }: { ctx: Contexto; p: Pergunta; m: string }) {
  const { L, P } = ctx;
  const A = P.perguntas.aspa;
  const r = p.recentes[m];
  const nome = nomeDaIa(L, m);
  if (!r) {
    return (
      <div>
        <h4>{nome}</h4>
        <p>{A.sem_resposta}</p>
      </div>
    );
  }
  const texto = r.texto || "";
  const trechos = r.trechos_marca || [];
  const limite = 420;
  let inicio = 0;
  if (trechos.length && trechos[0]![0] > limite - 120) inicio = texto.lastIndexOf(" ", Math.max(0, trechos[0]![0] - 140)) + 1;
  let fim = Math.min(texto.length, inicio + limite);
  if (fim < texto.length) {
    const corte = texto.lastIndexOf(" ", fim);
    if (corte > inicio + 200) fim = corte;
  }
  const desfecho = r.desfecho === "recebida" ? "" : ", " + r.desfecho;
  const citadas = r.fontes.filter((f) => f.citada);
  const nomes = (citadas.length ? citadas : r.fontes).map((f) => f.dominio || A.sem_endereco);
  const unicos = nomes.filter((v, i) => nomes.indexOf(v) === i);
  const fontes = r.fontes.length
    ? preencher(A.leu, { paginas: contagem(r.fontes.length, P.unidades.pagina), citadas: num(citadas.length) }) +
      (unicos.length ? ": " + (unicos.length > 3 ? unicos.slice(0, 3).join(", ") + eMais(P, unicos.length - 3) : lista(P, unicos)) : "")
    : A.nenhuma_pagina;
  const freq = (p.consultas_frequentes[m] ?? []).map(([q, n]) => "“" + q + "” (" + n + ")");
  return (
    <div>
      <h4>
        {nome}
        <span>{preencher(A.cabeca, { dia: ddmm(r.dia) }) + desfecho + (r.mencionada ? "" : A.sem_marca)}</span>
      </h4>
      <blockquote className={r.mencionada ? undefined : "sem"}>
        {inicio > 0 ? "…" : null}
        {texto ? comMarcas(texto, trechos, inicio, fim) : A.sem_texto}
        {fim < texto.length ? "…" : null}
      </blockquote>
      <p>
        <b>{A.fontes_rotulo}</b>
        {fontes}
      </p>
      <p>
        <b>{A.pesquisou_rotulo}</b>
        {r.consultas.length ? r.consultas.map((q) => "“" + q + "”").join("; ") : A.sem_busca}
      </p>
      {freq.length ? (
        <p>
          <b>{A.frequentes_rotulo}</b>
          {freq.join("; ")}
        </p>
      ) : null}
      <Detalhe rotulo={A.inteira}>
        <p>{preencher(A.modelo, { modelo: r.modelo })}</p>
        <div className="inteira">{texto ? comMarcas(texto, trechos, 0, texto.length) : A.sem_texto}</div>
        {r.fontes.length ? (
          <ul className="fontes-lista">
            {r.fontes.map((f, k) => (
              <li key={k}>
                <LinkSeguro url={f.url} texto={f.titulo || f.dominio || f.url} /> <Etiqueta L={L} tipo={f.tipo} />{" "}
                <span>{(f.dominio || A.sem_endereco_legivel) + (f.citada ? A.citada : A.lida)}</span>
              </li>
            ))}
          </ul>
        ) : null}
      </Detalhe>
    </div>
  );
}

function MapaDiaADia({ ctx, perguntas }: { ctx: Contexto; perguntas: Pergunta[] }) {
  const { L, P } = ctx;
  const PG = P.perguntas;
  const MAPA = PG.mapa.estados;
  const [escolhida, setEscolhida] = useState<string | null>(null);
  const motor = escolhida && ctx.ias.includes(escolhida) ? escolhida : ctx.ias[ctx.ias.length - 1]!;
  const dias = L.dias;
  const variasIas = ctx.ias.length > 1;
  return (
    <>
      {variasIas ? (
        <Abas
          rotulo={PG.mapa.aba_rotulo}
          opcoes={ctx.ias.map((m) => [m, nomeDaIa(L, m)] as [string, string])}
          atual={motor}
          aoEscolher={setEscolhida}
          pequenas
        />
      ) : null}
      <p className="nota">{variasIas ? PG.mapa.nota : PG.mapa.nota_uma_ia[motor]}</p>
      <div className="legenda-mapa">
        {(["S", "N", "-", "R"] as const).map((k) => (
          <span key={k}>
            <span className="celulas mapa-celulas">
              <span data-e={k} />
            </span>
            {MAPA[k]}
          </span>
        ))}
      </div>
      <Rolagem rotulo={PG.mapa.titulo}>
        <div className="mapa">
          <div className="mapa-linha">
            <span />
            <span className="mapa-datas">
              <span>{dias.length ? ddmm(dias[0]!) : ""}</span>
              <span>{dias.length ? ddmm(dias[dias.length - 1]!) : ""}</span>
            </span>
          </div>
          {perguntas.map((p) => {
            const linha = L.mapa[motor]?.[p.id] ?? "";
            return (
              <div key={p.id} className="mapa-linha">
                <span className="mapa-texto" title={p.texto}>
                  {p.texto}
                </span>
                <span className="celulas mapa-celulas">
                  {dias.map((dia, j) => {
                    const est = (linha.charAt(j) || "-") as keyof typeof MAPA;
                    return <span key={dia} data-e={est} title={preencher(PG.mapa.dia, { dia: ddmmaaaa(dia), estado: MAPA[est] ?? est })} />;
                  })}
                </span>
              </div>
            );
          })}
        </div>
      </Rolagem>
    </>
  );
}
