import { useEffect, useId, useMemo, useState, type ReactNode } from "react";
import type { Fonte, Materia } from "../fonte";
import { LinkSeguro } from "../painel/comum";
import { ddmmaaaa, doDicionario, preencher } from "../painel/numeros";
import { diaEmBrasilia } from "../painel/PresencaEmIa";
import {
  contarPor,
  contarSituacoes,
  filtrar,
  SEM_FILTRO,
  situacao,
  TEXTOS_PADRAO,
  temFiltro,
  tituloUtil,
  tom,
  type Filtros,
  type Situacao,
  type Textos,
} from "./materias";
import { tipoDeLink } from "./tiposDeLink";
import { MesPronto } from "./MesPronto";

// O módulo Links de PR (MOT-465; PRD do SaaS, seção 4, funcionalidades 3, 4 e 5, para a persona Malu): a lista das
// matérias da marca, lida só por clipping.listar_materias, com o selo de link vivo da última checagem, filtros, busca e
// o resumo do topo. Só lê: gravar pelo app é outro card.

// Nesta etapa o cadastro é só da MOTIM (decisão do Felipe, 17/12/2026; PRD, seção 8). O slug é o de clipping.materias.marca.
export const MARCA_LINKS_DE_PR = "motim";

type Carga = { tipo: "carregando" } | { tipo: "erro" } | { tipo: "pronto"; materias: Materia[] };

export function LinksDePr({ fonte, textos = TEXTOS_PADRAO }: { fonte: Fonte; textos?: Textos }) {
  const T = textos;
  const [carga, setCarga] = useState<Carga>({ tipo: "carregando" });
  const [filtros, setFiltros] = useState<Filtros>(SEM_FILTRO);

  useEffect(() => {
    let vivo = true;
    fonte.listarMaterias(MARCA_LINKS_DE_PR).then(
      (materias) => vivo && setCarga({ tipo: "pronto", materias }),
      () => vivo && setCarga({ tipo: "erro" }),
    );
    return () => {
      vivo = false;
    };
  }, [fonte]);

  const cabecalho = (
    <div className="linha-modulo">
      <h1>{T.titulo}</h1>
      <span className="dado">{T.marca}</span>
    </div>
  );

  if (carga.tipo === "carregando") {
    return (
      <>
        {cabecalho}
        <p className="painel-estado">{T.carregando}</p>
      </>
    );
  }
  if (carga.tipo === "erro") {
    return (
      <>
        {cabecalho}
        <p className="painel-estado" role="alert">
          {T.erro}
        </p>
      </>
    );
  }
  if (!carga.materias.length) {
    return (
      <>
        {cabecalho}
        <div className="vazio">
          <p>{T.sem_materias}</p>
        </div>
      </>
    );
  }
  return (
    <>
      {cabecalho}
      <MesPronto materias={carga.materias} textos={T.mes} tipos={T.tipos} />
      <ListaDeMaterias T={T} materias={carga.materias} filtros={filtros} aoMudar={setFiltros} />
    </>
  );
}

