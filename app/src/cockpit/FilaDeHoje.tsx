import { useEffect, useState } from "react";
import { ErroDeLeitura, type Fonte } from "../fonte";
import { Detalhe, Rolagem, Tabela } from "../painel/comum";
import { ddmmaaaa, preencher } from "../painel/numeros";
import { rotuloDe } from "./celulas";
import { lerFilaDoDia, linkDoEmail, linkDoLinkedin, linkDoTelefone, separarParadas, type FilaDoDia, type ItemDaFila } from "./fila";
import { numero, type Textos } from "./painel";

// A Fila de hoje do Cockpit de pré-vendas, etapa 2 (MOT-477): quem o qualificador toca hoje, com nome, empresa e
// contato. Lê só por cockpit.ler_fila_do_dia (migração cockpit_2), sempre para hoje em São Paulo (o padrão da função):
// o dia escolhido no Painel não muda a Fila. Tem o próprio estado de carga, então "não liberado" na Fila não derruba o
// Painel, e o contrário também não. Campo vazio aparece como "falta: …", nunca em branco. Quem faltou à reunião, ou teve a
// reunião cancelada, volta no dia marcado em Relacionamentos (MOT-569), com o próximo passo no lugar do toque. O número em
// releitura sobe a cada gravação feita lá: a Fila relê e troca a lista quando a nova chega.

type Carga =
  | { tipo: "carregando" }
  | { tipo: "erro" }
  | { tipo: "nao_liberado" }
  | { tipo: "formato_invalido" }
  | { tipo: "vazio" }
  | { tipo: "pronto"; fila: FilaDoDia };

export function Fila({ fonte, T, releitura = 0 }: { fonte: Fonte; T: Textos; releitura?: number }) {
  const F = T.fila;
  const [carga, setCarga] = useState<Carga>({ tipo: "carregando" });

  useEffect(() => {
    let vivo = true;
    fonte.lerFila(null).then(
      (bruto) => {
        if (!vivo) return;
        if (bruto === null) return setCarga({ tipo: "vazio" });
        try {
          setCarga({ tipo: "pronto", fila: lerFilaDoDia(bruto) });
        } catch {
          setCarga({ tipo: "formato_invalido" });
        }
      },
      (e: unknown) => {
        if (!vivo) return;
        // Função ainda não criada ou esquema fora da API: o app foi ao ar antes da migração cockpit_2.
        const codigo = e instanceof ErroDeLeitura ? e.codigo : undefined;
        setCarga({ tipo: codigo === "PGRST106" || codigo === "PGRST202" ? "nao_liberado" : "erro" });
      },
    );
    return () => {
      vivo = false;
    };
  }, [fonte, releitura]);

  if (carga.tipo !== "pronto") {
    const aviso = carga.tipo !== "carregando" && carga.tipo !== "vazio";
    return (
      <section className="bloco-cockpit fila-cockpit" aria-labelledby="t-fila">
        <h2 id="t-fila">{F.titulo_curto}</h2>
        <p className="painel-estado" role={aviso ? "alert" : undefined}>
          {carga.tipo === "carregando"
            ? F.carregando
            : carga.tipo === "vazio"
              ? F.sem_resposta
              : carga.tipo === "nao_liberado"
                ? F.nao_liberado
                : carga.tipo === "formato_invalido"
                  ? F.formato_invalido
                  : F.erro}
        </p>
      </section>
    );
  }

  const f = carga.fila;
  const c = f.contagens;
  const motivo = f.sem_data_por_motivo;
  const { recentes, paradas } = separarParadas(f.atrasadas);
  const cifra = (n: number, um: string, muitos: string) => (
    <span className="cifra">
      <strong className="num">{numero(n)}</strong> {n === 1 ? um : muitos}
    </span>
  );
  return (
    <section className="bloco-cockpit fila-cockpit" aria-labelledby="t-fila">
      <h2 id="t-fila">{preencher(F.titulo, { dia: ddmmaaaa(f.dia) })}</h2>
      <p className="cifras">
        {cifra(c.vence_hoje, F.vence_hoje_um, F.vencem_hoje)}
        {cifra(recentes.length, F.atrasada, F.atrasadas)}
        {cifra(paradas.length, F.parada, F.paradas)}
        {cifra(c.ativas, F.ativa, F.ativas)}
      </p>
      <p className="sem-dado">{motivo ? F.explica : F.explica_sem_calculo}</p>
      {[...f.vence_hoje, ...f.atrasadas].some((x) => x.reuniao_nao_realizada !== undefined) ? <p className="sem-dado">{F.explica_reuniao}</p> : null}
      {motivo ? (
        <>
          <p className="linha-sem-dado">
            {motivo.nenhum_toque === 1
              ? preencher(F.nenhum_toque_um, { rotulo: f.sem_dado.data_do_proximo_toque })
              : preencher(F.nenhum_toque, { rotulo: f.sem_dado.data_do_proximo_toque, n: numero(motivo.nenhum_toque) })}
          </p>
          <p className="linha-sem-dado">
            {motivo.cadencia_terminada === 1
              ? F.cadencia_terminada_um
              : preencher(F.cadencia_terminada, { n: numero(motivo.cadencia_terminada) })}
          </p>
        </>
      ) : (
        <p className="linha-sem-dado">
          {c.sem_data === 1
            ? preencher(F.sem_data_um, { rotulo: f.sem_dado.data_do_proximo_toque })
            : preencher(F.sem_data, { rotulo: f.sem_dado.data_do_proximo_toque, n: numero(c.sem_data) })}
        </p>
      )}
      <p className="linha-sem-dado">{preencher(F.tarefas, { rotulo: f.sem_dado.tarefas_hubspot })}</p>

      <h3>{F.lista_hoje}</h3>
      <Lista T={T} itens={f.vence_hoje} rotulo={F.lista_hoje} vazio={F.ninguem_hoje} />
      <h3>{F.lista_atrasadas}</h3>
      <Lista T={T} itens={recentes} rotulo={F.lista_atrasadas} vazio={F.nenhuma_atrasada} />
      {paradas.length ? (
        <Detalhe rotulo={preencher(F.abrir_paradas, { n: numero(paradas.length) })}>
          <Lista T={T} itens={paradas} rotulo={F.lista_paradas} vazio="" />
        </Detalhe>
      ) : null}
    </section>
  );
}

