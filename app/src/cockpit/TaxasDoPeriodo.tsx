import { useEffect, useRef, useState, type ReactNode } from "react";
import { ErroDeLeitura, type Fonte } from "../fonte";
import { Rolagem, Tabela, type Cabeca } from "../painel/comum";
import { ddmm, ddmmaaaa, doDicionario, pct, preencher } from "../painel/numeros";
import { estrategiaFechada, numero, type Textos } from "./painel";
import { BASE_PEQUENA, basePequena, lerTaxasDoCockpit, type Contas, type TaxasDoCockpit } from "./taxas";

// As taxas de resposta e de reunião do Cockpit (MOT-522): por pessoa abordada, em 30 dias, no time, por cadência e por
// qualificador. Lê só por cockpit.ler_taxas (migração cockpit_5), no dia escolhido no Painel. Toda taxa sai com o
// numerador e o denominador. Tem o próprio estado de carga: entre o merge, que publica o app, e a aplicação da migração,
// a função não existe, e só este bloco diz que não está liberado, sem o alerta das falhas.

type Carga =
  | { tipo: "carregando" }
  | { tipo: "erro" }
  | { tipo: "nao_liberado" }
  | { tipo: "formato_invalido" }
  | { tipo: "sem_resposta" }
  | { tipo: "pronto"; taxas: TaxasDoCockpit };

export function Taxas({ fonte, T, dia, releitura = 0 }: { fonte: Fonte; T: Textos; dia: string | null; releitura?: number }) {
  const X = T.taxas;
  const [carga, setCarga] = useState<Carga>({ tipo: "carregando" });
  const lidas = useRef(releitura);

  useEffect(() => {
    let vivo = true;
    // relendo depois de uma gravação, os números de antes ficam na tela até os novos chegarem
    if (lidas.current === releitura) setCarga({ tipo: "carregando" });
    lidas.current = releitura;
    fonte.lerTaxas(dia).then(
      (bruto) => {
        if (!vivo) return;
        if (bruto === null) return setCarga({ tipo: "sem_resposta" });
        try {
          setCarga({ tipo: "pronto", taxas: lerTaxasDoCockpit(bruto) });
        } catch {
          setCarga({ tipo: "formato_invalido" });
        }
      },
      (e: unknown) => {
        if (!vivo) return;
        const codigo = e instanceof ErroDeLeitura ? e.codigo : undefined;
        setCarga({ tipo: codigo === "PGRST106" || codigo === "PGRST202" ? "nao_liberado" : "erro" });
      },
    );
    return () => {
      vivo = false;
    };
  }, [fonte, dia, releitura]);

  const pronto = carga.tipo === "pronto" ? carga.taxas : null;
  const falhou = carga.tipo === "erro" || carga.tipo === "formato_invalido";
  return (
    <div className="cockpit-taxas">
      <section className="bloco-cockpit" aria-labelledby="t-taxas">
        <h2 id="t-taxas">
          {pronto ? preencher(X.titulo, { de: ddmm(pronto.de), ate: ddmmaaaa(pronto.dia) }) : X.titulo_curto}
        </h2>
        {carga.tipo === "pronto" ? (
          <Numeros T={T} t={carga.taxas} />
        ) : (
          <p className={falhou ? "painel-estado" : "sem-dado"} role={falhou ? "alert" : undefined}>
            {X[carga.tipo]}
          </p>
        )}
      </section>
    </div>
  );
}

function Numeros({ T, t }: { T: Textos; t: TaxasDoCockpit }) {
  const X = T.taxas;
  const time = t.time;
  const taxa = (n: number, total: number) =>
    preencher(X.taxa, { n: numero(n), total: numero(total), pct: pct(n / total) });
  const semData =
    time.so_resposta_sem_data > 0 ? (
      <p className="linha-sem-dado">
        {time.so_resposta_sem_data === 1 ? X.sem_data_um : preencher(X.sem_data, { n: numero(time.so_resposta_sem_data) })}
      </p>
    ) : null;

  // Denominador zero: não há taxa, e "0%" diria que ninguém respondeu.
  if (time.tocadas === 0) {
    return (
      <>
        <p>{preencher(X.ninguem, { de: ddmmaaaa(t.de), ate: ddmmaaaa(t.dia) })}</p>
        <p className="sem-dado">{X.explica}</p>
      </>
    );
  }

  const linha = (chave: string, nome: ReactNode, c: Contas) => (
    <tr key={chave}>
      <td>
        {nome}
        {basePequena(c) ? <span className="pequeno">{X.base_pequena}</span> : null}
      </td>
      <td className="d num">{numero(c.tocadas)}</td>
      <td className="d num">{taxa(c.responderam, c.tocadas)}</td>
      <td className="d num">{taxa(c.com_reuniao, c.tocadas)}</td>
    </tr>
  );
  const cabecas = (colunas: string[]): Cabeca[] => colunas.map((c, i) => (i === 0 ? c : [c, "d"]));
  const algumaPequena = [time, ...t.por_cadencia, ...t.por_qualificador].some(basePequena);

  return (
    <>
      <p className="cifras">
        <span className="cifra">
          <strong className="num">{numero(time.tocadas)}</strong> {time.tocadas === 1 ? X.tocada : X.tocadas}
        </span>
        <span className="cifra">
          <strong className="num">{taxa(time.responderam, time.tocadas)}</strong> {X.responderam}
        </span>
        <span className="cifra">
          <strong className="num">{taxa(time.com_reuniao, time.tocadas)}</strong> {X.com_reuniao}
        </span>
      </p>
      <p className="sem-dado">{X.explica}</p>
      <p className="sem-dado">{X.aviso_reuniao}</p>
      {semData}
      {algumaPequena ? (
        <p className="aviso-cockpit" role="note">
          {preencher(X.base_pequena_explica, { n: numero(BASE_PEQUENA) })}
        </p>
      ) : null}

      <h3>{X.por_cadencia}</h3>
      <Rolagem rotulo={X.por_cadencia}>
        <Tabela cabecas={cabecas(X.colunas_cadencia)} classe="tabela-cockpit tabela-taxas">
          {t.por_cadencia.map((c, i) =>
            linha(
              `${c.cadencia}-${i}`,
              <>
                {c.estrategia ?? T.atividades.sem_estrategia} ·{" "}
                {c.cadencia === null ? X.sem_cadencia : preencher(T.atividades.cadencia_n, { n: String(c.cadencia) })}
                {estrategiaFechada(c.situacao) ? (
                  <span className="pequeno">
                    {preencher(X.encerrada, { situacao: doDicionario(X.situacoes, c.situacao!) ?? c.situacao! })}
                  </span>
                ) : null}
              </>,
              c,
            ),
          )}
        </Tabela>
      </Rolagem>

      <h3>{X.por_qualificador}</h3>
      <Rolagem rotulo={X.por_qualificador}>
        <Tabela cabecas={cabecas(X.colunas_qualificador)} classe="tabela-cockpit tabela-taxas">
          {t.por_qualificador.map((q, i) =>
            linha(`q-${i}`, q.qualificador ?? <span className="sem-dado-celula">{X.sem_qualificador}</span>, q),
          )}
        </Tabela>
      </Rolagem>
      <p className="sem-dado">{X.sem_qualificador_explica}</p>
      <p className="sem-dado">{X.linhas_nao_somam}</p>
    </>
  );
}