function ListaDeMaterias({
  T,
  materias,
  filtros,
  aoMudar,
}: {
  T: Textos;
  materias: Materia[];
  filtros: Filtros;
  aoMudar: (f: Filtros) => void;
}) {
  const visiveis = useMemo(() => filtrar(materias, filtros), [materias, filtros]);
  const veiculos = useMemo(() => contarPor(materias, (m) => m.veiculo), [materias]);
  const tipos = useMemo(() => contarPor(materias, (m) => m.tipo_conteudo), [materias]);
  const situacoes = useMemo(() => contarSituacoes(materias), [materias]);
  const mudar = (campo: keyof Filtros) => (valor: string) => aoMudar({ ...filtros, [campo]: valor });

  return (
    <div className="links">
      <Resumo T={T} visiveis={visiveis} total={materias.length} />
      <fieldset className="filtros-links">
        <legend>{T.filtros.rotulo}</legend>
        <Campo rotulo={T.filtros.busca} classe="busca">
          {(id) => <input id={id} type="search" value={filtros.busca} onChange={(e) => mudar("busca")(e.target.value)} />}
        </Campo>
        <Escolha
          rotulo={T.filtros.veiculo}
          todos={T.filtros.todos}
          valor={filtros.veiculo}
          aoMudar={mudar("veiculo")}
          opcoes={veiculos.map(([v, n]) => [v, preencher(T.filtros.opcao_contada, { nome: v, n: String(n) })])}
        />
        <Escolha
          rotulo={T.filtros.tipo}
          todos={T.filtros.todos}
          valor={filtros.tipo}
          aoMudar={mudar("tipo")}
          opcoes={tipos.map(([v, n]) => [
            v,
            preencher(T.filtros.opcao_contada, { nome: doDicionario(T.tipos, v) ?? v, n: String(n) }),
          ])}
        />
        <Escolha
          rotulo={T.filtros.situacao}
          todos={T.filtros.todas}
          valor={filtros.situacao}
          aoMudar={mudar("situacao")}
          opcoes={situacoes.map(([s, n]) => [s, preencher(T.filtros.opcao_contada, { nome: T.situacoes[s], n: String(n) })])}
        />
        <Campo rotulo={T.filtros.de}>
          {(id) => <input id={id} type="date" value={filtros.de} onChange={(e) => mudar("de")(e.target.value)} />}
        </Campo>
        <Campo rotulo={T.filtros.ate}>
          {(id) => <input id={id} type="date" value={filtros.ate} onChange={(e) => mudar("ate")(e.target.value)} />}
        </Campo>
        {temFiltro(filtros) ? (
          <button type="button" className="botao secundario limpar" onClick={() => aoMudar(SEM_FILTRO)}>
            {T.limpar}
          </button>
        ) : null}
      </fieldset>
      {visiveis.length ? (
        <div className="rolagem" tabIndex={0} role="group" aria-label={T.tabela}>
          <table className="tabela-links">
            <thead>
              <tr>
                {T.colunas.map((c) => (
                  <th key={c}>{c}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {visiveis.map((m) => (
                <LinhaDaMateria key={m.id} T={T} m={m} />
              ))}
            </tbody>
          </table>
        </div>
      ) : (
        <p className="sem-dado">{T.sem_resultado}</p>
      )}
    </div>
  );
}

function Resumo({ T, visiveis, total }: { T: Textos; visiveis: Materia[]; total: number }) {
  const n = visiveis.length;
  const cabeca =
    n === total
      ? n === 1
        ? T.resumo.total_um
        : preencher(T.resumo.total, { n: n.toLocaleString("pt-BR") })
      : preencher(T.resumo.de_total, { n: n.toLocaleString("pt-BR"), total: total.toLocaleString("pt-BR") });
  return (
    <p className="resumo-links" role="status" aria-label={T.resumo.rotulo}>
      <strong>{cabeca}</strong>
      {contarSituacoes(visiveis).map(([s, k]) => (
        <span key={s} className="resumo-situacao">
          <Ponto s={s} />
          {preencher(T.resumo.situacao, { n: k.toLocaleString("pt-BR"), situacao: T.situacoes[s] })}
        </span>
      ))}
    </p>
  );
}

function Ponto({ s }: { s: Situacao }) {
  return <i className={"ponto-situacao " + tom(s)} aria-hidden="true" />;
}

function LinhaDaMateria({ T, m }: { T: Textos; m: Materia }) {
  const data = ddmmaaaa(m.publicado_em.slice(0, 10));
  const titulo = tituloUtil(m.titulo);
  const texto = titulo ?? preencher(T.sem_titulo, { veiculo: m.veiculo, data });
  return (
    <tr>
      <td className="materia">
        <LinkSeguro url={m.url_original} texto={texto} />
        <MarcaDoLink T={T} url={m.url_original} />
      </td>
      <td>{m.veiculo}</td>
      <td className="num">{data}</td>
      <td>{doDicionario(T.tipos, m.tipo_conteudo) ?? m.tipo_conteudo}</td>
      <td>
        <Selo T={T} m={m} />
      </td>
    </tr>
  );
}

// A marca do link que não é a matéria no veículo (MOT-483): Drive, encurtador ou post de rede social. Matéria não leva
// marca nenhuma.
function MarcaDoLink({ T, url }: { T: Textos; url: string }) {
  const tipo = tipoDeLink(url);
  if (tipo === "materia") return null;
  return (
    <span className="pequeno marca-tipo-de-link" data-tipo-de-link={tipo} title={T.explica_tipo_de_link[tipo]}>
      {T.tipos_de_link[tipo]}
    </span>
  );
}

export function Selo({ T, m }: { T: Textos; m: Materia }) {
  const s = situacao(m);
  // A dica explica a situação; no redirecionado, traz o endereço final.
  const dica = [T.explica_situacao[s], s === "redirecionada" && m.url_final ? preencher(T.url_final, { url: m.url_final }) : ""]
    .filter(Boolean)
    .join("\n");
  return (
    <span className="selo-link-celula">
      <span className={"selo-link " + tom(s)} data-situacao={s} title={dica}>
        <Ponto s={s} />
        {T.situacoes[s]}
      </span>
      {m.checada_em ? (
        <span className="pequeno">{preencher(T.checada_em, { data: ddmmaaaa(diaEmBrasilia(m.checada_em)) })}</span>
      ) : null}
    </span>
  );
}

function Campo({ rotulo, classe, children }: { rotulo: string; classe?: string; children: (id: string) => ReactNode }) {
  const id = useId();
  return (
    <span className={"campo" + (classe ? " " + classe : "")}>
      <label htmlFor={id}>{rotulo}</label>
      {children(id)}
    </span>
  );
}

function Escolha({
  rotulo,
  todos,
  valor,
  opcoes,
  aoMudar,
}: {
  rotulo: string;
  todos: string;
  valor: string;
  opcoes: Array<[string, string]>;
  aoMudar: (v: string) => void;
}) {
  return (
    <Campo rotulo={rotulo}>
      {(id) => (
        <select id={id} value={valor} onChange={(e) => aoMudar(e.target.value)}>
          <option value="">{todos}</option>
          {opcoes.map(([v, t]) => (
            <option key={v} value={v}>
              {t}
            </option>
          ))}
        </select>
      )}
    </Campo>
  );
}
