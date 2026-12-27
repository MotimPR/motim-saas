import { useEffect, useId, useRef, useState } from "react";
import { ErroDeLeitura, type Fonte } from "../fonte";
import { LimiteDeErro } from "../LimiteDeErro";
import { Chat } from "./ChatDoCockpit";
import { Fila } from "./FilaDeHoje";
import { Relacionamentos } from "./RelacionamentosEmAbas";
import { Taxas } from "./TaxasDoPeriodo";
import { Rolagem, Tabela } from "../painel/comum";
import { ddmm, ddmmaaaa, doDicionario, preencher } from "../painel/numeros";
import {
  canaisEmOrdem,
  estrategiaFechada,
  lerPainelDoCockpit,
  numero,
  TEXTOS_PADRAO,
  type Contagem,
  type PainelDoCockpit,
  type Textos,
} from "./painel";

// O módulo Cockpit de pré-vendas, etapa 1 (MOT-455; ordem de entrega aprovada pelo Felipe em 17/12/2026): o estado do
// dia, as Atividades e o Painel, só com contagens, do time inteiro. Lê só por cockpit.ler_painel_do_dia, que devolve os
// mesmos números das skills cockpit-status-manha e cockpit-rotina-qualificador. Linha sem dado sai com o texto que a
// função manda ("falta: HubSpot", "sem meta definida"), nunca como zero. A etapa 2 (MOT-477) põe a Fila de hoje acima
// do Painel, com leitura e estado próprios (cockpit/FilaDeHoje.tsx). A etapa 3 (MOT-496) põe Relacionamentos logo abaixo
// da Fila, também com leitura e estado próprios (cockpit/RelacionamentosEmAbas.tsx). As taxas (MOT-522) ficam abaixo do Painel, no dia
// escolhido nele, com leitura e estado próprios (cockpit/TaxasDoPeriodo.tsx). Copies fica para a próxima etapa.
// Gravar em Relacionamentos relê a Fila, o Painel e as taxas (MOT-569): marcar a reunião que não aconteceu muda os três.
// O chat (MOT-552) abre pelo botão do cabeçalho, com leitura e estado próprios (cockpit/ChatDoCockpit.tsx).

type Carga =
  | { tipo: "carregando" }
  | { tipo: "erro" }
  | { tipo: "nao_liberado" }
  | { tipo: "formato_invalido" }
  | { tipo: "vazio" }
  | { tipo: "pronto"; painel: PainelDoCockpit };

