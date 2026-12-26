import { useCallback, useEffect, useId, useRef, useState, type ReactNode } from "react";
import { doDicionario } from "../painel/numeros";
import type { Conta, Estudo, Evento, Resposta } from "./fonteColeta";
import { Mes } from "./Lista";
import { Acoes, Aviso, Cifra, DetalheQueLe, Ligacao, motivoDe, preencher, quemPediu, Selo, useAcao, usd, type Contexto, type TipoDeAviso } from "./pecas";
import { diaDe, escreverTeto, faseDo, formularioDe, inteiro, lerTeto, livreNoMes, mesAno, nomeDoMes, podeAutorizar, podeCancelar, podePedir, separar, tetoSugerido, viradaDoMes } from "./regras";
import { Resultado } from "./Resultado";
import T from "./textos.json";

// Um estudo: o que ele busca, o ponto em que está, o dinheiro, o andamento e o resultado.

type Recusa = Extract<Resposta, { ok: false }>;

export function TelaDoEstudo({ ctx, e, recibo, setRecibo }: { ctx: Contexto; e: Estudo; recibo: string; setRecibo: (t: string) => void }) {
  const { fonte, nivel, prontidao, recarregar } = ctx;
  const { ocupado, erro, setErro, rodar } = useAcao();
  const [recusa, setRecusa] = useState<Recusa | null>(null);
  const [cancelando, setCancelando] = useState(false);
  const fase = faseDo(e);
  const A = T.acoes;

  // Toda ação termina relendo o banco, também quando falha: a tela mostra o que ficou, e não o que ela acha que ficou.
  const agir = (fazer: () => Promise<string>) =>
    rodar(async () => {
      setRecibo("");
      setRecusa(null);
      try {
        setRecibo(await fazer());
      } finally {
        await recarregar();
      }
    });
  const comecou = () => (prontidao.robo_ligado ? T.recibos.comecou : T.recibos.espera_robo);
  const comecar = async () => {
    const r = await fonte.iniciar(e.id);
    if (r.ok) return comecou();
    setRecusa(r);
    return "";
  };
  const refazer = async () => {
    if (e.situacao === "aprovado") await fonte.parar(e.id); // o banco só refaz a conta de estudo que não está liberado
    await fonte.planejar(e.id);
    return T.recibos.calculado;
  };
  const autorizar = (teto: number, eComecar: boolean) =>
    agir(async () => {
      const r = await fonte.aprovar(e.id, e.conta!.estimativa, teto);
      if (!r.ok) {
        setRecusa(r);
        return "";
      }
      const autorizado = preencher(T.recibos.autorizado, { teto: usd(teto) });
      if (!eComecar) return autorizado;
      // São duas chamadas ao banco. Se a segunda falhar, o OK já vale, e a tela não pode dizer que nada aconteceu.
      try {
        return `${autorizado} ${await comecar()}`.trim();
      } catch {
        setErro(T.erros.aprovado_sem_comecar);
        return autorizado;
      }
    });

  const botao = (texto: string, fazer: () => Promise<string>, classe = "botao") => (
    <button type="button" className={classe} disabled={ocupado} onClick={() => void agir(fazer)}>
      {texto}
    </button>
  );
  const pede = podePedir(nivel);
  const acaoDaFase = !pede ? null : fase === "sem_conta" ? botao(A.calcular, refazer) : fase === "conta_vencida" ? botao(A.refazer, refazer) : fase === "pode_comecar" ? botao(e.situacao === "parado" ? A.retomar : A.comecar, comecar) : null;
  const cancela = podeCancelar(nivel, e);
  const naoComecou = e.situacao === "rascunho" || e.situacao === "estimado";
  const freia = pede && (e.situacao === "rodando" || e.situacao === "aprovado");

  return (
    <>
      <div className="coleta-titulo">
        <h2>{e.titulo}</h2>
        <Selo e={e} robo={prontidao.robo_ligado} />
      </div>
      <p className="pequeno">{preencher(T.lista.pedido_por, { de: mesAno(e.inicio), ate: mesAno(e.fim), quem: quemPediu(e), dia: diaDe(e.pedido_em) })}</p>
      <OQueBusca ctx={ctx} id={e.id} />
      <p className="coleta-recibo" role="status">
        {recibo}
      </p>
      {erro ? (
        <p className="coleta-problema" role="alert">
          {erro}
        </p>
      ) : null}
      {recusa ? <AvisoDaRecusa r={recusa} /> : null}

      <Situacao ctx={ctx} e={e}>
        {acaoDaFase ? <Acoes>{acaoDaFase}</Acoes> : null}
      </Situacao>

      {fase === "espera_ok" ? (
        <>
          <BlocoConta conta={e.conta!} resto={e.situacao === "parado"} />
          {podeAutorizar(nivel) ? <Autorizar key={e.conta!.estimativa} ctx={ctx} conta={e.conta!} retoma={e.situacao === "parado"} ocupado={ocupado} autorizar={autorizar} /> : <Aviso tipo="espera" {...T.avisos.espera_aprovador} />}
        </>
      ) : null}
      {e.situacao === "rodando" || (e.situacao === "parado" && e.buscas_encerradas > 0) ? <Andamento e={e} segue={e.situacao === "rodando" && prontidao.robo_ligado} /> : null}
      {e.situacao === "concluido" ? <Resultado fonte={fonte} e={e} /> : null}

      {freia || cancela ? (
        <div className="coleta-secao">
          <Acoes>
            {freia
              ? botao(A.parar, async () => {
                  await fonte.parar(e.id);
                  return T.recibos.parou;
                }, "botao secundario")
              : null}
            {naoComecou && cancela ? (
              <Ligacao para={`/coleta/corrigir/${e.id}`} ir={ctx.ir} className="coleta-link">
                {A.corrigir}
              </Ligacao>
            ) : null}
            {cancela ? (
              <button type="button" className="coleta-link" disabled={ocupado} onClick={() => setCancelando(true)}>
                {A.cancelar}
              </button>
            ) : null}
          </Acoes>
          {freia ? (
            <p className="nota">
              {A.parar_ou_cancelar}
              {cancela ? "" : ` ${A.quem_cancela}`}
            </p>
          ) : null}
        </div>
      ) : null}
      <Historia ctx={ctx} e={e} />
      {cancelando ? (
        <Confirmar
          e={e}
          fechar={() => setCancelando(false)}
          cancelar={() => {
            setCancelando(false);
            void agir(async () => {
              await fonte.cancelar(e.id);
              return T.recibos.cancelado;
            });
          }}
        />
      ) : null}
    </>
  );
}

