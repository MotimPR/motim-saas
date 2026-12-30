import { useCallback, useId, useMemo, useState } from "react";

import { ddmmaaaa, doDicionario } from "../painel/numeros";
import { GRUPOS, type Achado, type Estudo, type FonteDaColeta, type ResultadoDaMarca, type Tarefa } from "./fonteColeta";
import { Acoes, Aviso, Cifra, DetalheQueLe, preencher, Tentar, useLeitura, usd } from "./pecas";
import { contar, faltouLer, inteiro, linkSeguro, porData } from "./regras";
import T from "./textos.json";

// O resultado do estudo concluído: a contagem por marca e a lista das matérias. O que é completo, quem decide é o banco (Felipe,
// 27/12/2026): só as notícias por nome e por variação. A busca geral e os porta-vozes aparecem ao lado, com até onde foram lidos.
// Marca incompleta fica sem número final, e falha aparece em qualquer grupo: ela nunca parece pouca cobertura.

const R = T.resultado;
const POR_VEZ = 200;

export function Resultado({ fonte, e }: { fonte: FonteDaColeta; e: Estudo }) {
  const [marcas, tentarMarcas] = useLeitura(useCallback(() => fonte.resultado(e.id), [fonte, e.id]));
  const [achados, tentarAchados] = useLeitura(useCallback(() => fonte.listarAchados(e.id), [fonte, e.id]));
  // Da marca escolhida ou, sem marca, do estudo. Sem a contagem por marca, vale a resposta do estudo.
  const aberta = (marca: number | null): boolean => faltouLer((marcas.tipo === "pronto" ? marcas.dado.find((m) => m.marca_ordem === marca) : undefined) ?? e);
  const problema = (tipo: "erro" | "nao_ligado", tentar: () => void) =>
    tipo === "erro" ? <Aviso tipo="falha" {...R.falha} alerta><Tentar aoTentar={tentar} /></Aviso> : <Aviso tipo="espera" {...R.nao_ligado} alerta />;
  return (
    <>
      <div className="coleta-cifras num">
        <Cifra valor={preencher("{n} de {total}", { n: inteiro(e.buscas - e.buscas_com_problema), total: inteiro(e.buscas) })} texto={R.lidas} menor />
        <Cifra valor={usd(e.gasto_usd)} texto={e.autorizado_usd === null ? R.custo_final : preencher(R.custo_final_de, { teto: usd(e.autorizado_usd) })} menor />
      </div>
      <section className="coleta-secao" aria-labelledby="coleta-marcas">
        <h2 id="coleta-marcas">{R.por_marca}</h2>
        {marcas.tipo === "pronto" ? <PorMarca marcas={marcas.dado} e={e} fonte={fonte} /> : marcas.tipo === "carregando" ? <p>{T.carregando}</p> : problema(marcas.tipo, tentarMarcas)}
      </section>
      <section className="coleta-secao" aria-labelledby="coleta-materias">
        <h2 id="coleta-materias">{T.materias.titulo}</h2>
        {achados.tipo === "pronto" ? <Materias achados={achados.dado} marcas={e.marcas} aberta={aberta} /> : achados.tipo === "carregando" ? <p>{T.carregando}</p> : problema(achados.tipo, tentarAchados)}
      </section>
    </>
  );
}

/** Até onde as buscas de um grupo foram lidas. Cortada: nas notícias por nome importa quantas foram; nos outros grupos, até que página. */
function comoLeu(m: ResultadoDaMarca, grupo: (typeof GRUPOS)[number]): string {
  const g = m[grupo];
  if (!g.buscas) return R.sem_busca;
  const quantas = (n: number, unidade: string[]) => (n ? contar(n, unidade) : "");
  return [
    g.lido_ate_o_fim ? R.ate_o_fim : "",
    grupo === "nome" || g.ate_a_pagina === null ? quantas(g.cortadas, R.cortadas) : preencher(R.ate_a_pagina, { n: inteiro(g.ate_a_pagina) }),
    quantas(g.com_falha, R.falharam),
    quantas(g.pendentes, R.pendentes),
    quantas(g.canceladas, R.canceladas),
  ]
    .filter(Boolean)
    .join(", ");
}

