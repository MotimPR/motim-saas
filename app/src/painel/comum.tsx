import type { ReactNode } from "react";
import { doDicionario, num, pct, preencher } from "./numeros";
import { escalaBonita, linhasRegua } from "./Secao1";
import type { Recorte } from "./Recorte";
import type { ComoLer, LeituraCompleta, LeituraDoRecorte } from "./tipos_secoes";
import type { Intervalo, Metrica } from "./tipos";

// Peças das seções 2 a 7, iguais às da página estática (painel_pagina.html: bloco, detalhe, rolagem, tabela, abas,
// reguas, linkSeguro, lista, eMais). Frase nenhuma é escrita aqui: tudo que aparece vem de textos.pagina.

export type Pagina = LeituraCompleta["textos"]["pagina"];
export type SecaoId = keyof LeituraDoRecorte["secoes"];

// O que toda seção lê do recorte escolhido no alto.
export interface Contexto {
  L: LeituraCompleta;
  P: Pagina;
  recorte: Recorte;
  // A chave da leitura: "cada" usa a soma.
  chave: string;
  // As IAs do recorte: uma, ou todas em "cada" e "soma".
  ias: string[];
  // As linhas das réguas: as IAs, mais a soma em "cada".
  linhas: string[];
  lida: LeituraDoRecorte | undefined;
  nomeIa: (m: string) => string;
  semMedida: (m: string, metrica: Metrica) => boolean;
  diasDaJanela: string[];
}

export function contexto(L: LeituraCompleta, recorte: Recorte): Contexto {
  const P = L.textos.pagina;
  const chave = recorte.motor === "cada" ? "soma" : recorte.motor;
  const nomeDe = (m: string) => L.textos.ias[m]?.nome ?? m;
  return {
    L,
    P,
    recorte,
    chave,
    ias: recorte.motor === "cada" || recorte.motor === "soma" ? [...L.motores] : [recorte.motor],
    linhas: linhasRegua(L.motores, recorte.motor),
    lida: L.leitura[recorte.janela]?.[recorte.filtro]?.[chave],
    nomeIa: (m) => (m === "soma" ? (L.motores.length > 1 ? P.regua.somadas : nomeDe(L.motores[0]!)) : nomeDe(m)),
    semMedida: (m, metrica) => !!L.visao_geral[recorte.janela]?.[recorte.filtro]?.[m]?.sem_medida?.includes(metrica),
    diasDaJanela: L.janelas[recorte.janela]?.dias ?? [],
  };
}

export function nomeDaIa(L: LeituraCompleta, m: string): string {
  return L.textos.ias[m]?.nome ?? m;
}

// "a, b e c", com o "e" vindo do JSON.
export function lista(P: Pagina, itens: string[]): string {
  return itens.length < 2 ? (itens[0] ?? "") : itens.slice(0, -1).join(", ") + P.comum.lista_e + itens[itens.length - 1];
}

export function eMais(P: Pagina, n: number): string {
  return preencher(P.comum.e_mais, { n: String(n) });
}

export function decimal(v: number | null | undefined, casas: number): string {
  return Number(v).toLocaleString("pt-BR", { maximumFractionDigits: casas });
}

export function maiuscula(t: string): string {
  return t.charAt(0).toUpperCase() + t.slice(1);
}

// Seção: pergunta, resposta em uma frase, força do sinal, apoio, a prova e o "Como ler".
export function Bloco({
  ctx,
  id,
  comoLer,
  children,
}: {
  ctx: Contexto;
  id: SecaoId;
  comoLer: ComoLer | null;
  children: ReactNode;
}) {
  const s = ctx.lida?.secoes[id];
  const titulo = `t-${id}`;
  if (!s) {
    return (
      <section className="bloco" id={id} aria-labelledby={titulo}>
        <h2 id={titulo}>{ctx.L.textos.perguntas[id]}</h2>
        <p className="sem-dado">{ctx.P.regua.sem_recorte}</p>
      </section>
    );
  }
  return (
    <section className="bloco" id={id} aria-labelledby={titulo}>
      <h2 id={titulo}>{ctx.L.textos.perguntas[id]}</h2>
      <p className="resposta">{s.resposta}</p>
      <span className="sinal" data-n={s.sinal.barras}>
        <i aria-hidden="true">
          <b />
          <b />
          <b />
        </i>
        {s.sinal.texto}
      </span>
      {s.apoio ? <p className="apoio">{s.apoio}</p> : null}
      <div className="prova">{children}</div>
      {comoLer ? (
        <details className="como-ler">
          <summary>{comoLer.titulo}</summary>
          <div className="explica">
            {comoLer.itens.map(([rotulo, texto], i) => (
              <p key={i}>
                <b>{rotulo}</b>
                <span>{texto}</span>
              </p>
            ))}
          </div>
        </details>
      ) : null}
    </section>
  );
}