// O aviso do ponto em que o estudo está. Estudo parado diz por quê; se pede dinheiro novo, mostra os passos que faltam.
function Situacao({ ctx, e, children }: { ctx: Contexto; e: Estudo; children: ReactNode }) {
  const V = T.avisos;
  const fase = faseDo(e);
  if (e.situacao === "parado") {
    const motivo = e.parada_motivo ?? "";
    const texto = doDicionario<{ titulo: string; texto: string }>(T.paradas, motivo) ?? T.paradas.outro;
    const tipo: TipoDeAviso = motivo === "pedido" ? "neutro" : motivo === "limite_mensal" ? "barrado" : motivo === "operacao_desligada" ? "espera" : doDicionario(T.motivos, motivo) ? "decide" : "barrado";
    const feitos = { sem_conta: 0, conta_vencida: 0, espera_ok: 1, pode_comecar: 2 }[fase as string] ?? 0;
    const pedeDinheiro = fase !== "pode_comecar" || tipo === "decide";
    return (
      <Aviso tipo={tipo} titulo={texto.titulo} texto={motivo === "limite_mensal" && ctx.gasto ? `${texto.texto} ${preencher(T.restam, { livre: usd(livreNoMes(ctx.gasto)) })}` : texto.texto}>
        {pedeDinheiro ? (
          <ol className="passos">
            {T.passos.map((p, i) => (
              <li key={p} className={i < feitos ? "feito" : undefined}>
                {p}
                {i < feitos ? ` (${T.passo_feito})` : ""}
              </li>
            ))}
          </ol>
        ) : null}
        {children}
      </Aviso>
    );
  }
  if (fase === "sem_conta") return <Aviso tipo="decide" {...V.sem_conta}>{children}</Aviso>;
  if (fase === "conta_vencida") return <Aviso tipo="decide" {...V.conta_vencida}>{children}</Aviso>;
  if (fase === "pode_comecar") {
    if (!e.conta_aprovada) return <Aviso tipo="feito" {...V.sem_custo}>{children}</Aviso>;
    return <Aviso tipo="feito" titulo={preencher(V.aprovado.titulo, { teto: usd(e.autorizado_usd ?? 0) })} texto={V.aprovado.texto}>{children}</Aviso>;
  }
  if (fase === "buscando" && !ctx.prontidao.robo_ligado) return <Aviso tipo="espera" {...(e.buscas_encerradas || e.gasto_usd ? V.sem_robo_no_meio : V.sem_robo)} />;
  if (e.situacao === "cancelado")
    return (
      <Aviso tipo="barrado" titulo={V.cancelado.titulo} texto={preencher(V.cancelado.texto, { gasto: usd(e.gasto_usd) })}>
        {podePedir(ctx.nivel) && ctx.prontidao.fornecedor_pronto ? (
          <Acoes>
            <Ligacao para={`/coleta/novo/${e.id}`} ir={ctx.ir} className="botao secundario">
              {T.acoes.igual}
            </Ligacao>
          </Acoes>
        ) : null}
      </Aviso>
    );
  return null;
}

