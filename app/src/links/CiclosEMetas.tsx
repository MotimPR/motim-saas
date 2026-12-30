import { useEffect, useId, useRef, useState, type FormEvent, type ReactNode } from "react";
import type { Fonte, MudancaDeMeta } from "../fonte";
import { ddmmaaaa, doDicionario, num, preencher } from "../painel/numeros";
import { diaEmBrasilia } from "../painel/PresencaEmIa";
import type { Textos } from "./materias";
import {
  anosParaEscolher,
  autoriaDaMeta,
  autoriaDoCiclo,
  CICLO_VAZIO,
  ciclosDe,
  conferirCiclo,
  conferirMeta,
  conferirRetirada,
  erroDaMeta,
  INDICADORES,
  MOTIVO_MAXIMO,
  rascunhoDoCiclo,
  type Autoria,
  type Ciclo,
  type Meta,
  type ProblemaDaMeta,
  type RascunhoDeCiclo,
} from "./metas";
import { numeroDoRitmo, type CargaDasMetas } from "./MetasDoMes";
import { rotuloDoCiclo, rotuloDoPeriodo } from "./rotulos";

// Os ciclos do contrato e as metas de um cliente (MOT-515): cadastrar, corrigir com motivo, retirar uma meta e ver quem fez o
// quê. Só membro grava, e quem recusa os outros é o banco. O alcançado do mês fica no mês pronto (MetasDoMes.tsx).

type Edicao =
  | { tipo: "fechada" }
  | { tipo: "ciclo"; ciclo: Ciclo | null }
  | { tipo: "meta"; ciclo: Ciclo; meta: Meta | null }
  | { tipo: "retirar"; ciclo: Ciclo; meta: Meta };
type Gravacoes = Pick<Fonte, "definirCiclo" | "corrigirCiclo" | "definirMeta" | "retirarMeta">;

