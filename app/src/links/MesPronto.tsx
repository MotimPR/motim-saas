import { useId, useMemo, useState, type ReactNode } from "react";
import type { Audiencia, CadastroDoCliente, Materia, TierDaMateria } from "../fonte";
import { doDicionario, num, preencher } from "../painel/numeros";
import { indicadoresDoMes, MESES_DE_VIGENCIA, mesesComMateria, type Coberto, type ContagemDeTier, type MateriaDoMes } from "./mes";
import { TEXTOS_PADRAO, type Textos } from "./materias";
import { hojeEmSaoPaulo } from "./lancamento";
import { ciclosDe, mesesDosCiclos } from "./metas";
import { MetasDoMes, type CargaDasMetas } from "./MetasDoMes";
import { rotuloDoMes } from "./rotulos";

// O mês pronto (MOT-485): os indicadores do relatório mensal de um mês, calculados no app das matérias que a lista já
// leu (clipping.listar_materias), das medições de audiência dos veículos (clipping.listar_audiencias, MOT-514), do tier
// efetivo de cada matéria (clipping.listar_tiers, MOT-519) e do cadastro de participações, porta-vozes e pautas (MOT-512), que
// a página lê e passa prontos. Indicador sem dado aparece como "sem dado", nunca zero.

// Uma leitura à parte da lista: enquanto carrega ou se falhar, o indicador mostra esse estado, não "sem dado", e o resto da tela segue.
type CargaDe<T> = { tipo: "carregando" } | { tipo: "erro" } | { tipo: "pronto"; valor: T };
export type CargaDaAudiencia = CargaDe<Audiencia[]>;
// relendo: os valores são os da leitura anterior, e outra está em curso
export type CargaDosTiers = CargaDe<TierDaMateria[]> | { tipo: "pronto"; valor: TierDaMateria[]; relendo: boolean };
export type CargaDoCadastro = CargaDe<CadastroDoCliente>;
const NENHUMA: CargaDe<never[]> = { tipo: "pronto", valor: [] };
const SEM_METAS: CargaDasMetas = { tipo: "pronto", valor: { linhas: [], historico: [] } };
const SEM_CADASTRO: CargaDoCadastro = { tipo: "pronto", valor: { participacoes: [], portaVozes: [], pautas: [] } };

export type TextosMes = Textos["mes"];
export const TEXTOS_MES_PADRAO: TextosMes = TEXTOS_PADRAO.mes;

// Estilo mínimo em linha: o painel não mexe no estilo.css, que outros lotes também editam.
const GRADE = { margin: "16px 0 0", padding: 0 } as const;
const LINHA = { display: "grid", gridTemplateColumns: "minmax(180px, 1fr) minmax(90px, auto) 2fr", gap: "4px 16px", padding: "8px 0", borderBottom: "1px solid var(--fundo-cinza)" } as const;
const VALOR = { margin: 0, fontWeight: 900 } as const;
const NOTA = { margin: 0, color: "var(--grafite)" } as const;
const NOTA_LARGA = { ...NOTA, gridColumn: "1 / -1" } as const; // a lista das pautas não cabe na coluna da nota no celular
const LISTA = { margin: 0, padding: 0, listStyle: "none" } as const;

// semValor: o que o lugar do número diz quando não é "sem dado" (a leitura ainda não veio ou falhou)
type Linha = { chave: string; nome: string; valor: string | null; semValor?: string; nota: ReactNode };

export { rotuloDoMes };