function AvisoDaRecusa({ r }: { r: Recusa }) {
  const R = T.recusas;
  const texto = { limite_mensal: R.limite_mensal, preco_mudou: R.preco_mudou, estimativa_antiga: R.estimativa_antiga, sem_aprovacao: R.sem_aprovacao }[r.motivo] ?? R.outro;
  const numeros = r.motivo === "limite_mensal" && r.livre_usd !== null && r.teto_usd !== null ? ` ${preencher(R.limite_numeros, { livre: usd(r.livre_usd), teto: usd(r.teto_usd) })}` : "";
  return <Aviso tipo="barrado" titulo={texto.titulo} texto={texto.texto + numeros} alerta />;
}

function BlocoConta({ conta, resto }: { conta: Conta; resto: boolean }) {
  const C = T.conta;
  return (
    <section className="coleta-secao" aria-labelledby="coleta-conta">
      <h2 id="coleta-conta">{resto ? C.titulo_resto : C.titulo}</h2>
      <div className="coleta-cifras num">
        <Cifra valor={usd(conta.esperado_usd)} texto={C.provavel} />
        <Cifra valor={usd(conta.maximo_usd)} texto={C.pior} menor />
        <Cifra valor={inteiro(conta.buscas)} texto={conta.buscas === 1 ? C.buscas[0]! : C.buscas[1]!} menor />
      </div>
      <p className="nota">{preencher(C.nota, { n: inteiro(conta.chamadas_max) })}</p>
    </section>
  );
}

