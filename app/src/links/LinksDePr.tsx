import { useEffect, useId, useMemo, useState, type ReactNode } from "react";
import type { Cliente, Fonte, Materia } from "../fonte";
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
import { MesPronto, type CargaDaAudiencia, type CargaDoCadastro, type CargaDosTiers } from "./MesPronto";
import { Formulario } from "./Formulario";
import { CiclosEMetas } from "./CiclosEMetas";
import { hojeEmSaoPaulo } from "./lancamento";
import type { CargaDasMetas } from "./MetasDoMes";

// O módulo Links de PR (MOT-465; PRD do SaaS, seção 4, funcionalidades 2 a 5, para a persona Malu): escolher o cliente
// (clipping.listar_clientes), a lista das matérias dele (clipping.listar_materias) com o selo de link vivo da última
// checagem, filtros, busca e o resumo do topo, e lançar ou corrigir uma matéria pela tela (clipping.incluir_materia e
// clipping.corrigir_materia, MOT-481). Os clientes vêm do banco: nenhum nome de cliente neste repositório, que é público.

// O cliente que a tela abre quando ele está na lista: a própria MOTIM, a marca que já tinha matérias antes dos clientes.
// Sem ela na lista, o primeiro por nome.
export const MARCA_LINKS_DE_PR = "motim";

type Carga<T> = { tipo: "carregando" } | { tipo: "erro" } | { tipo: "pronto"; valor: T };
type Edicao = { tipo: "fechada" } | { tipo: "lancar" } | { tipo: "corrigir"; materia: Materia };

export function clienteInicial(clientes: Cliente[]): string | null {
  if (!clientes.length) return null;
  return clientes.some((c) => c.marca === MARCA_LINKS_DE_PR) ? MARCA_LINKS_DE_PR : clientes[0]!.marca;
}