export function Cockpit({ fonte, textos = TEXTOS_PADRAO }: { fonte: Fonte; textos?: Textos }) {
  const T = textos;
  // Vazio = o padrão da função (ontem em São Paulo); a data escolhida vai como está.
  const [dia, setDia] = useState("");
  const [carga, setCarga] = useState<Carga>({ tipo: "carregando" });
  const idDia = useId();
  const idChat = useId();
  const [gravacoes, setGravacoes] = useState(0);
  const lidas = useRef(gravacoes);
  const [chatAberto, setChatAberto] = useState(false);
  const botaoDoChat = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    let vivo = true;
    // relendo depois de uma gravação, os números de antes ficam na tela até os novos chegarem
    if (lidas.current === gravacoes) setCarga({ tipo: "carregando" });
    lidas.current = gravacoes;
    fonte.lerCockpit(dia || null).then(
      (bruto) => {
        if (!vivo) return;
        if (bruto === null) return setCarga({ tipo: "vazio" });
        try {
          setCarga({ tipo: "pronto", painel: lerPainelDoCockpit(bruto) });
        } catch {
          setCarga({ tipo: "formato_invalido" });
        }
      },
      (e: unknown) => {
        if (!vivo) return;
        // Esquema fora da API ou função ainda não criada: o app foi ao ar antes da migração. "Tente de novo" não resolve.
        const codigo = e instanceof ErroDeLeitura ? e.codigo : undefined;
        setCarga({ tipo: codigo === "PGRST106" || codigo === "PGRST202" ? "nao_liberado" : "erro" });
      },
    );
    return () => {
      vivo = false;
    };
  }, [fonte, dia, gravacoes]);

  const cabecalho = (
    <div className="linha-modulo">
      <h1>{T.titulo}</h1>
      <span className="dado" title={T.escopo_explica}>
        {T.escopo}
      </span>
      <label className="dado escolha-dia" htmlFor={idDia}>
        {T.dia}
        <input
          id={idDia}
          type="date"
          value={dia || (carga.tipo === "pronto" ? carga.painel.dia : "")}
          onChange={(e) => setDia(e.target.value)}
        />
      </label>
      {fonte.chat ? (
        <button
          type="button"
          ref={botaoDoChat}
          className="chat-abrir"
          aria-expanded={chatAberto}
          aria-controls={idChat}
          onClick={() => setChatAberto((v) => !v)}
        >
          {T.chat.titulo}
        </button>
      ) : null}
    </div>
  );

  let corpo;
  if (carga.tipo === "carregando") corpo = <p className="painel-estado">{T.carregando}</p>;
  else if (carga.tipo === "erro" || carga.tipo === "nao_liberado" || carga.tipo === "formato_invalido")
    corpo = (
      <p className="painel-estado" role="alert">
        {carga.tipo === "nao_liberado" ? T.nao_liberado : carga.tipo === "formato_invalido" ? T.formato_invalido : T.erro}
      </p>
    );
  else if (carga.tipo === "vazio") corpo = <p className="painel-estado">{T.sem_resposta}</p>;
  else corpo = <Painel T={T} p={carga.painel} />;

  return (
    <>
      {cabecalho}
      {fonte.chat ? (
        <LimiteDeErro aviso={T.chat.quebrou}>
          <Chat
            chat={fonte.chat}
            T={T}
            id={idChat}
            aberto={chatAberto}
            aoFechar={() => {
              setChatAberto(false);
              botaoDoChat.current?.focus();
            }}
          />
        </LimiteDeErro>
      ) : null}
      <div className="cockpit-topo">
        <Fila fonte={fonte} T={T} releitura={gravacoes} />
        <Relacionamentos fonte={fonte} T={T} aoGravar={() => setGravacoes((n) => n + 1)} />
      </div>
      {corpo}
      <Taxas fonte={fonte} T={T} dia={dia || null} releitura={gravacoes} />
    </>
  );
}

function Painel({ T, p }: { T: Textos; p: PainelDoCockpit }) {
  return (
    <div className="cockpit">
      <EstadoDoDia T={T} p={p} />
      <Atividades T={T} p={p} />
      <FunilEMeta T={T} p={p} />
    </div>
  );
}

function EstadoDoDia({ T, p }: { T: Textos; p: PainelDoCockpit }) {
  const E = T.estado;
  const e = p.estado_do_dia;
  const situacao = e.ultima_copia_situacao ? (doDicionario(E.situacoes, e.ultima_copia_situacao) ?? e.ultima_copia_situacao) : "";
  const div = e.ultima_copia_divergencias ?? 0;
  const copia = !e.ultima_copia_em_sp
    ? E.sem_copia
    : preencher(div === 0 ? E.copia : div === 1 ? E.copia_uma_divergencia : E.copia_divergencias, {
        quando: e.ultima_copia_em_sp,
        situacao,
        n: numero(div),
      });
  const ultimo = e.ultimo_dia_com_envio_ate_o_dia;
  const zeroSemEnvio = p.atividades.toques_do_dia === 0 && (ultimo === null || ultimo < p.dia);
  return (
    <section className="bloco-cockpit" aria-labelledby="t-estado">
      <h2 id="t-estado">{E.titulo}</h2>
      <p>{copia}</p>
      <p>{e.ultimo_dia_com_envio ? preencher(E.ultimo_envio, { dia: ddmmaaaa(e.ultimo_dia_com_envio) }) : E.sem_envio}</p>
      {zeroSemEnvio ? (
        <p className="aviso-cockpit" role="note">
          {preencher(E.aviso_zero, { dia: ddmmaaaa(p.dia), ultimo: ultimo ? ddmmaaaa(ultimo) : "—" })}
        </p>
      ) : null}
      {e.ultima_copia_situacao === "com_divergencia" ? (
        <p className="aviso-cockpit" role="note">
          {E.aviso_divergencia}
        </p>
      ) : null}
    </section>
  );
}