export function CiclosEMetas({
  T,
  marca,
  cliente,
  metas,
  hoje,
  fonte,
  aviso,
  aoAvisar,
  aoGravar,
  aoMudarGravando,
}: {
  T: Textos;
  marca: string;
  cliente: string; // o nome, só para o título
  metas: CargaDasMetas;
  hoje: string; // AAAA-MM-DD
  fonte: Gravacoes;
  aviso: string | null;
  aoAvisar: (aviso: string | null) => void;
  aoGravar: () => void; // relê as metas
  aoMudarGravando: (gravando: boolean) => void; // a tela trava a troca de cliente enquanto grava
}) {
  const M = T.metas;
  const [edicao, setEdicao] = useState<Edicao>({ tipo: "fechada" });
  const [gravando, setGravando] = useState(false);
  const refAviso = useRef<HTMLParagraphElement>(null);
  const quemAbriu = useRef<string | null>(null);
  const id = useId();

  // Depois de gravar, o foco vai para o aviso; ao cancelar, volta para o botão que abriu o formulário.
  useEffect(() => {
    if (aviso) refAviso.current?.focus();
  }, [aviso]);
  useEffect(() => {
    if (edicao.tipo !== "fechada" || !quemAbriu.current) return;
    document.getElementById(quemAbriu.current)?.focus();
    quemAbriu.current = null;
  }, [edicao]);

  const moldura = (conteudo: ReactNode) => (
    <section className="links metas-cliente" aria-labelledby={id + "-titulo"}>
      <h2 id={id + "-titulo"}>{preencher(M.titulo, { cliente })}</h2>
      <p className="sem-dado">{M.explica}</p>
      {conteudo}
    </section>
  );
  if (metas.tipo === "carregando") return moldura(<p role="status">{M.carregando}</p>);
  if (metas.tipo === "erro") return moldura(<p role="alert">{M.erro}</p>);

  const ciclos = ciclosDe(metas.valor.linhas);
  const historico = metas.valor.historico;
  const abrir = (botao: string, nova: Edicao) => {
    quemAbriu.current = botao;
    aoAvisar(null);
    setEdicao(nova);
  };
  const fechar = () => setEdicao({ tipo: "fechada" });
  const abridor = (nome: string, rotulo: string, texto: string, nova: Edicao, classe = "botao secundario") => (
    <button type="button" id={id + nome} className={classe} aria-label={rotulo} disabled={gravando} onClick={() => abrir(id + nome, nova)}>
      {texto}
    </button>
  );

  // Grava, avisa e relê. Devolve a frase do erro, ou null se gravou.
  const gravar = async (acao: () => Promise<unknown>, pronto: string): Promise<string | null> => {
    setGravando(true);
    aoMudarGravando(true);
    try {
      await acao();
      quemAbriu.current = null;
      fechar();
      aoAvisar(pronto);
      aoGravar();
      return null;
    } catch (falha) {
      const e = erroDaMeta(falha, ciclos);
      if (e.texto !== undefined) return e.texto;
      return e.chave === "ocupado" && e.ciclo ? preencher(M.problemas.ocupado, { ciclo: rotuloDoCiclo(T.mes, e.ciclo) }) : M.erros[e.chave];
    } finally {
      setGravando(false);
      aoMudarGravando(false);
    }
  };

  const formulario =
    edicao.tipo === "ciclo" ? (
      <FormularioDoCiclo
        key={edicao.ciclo?.id ?? "novo"}
        T={T}
        original={edicao.ciclo}
        ciclos={ciclos}
        hoje={hoje}
        gravando={gravando}
        aoCancelar={fechar}
        aoEnviar={(inicio, fim, motivo) => {
          const c = edicao.ciclo;
          return c
            ? gravar(() => fonte.corrigirCiclo(c.id, inicio, fim, motivo), M.avisos.ciclo_corrigido)
            : gravar(() => fonte.definirCiclo(marca, inicio, fim), M.avisos.ciclo_cadastrado);
        }}
      />
    ) : edicao.tipo === "meta" ? (
      <FormularioDaMeta
        key={`${edicao.ciclo.id}-${edicao.meta?.indicador ?? "nova"}`}
        T={T}
        ciclo={edicao.ciclo}
        original={edicao.meta}
        gravando={gravando}
        aoCancelar={fechar}
        aoEnviar={(indicador, valor, motivo) =>
          gravar(() => fonte.definirMeta(edicao.ciclo.id, indicador, valor, motivo), edicao.meta ? M.avisos.meta_corrigida : M.avisos.meta_cadastrada)
        }
      />
    ) : edicao.tipo === "retirar" ? (
      <FormularioDaRetirada
        key={`retirar-${edicao.ciclo.id}-${edicao.meta.indicador}`}
        T={T}
        ciclo={edicao.ciclo}
        meta={edicao.meta}
        gravando={gravando}
        aoCancelar={fechar}
        aoEnviar={(motivo) => gravar(() => fonte.retirarMeta(edicao.ciclo.id, edicao.meta.indicador, motivo), M.avisos.meta_retirada)}
      />
    ) : null;
  // O formulário abre perto do que ele muda: na linha da meta, no fim do ciclo ou, para um ciclo novo, no topo. Se a releitura
  // não trouxer mais o alvo, ele vai para o topo, para o que a pessoa digitou não sumir.
  const alvo = edicao.tipo === "fechada" ? undefined : ciclos.find((c) => c.id === edicao.ciclo?.id);
  const daMeta = edicao.tipo === "meta" || edicao.tipo === "retirar" ? alvo?.metas.find((m) => m.indicador === edicao.meta?.indicador) : undefined;

  return moldura(
    <>
      <div className="barra-lancar">
        {abridor("-novo", M.cadastrar_ciclo, M.cadastrar_ciclo, { tipo: "ciclo", ciclo: null }, "botao")}
        {aviso ? (
          <p className="aviso-gravado" role="status" tabIndex={-1} ref={refAviso}>
            {aviso}
          </p>
        ) : null}
      </div>
      {alvo ? null : formulario}
      {ciclos.length ? null : <p>{M.sem_ciclo}</p>}
      {ciclos.map((c) => {
        const periodo = rotuloDoCiclo(T.mes, c);
        const faltam = INDICADORES.length > c.metas.length;
        return (
          <article key={c.id} className="ciclo" aria-labelledby={`${id}-c${c.id}`}>
            <h3 id={`${id}-c${c.id}`}>
              {preencher(M.ciclo, { periodo, meses: c.meses === 1 ? M.um_mes : preencher(M.n_meses, { n: num(c.meses) }) })}
            </h3>
            <p className="pequeno">{frasesDaAutoria(T, autoriaDoCiclo(historico, c.id), M.ciclo_cadastrado)}</p>
            {c.metas.length ? (
              <ul className="metas-do-ciclo">
                {c.metas.map((m) => {
                  const nome = M.indicadores[m.indicador];
                  const nomes = { indicador: nome, ciclo: periodo };
                  return (
                    <li key={m.indicador} data-meta-do-ciclo={m.indicador}>
                      <div>
                        <strong>{nome}</strong>
                        <span>{preencher(M.meta, { valor: num(m.valor), ritmo: numeroDoRitmo(m.ritmo) })}</span>
                        <span className="pequeno">{frasesDaAutoria(T, autoriaDaMeta(historico, c.id, m), M.meta_cadastrada)}</span>
                      </div>
                      <div className="acoes-da-meta">
                        {abridor(`-m${c.id}${m.indicador}`, preencher(M.corrigir_meta, nomes), M.corrigir, { tipo: "meta", ciclo: c, meta: m })}
                        {abridor(`-r${c.id}${m.indicador}`, preencher(M.retirar_meta, nomes), M.retirar, { tipo: "retirar", ciclo: c, meta: m })}
                      </div>
                      {alvo === c && daMeta === m ? formulario : null}
                    </li>
                  );
                })}
              </ul>
            ) : (
              <p>{M.sem_meta}</p>
            )}
            <div className="acoes-da-meta">
              {faltam ? abridor(`-n${c.id}`, preencher(M.cadastrar_meta_em, { ciclo: periodo }), M.cadastrar_meta, { tipo: "meta", ciclo: c, meta: null }) : null}
              {abridor(`-c${c.id}`, preencher(M.corrigir_ciclo_de, { ciclo: periodo }), M.corrigir_ciclo, { tipo: "ciclo", ciclo: c })}
            </div>
            {alvo === c && !daMeta ? formulario : null}
          </article>
        );
      })}
      {historico.length ? (
        <details className="historico-metas">
          <summary>{preencher(M.historico.titulo, { n: num(historico.length) })}</summary>
          <ul>
            {[...historico].reverse().map((h, i) => (
              <li key={i}>{fraseDaMudanca(T, h)}</li>
            ))}
          </ul>
        </details>
      ) : null}
    </>,
  );
}