function Autorizar({ ctx, conta, retoma, ocupado, autorizar }: { ctx: Contexto; conta: Conta; retoma: boolean; ocupado: boolean; autorizar: (teto: number, comecar: boolean) => Promise<void> }) {
  const K = T.ok;
  const dobro = tetoSugerido(conta.esperado_usd, conta.maximo_usd);
  const [digitado, setDigitado] = useState(() => escreverTeto(dobro));
  const id = useId();
  const g = ctx.gasto;
  const reler = () => void ctx.recarregar();
  if (!g) return <Mes gasto={null} aoTentar={reler} />;
  const livre = livreNoMes(g);
  const teto = lerTeto(digitado, conta.maximo_usd);
  const cabe = teto !== null && teto <= livre + 1e-9;
  const mes = nomeDoMes(g.mes);
  return (
    <section className="coleta-ok" aria-labelledby={`${id}-t`}>
      <h2 id={`${id}-t`}>{K.titulo}</h2>
      <div className="teto">
        <div>
          <label htmlFor={id}>{K.campo}</label>
          <span className="dinheiro">
            <span aria-hidden="true">{K.moeda}</span>
            <input id={id} inputMode="decimal" autoComplete="off" value={digitado} aria-invalid={teto === null} aria-describedby={`${id}-a`} onChange={(ev) => setDigitado(ev.target.value)} />
          </span>
        </div>
        <button type="button" className="atalho" onClick={() => setDigitado(escreverTeto(dobro))}>
          {preencher(K.dobro, { valor: usd(dobro) })}
        </button>
        <button type="button" className="atalho" onClick={() => setDigitado(escreverTeto(conta.maximo_usd))}>
          {preencher(K.pior, { valor: usd(conta.maximo_usd) })}
        </button>
      </div>
      <p className="nota" id={`${id}-a`}>
        {K.ajuda}
      </p>
      {teto === null ? (
        <p className="coleta-problema" role="alert">
          {preencher(K.invalido, { maximo: usd(conta.maximo_usd) })}
        </p>
      ) : (
        <dl className="antes-depois num">
          <dt>{preencher(K.antes, { mes })}</dt>
          <dd>{usd(livre)}</dd>
          <dt>{K.reserva}</dt>
          <dd>{usd(teto)}</dd>
          <dt className="total">{K.depois}</dt>
          <dd className="total">{cabe ? usd(Math.max(livre - teto, 0)) : K.nao_cabe}</dd>
        </dl>
      )}
      {teto !== null && !cabe ? (
        <Aviso tipo="barrado" titulo={K.limite.titulo} texto={preencher(K.limite.texto, { livre: usd(livre), mes, teto: usd(teto), virada: viradaDoMes(g.mes) })} nivel="h3">
          <Acoes>
            <button type="button" className="botao secundario" onClick={reler}>
              {K.reler}
            </button>
          </Acoes>
        </Aviso>
      ) : null}
      <Acoes>
        <button type="button" className="botao" disabled={!cabe || ocupado} onClick={() => teto !== null && void autorizar(teto, true)}>
          {teto === null ? K.sem_valor : preencher(retoma ? K.e_retomar : K.e_comecar, { teto: usd(teto) })}
        </button>
        {/* Estudo parado não reserva valor no mês: um OK sem retomar não guardaria nada, e por isso não se oferece. */}
        {retoma ? null : (
          <button type="button" className="coleta-link" disabled={!cabe || ocupado} onClick={() => teto !== null && void autorizar(teto, false)}>
            {K.so_autorizar}
          </button>
        )}
      </Acoes>
    </section>
  );
}

function Andamento({ e, segue }: { e: Estudo; segue: boolean }) {
  const N = T.andamento;
  return (
    <section className="coleta-secao" aria-labelledby="coleta-andamento">
      <h2 id="coleta-andamento">{N.titulo}</h2>
      <div className="coleta-cifras num">
        <Cifra valor={preencher("{n} de {total}", { n: inteiro(e.buscas_encerradas), total: inteiro(e.buscas) })} texto={N.terminadas} />
        <Cifra valor={usd(e.gasto_usd)} texto={e.autorizado_usd === null ? N.gastos : preencher(N.gastos_de, { teto: usd(e.autorizado_usd) })} menor />
      </div>
      <progress max={Math.max(e.buscas, 1)} value={e.buscas_encerradas} aria-label={N.terminadas} />
      {segue ? <p className="nota">{N.segue}</p> : null}
    </section>
  );
}