function Lista({ T, itens, rotulo, vazio }: { T: Textos; itens: ItemDaFila[]; rotulo: string; vazio: string }) {
  const F = T.fila;
  if (!itens.length) return <p className="sem-dado">{vazio}</p>;
  return (
    <Rolagem rotulo={rotulo}>
      <Tabela cabecas={F.colunas} classe="tabela-cockpit tabela-fila">
        {itens.map((x) => (
          <tr key={x.inscricao} className={x.respondeu ? "respondeu" : undefined}>
            <td>
              <Campo valor={x.nome} falta={F.falta_nome} forte />
              <Campo valor={x.cargo} falta={F.falta_cargo} pequeno />
            </td>
            <td>
              <Campo valor={x.empresa} falta={F.falta_empresa} />
            </td>
            <td className="contato-fila">
              <Contato valor={x.email} falta={F.falta_email} link={linkDoEmail} />
              <Contato valor={x.telefone} falta={F.falta_telefone} link={linkDoTelefone} />
              <Contato valor={x.linkedin} falta={F.falta_linkedin} link={linkDoLinkedin} texto={F.linkedin} />
            </td>
            <td>
              {x.reuniao_nao_realizada !== undefined
                ? preencher(F.cadencia_reuniao, {
                    estrategia: x.estrategia ?? T.atividades.sem_estrategia,
                    cadencia: String(x.cadencia),
                    motivo: rotuloDe(F.reunioes, x.reuniao_nao_realizada) ?? F.sem_passo,
                  })
                : x.passo === null
                  ? preencher(F.cadencia_sem_passo, {
                      estrategia: x.estrategia ?? T.atividades.sem_estrategia,
                      cadencia: String(x.cadencia),
                      sem_passo: F.sem_passo,
                    })
                  : preencher(F.cadencia_passo, {
                      estrategia: x.estrategia ?? T.atividades.sem_estrategia,
                      cadencia: String(x.cadencia),
                      passo: String(x.passo),
                    })}
              {/* O banco já troca canal nulo ou em branco por "sem canal" (cockpit_4); a tela repete a regra. */}
              <span className="pequeno">{x.canal.trim() || F.sem_canal}</span>
              {x.reuniao_nao_realizada === undefined ? null : (
                <span className={x.proximo_passo ? "pequeno" : "pequeno sem-dado-celula"}>
                  {x.proximo_passo ? preencher(F.proximo_passo, { texto: x.proximo_passo }) : T.relacionamentos.falta_proximo_passo}
                </span>
              )}
            </td>
            <td className="num">
              {ddmmaaaa(x.vence_em)}
              {x.dias_de_atraso > 0 ? (
                <span className="pequeno">
                  {x.dias_de_atraso === 1 ? F.atraso_um : preencher(F.atraso, { n: numero(x.dias_de_atraso) })}
                </span>
              ) : null}
            </td>
            <td>
              {x.respondeu ? <span className="selo">{F.respondeu}</span> : <span className="sem-dado-celula">{F.sem_resposta_humana}</span>}
              <span className="pequeno">
                {x.ultimo_toque_em ? preencher(F.ultimo_toque, { dia: ddmmaaaa(x.ultimo_toque_em) }) : F.sem_toque}
              </span>
            </td>
          </tr>
        ))}
      </Tabela>
    </Rolagem>
  );
}

function Campo({ valor, falta, forte, pequeno }: { valor: string | null; falta: string; forte?: boolean; pequeno?: boolean }) {
  const classe = [valor === null ? "sem-dado-celula" : "", pequeno ? "pequeno" : ""].filter(Boolean).join(" ") || undefined;
  if (valor !== null && forte) return <strong className={classe}>{valor}</strong>;
  return <span className={classe}>{valor ?? falta}</span>;
}

// O contato do banco entra como texto; só vira link o endereço que a tela sabe abrir (cockpit/fila.ts).
function Contato({
  valor,
  falta,
  link,
  texto,
}: {
  valor: string | null;
  falta: string;
  link: (v: string) => string | null;
  texto?: string;
}) {
  if (valor === null) return <span className="pequeno sem-dado-celula">{falta}</span>;
  const href = link(valor);
  if (!href) return <span className="pequeno">{valor}</span>;
  const externo = href.startsWith("https:");
  return (
    <a className="pequeno" href={href} {...(externo ? { target: "_blank", rel: "noopener noreferrer" } : {})}>
      {texto ?? valor}
    </a>
  );
}
