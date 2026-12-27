import { useCallback, useId, useMemo, useState } from "react";

import { ddmmaaaa, doDicionario } from "../painel/numeros";
import type { Achado, Estudo, FonteDaColeta, ResultadoDaMarca, Tarefa } from "./fonteColeta";
import { Acoes, Aviso, Cifra, DetalheQueLe, preencher, Tentar, useLeitura, usd } from "./pecas";
import { contar, inteiro, linkSeguro, porData } from "./regras";
import T from "./textos.json";

// O resultado do estudo concluído: a contagem por marca e a lista das matérias. Marca com busca que não foi lida fica sem
// número final, com o que já foi achado ao lado: uma falha nunca parece pouca cobertura.

const R = T.resultado;
const POR_VEZ = 200;

export function Resultado({ fonte, e }: { fonte: FonteDaColeta; e: Estudo }) {
  const [marcas, tentarMarcas] = useLeitura(useCallback(() => fonte.resultado(e.id), [fonte, e.id]));
  const [achados, tentarAchados] = useLeitura(useCallback(() => fonte.listarAchados(e.id), [fonte, e.id]));
  // Faltou ler alguma busca da marca escolhida (ou, sem marca, do estudo)? Sem a contagem por marca, vale a resposta do estudo.
  const faltouLer = (marca: number | null): boolean => {
    const linha = marcas.tipo === "pronto" ? marcas.dado.find((m) => m.marca_ordem === marca) : undefined;
    return (linha ?? e).materias === null;
  };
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
        {achados.tipo === "pronto" ? <Materias achados={achados.dado} marcas={e.marcas} faltouLer={faltouLer} /> : achados.tipo === "carregando" ? <p>{T.carregando}</p> : problema(achados.tipo, tentarAchados)}
      </section>
    </>
  );
}

const oQueFaltou = (m: ResultadoDaMarca): string =>
  (
    [
      [m.falhas, R.falharam],
      [m.recusadas, R.recusadas],
      [m.suspeitas, R.suspeitas],
      [m.cortadas, R.cortadas],
      [m.pendentes, R.pendentes],
    ] as Array<[number, string[]]>
  )
    .filter(([n]) => n > 0)
    .map(([n, unidade]) => contar(n, unidade))
    .join(", ");

function PorMarca({ marcas, e, fonte }: { marcas: ResultadoDaMarca[]; e: Estudo; fonte: FonteDaColeta }) {
  const aberto = marcas.some((m) => m.materias === null);
  // Só as que deram problema; as divididas viraram outras buscas.
  const ler = useCallback(async () => (await fonte.listarTarefas(e.id)).filter((t) => t.cortada || !["lido", "vazio_confirmado", "dividida", "cancelada"].includes(t.desfecho ?? "")), [fonte, e.id]);
  return (
    <>
      {aberto ? <p>{R.aberto}</p> : null}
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
                    {m.materias === 0 ? <span className="pequeno">{R.zero}</span> : null}
                  </>
                )}
              </td>
              <td>
                {m.materias === null ? oQueFaltou(m) : R.todas_lidas}
                {m.sem_link ? <span className="pequeno">{contar(m.sem_link, R.sem_link)}</span> : null}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
      {aberto ? (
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
              <td className="num">{periodo(t)}</td>
              <td>{t.desfecho === "lido" ? R.desfechos.cortada : (doDicionario<string>(R.desfechos, t.desfecho ?? "") ?? R.incompleto)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function Materias({ achados, marcas, faltouLer }: { achados: Achado[]; marcas: string[]; faltouLer: (marca: number | null) => boolean }) {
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
  // Com busca que não foi lida, nem a lista vazia nem a contagem são o número final: a tela não afirma que não há matéria.
  const incompleto = faltouLer(marca === "" ? null : Number(marca));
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