const dia = (instante: string) => ddmmaaaa(diaEmBrasilia(instante));

// "por fulano@…", ou que não há autor identificado: a conta foi apagada ou a gravação não teve conta.
function quem(T: Textos, email: string | null): string {
  return email ? preencher(T.metas.por, { email }) : T.metas.sem_autor;
}

function comMotivo(T: Textos, frase: string, motivo: string | null): string {
  return motivo ? `${frase} ${preencher(T.metas.motivo_dito, { motivo })}` : frase;
}

function frasesDaAutoria(T: Textos, a: Autoria, cadastrado: string): string {
  const M = T.metas;
  const frases: string[] = [];
  if (a.cadastro) frases.push(preencher(cadastrado, { data: dia(a.cadastro.em), quem: quem(T, a.cadastro.por) }));
  if (a.retiradaAntes) frases.push(preencher(M.retirada_antes, { data: dia(a.retiradaAntes.em), quem: quem(T, a.retiradaAntes.por) }));
  if (a.correcao) {
    const c = a.correcao;
    const antes = c.objeto === "meta" ? num(c.valor_antes) : rotuloDoPeriodo(T.mes, c.inicio_antes!, c.fim_antes!);
    frases.push(comMotivo(T, preencher(M.corrigido, { data: dia(c.mudado_em), quem: quem(T, c.mudado_por_email), antes }), c.motivo));
  }
  return frases.join(" ");
}

