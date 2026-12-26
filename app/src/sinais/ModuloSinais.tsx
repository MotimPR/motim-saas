import { useEffect, useId, useMemo, useRef, useState, type ReactNode } from "react";
import { ErroDeLeitura, type Fonte } from "../fonte";
import { Rolagem, Tabela } from "../painel/comum";
import { ddmmaaaa, preencher } from "../painel/numeros";
import {
  avisoDosOutros,
  detalheDoSinal,
  diasAteVencer,
  distinguir,
  filtrar,
  lerSinaisDoDia,
  linkDoPerfil,
  linkHttps,
  nomeDaEmpresa,
  nomeDoGrupo,
  nomeDoSinal,
  opcoes,
  quando,
  resumir,
  SEM_FILTRO,
  sinaisDoTipo,
  temFiltro,
  temPrecisaoDeMes,
  TEXTOS_PADRAO,
  textoDoVencimento,
  venceLogo,
  type Distincao,
  type EmpresaMonitorada,
  type Filtros,
  type PessoaDoSinal,
  type Sinal,
  type SinaisDoDia,
  type Textos,
} from "./sinais";
import "./sinais.css";

// O módulo Sinais (MOT-558; decisões do Felipe em 24/12/2026): todas as empresas monitoradas, as com sinal válido no
// topo, com o último sinal de cada uma. O aviso dos outros sinais é o botão que abre todos, com data e prova (MOT-578;
// decisão de 25/12/2026). Só ver e filtrar. Lê só por cockpit.ler_sinais (migração saas_sinais_1, MOT-556), que já tira
// quem está bloqueado pela LGPD ou respondeu "não quero". Os filtros, a busca e o que está aberto ficam só na memória da
// página: nada vai para o endereço, o console nem o armazenamento do navegador.

type Carga =
  | { tipo: "carregando" }
  | { tipo: "erro" }
  | { tipo: "nao_liberado" }
  | { tipo: "formato_invalido" }
  | { tipo: "sem_resposta" }
  | { tipo: "pronto"; sinais: SinaisDoDia };

const numero = (n: number) => n.toLocaleString("pt-BR");

export function Sinais({ fonte, textos: T = TEXTOS_PADRAO }: { fonte: Fonte; textos?: Textos }) {
  const [carga, setCarga] = useState<Carga>({ tipo: "carregando" });

  useEffect(() => {
    let vivo = true;
    fonte.lerSinais().then(
      (bruto) => {
        if (!vivo) return;
        if (bruto === null) return setCarga({ tipo: "sem_resposta" });
        try {
          setCarga({ tipo: "pronto", sinais: lerSinaisDoDia(bruto) });
        } catch {
          setCarga({ tipo: "formato_invalido" });
        }
      },
      (e: unknown) => {
        if (!vivo) return;
        // Função ainda não criada ou esquema fora da API: o app foi ao ar antes da migração saas_sinais_1.
        const codigo = e instanceof ErroDeLeitura ? e.codigo : undefined;
        setCarga({ tipo: codigo === "PGRST106" || codigo === "PGRST202" ? "nao_liberado" : "erro" });
      },
    );
    return () => {
      vivo = false;
    };
  }, [fonte]);

  const pronto = carga.tipo === "pronto" ? carga.sinais : null;
  return (
    <>
      <div className="linha-modulo">
        <h1>{T.titulo}</h1>
        {pronto ? <p className="dado">{preencher(T.validos_em, { dia: ddmmaaaa(pronto.dia) })}</p> : null}
      </div>
      {carga.tipo !== "pronto" ? (
        // A key troca o elemento quando a leitura termina: o leitor de tela anuncia o alerta que entra na página.
        <p key={carga.tipo} className="painel-estado" role={carga.tipo === "carregando" ? undefined : "alert"}>
          {T[carga.tipo]}
        </p>
      ) : carga.sinais.empresas.length ? (
        <Lista T={T} d={carga.sinais} />
      ) : (
        <p className="painel-estado">{T.sem_empresas}</p>
      )}
    </>
  );
}

