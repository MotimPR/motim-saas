import { useEffect, useId, useRef } from "react";
import { LinkInterno, Valor, type Ir } from "../eventos/pecas";
import { Rolagem } from "../painel/comum";
import { num, preencher } from "../painel/numeros";
import { enderecoDa, filtrar, NINGUEM, quemAtende, SEM_FILTRO, seloDoPerfil, temFiltro, type Conta, type Filtros } from "./regras";
import T from "./textos.json";

// Todas as contas, por nome: quem atende cada uma e se alguém já conferiu o perfil.
const L = T.lista;

export function ListaDeContas({ contas, filtros: f, setFiltros, ultima, ir }: {
  contas: Conta[];
  filtros: Filtros;
  setFiltros: (f: Filtros) => void;
  ultima: string | null;
  ir: Ir;
}) {
  const id = useId();
  const busca = useRef<HTMLInputElement>(null);
  useEffect(() => {
    if (ultima !== null) document.getElementById(`conta-${ultima}`)?.focus();
  }, []); // só na chegada
  if (!contas.length) return <p className="eventos-espera">{L.base_vazia}</p>;

  const achadas = filtrar(contas, f);
  const por = (parte: Partial<Filtros>) => setFiltros({ ...f, ...parte });
  return (
    <>
      <p className="eventos-cifras num">
        <span>{contas.length === 1 ? L.cifra_uma : preencher(L.cifra_contas, { n: num(contas.length) })}</span>
        <span>{preencher(L.cifra_rascunho, { n: num(contas.filter((c) => c.conferido_em === null).length) })}</span>
        <span>{preencher(L.cifra_sem_quem, { n: num(contas.filter((c) => c.quem_atende === null).length) })}</span>
      </p>
      <fieldset className="filtros-links">
        <legend>{L.legenda}</legend>
        <span className="campo busca">
          <label htmlFor={`${id}-busca`}>{L.busca}</label>
          <input ref={busca} id={`${id}-busca`} type="search" value={f.busca} onChange={(e) => por({ busca: e.target.value })} />
        </span>
        <span className="campo">
          <label htmlFor={`${id}-situacao`}>{L.situacao}</label>
          <select id={`${id}-situacao`} value={f.situacao} onChange={(e) => por({ situacao: e.target.value })}>
            {Object.entries(L.situacoes).map(([v, nome]) => (
              <option key={v} value={v}>
                {nome}
              </option>
            ))}
          </select>
        </span>
        <span className="campo">
          <label htmlFor={`${id}-quem`}>{L.quem}</label>
          <select id={`${id}-quem`} value={f.quem} onChange={(e) => por({ quem: e.target.value })}>
            <option value="">{L.todos}</option>
            <option value={NINGUEM}>{T.perfil.quem_atende_vazio}</option>
            {quemAtende(contas).map((nome) => (
              <option key={nome} value={nome}>
                {nome}
              </option>
            ))}
          </select>
        </span>
        {temFiltro(f) ? (
          <button type="button" className="botao secundario limpar" onClick={() => (setFiltros(SEM_FILTRO), busca.current?.focus())}>
            {L.limpar}
          </button>
        ) : null}
      </fieldset>
      <p className="eventos-mostrando num" role="status">
        {preencher(L.mostrando, { n: num(achadas.length), total: num(contas.length) })}
      </p>
      {!achadas.length ? (
        <p className="eventos-espera">{L.nenhuma}</p>
      ) : (
        <Rolagem rotulo={L.rotulo_tabela}>
          <table className="contas-tabela">
            <thead>
              <tr>
                {Object.entries(L.colunas).map(([k, nome]) => (
                  <th key={k} scope="col" className={`col-${k}`}>
                    {nome}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {achadas.map((c) => (
                <tr key={c.marca}>
                  <td className="col-conta">
                    <LinkInterno para={enderecoDa(c.marca)} id={`conta-${c.marca}`} ir={ir}>
                      {c.nome}
                    </LinkInterno>
                  </td>
                  <td>
                    <Valor v={c.setores?.join("; ")} />
                  </td>
                  <td>
                    <Valor v={c.cidades?.join("; ")} />
                  </td>
                  <td>
                    <Valor v={c.quem_atende} vazio={T.perfil.quem_atende_vazio} />
                  </td>
                  <td className="col-perfil">{c.conferido_em === null ? <span className="contas-rascunho">{L.rascunho}</span> : seloDoPerfil(c)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </Rolagem>
      )}
    </>
  );
}