function OQueBusca({ ctx, id }: { ctx: Contexto; id: number }) {
  const B = T.busca;
  const { fonte } = ctx;
  const ler = useCallback(() => fonte.lerPedido(id), [fonte, id]);
  return (
    <DetalheQueLe titulo={B.titulo} ler={ler} falha={B.falha}>
      {(p) => (
        <ul className="limites">
          {formularioDe(p).marcas.map((m, i) => {
            const nomes = (molde: string, t: string) => (separar(t).length ? [preencher(molde, { nomes: separar(t).join(", ") })] : []);
            const extras = [...nomes(B.tambem, m.variacoes), ...nomes(B.vozes, m.vozes), ...nomes(B.ignora, m.excluir)];
            return (
              <li key={m.nome}>
                <strong>{m.nome}</strong>
                {i ? "" : ` ${B.marca_do_estudo}`}
                {extras.length ? `; ${extras.join("; ")}` : ""}
              </li>
            );
          })}
        </ul>
      )}
    </DetalheQueLe>
  );
}

function textoDoEvento(v: Evento): string {
  const H = T.historia;
  const molde = doDicionario<string>(H.eventos, v.tipo);
  if (!molde) return H.outro;
  const dinheiro = (k: string) => (Number.isFinite(Number(v.detalhe[k] ?? NaN)) ? usd(Number(v.detalhe[k])) : "?");
  return preencher(molde, {
    esperado: dinheiro("custo_esperado_usd"),
    maximo: dinheiro("custo_maximo_usd"),
    teto: dinheiro("teto_usd"),
    motivo: motivoDe(typeof v.detalhe.motivo === "string" ? v.detalhe.motivo : null),
  });
}
function Historia({ ctx, e }: { ctx: Contexto; e: Estudo }) {
  const { fonte } = ctx;
  // Aberta, a história acompanha: o que muda o estudo também entra nela.
  const versao = [e.id, e.situacao, e.conta?.estimativa, e.conta_aprovada].join();
  const ler = useCallback(() => fonte.listarEventos(Number(versao.split(",")[0])), [fonte, versao]);
  return (
    <DetalheQueLe titulo={T.historia.titulo} ler={ler} falha={T.historia.falha}>
      {(eventos) => (
        <ol className="historia">
          {eventos.map((v, i) => (
            <li key={i}>
              <span className="num">{diaDe(v.quando)}</span>
              <span>
                {textoDoEvento(v)}
                {v.por_email ? <span className="pequeno">{preencher(T.historia.por, { quem: v.por_email })}</span> : null}
              </span>
            </li>
          ))}
        </ol>
      )}
    </DetalheQueLe>
  );
}

function Confirmar({ e, fechar, cancelar }: { e: Estudo; fechar: () => void; cancelar: () => void }) {
  const D = T.dialogo;
  const caixa = useRef<HTMLDialogElement>(null);
  const seguro = useRef<HTMLButtonElement>(null);
  const id = useId();
  useEffect(() => {
    const quem = document.activeElement;
    caixa.current?.showModal();
    seguro.current?.focus(); // Enter logo depois de abrir não pode cancelar
    return () => {
      if (quem instanceof HTMLElement) quem.focus(); // sai do documento aberto: o navegador não devolve o foco sozinho
    };
  }, []);
  // O resto do OK só existe se houve OK; e a pausa, só em estudo que anda.
  const itens = D.itens.filter((_, i) => (i !== 2 || e.autorizado_usd !== null) && (i !== 3 || e.situacao === "rodando" || e.situacao === "aprovado"));
  return (
    <dialog ref={caixa} className="coleta-dialogo" aria-labelledby={id} onClose={fechar}>
      <h2 id={id}>{preencher(D.titulo, { estudo: e.titulo })}</h2>
      <p>{D.sem_volta}</p>
      <ul>
        {itens.map((i) => (
          <li key={i}>{preencher(i, { gasto: usd(e.gasto_usd) })}</li>
        ))}
      </ul>
      <Acoes>
        <button type="button" className="botao secundario" ref={seguro} onClick={fechar}>
          {D.manter}
        </button>
        <button type="button" className="botao perigo" onClick={cancelar}>
          {D.cancelar}
        </button>
      </Acoes>
    </dialog>
  );
}