function Lista({ T, d }: { T: Textos; d: SinaisDoDia }) {
  const [filtros, setFiltros] = useState<Filtros>(SEM_FILTRO);
  const busca = useRef<HTMLInputElement>(null);
  const resumo = useMemo(() => resumir(d), [d]);
  const grupos = useMemo(() => opcoes(d.empresas.map((e) => new Set([nomeDoGrupo(T, e.grupo)]))), [T, d]);
  const tipos = useMemo(() => opcoes(d.empresas.map((e) => new Set(e.sinais.map((s) => nomeDoSinal(T, s.codigo))))), [T, d]);
  const visiveis = useMemo(() => filtrar(T, d.empresas, filtros), [T, d, filtros]);
  const distincoes = useMemo(() => distinguir(T, d.empresas), [T, d]);
  // A posição na lista inteira é a chave da linha: com a posição na filtrada, a linha aberta passaria para outra empresa.
  const posicao = useMemo(() => new Map(d.empresas.map((e, i) => [e, i])), [d]);
  const total = resumo.monitoradas;
  const mudar = (parte: Partial<Filtros>) => setFiltros((f) => ({ ...f, ...parte }));
  const limpar = () => {
    setFiltros(SEM_FILTRO);
    busca.current?.focus(); // o botão some: sem isto, quem usa o teclado perde o lugar na página
  };
  const contada = ([nome, n]: [string, number]): [string, string] => [nome, preencher(T.filtros.opcao, { nome, n: numero(n) })];

  return (
    <div className="sinais">
      <p className="cifras">
        <Cifra n={total} texto={total === 1 ? T.resumo.monitorada : T.resumo.monitoradas} />
        <Cifra n={resumo.comSinal} texto={T.resumo.com_sinal} />
        <Cifra n={resumo.vencem} texto={resumo.vencem === 1 ? T.resumo.vence : T.resumo.vencem} />
      </p>
      <fieldset className="filtros-links">
        <legend>{T.filtros.rotulo}</legend>
        <Campo rotulo={T.filtros.busca} classe="busca">
          {/* Sem autocompletar nem corretor: o navegador não guarda nem manda para fora o que foi digitado. */}
          {(id) => (
            <input
              ref={busca}
              id={id}
              type="search"
              autoComplete="off"
              spellCheck={false}
              value={filtros.busca}
              onChange={(e) => mudar({ busca: e.target.value })}
            />
          )}
        </Campo>
        <Escolha
          rotulo={T.filtros.grupo}
          todos={T.filtros.todos}
          valor={filtros.grupo}
          aoMudar={(grupo) => mudar({ grupo })}
          opcoes={grupos.map(contada)}
        />
        <Escolha
          rotulo={T.filtros.tipo}
          todos={T.filtros.todos}
          valor={filtros.tipo}
          aoMudar={(tipo) => mudar({ tipo })}
          opcoes={tipos.map(contada)}
        />
        <Escolha
          rotulo={T.filtros.sinal}
          todos={T.filtros.todas}
          valor={filtros.sinal}
          aoMudar={(sinal) => mudar({ sinal: sinal as Filtros["sinal"] })}
          opcoes={[
            ["com", preencher(T.filtros.com, { n: numero(resumo.comSinal) })],
            ["sem", preencher(T.filtros.sem, { n: numero(total - resumo.comSinal) })],
          ]}
        />
        {temFiltro(filtros) ? (
          <button type="button" className="botao secundario limpar" onClick={limpar}>
            {T.filtros.limpar}
          </button>
        ) : null}
      </fieldset>
      <p className="mostrando-sinais" role="status">
        {visiveis.length !== total
          ? preencher(T.mostrando, { n: numero(visiveis.length), total: numero(total) })
          : total === 1
            ? T.mostrando_unica
            : preencher(T.mostrando_todas, { total: numero(total) })}
      </p>
      {visiveis.length ? (
        <Rolagem rotulo={T.lista}>
          <Tabela cabecas={T.colunas} classe="tabela-sinais">
            {visiveis.map((e) => (
              <LinhaDaEmpresa key={posicao.get(e)} T={T} dia={d.dia} e={e} tipo={filtros.tipo} distincao={distincoes.get(e) ?? []} />
            ))}
          </Tabela>
        </Rolagem>
      ) : (
        <p className="sem-dado">{T.sem_resultado}</p>
      )}
    </div>
  );
}

function LinhaDaEmpresa({ T, dia, e, tipo, distincao }: { T: Textos; dia: string; e: EmpresaMonitorada; tipo: string; distincao: Distincao[] }) {
  const [aberta, setAberta] = useState(false);
  // Com o filtro de tipo, a linha mostra o último sinal daquele tipo.
  const s = sinaisDoTipo(T, e, tipo)[0];
  const outros = e.sinais.filter((x) => x !== s);
  const abaixo = aberta ? outros : [];
  const nome = nomeDaEmpresa(T, e);
  const empresa = (
    <td className="empresa" rowSpan={1 + abaixo.length}>
      <strong>{nome}</strong>
      {distincao.map((x, i) => (
        <span key={i} className={"distincao" + (x.falta ? " sem-dado-celula" : "")}>
          {x.texto}
        </span>
      ))}
      <span className="pequeno">{nomeDoGrupo(T, e.grupo)}</span>
    </td>
  );
  if (!s) {
    return (
      <tr>
        {empresa}
        <td colSpan={T.colunas.length - 1} className="sem-dado-celula">
          {T.sem_sinal}
        </td>
      </tr>
    );
  }
  const quem = [nome, ...distincao.map((x) => x.texto)].join(", ");
  const aviso = avisoDosOutros(T, dia, outros);
  const total = e.sinais.length;
  return (
    <>
      <tr>
        {empresa}
        <CelulasDoSinal T={T} dia={dia} s={s} quem={quem} i={1} total={total}>
          {aviso ? (
            <button
              type="button"
              className={"abre-sinais" + (aviso.venceLogo ? " vence-logo" : "")}
              aria-expanded={aberta}
              aria-label={preencher(T.abrir_outros, { aviso: aviso.texto, empresa: quem })}
              onClick={() => setAberta(!aberta)}
            >
              {aviso.texto}
            </button>
          ) : null}
        </CelulasDoSinal>
      </tr>
      {abaixo.map((x, k) => (
        <tr key={k}>
          <CelulasDoSinal T={T} dia={dia} s={x} quem={quem} i={k + 2} total={total} />
        </tr>
      ))}
    </>
  );
}