export function LinksDePr({ fonte, textos = TEXTOS_PADRAO }: { fonte: Fonte; textos?: Textos }) {
  const T = textos;
  const [clientes, setClientes] = useState<Carga<Cliente[]>>({ tipo: "carregando" });
  const [marca, setMarca] = useState<string | null>(null);
  const [carga, setCarga] = useState<Carga<Materia[]>>({ tipo: "carregando" });
  const [audiencias, setAudiencias] = useState<CargaDaAudiencia>({ tipo: "carregando" });
  const [tiers, setTiers] = useState<CargaDosTiers>({ tipo: "carregando" });
  const [cadastro, setCadastro] = useState<CargaDoCadastro>({ tipo: "carregando" });
  const [versao, setVersao] = useState(0);
  // As metas têm a versão delas: gravar uma meta não relê as matérias, nem o contrário.
  const [metas, setMetas] = useState<CargaDasMetas>({ tipo: "carregando" });
  const [versaoDasMetas, setVersaoDasMetas] = useState(0);
  const [avisoDasMetas, setAvisoDasMetas] = useState<string | null>(null);
  const [gravandoMetas, setGravandoMetas] = useState(false);
  const [metasNaoRelidas, setMetasNaoRelidas] = useState(false);
  const [filtros, setFiltros] = useState<Filtros>(SEM_FILTRO);
  const [edicao, setEdicao] = useState<Edicao>({ tipo: "fechada" });
  const [aviso, setAviso] = useState<string | null>(null);
  // Enquanto grava, a troca de cliente fica travada: o resultado (aviso ou erro) é do cliente em que a pessoa gravou.
  const [gravando, setGravando] = useState(false);
  // A gravação deu certo, mas a releitura da lista falhou: a lista antiga fica, com o aviso de recarregar.
  const [releituraFalhou, setReleituraFalhou] = useState(false);
  const idCliente = useId();
  // As matérias de todos os clientes, para achar o veículo pelo domínio do link colado (MOT-482). Lidas quando o
  // formulário abre, de novo depois de cada gravação; se a leitura falhar, o formulário usa as do cliente escolhido.
  const [todas, setTodas] = useState<Materia[] | null>(null);

  useEffect(() => {
    let vivo = true;
    fonte.listarClientes().then(
      (lista) => {
        if (!vivo) return;
        setClientes({ tipo: "pronto", valor: lista });
        setMarca(clienteInicial(lista));
      },
      () => vivo && setClientes({ tipo: "erro" }),
    );
    return () => {
      vivo = false;
    };
  }, [fonte]);

  useEffect(() => {
    if (marca === null) return;
    let vivo = true;
    setCarga((atual) => (atual.tipo === "pronto" && versao > 0 ? atual : { tipo: "carregando" }));
    fonte.listarMaterias(marca).then(
      (materias) => {
        if (!vivo) return;
        setCarga({ tipo: "pronto", valor: materias });
        setReleituraFalhou(false);
      },
      () => {
        if (!vivo) return;
        // Depois de gravar (versao > 0), a lista antiga fica na tela: trocar tudo pelo erro some com o "Matéria lançada.".
        if (versao > 0) setReleituraFalhou(true);
        setCarga((atual) => (atual.tipo === "pronto" && versao > 0 ? atual : { tipo: "erro" }));
      },
    );
    return () => {
      vivo = false;
    };
  }, [fonte, marca, versao]);

  // As medições de audiência dos veículos do cliente (MOT-514), à parte: se falharem, só o indicador fica como não lido. De
  // novo depois de cada gravação, porque a matéria nova pode trazer um veículo já medido em outro cliente.
  useEffect(() => {
    if (marca === null) return;
    let vivo = true;
    setAudiencias((atual) => (atual.tipo === "pronto" && versao > 0 ? atual : { tipo: "carregando" }));
    fonte.listarAudiencias(marca).then(
      (valor) => vivo && setAudiencias({ tipo: "pronto", valor }),
      () => vivo && setAudiencias({ tipo: "erro" }),
    );
    return () => {
      vivo = false;
    };
  }, [fonte, marca, versao]);

  // O tier efetivo de cada matéria (MOT-519), pelas mesmas regras: falha não derruba a lista, e cada gravação relê. Até a
  // releitura chegar, "relendo" diz que a matéria nova sem tier ainda está carregando.
  useEffect(() => {
    if (marca === null) return;
    let vivo = true;
    setTiers((atual) => (atual.tipo === "pronto" && versao > 0 ? { ...atual, relendo: true } : { tipo: "carregando" }));
    fonte.listarTiers(marca).then(
      (valor) => vivo && setTiers({ tipo: "pronto", valor }),
      () => vivo && setTiers({ tipo: "erro" }),
    );
    return () => {
      vivo = false;
    };
  }, [fonte, marca, versao]);

  // As participações, os porta-vozes e as pautas do cliente (MOT-519), também à parte e relidas a cada gravação.
  useEffect(() => {
    if (marca === null) return;
    let vivo = true;
    setCadastro((atual) => (atual.tipo === "pronto" && versao > 0 ? atual : { tipo: "carregando" }));
    fonte.lerCadastro(marca).then(
      (valor) => vivo && setCadastro({ tipo: "pronto", valor }),
      () => vivo && setCadastro({ tipo: "erro" }),
    );
    return () => {
      vivo = false;
    };
  }, [fonte, marca, versao]);

  // Os ciclos e as metas do cliente (MOT-515). Falha na primeira leitura é erro; na releitura depois de gravar, os valores de
  // antes ficam, com o aviso de recarregar.
  useEffect(() => {
    if (marca === null) return;
    let vivo = true;
    setMetas((atual) => (atual.tipo === "pronto" && versaoDasMetas > 0 ? atual : { tipo: "carregando" }));
    fonte.lerMetas(marca).then(
      (valor) => {
        if (!vivo) return;
        setMetas({ tipo: "pronto", valor });
        setMetasNaoRelidas(false);
      },
      () => {
        if (!vivo) return;
        if (versaoDasMetas > 0) setMetasNaoRelidas(true);
        setMetas((atual) => (atual.tipo === "pronto" && versaoDasMetas > 0 ? atual : { tipo: "erro" }));
      },
    );
    return () => {
      vivo = false;
    };
  }, [fonte, marca, versaoDasMetas]);

  const lista = clientes.tipo === "pronto" ? clientes.valor : [];
  const marcas = lista.map((c) => c.marca).join("\n");
  const formularioAberto = edicao.tipo !== "fechada";

  useEffect(() => {
    setTodas(null);
  }, [versao]);

  useEffect(() => {
    if (!formularioAberto || !fonte.lerPaginaDaMateria || todas !== null || !marcas) return;
    let vivo = true;
    Promise.all(marcas.split("\n").map((m) => fonte.listarMaterias(m))).then(
      (porCliente) => vivo && setTodas(porCliente.flat()),
      () => {},
    );
    return () => {
      vivo = false;
    };
  }, [fonte, formularioAberto, todas, marcas]);
  const escolhido = lista.find((c) => c.marca === marca) ?? null;

  function trocarCliente(nova: string) {
    if (gravando || gravandoMetas) return;
    setMarca(nova);
    setVersaoDasMetas(0);
    setAvisoDasMetas(null);
    setMetasNaoRelidas(false);
    setVersao(0);
    setFiltros(SEM_FILTRO);
    setEdicao({ tipo: "fechada" });
    setAviso(null);
    setReleituraFalhou(false);
  }

  const cabecalho = (
    <div className="linha-modulo">
      <h1>{T.titulo}</h1>
      {lista.length ? (
        <span className="campo escolha-cliente">
          <label htmlFor={idCliente}>{T.cliente}</label>
          <select id={idCliente} value={marca ?? ""} disabled={gravando || gravandoMetas} onChange={(e) => trocarCliente(e.target.value)}>
            {lista.map((c) => (
              <option key={c.marca} value={c.marca}>
                {preencher(T.opcao_cliente, { nome: c.nome, n: c.materias.toLocaleString("pt-BR") })}
              </option>
            ))}
          </select>
        </span>
      ) : null}
    </div>
  );

  if (clientes.tipo === "carregando") return estado(cabecalho, T.carregando_clientes);
  if (clientes.tipo === "erro") return estado(cabecalho, T.erro_clientes, true);
  if (!escolhido) return vazio(cabecalho, T.sem_clientes);
  if (carga.tipo === "carregando") return estado(cabecalho, T.carregando);
  if (carga.tipo === "erro") return estado(cabecalho, T.erro, true);

  const materias = carga.valor;
  const gravou = (texto: string) => () => {
    setEdicao({ tipo: "fechada" });
    setAviso(texto);
    setVersao((v) => v + 1);
  };
  const painelDeEdicao =
    edicao.tipo === "fechada" ? (
      <div className="barra-lancar">
        <button type="button" className="botao" onClick={() => (setAviso(null), setEdicao({ tipo: "lancar" }))}>
          {T.lancar}
        </button>
        {aviso ? (
          <p className="aviso-gravado" role="status">
            {releituraFalhou ? `${aviso} ${T.releitura_falhou}` : aviso}
          </p>
        ) : null}
      </div>
    ) : (
      <Formulario
        key={edicao.tipo === "corrigir" ? `corrigir-${edicao.materia.id}` : "lancar"}
        T={T}
        cliente={escolhido.nome}
        original={edicao.tipo === "corrigir" ? edicao.materia : null}
        materias={materias}
        gravar={(dados) =>
          edicao.tipo === "corrigir" ? fonte.corrigirMateria(edicao.materia.id, dados) : fonte.incluirMateria(escolhido.marca, dados)
        }
        aoGravar={gravou(edicao.tipo === "corrigir" ? T.corrigida : T.gravada)}
        aoCancelar={() => setEdicao({ tipo: "fechada" })}
        aoMudarGravando={setGravando}
        lerPagina={fonte.lerPaginaDaMateria ? (url) => fonte.lerPaginaDaMateria!(url) : undefined}
        materiasDoVeiculo={todas ?? undefined}
      />
    );

  const hoje = hojeEmSaoPaulo();
  const mesPronto = <MesPronto materias={materias} audiencias={audiencias} tiers={tiers} cadastro={cadastro} metas={metas} textos={T} hoje={hoje} />;
  const ciclosEMetas = (
    <CiclosEMetas
      key={escolhido.marca}
      T={T}
      marca={escolhido.marca}
      cliente={escolhido.nome}
      metas={metas}
      hoje={hoje}
      fonte={fonte}
      aviso={avisoDasMetas && metasNaoRelidas ? `${avisoDasMetas} ${T.metas.releitura_falhou}` : avisoDasMetas}
      aoAvisar={setAvisoDasMetas}
      aoGravar={() => setVersaoDasMetas((v) => v + 1)}
      aoMudarGravando={setGravandoMetas}
    />
  );
  if (!materias.length) {
    return (
      <>
        {cabecalho}
        <div className="edicao-links">{painelDeEdicao}</div>
        <div className="vazio">
          <p>{T.sem_materias}</p>
        </div>
        {mesPronto}
        {ciclosEMetas}
      </>
    );
  }
  return (
    <>
      {cabecalho}
      <div className="edicao-links">{painelDeEdicao}</div>
      {mesPronto}
      {ciclosEMetas}
      <ListaDeMaterias
        T={T}
        materias={materias}
        filtros={filtros}
        aoMudar={setFiltros}
        aoCorrigir={(m) => gravando || (setAviso(null), setEdicao({ tipo: "corrigir", materia: m }), window.scrollTo?.({ top: 0 }))}
      />
    </>
  );
}

function estado(cabecalho: ReactNode, texto: string, alerta = false) {
  return (
    <>
      {cabecalho}
      <p className="painel-estado" role={alerta ? "alert" : undefined}>
        {texto}
      </p>
    </>
  );
}

function vazio(cabecalho: ReactNode, texto: string) {
  return (
    <>
      {cabecalho}
      <div className="vazio">
        <p>{texto}</p>
      </div>
    </>
  );
}

function ListaDeMaterias({
  T,
  materias,
  filtros,
  aoMudar,
  aoCorrigir,
}: {
  T: Textos;
  materias: Materia[];
  filtros: Filtros;
  aoMudar: (f: Filtros) => void;
  aoCorrigir: (m: Materia) => void;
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
                <LinhaDaMateria key={m.id} T={T} m={m} aoCorrigir={aoCorrigir} />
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

function LinhaDaMateria({ T, m, aoCorrigir }: { T: Textos; m: Materia; aoCorrigir: (m: Materia) => void }) {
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
      <td>
        <button
          type="button"
          className="botao secundario corrigir"
          aria-label={preencher(T.corrigir_rotulo, { titulo: texto })}
          onClick={() => aoCorrigir(m)}
        >
          {T.corrigir}
        </button>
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