function PorMarca({ marcas, e, fonte }: { marcas: ResultadoDaMarca[]; e: Estudo; fonte: FonteDaColeta }) {
  const ler = useCallback(async () => (await fonte.listarTarefas(e.id)).filter((t) => t.problema), [fonte, e.id]);
  return (
    <>
      <p>{R.regra}</p>
      {marcas.some((m) => !m.completo && m.nome.buscas) ? <p>{R.aberto}</p> : null}
      {e.marcas_sem_busca_por_nome ? <p>{preencher(R.sem_nome, { n: contar(e.marcas_sem_busca_por_nome, R.marcas_sem_nome) })}</p> : null}
      {e.completo && e.buscas_com_falha ? <p>{preencher(R.falha_a_parte, { n: contar(e.buscas_com_falha, R.falharam) })}</p> : null}
      <table className="coleta-marcas">
        <thead>
          <tr>
            {R.colunas.map((c) => (
              <th key={c} scope="col">
                {c}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {marcas.map((m) => (
            <tr key={m.marca_ordem}>
              <td>
                <strong>{m.marca}</strong>
                <span className="pequeno">{m.marca_ordem === 0 ? R.principal : R.concorrente}</span>
              </td>
              <td className="num">
                <span className="nome-coluna">{R.colunas[1]}: </span>
                {m.materias === null ? (
                  <>
                    <span className="incompleto">{R.incompleto}</span>
                    <span className="pequeno">{m.materias_parciais ? preencher(R.achadas, { n: contar(m.materias_parciais, T.lista.materias_conta) }) : R.nada_ainda}</span>
                  </>
                ) : (
                  <>
                    <strong className="numero">{inteiro(m.materias)}</strong>
                    {m.materias === 0 ? <span className="pequeno">{m.materias_total || faltouLer(m) ? R.zero_por_nome : R.zero}</span> : null}
                  </>
                )}
                {m.geral.a_mais ? <span className="pequeno">{preencher(R.a_mais.geral, { n: inteiro(m.geral.a_mais) })}</span> : null}
                {m.porta_voz.a_mais ? <span className="pequeno">{preencher(R.a_mais.porta_voz, { n: inteiro(m.porta_voz.a_mais) })}</span> : null}
              </td>
              <td>
                {GRUPOS.filter((g) => g === "nome" || m[g].buscas).map((g) => (
                  <span key={g} className="coleta-grupo">
                    {R.grupos[g]}: {comoLeu(m, g)}
                  </span>
                ))}
                {m.sem_link ? <span className="pequeno">{contar(m.sem_link, R.sem_link)}</span> : null}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
      {e.buscas_com_problema ? (
        <DetalheQueLe titulo={R.ver_problemas} ler={ler} falha={R.falha.titulo}>
          {(tarefas) => <Problemas tarefas={tarefas} marcas={e.marcas} />}
        </DetalheQueLe>
      ) : null}
    </>
  );
}

function Problemas({ tarefas, marcas }: { tarefas: Tarefa[]; marcas: string[] }) {
  const periodo = (t: Tarefa) => [t.de, t.ate].map((d) => (d ? ddmmaaaa(d) : "?")).join(" a ");
  return (
    <div className="rolagem" tabIndex={0} role="region" aria-label={R.ver_problemas}>
      <table className="coleta-problemas">
        <thead>
          <tr>
            {R.colunas_problemas.map((c) => (
              <th key={c} scope="col">
                {c}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {tarefas.map((t) => (
            <tr key={t.id}>
              <td>{marcas[t.marca_ordem]}</td>
              <td>{t.termo}</td>
              <td>{R.grupos_curtos[t.grupo]}</td>
              <td className="num">{periodo(t)}</td>
              <td>{t.leitura === "cortada" ? R.desfechos.cortada : (doDicionario<string>(R.desfechos, t.desfecho ?? "") ?? R.incompleto)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function Materias({ achados, marcas, aberta }: { achados: Achado[]; marcas: string[]; aberta: (marca: number | null) => boolean }) {
  const M = T.materias;
  const [marca, setMarca] = useState("");
  const [semLink, setSemLink] = useState(false);
  const [quantas, setQuantas] = useState(POR_VEZ);
  const id = useId();
  const dentro = useMemo(() => achados.filter((a) => !a.fora_do_periodo).sort(porData), [achados]);
  const fora = useMemo(() => achados.filter((a) => a.fora_do_periodo).sort(porData), [achados]);
  const serve = (a: Achado) => (marca === "" || a.marcas.includes(Number(marca))) && (!semLink || !linkSeguro(a.url));
  const noPeriodo = dentro.filter(serve);
  const visiveis = [...noPeriodo, ...fora.filter(serve)];
  // Com busca que falhou ou não foi lida, nem a lista vazia nem a contagem são o número final: a tela não afirma que não há matéria.
  const incompleto = aberta(marca === "" ? null : Number(marca));
  if (!achados.length) return <p className="sem-dado">{incompleto ? M.nenhuma_incompleto : M.nenhuma}</p>;
  return (
    <>
      <div className="filtros-links" role="group" aria-label={M.filtros}>
        <span className="campo">
          <label htmlFor={`${id}-m`}>{M.marca}</label>
          <select id={`${id}-m`} value={marca} onChange={(ev) => setMarca(ev.target.value)}>
            <option value="">{M.todas}</option>
            {marcas.map((m, i) => (
              <option key={m} value={i}>
                {m}
              </option>
            ))}
          </select>
        </span>
        <span className="campo">
          <label htmlFor={`${id}-l`}>{M.link}</label>
          <select id={`${id}-l`} value={semLink ? "sem" : ""} onChange={(ev) => setSemLink(ev.target.value === "sem")}>
            <option value="">{M.com_e_sem}</option>
            <option value="sem">{M.so_sem}</option>
          </select>
        </span>
      </div>
      <p className="nota" role="status">
        {preencher(incompleto ? M.mostrando_incompleto : M.mostrando, { n: inteiro(noPeriodo.length), total: contar(dentro.length, T.lista.materias_conta) })}
        {fora.length ? ` ${preencher(M.fora, { n: contar(fora.length, T.lista.materias_conta) })}` : ""}
      </p>
      {visiveis.length ? (
        <ul className="materias">
          {visiveis.slice(0, quantas).map((a) => (
            <Materia key={a.id} a={a} marcas={marcas} />
          ))}
        </ul>
      ) : (
        <p className="sem-dado">{incompleto ? M.nenhuma_filtro_incompleto : M.nenhuma_filtro}</p>
      )}
      {visiveis.length > quantas ? (
        <Acoes>
          <button type="button" className="botao secundario" onClick={() => setQuantas((q) => q + POR_VEZ)}>
            {M.mais}
          </button>
        </Acoes>
      ) : null}
    </>
  );
}

function Materia({ a, marcas }: { a: Achado; marcas: string[] }) {
  const M = T.materias;
  const link = linkSeguro(a.url);
  const titulo = a.titulo?.trim() || M.sem_titulo;
  return (
    <li>
      <span className="num">
        {a.publicado_em ? ddmmaaaa(a.publicado_em) : M.sem_data}
        {!a.publicado_em && a.data_texto ? <span className="pequeno">“{a.data_texto}”</span> : null}
      </span>
      <div>
        <span className="titulo-materia">
          {link ? (
            <a href={link} target="_blank" rel="noopener noreferrer">
              {titulo}
            </a>
          ) : (
            titulo
          )}
        </span>
        <span className="pequeno">{a.veiculo?.trim() || M.sem_veiculo}</span>
      </div>
      <div>
        {a.marcas.map((i) => (
          <span key={i} className={i === 0 ? "etiqueta pr" : "etiqueta"}>
            {marcas[i]}
          </span>
        ))}
        {link ? null : <span className="falta">{M.completar}</span>}
        {a.fora_do_periodo ? <span className="falta">{M.fora_do_periodo}</span> : null}
      </div>
    </li>
  );
}