function Canais({ c }: { c: Contagem }) {
  return <>{canaisEmOrdem(c).map(([canal, n]) => `${canal} ${numero(n)}`).join(" · ")}</>;
}

function Atividades({ T, p }: { T: Textos; p: PainelDoCockpit }) {
  const A = T.atividades;
  const a = p.atividades;
  const serie = a.serie_7_dias;
  const ultimoEnvio = p.estado_do_dia.ultimo_dia_com_envio;
  const cifra = (n: number, um: string, muitos: string) => (
    <span className="cifra">
      <strong className="num">{numero(n)}</strong> {n === 1 ? um : muitos}
    </span>
  );
  return (
    <section className="bloco-cockpit" aria-labelledby="t-atividades">
      <h2 id="t-atividades">{preencher(A.titulo, { dia: ddmmaaaa(p.dia) })}</h2>
      <p className="cifras">
        {cifra(a.toques_do_dia, A.toque, A.toques)}
        {cifra(a.respostas_humanas_do_dia, A.resposta, A.respostas)}
        {cifra(a.cadencias_com_toque, A.cadencia, A.cadencias)}
      </p>
      <p className="sem-dado">{A.aviso_toque}</p>

      <h3>{A.por_canal}</h3>
      <Rolagem rotulo={A.por_canal}>
        <Tabela cabecas={[A.canal, [A.n_toques, "d"]]} classe="tabela-cockpit">
          {canaisEmOrdem(a.toques_do_dia_por_canal).map(([canal, n]) => (
            <tr key={canal}>
              <td>{canal}</td>
              <td className="d num">{numero(n)}</td>
            </tr>
          ))}
          {Object.keys(a.toques_do_dia_por_canal).length === 0 ? (
            <tr>
              <td colSpan={2} className="sem-dado-celula">
                {A.nenhum_toque}
              </td>
            </tr>
          ) : null}
          <tr className="linha-sem-dado">
            <td>{A.email_de_sequencia}</td>
            <td className="d">{a.sem_dado.email_de_sequencia}</td>
          </tr>
          <tr className="linha-sem-dado">
            <td>{A.ligacao}</td>
            <td className="d">{a.sem_dado.ligacao}</td>
          </tr>
          <tr className="linha-sem-dado">
            <td>{A.meta_diaria}</td>
            <td className="d">{a.sem_dado.meta_diaria_por_canal}</td>
          </tr>
        </Tabela>
      </Rolagem>

      {a.toques_do_dia_por_estrategia.length ? (
        <>
          <h3>{A.por_estrategia}</h3>
          <Rolagem rotulo={A.por_estrategia}>
            <Tabela cabecas={[A.estrategia, A.cadencia_col, [A.n_toques, "d"], A.canais]} classe="tabela-cockpit">
              {a.toques_do_dia_por_estrategia.map((x) => (
                <tr key={x.cadencia}>
                  <td>{x.estrategia ?? A.sem_estrategia}</td>
                  <td>{preencher(A.cadencia_n, { n: String(x.cadencia) })}</td>
                  <td className="d num">{numero(x.toques)}</td>
                  <td>
                    <Canais c={x.por_canal} />
                  </td>
                </tr>
              ))}
            </Tabela>
          </Rolagem>
        </>
      ) : null}

      {serie.length ? (
        <>
          <h3>{preencher(A.serie, { de: ddmm(serie[0]!.dia), ate: ddmm(serie[serie.length - 1]!.dia) })}</h3>
          <Rolagem rotulo={preencher(A.serie, { de: ddmm(serie[0]!.dia), ate: ddmm(serie[serie.length - 1]!.dia) })}>
            <Tabela cabecas={[A.dia_col, [A.n_toques, "d"], A.canais]} classe="tabela-cockpit serie-cockpit">
              {serie.map((s) => {
                // Dia depois do último envio no banco: o banco ainda não tem o dia, então não é zero.
                const semEnvioAinda = ultimoEnvio === null || s.dia > ultimoEnvio;
                return (
                  <tr key={s.dia} className={s.dia === p.dia ? "dia-escolhido" : undefined}>
                    <td className="num">{ddmmaaaa(s.dia)}</td>
                    {semEnvioAinda ? (
                      <td className="sem-dado-celula" colSpan={2}>
                        {A.sem_envio_ainda}
                      </td>
                    ) : (
                      <>
                        <td className="d num">{numero(s.toques)}</td>
                        <td>
                          <Canais c={s.por_canal} />
                        </td>
                      </>
                    )}
                  </tr>
                );
              })}
            </Tabela>
          </Rolagem>
        </>
      ) : null}
    </section>
  );
}