function fraseDaMudanca(T: Textos, h: MudancaDeMeta): string {
  const H = T.metas.historico;
  const eMeta = h.objeto === "meta";
  const antes = eMeta ? (h.valor_antes === null ? null : num(h.valor_antes)) : h.inicio_antes && h.fim_antes ? rotuloDoPeriodo(T.mes, h.inicio_antes, h.fim_antes) : null;
  const depois = eMeta ? (h.valor_depois === null ? null : num(h.valor_depois)) : h.inicio_depois && h.fim_depois ? rotuloDoPeriodo(T.mes, h.inicio_depois, h.fim_depois) : null;
  const molde = (eMeta ? H.meta : H.ciclo)[antes === null ? "cadastro" : depois === null ? "retirada" : "correcao"];
  const indicador = h.indicador ? (doDicionario(T.metas.indicadores as Record<string, string>, h.indicador) ?? h.indicador) : "";
  const frase = preencher(molde, { data: dia(h.mudado_em), quem: quem(T, h.mudado_por_email), indicador, antes: antes ?? "", depois: depois ?? "" });
  return comMotivo(T, frase, h.motivo);
}

// ---------------------------------------------------------------------------------------------------------------------
// Os formulários

function Moldura({
  T,
  titulo,
  explica,
  erro,
  enviar,
  gravando,
  aoCancelar,
  aoEnviar,
  children,
}: {
  T: Textos;
  titulo: string;
  explica?: string;
  erro: string | null;
  enviar: string;
  gravando: boolean;
  aoCancelar: () => void;
  aoEnviar: () => void;
  children: ReactNode;
}) {
  const F = T.metas.formulario;
  const ref = useRef<HTMLHeadingElement>(null);
  useEffect(() => ref.current?.focus(), []);
  return (
    <form
      className="formulario-materia"
      aria-label={titulo}
      noValidate
      onSubmit={(e: FormEvent) => {
        e.preventDefault();
        if (!gravando) aoEnviar();
      }}
    >
      <h4 ref={ref} tabIndex={-1}>
        {titulo}
      </h4>
      {explica ? <p>{explica}</p> : null}
      <div className="campos-materia">{children}</div>
      {erro ? (
        <p className="erro-formulario" role="alert">
          {erro}
        </p>
      ) : null}
      <div className="acoes-formulario">
        <button type="submit" className="botao" disabled={gravando}>
          {gravando ? F.gravando : enviar}
        </button>
        <button type="button" className="botao secundario" disabled={gravando} onClick={aoCancelar}>
          {F.cancelar}
        </button>
      </div>
    </form>
  );
}

function Campo({ rotulo, problema, ajuda, classe, children }: { rotulo: string; problema?: string; ajuda?: string; classe?: string; children: (id: string, descrito: string | undefined) => ReactNode }) {
  const id = useId();
  const descrito = [ajuda ? id + "-a" : "", problema ? id + "-p" : ""].filter(Boolean).join(" ") || undefined;
  return (
    <span className={"campo" + (classe ? " " + classe : "")}>
      <label htmlFor={id}>{rotulo}</label>
      {children(id, descrito)}
      {ajuda ? (
        <span id={id + "-a"} className="pequeno ajuda">
          {ajuda}
        </span>
      ) : null}
      {problema ? (
        <span id={id + "-p"} className="pequeno problema" role="alert">
          {problema}
        </span>
      ) : null}
    </span>
  );
}

function CampoDoMotivo({ T, valor, problema, aoMudar }: { T: Textos; valor: string; problema?: ProblemaDaMeta; aoMudar: (v: string) => void }) {
  const M = T.metas;
  return (
    <Campo rotulo={M.formulario.motivo} ajuda={M.formulario.motivo_ajuda} problema={problema && M.problemas[problema]} classe="largo">
      {(id, descrito) => (
        <textarea id={id} rows={2} required maxLength={MOTIVO_MAXIMO} value={valor} aria-describedby={descrito} aria-invalid={!!problema} onChange={(e) => aoMudar(e.target.value)} />
      )}
    </Campo>
  );
}

