import { memo, useCallback, useEffect, useId, useMemo, useRef, useState } from "react";
import { Rolagem } from "../painel/comum";
import { ddmmaaaa, num, preencher } from "../painel/numeros";
import {
  erroDeGravacao, filtrar, grupoDe, intervaloInvertido, nomeDaPorta, nomeDaSituacao, nomeDoGrupo, ondeE, opcoes, preparar, quandoE, SEM_FILTRO,
  temFiltro, TETO_DE_ACOMPANHADOS, type Evento, type Filtros, type Item, type Quando,
} from "./regras";
import { LinkInterno, Valor, type Ir } from "./pecas";
import T from "./textos.json";

// A agenda: os eventos em ordem de data, separados por mês, com os filtros. Só as primeiras linhas entram na página: a base tem perto
// de 1.850 eventos, e montar todas a cada tecla travaria a busca.
export const POR_VEZ = 100;
const A = T.agenda;
const F = T.filtros;

export function Agenda({ eventos, hoje, filtros: f, setFiltros, quantos, setQuantos, ultimo, acompanhar, ir }: {
  eventos: Evento[];
  hoje: string;
  filtros: Filtros;
  setFiltros: (f: Filtros) => void;
  quantos: number;
  setQuantos: (n: number) => void;
  ultimo: number | null;
  acompanhar: (id: number, sim: boolean) => Promise<void>;
  ir: Ir;
}) {
  const itens = useMemo(() => preparar(eventos), [eventos]);
  const achados = useMemo(() => filtrar(itens, f, hoje), [itens, f, hoje]);
  const grupos = useMemo(() => {
    const n = new Map<string, number>();
    for (const i of achados) n.set(grupoDe(i), (n.get(grupoDe(i)) ?? 0) + 1);
    return n;
  }, [achados]);
  const emCurso = useRef(new Set<number>()); // dois cliques no mesmo evento gravam uma vez; em eventos diferentes, cada um grava o seu
  const [gravando, setGravando] = useState<ReadonlySet<number>>(new Set());
  const [erro, setErro] = useState("");

  useEffect(() => {
    if (ultimo !== null) document.getElementById(`evento-${ultimo}`)?.focus();
  }, []); // só na chegada: marcar um evento não pode puxar o foco

  const marcar = useCallback(
    async (e: Evento) => {
      if (emCurso.current.has(e.id)) return;
      emCurso.current.add(e.id);
      setErro("");
      setGravando(new Set(emCurso.current));
      try {
        await acompanhar(e.id, !e.acompanhado);
      } catch (falha) {
        setErro(`${e.nome}: ${erroDeGravacao(falha).frase}`);
      } finally {
        emCurso.current.delete(e.id);
        setGravando(new Set(emCurso.current));
      }
    },
    [acompanhar],
  );

  const acompanhados = eventos.filter((e) => e.acompanhado).length;
  const semData = f.quando === "entre" ? filtrar(itens, { ...f, quando: "sem_dia" }, hoje).filter((i) => i.ate === null).length : 0;
  const teto = String(TETO_DE_ACOMPANHADOS);
  const visiveis = achados.slice(0, quantos);
  return (
    <>
      <div className="eventos-topo">
        <p className="eventos-cifras num">
          <span>{preencher(A.cifra_eventos, { n: num(eventos.length) })}</span>
          <span>{preencher(A.cifra_porta, { n: num(eventos.filter((e) => e.porta).length) })}</span>
          <span>{preencher(A.cifra_acompanhados, { n: num(acompanhados), teto })}</span>
        </p>
        <p className="eventos-acoes">
          <button type="button" className="botao" onClick={() => ir("/porta-vozes/novo")}>
            {A.incluir}
          </button>
          <LinkInterno para="/porta-vozes/excluidos" ir={ir}>
            {A.excluidos}
          </LinkInterno>
        </p>
      </div>
      {!eventos.length ? (
        <p className="eventos-espera">{A.base_vazia}</p>
      ) : (
        <>
          <BarraDeFiltros itens={itens} f={f} hoje={hoje} mudar={setFiltros} />
          <p className="eventos-mostrando num" role="status">
            {preencher(achados.length === 1 ? A.mostrando_um : A.mostrando, { n: num(achados.length), total: num(eventos.length) })}
            {semData ? ` ${preencher(A.sem_data_fora, { n: num(semData) })}` : ""}
          </p>
          <p className="pequeno">{preencher(A.ajuda_acompanhar, { teto })}</p>
          {erro ? (
            <p className="erro-formulario" role="alert">
              {erro}
            </p>
          ) : null}
          {!achados.length ? (
            <p className="eventos-espera">{intervaloInvertido(f) ? A.intervalo : A.nenhum}</p>
          ) : (
            <Rolagem rotulo={A.rotulo_tabela}>
              <table className="eventos-tabela">
                <thead>
                  <tr>
                    {Object.entries(A.colunas).map(([k, nome]) => (
                      <th key={k} scope="col" className={`col-${k}`}>
                        {nome}
                      </th>
                    ))}
                  </tr>
                </thead>
                {porGrupo(visiveis).map(([g, doGrupo]) => (
                  <tbody key={g}>
                    <tr className="grupo">
                      <th scope="rowgroup" colSpan={7}>
                        <span className="num">{preencher(A.do_grupo, { grupo: nomeDoGrupo(g), n: num(grupos.get(g)) })}</span>
                      </th>
                    </tr>
                    {doGrupo.map((i) => (
                      <Linha key={i.e.id} e={i.e} gravando={gravando.has(i.e.id)} marcar={marcar} ir={ir} />
                    ))}
                  </tbody>
                ))}
              </table>
            </Rolagem>
          )}
          {achados.length > quantos ? (
            <button type="button" className="botao secundario eventos-mais" onClick={() => setQuantos(quantos + POR_VEZ)}>
              {preencher(A.mostrar_mais, { n: String(Math.min(POR_VEZ, achados.length - quantos)) })}
            </button>
          ) : null}
        </>
      )}
    </>
  );
}