// Um sinal, da segunda coluna em diante: o da linha e, com ela aberta, cada um dos outros, do mais novo para o mais antigo.
function CelulasDoSinal({
  T,
  dia,
  s,
  quem,
  i,
  total,
  children,
}: {
  T: Textos;
  dia: string;
  s: Sinal;
  quem: string;
  i: number;
  total: number;
  children?: ReactNode;
}) {
  const sinal = nomeDoSinal(T, s.codigo);
  const detalhe = detalheDoSinal(T, s);
  return (
    <>
      <td>
        {sinal}
        {detalhe ? <span className="pequeno">{detalhe}</span> : null}
        {children}
      </td>
      <td>{s.pessoa ? <Pessoa T={T} p={s.pessoa} /> : <span className="sem-dado-celula">{T.sinal_da_empresa}</span>}</td>
      <td className="num">
        {quando(T, s)}
        {temPrecisaoDeMes(s) ? <span className="pequeno">{T.inicio_no_cargo}</span> : null}
      </td>
      <td className="num">
        {ddmmaaaa(s.valido_ate)}
        {venceLogo(dia, s) ? <span className="pequeno vence-logo">{textoDoVencimento(T, diasAteVencer(dia, s))}</span> : null}
      </td>
      <td>
        <LinkExterno
          T={T}
          url={s.evidencia}
          abrir={linkHttps}
          texto={T.ver_prova}
          // Com mais de um sinal, a posição separa os links: duas vagas da mesma empresa teriam o mesmo nome.
          rotulo={preencher(total > 1 ? T.ver_prova_de_varios : T.ver_prova_de, { sinal, empresa: quem, i: String(i), n: String(total) })}
          falta={T.falta_prova}
        />
      </td>
    </>
  );
}

function Pessoa({ T, p }: { T: Textos; p: PessoaDoSinal }) {
  const nome = p.nome?.trim();
  const cargo = p.cargo?.trim();
  return (
    <>
      <span className={nome ? undefined : "sem-dado-celula"}>{nome || T.falta_nome}</span>
      <span className="pequeno">{cargo || T.falta_cargo}</span>
      <LinkExterno
        T={T}
        url={p.linkedin}
        abrir={linkDoPerfil}
        texto={T.linkedin}
        rotulo={nome ? preencher(T.linkedin_de, { nome }) : T.linkedin_sem_nome}
        falta={T.falta_linkedin}
      />
    </>
  );
}

// O endereço do banco só vira link se a tela sabe abrir com segurança; abre em aba nova, sem passar a origem.
function LinkExterno({
  T,
  url,
  abrir,
  texto,
  rotulo,
  falta,
}: {
  T: Textos;
  url: string | null;
  abrir: (url: string) => string | null;
  texto: string;
  rotulo: string;
  falta: string;
}) {
  if (!url?.trim()) return <span className="pequeno">{falta}</span>;
  const href = abrir(url);
  if (!href) return <span className="pequeno">{T.link_recusado}</span>;
  return (
    <a className="link-sinal" href={href} target="_blank" rel="noopener noreferrer" aria-label={rotulo}>
      {texto}
    </a>
  );
}

function Cifra({ n, texto }: { n: number; texto: string }) {
  return (
    <span className="cifra">
      <strong className="num">{numero(n)}</strong> {texto}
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
  aoMudar,
  opcoes,
}: {
  rotulo: string;
  todos: string;
  valor: string;
  aoMudar: (v: string) => void;
  opcoes: Array<[string, string]>;
}) {
  return (
    <Campo rotulo={rotulo}>
      {(id) => (
        <select id={id} value={valor} onChange={(e) => aoMudar(e.target.value)}>
          <option value="">{todos}</option>
          {opcoes.map(([v, texto]) => (
            <option key={v} value={v}>
              {texto}
            </option>
          ))}
        </select>
      )}
    </Campo>
  );
}