export function MesPronto({
  materias,
  textos = TEXTOS_PADRAO,
  audiencias = NENHUMA,
  tiers = NENHUMA,
  cadastro = SEM_CADASTRO,
  metas = SEM_METAS,
  hoje = hojeEmSaoPaulo(),
}: {
  materias: Materia[];
  audiencias?: CargaDaAudiencia;
  tiers?: CargaDosTiers;
  cadastro?: CargaDoCadastro;
  metas?: CargaDasMetas;
  textos?: Textos;
  hoje?: string; // AAAA-MM-DD
}) {
  const T = textos.mes;
  const tipos: Record<string, string> = textos.tipos;
  // Os meses com matéria e, para o ritmo aparecer mesmo sem nenhuma, os dos ciclos já começados. Abre no mais novo com matéria.
  const comMateria = useMemo(() => mesesComMateria(materias), [materias]);
  const meses = useMemo(
    () => [...new Set([...comMateria, ...(metas.tipo === "pronto" ? mesesDosCiclos(ciclosDe(metas.valor.linhas), hoje) : [])])].sort().reverse(),
    [comMateria, metas, hoje],
  );
  const [escolhido, setEscolhido] = useState<string>("");
  const mes = meses.includes(escolhido) ? escolhido : (comMateria[0] ?? meses[0] ?? "");
  const id = useId();
  const ind = useMemo(() => (mes ? indicadoresDoMes(materias as MateriaDoMes[], mes, audiencias.tipo === "pronto" ? audiencias.valor : [], tiers.tipo === "pronto" ? tiers.valor : [], cadastro.tipo === "pronto" ? cadastro.valor : undefined) : null), [materias, mes, audiencias, tiers, cadastro]);
  if (!ind) return null;

  const cobertura = (c: Coberto<unknown>) =>
    c.valor !== null && c.preenchidas < c.total
      ? preencher(T.cobertura, { n: num(c.preenchidas), total: num(c.total) })
      : "";
  const lista = (itens: Array<[string | null, number]>) =>
    itens.map(([nome, n]) => preencher(T.notas.lista_item, { nome: nome ?? T.notas.fora_do_cadastro, n: num(n) })).join(", ");
  const juntar = (...partes: string[]) => partes.filter(Boolean).join(" ");
  const numero = (c: Coberto<number>) => (c.valor === null ? null : num(c.valor));
  const I = T.indicadores;
  const N = T.notas;

  const notaDaAudiencia = () => {
    if (audiencias.tipo === "carregando") return N.audiencia_carregando;
    if (audiencias.tipo === "erro") return N.audiencia_erro;
    const a = ind.audiencia;
    return juntar(
      a.valor === null ? preencher(N.audiencia_sem, { meses: num(MESES_DE_VIGENCIA) }) : preencher(N.audiencia, { meses: a.meses.map((m) => rotuloDoMes(T, m)).join(", ") }),
      a.semDado ? preencher(N.audiencia_sem_dado, { n: num(a.semDado), total: num(a.veiculos) }) : "",
      a.soOutraMedida ? preencher(N.audiencia_outra_medida, { n: num(a.soOutraMedida) }) : "",
    );
  };

  const foraDaConta = (fora: Array<[string, number]>) =>
    fora.length ? preencher(N.fora_da_conta, { lista: fora.map(([t, n]) => preencher(N.tipo_item, { tipo: doDicionario(tipos, t) ?? t, n: num(n) })).join(", ") }) : "";

  const linhaDeTier = (chave: string, nome: string, c: ContagemDeTier, explica = ""): Linha => {
    const { outrosTipos: fora, naoLidas } = ind.tiers;
    const relendo = "relendo" in tiers && tiers.relendo;
    // Com matéria por ler, vazio ou zero ainda podem mudar: a linha não afirma nenhum dos dois.
    const incerta = naoLidas > 0 && !c.valor;
    const nota =
      tiers.tipo === "carregando"
        ? N.tier_carregando
        : tiers.tipo === "erro"
          ? N.tier_erro
          : juntar(
              c.total === 0 ? N.sem_materia : c.valor === null && !naoLidas && !relendo ? N.tier_sem : "",
              naoLidas ? preencher(relendo ? N.tier_relendo : N.tier_nao_lidas, { n: num(naoLidas), total: num(c.total) }) : relendo && c.total ? N.tier_atualizando : "",
              c.camadas.length ? preencher(N.tier_camadas, { lista: c.camadas.map(([k, n]) => preencher(N.tipo_item, { tipo: doDicionario(N.camadas, k) ?? k, n: num(n) })).join(", ") }) : "",
              c.valor === null ? "" : explica,
              foraDaConta(fora),
              cobertura(c),
            );
    return {
      chave,
      nome,
      valor: tiers.tipo === "pronto" && !incerta ? numero(c) : null,
      semValor: tiers.tipo === "carregando" || (relendo && incerta) ? T.carregando : tiers.tipo === "erro" || incerta ? T.nao_lido : undefined,
      nota: <span aria-live={chave === "tier1" ? "polite" : undefined}>{nota}</span>, // o aviso é o mesmo em todas: o leitor de tela o diz uma vez
    };
  };

  const linhaDoCadastro = (chave: string, nome: string, valor: string | null, nota: ReactNode): Linha => ({
    chave,
    nome,
    valor: cadastro.tipo === "pronto" ? valor : null,
    semValor: cadastro.tipo === "carregando" ? T.carregando : cadastro.tipo === "erro" ? T.nao_lido : undefined,
    nota: <div aria-live={chave === "entrevistas" ? "polite" : undefined}>{cadastro.tipo === "carregando" ? N.cadastro_carregando : cadastro.tipo === "erro" ? N.cadastro_erro : nota}</div>,
  });

  const e = ind.entrevistas;
  const notaDasEntrevistas = juntar(e.total === 0 ? N.sem_materia : e.valor === null ? N.entrevistas_sem : "", foraDaConta(e.outrosTipos), cobertura(e));

  const vozes = ind.porPortaVoz;
  const textoDasVozes = juntar(lista(vozes.valor ?? []) || N.ninguem_com_fala);
  const notaDasVozes = juntar(
    vozes.valor === null ? N.porta_voz_sem : "",
    vozes.semPortaVoz ? preencher(N.sem_porta_voz, { n: num(vozes.semPortaVoz) }) : "",
    vozes.valor !== null && vozes.preenchidas < vozes.total ? preencher(N.nao_preenchido, { n: num(vozes.total - vozes.preenchidas) }) : "",
    vozes.mencionados.length ? preencher(N.so_mencionados, { lista: lista(vozes.mencionados) }) : "",
    vozes.comVarios ? N.porta_voz_varios : "",
  );

  // Dentro do item não há coluna para a cobertura: ela vai ao lado do número, para o que falta conferir não passar por zero.
  const comCobertura = (c: Coberto<number>) => (numero(c) ?? T.sem_dado) + (cobertura(c) ? ` (${cobertura(c)})` : "");
  const notaDasPautas = ind.porPauta.valor === null ? N.pauta_sem : (
    <>
      <ul style={LISTA}>
        {ind.porPauta.valor.map((p, i) => (
          <li key={i}>
            {preencher(N.pauta_item, {
              nome: p.nome ?? N.fora_do_cadastro,
              origem: p.origem === null ? T.sem_dado : (doDicionario(N.origens, p.origem) ?? p.origem),
              materias: num(p.materias),
              entrevistas: comCobertura(p.entrevistas),
              backlinks: comCobertura(p.backlinks),
            })}
          </li>
        ))}
      </ul>
      {cobertura(ind.porPauta)}
    </>
  );

  const linhas: Linha[] = [
    {
      chave: "insercoes",
      nome: I.insercoes,
      valor: num(ind.insercoes),
      nota: ind.porTipo
        .map(([t, n]) => preencher(N.tipo_item, { tipo: doDicionario(tipos, t) ?? t, n: num(n) }))
        .join(", "),
    },
    { chave: "insercoes_ano", nome: I.insercoes_ano, valor: num(ind.insercoesNoAno), nota: "" },
    { chave: "veiculos", nome: I.veiculos, valor: num(ind.veiculos), nota: "" },
    {
      chave: "links_vivos",
      nome: I.links_vivos,
      valor: numero(ind.linksVivos),
      nota: ind.linksVivos.valor === null ? N.links_vivos_sem : cobertura(ind.linksVivos),
    },
    linhaDeTier("tier1", I.tier1, ind.tiers.tier1),
    linhaDeTier("tier2_especializado", I.tier2_especializado, ind.tiers.especializado),
    linhaDeTier("tier2_regional", I.tier2_regional, ind.tiers.regional),
    // Só aparece quando existe: sem ela, essas matérias sumiriam do Tier 2 sem aviso.
    ...(ind.tiers.semSubtipo.valor ? [linhaDeTier("tier2_sem_subtipo", I.tier2_sem_subtipo, ind.tiers.semSubtipo, N.tier_sem_subtipo)] : []),
    linhaDoCadastro("entrevistas", I.entrevistas, numero(e), notaDasEntrevistas),
    { chave: "backlinks", nome: I.backlinks, valor: numero(ind.backlinks), nota: ind.backlinks.valor === null ? N.backlinks_sem : cobertura(ind.backlinks) },
    {
      chave: "audiencia",
      nome: I.audiencia,
      valor: ind.audiencia.valor === null ? null : num(ind.audiencia.valor),
      semValor: audiencias.tipo === "carregando" ? T.carregando : audiencias.tipo === "erro" ? T.nao_lido : undefined,
      nota: <span aria-live="polite">{notaDaAudiencia()}</span>,
    },
    linhaDoCadastro("porta_voz", I.porta_voz, vozes.valor === null ? null : textoDasVozes, notaDasVozes),
    linhaDoCadastro("pauta", I.pauta, ind.porPauta.valor === null ? null : preencher(N.pautas, { n: num(ind.porPauta.valor.length) }), notaDasPautas),
  ];

  return (
    <section className="links mes-pronto" aria-labelledby={id + "-titulo"}>
      <h2 id={id + "-titulo"}>{T.titulo}</h2>
      <p className="sem-dado">{T.explica}</p>
      <fieldset className="filtros-links">
        <legend>{T.mes}</legend>
        <span className="campo">
          <label htmlFor={id + "-mes"}>{T.mes}</label>
          <select id={id + "-mes"} value={mes} onChange={(e) => setEscolhido(e.target.value)}>
            {meses.map((m) => (
              <option key={m} value={m}>
                {rotuloDoMes(T, m)}
              </option>
            ))}
          </select>
        </span>
      </fieldset>
      <MetasDoMes
        T={textos}
        metas={metas}
        ind={ind}
        hoje={hoje}
        tiers={{ estado: tiers.tipo, relendo: "relendo" in tiers && tiers.relendo }}
        cadastro={cadastro.tipo}
      />
      <dl className="mes-indicadores" aria-label={T.tabela} style={GRADE}>
        {linhas.map((l) => (
          <div key={l.chave} data-indicador={l.chave} style={LINHA} className={l.valor === null ? "linha-sem-dado" : undefined}>
            <dt>{l.nome}</dt>
            <dd style={VALOR} className={l.valor === null ? "sem-dado-celula" : "num"}>
              {l.valor ?? l.semValor ?? T.sem_dado}
            </dd>
            <dd style={l.chave === "pauta" && l.valor !== null ? NOTA_LARGA : NOTA}>{l.nota}</dd>
          </div>
        ))}
      </dl>
    </section>
  );
}