/** As linhas à vista, já em ordem, juntas por mês. */
function porGrupo(itens: Item[]): Array<[string, Item[]]> {
  const saida: Array<[string, Item[]]> = [];
  for (const i of itens) {
    const g = grupoDe(i);
    const atual = saida[saida.length - 1];
    if (atual && atual[0] === g) atual[1].push(i);
    else saida.push([g, [i]]);
  }
  return saida;
}

/** Só se redesenha quando o evento dela muda: com a lista inteira aberta são mais de mil. */
const Linha = memo(function Linha({ e, gravando, marcar, ir }: { e: Evento; gravando: boolean; marcar: (e: Evento) => Promise<void>; ir: Ir }) {
  const rotulo = e.acompanhado ? A.acompanhando : A.acompanhar;
  return (
    <tr>
      <td className="col-data num">
        <Valor v={quandoE(e)} vazio={T.vazia} />
      </td>
      <td className="col-evento">
        <LinkInterno para={`/porta-vozes/${e.id}`} id={`evento-${e.id}`} ir={ir}>
          {e.nome}
        </LinkInterno>
        {e.perfil === "academico" ? <span className="selo">{A.academico}</span> : null}
        {e.organizador ? <span className="pequeno">{e.organizador}</span> : null}
      </td>
      <td className="col-onde">
        <Valor v={ondeE(e)} />
      </td>
      <td className="col-segmento">
        <Valor v={e.segmento} />
      </td>
      <td className="col-porta">
        <Valor v={e.porta && nomeDaPorta(e.porta)} vazio={T.vazia} />
        {e.porta_situacao ? <span className="pequeno">{nomeDaSituacao(e.porta_situacao)}</span> : null}
      </td>
      <td className="col-prazo num">
        <Valor v={e.prazo && ddmmaaaa(e.prazo)} />
      </td>
      <td className="col-acompanhar">
        <button type="button" aria-pressed={e.acompanhado} aria-label={`${rotulo}: ${e.nome}`} aria-busy={gravando} onClick={() => void marcar(e)}>
          {rotulo}
        </button>
      </td>
    </tr>
  );
});

function BarraDeFiltros({ itens, f, hoje, mudar }: { itens: Item[]; f: Filtros; hoje: string; mudar: (f: Filtros) => void }) {
  const id = useId();
  const busca = useRef<HTMLInputElement>(null);
  const por = (parte: Partial<Filtros>) => mudar({ ...f, ...parte });
  const lista = (campo: "cidade" | "segmento" | "porta", todos: string) => (
    <span className="campo">
      <label htmlFor={`${id}-${campo}`}>{F[campo]}</label>
      <select id={`${id}-${campo}`} value={f[campo]} onChange={(e) => por({ [campo]: e.target.value })}>
        <option value="">{todos}</option>
        {opcoes(itens, f, hoje, campo).map((o) => (
          <option key={o.valor} value={o.valor}>
            {preencher(F.opcao, { nome: o.nome, n: num(o.n) })}
          </option>
        ))}
      </select>
    </span>
  );
  return (
    <fieldset className="filtros-links">
      <legend>{F.legenda}</legend>
      <span className="campo busca">
        <label htmlFor={`${id}-busca`}>{F.busca}</label>
        <input ref={busca} id={`${id}-busca`} type="search" value={f.busca} onChange={(e) => por({ busca: e.target.value })} />
      </span>
      <span className="campo">
        <label htmlFor={`${id}-quando`}>{F.quando}</label>
        <select id={`${id}-quando`} value={f.quando} onChange={(e) => por({ quando: e.target.value as Quando, de: "", ate: "" })}>
          {Object.entries(F.quando_opcoes).map(([v, nome]) => (
            <option key={v} value={v}>
              {nome}
            </option>
          ))}
        </select>
      </span>
      {f.quando === "entre"
        ? (["de", "ate"] as const).map((k) => (
            <span key={k} className="campo">
              <label htmlFor={`${id}-${k}`}>{F[k]}</label>
              <input id={`${id}-${k}`} type="date" value={f[k]} onChange={(e) => por({ [k]: e.target.value })} />
            </span>
          ))
        : null}
      {lista("cidade", F.todas)}
      {lista("segmento", F.todos)}
      {lista("porta", F.todas)}
      <label className="eventos-caixa">
        <input type="checkbox" checked={f.acompanhados} onChange={(e) => por({ acompanhados: e.target.checked })} />
        {F.acompanhados}
      </label>
      {temFiltro(f) ? (
        <button type="button" className="botao secundario limpar" onClick={() => (mudar(SEM_FILTRO), busca.current?.focus())}>
          {F.limpar}
        </button>
      ) : null}
    </fieldset>
  );
}