export function Detalhe({ rotulo, children }: { rotulo: string; children: ReactNode }) {
  return (
    <details className="detalhe">
      <summary>{rotulo}</summary>
      {children}
    </details>
  );
}

export function Rolagem({ rotulo, children }: { rotulo: string; children: ReactNode }) {
  return (
    <div className="rolagem" tabIndex={0} role="group" aria-label={rotulo}>
      {children}
    </div>
  );
}

// Cabeça da tabela: texto, ou [texto, classe] para a coluna numérica (alinhada à direita).
export type Cabeca = string | [string, string];

export function Tabela({ cabecas, classe, children }: { cabecas: Cabeca[]; classe?: string; children: ReactNode }) {
  return (
    <table className={classe}>
      <thead>
        <tr>
          {cabecas.map((c, i) =>
            typeof c === "string" ? (
              <th key={i}>{c}</th>
            ) : (
              <th key={i} className={c[1]}>
                {c[0]}
              </th>
            ),
          )}
        </tr>
      </thead>
      <tbody>{children}</tbody>
    </table>
  );
}

export function Abas<T extends string>({
  rotulo,
  opcoes,
  atual,
  aoEscolher,
  pequenas,
}: {
  rotulo: string;
  opcoes: Array<[T, string]>;
  atual: T;
  aoEscolher: (v: T) => void;
  pequenas?: boolean;
}) {
  return (
    <div className={"abas" + (pequenas ? " pequenas" : "")} role="group" aria-label={rotulo}>
      {opcoes.map(([valor, texto]) => (
        <button key={valor} type="button" aria-pressed={valor === atual} onClick={() => aoEscolher(valor)}>
          {texto}
        </button>
      ))}
    </div>
  );
}

// Endereço que não começa com http ou https não vira link (o texto do banco nunca vira href de javascript:).
// O endereço fica no title do link: aparece ao passar o mouse, e o texto visível é o título (MOT-457).
export function LinkSeguro({ url, texto }: { url: string; texto?: string | null }) {
  let u: URL | null = null;
  try {
    u = new URL(String(url));
  } catch {
    u = null;
  }
  // Endereço com usuário ou senha (http://usuario:senha@host/) também fica texto: o que aparece antes do @ engana.
  if (!u || (u.protocol !== "http:" && u.protocol !== "https:") || u.username || u.password) return <span className="url">{texto || String(url)}</span>;
  return (
    <a href={u.href} title={u.href} rel="noopener noreferrer" target="_blank" className="url">
      {texto || u.href}
    </a>
  );
}

export function Etiqueta({ L, tipo }: { L: LeituraCompleta; tipo: string }) {
  const pr = tipo === "jornalismo" || tipo === "site_proprio";
  return <span className={"etiqueta" + (pr ? " pr" : "")}>{doDicionario(L.textos.tipos, tipo) || tipo}</span>;
}

// Réguas com ponto e faixa provável, numa escala comum (concorrentes e fontes; a seção 1 tem as suas, com a mudança).
export interface LinhaRegua {
  id: string;
  nome: string;
  iv: Intervalo | null | undefined;
  soma?: boolean;
}

export function Reguas({ P, linhas, molde }: { P: Pagina; linhas: LinhaRegua[]; molde: string }) {
  let max = 0;
  for (const l of linhas) if (l.iv && l.iv.est !== null && l.iv.alto !== null) max = Math.max(max, l.iv.alto);
  const escala = escalaBonita(max);
  const pos = (v: number | null) => Math.max(0, Math.min(100, ((v ?? 0) / escala) * 100));
  return (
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
      {linhas.map((l) => {
        const iv = l.iv;
        if (!iv || iv.est === null || !iv.n) {
          return (
            <div key={l.id} className="regua colunas-regua" data-ia={l.id}>
              <strong>{l.nome}</strong>
              <div className="trilho" />
              <div className="sem-medida">{P.regua.sem_valida}</div>
            </div>
          );
        }
        return (
          <div key={l.id} className={"regua colunas-regua" + (l.soma ? " soma" : "")} data-ia={l.id}>
            <strong>{l.nome}</strong>
            <div
              className="trilho"
              role="img"
              aria-label={preencher(P.regua.aria, { nome: l.nome, est: pct(iv.est), baixo: pct(iv.baixo), alto: pct(iv.alto) })}
            >
              <span className="faixa" style={{ left: pos(iv.baixo) + "%", width: Math.max(0.5, pos(iv.alto) - pos(iv.baixo)) + "%" }} />
              <span className="ponto" style={{ left: pos(iv.est) + "%" }} />
            </div>
            <div className="valor">
              <strong className="num">{pct(iv.est)}</strong>
              <span className="num">{preencher(molde, { x: num(iv.x), n: num(iv.n) })}</span>
            </div>
            <div className="mudanca" />
          </div>
        );
      })}
    </div>
  );
}