function FormularioDoCiclo({
  T,
  original,
  ciclos,
  hoje,
  gravando,
  aoCancelar,
  aoEnviar,
}: {
  T: Textos;
  original: Ciclo | null;
  ciclos: Ciclo[];
  hoje: string;
  gravando: boolean;
  aoCancelar: () => void;
  aoEnviar: (inicio: string, fim: string, motivo: string) => Promise<string | null>;
}) {
  const M = T.metas;
  const F = M.formulario;
  const [r, setR] = useState<RascunhoDeCiclo>(original ? rascunhoDoCiclo(original) : CICLO_VAZIO);
  const [problemas, setProblemas] = useState<{ inicio?: string; fim?: string; motivo?: ProblemaDaMeta }>({});
  const [erro, setErro] = useState<string | null>(null);
  const id = useId();
  const anos = anosParaEscolher(hoje, original);

  const enviar = async () => {
    setErro(null);
    const c = conferirCiclo(r, ciclos, original);
    if (!c.ok) {
      const { inicio, fim, motivo } = c.problemas;
      setProblemas({
        inicio: inicio && M.problemas[inicio],
        fim: fim && (c.outro ? preencher(M.problemas.ocupado, { ciclo: rotuloDoCiclo(T.mes, c.outro) }) : M.problemas[fim]),
        motivo,
      });
      return;
    }
    setProblemas({});
    setErro(await aoEnviar(c.inicio, c.fim, c.motivo));
  };

  const ponta = (nome: "inicio" | "fim", mes: "mesInicio" | "mesFim", ano: "anoInicio" | "anoFim") => {
    const problema = problemas[nome];
    const comum = { "aria-describedby": problema ? `${id}-${nome}` : undefined, "aria-invalid": !!problema, required: true };
    return (
      <fieldset className="campo ponta-do-ciclo">
        <legend>{F[nome]}</legend>
        <span>
          <select {...comum} aria-label={F.mes} value={r[mes]} onChange={(e) => setR({ ...r, [mes]: e.target.value })}>
            <option value="">{F.mes}</option>
            {T.mes.meses.map((m, i) => (
              <option key={m} value={String(i + 1).padStart(2, "0")}>
                {m}
              </option>
            ))}
          </select>
          <select {...comum} aria-label={F.ano} value={r[ano]} onChange={(e) => setR({ ...r, [ano]: e.target.value })}>
            <option value="">{F.ano}</option>
            {anos.map((a) => (
              <option key={a}>{a}</option>
            ))}
          </select>
        </span>
        {problema ? (
          <span id={`${id}-${nome}`} className="pequeno problema" role="alert">
            {problema}
          </span>
        ) : null}
      </fieldset>
    );
  };

  return (
    <Moldura
      T={T}
      titulo={original ? preencher(M.corrigir_ciclo_de, { ciclo: rotuloDoCiclo(T.mes, original) }) : M.cadastrar_ciclo}
      explica={original ? F.ciclo_corrigir : F.ciclo_novo}
      erro={erro}
      enviar={original ? F.salvar : F.cadastrar}
      gravando={gravando}
      aoCancelar={aoCancelar}
      aoEnviar={enviar}
    >
      {ponta("inicio", "mesInicio", "anoInicio")}
      {ponta("fim", "mesFim", "anoFim")}
      {original ? <CampoDoMotivo T={T} valor={r.motivo} problema={problemas.motivo} aoMudar={(motivo) => setR({ ...r, motivo })} /> : null}
    </Moldura>
  );
}