function FunilEMeta({ T, p }: { T: Textos; p: PainelDoCockpit }) {
  const P = T.painel;
  const m = p.painel.meta_do_mes;
  const funil = p.painel.funil_acumulado_por_estrategia;
  const de = ddmm(m.mes_de);
  const ate = ddmm(p.dia);
  const noBanco =
    m.realizadas_com_data_no_mes_ate_o_dia === 1
      ? preencher(P.no_banco_um, { de, ate })
      : preencher(P.no_banco, { n: numero(m.realizadas_com_data_no_mes_ate_o_dia), de, ate });
  return (
    <section className="bloco-cockpit" aria-labelledby="t-painel">
      <h2 id="t-painel">{P.titulo}</h2>
      <p className="cifras">
        <span className="cifra">
          <strong>{preencher(P.meta, { n: numero(m.meta_realizadas_mes) })}</strong>
        </span>
      </p>
      <p className="sem-dado">{P.meta_fonte}</p>
      <p>
        {noBanco}
        {m.realizadas_sem_data > 0
          ? " · " + (m.realizadas_sem_data === 1 ? P.sem_data_um : preencher(P.sem_data, { n: numero(m.realizadas_sem_data) }))
          : null}
      </p>
      <p className="linha-sem-dado" title={P.oficial_explica}>
        {P.oficial}: {m.realizada_oficial}
      </p>

      <h3>{P.funil}</h3>
      <p className="sem-dado">{P.funil_explica}</p>
      {funil.length ? (
        <Rolagem rotulo={P.funil}>
          <Tabela cabecas={P.colunas.map((c, i) => (i === 0 ? c : ([c, "d"] as [string, string])))} classe="tabela-cockpit">
            {funil.map((f, i) => (
              <tr key={(f.estrategia ?? "") + i}>
                <td>
                  {f.estrategia ?? T.atividades.sem_estrategia}
                  {estrategiaFechada(f.situacao_estrategia) ? (
                    <span className="pequeno"> · {preencher(P.encerrada, { situacao: f.situacao_estrategia ?? "" })}</span>
                  ) : null}
                </td>
                <td className="d num">{numero(f.contatos_trabalhados)}</td>
                <td className="d num">{numero(f.contatos_responderam)}</td>
                <td className="d num">{numero(f.reunioes_pedidas)}</td>
                <td className="d num">{numero(f.reunioes_marcadas)}</td>
                <td className="d num">{numero(f.reunioes_realizadas)}</td>
                <td className="d num">{numero(f.empresas_trabalhadas)}</td>
              </tr>
            ))}
          </Tabela>
        </Rolagem>
      ) : (
        <p className="sem-dado">{P.sem_funil}</p>
      )}
    </section>
  );
}