function FormularioDaMeta({
  T,
  ciclo,
  original,
  gravando,
  aoCancelar,
  aoEnviar,
}: {
  T: Textos;
  ciclo: Ciclo;
  original: Meta | null;
  gravando: boolean;
  aoCancelar: () => void;
  aoEnviar: (indicador: string, valor: number, motivo: string | null) => Promise<string | null>;
}) {
  const M = T.metas;
  const F = M.formulario;
  const [r, setR] = useState({ indicador: original?.indicador ?? "", valor: original ? String(original.valor) : "", motivo: "" });
  const [problemas, setProblemas] = useState<{ indicador?: ProblemaDaMeta; valor?: ProblemaDaMeta; motivo?: ProblemaDaMeta }>({});
  const [erro, setErro] = useState<string | null>(null);
  const periodo = rotuloDoCiclo(T.mes, ciclo);
  const livres = INDICADORES.filter((i) => !ciclo.metas.some((m) => m.indicador === i));

  const enviar = async () => {
    setErro(null);
    const c = conferirMeta(r, original);
    setProblemas(c.ok ? {} : c.problemas);
    if (c.ok) setErro(await aoEnviar(c.indicador, c.valor, c.motivo));
  };

  return (
    <Moldura
      T={T}
      titulo={original ? preencher(M.corrigir_meta, { indicador: M.indicadores[original.indicador], ciclo: periodo }) : preencher(M.cadastrar_meta_em, { ciclo: periodo })}
      explica={original ? F.meta_corrigir : undefined}
      erro={erro}
      enviar={original ? F.salvar : F.cadastrar}
      gravando={gravando}
      aoCancelar={aoCancelar}
      aoEnviar={enviar}
    >
      {original ? null : (
        <Campo rotulo={F.indicador} problema={problemas.indicador && M.problemas[problemas.indicador]}>
          {(id, descrito) => (
            <select id={id} required value={r.indicador} aria-describedby={descrito} aria-invalid={!!problemas.indicador} onChange={(e) => setR({ ...r, indicador: e.target.value })}>
              <option value="">{F.escolha}</option>
              {livres.map((i) => (
                <option key={i} value={i}>
                  {M.indicadores[i]}
                </option>
              ))}
            </select>
          )}
        </Campo>
      )}
      <Campo rotulo={F.valor} ajuda={F.valor_ajuda} problema={problemas.valor && M.problemas[problemas.valor]}>
        {(id, descrito) => (
          <input id={id} type="text" inputMode="numeric" required value={r.valor} aria-describedby={descrito} aria-invalid={!!problemas.valor} onChange={(e) => setR({ ...r, valor: e.target.value })} />
        )}
      </Campo>
      {original ? <CampoDoMotivo T={T} valor={r.motivo} problema={problemas.motivo} aoMudar={(motivo) => setR({ ...r, motivo })} /> : null}
    </Moldura>
  );
}

function FormularioDaRetirada({
  T,
  ciclo,
  meta,
  gravando,
  aoCancelar,
  aoEnviar,
}: {
  T: Textos;
  ciclo: Ciclo;
  meta: Meta;
  gravando: boolean;
  aoCancelar: () => void;
  aoEnviar: (motivo: string) => Promise<string | null>;
}) {
  const M = T.metas;
  const [motivo, setMotivo] = useState("");
  const [problema, setProblema] = useState<ProblemaDaMeta | undefined>();
  const [erro, setErro] = useState<string | null>(null);
  const alvo = { indicador: M.indicadores[meta.indicador], ciclo: rotuloDoCiclo(T.mes, ciclo), valor: num(meta.valor) };
  const enviar = async () => {
    setErro(null);
    const c = conferirRetirada(motivo);
    setProblema(c.ok ? undefined : c.problema);
    if (c.ok) setErro(await aoEnviar(c.motivo));
  };
  return (
    <Moldura
      T={T}
      titulo={preencher(M.retirar_meta, alvo)}
      explica={preencher(M.formulario.retirar_explica, alvo)}
      erro={erro}
      enviar={M.formulario.retirar}
      gravando={gravando}
      aoCancelar={aoCancelar}
      aoEnviar={enviar}
    >
      <CampoDoMotivo T={T} valor={motivo} problema={problema} aoMudar={setMotivo} />
    </Moldura>
  );
}
