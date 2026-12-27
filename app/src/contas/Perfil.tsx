import { useEffect, useRef, useState, type ReactNode } from "react";
import { Falha, LinkInterno, Valor, type Ir } from "../eventos/pecas";
import type { Mudanca } from "../eventos/regras";
import { preencher } from "../painel/numeros";
import { useFocoDepoisDeGravar } from "./foco";
import type { FonteDeContas } from "./fonteContas";
import { PortaVozesDaConta } from "./PortaVozesDaConta";
import {
  CAMPOS, Conflito, conferirHistorico, ENDERECO, enderecoDa, fraseDoErro, linhasDaMudanca, quemMudou, seloDoPerfil, valorDe, vazioDe, type Conta,
} from "./regras";
import T from "./textos.json";

// A página de uma conta: o perfil, com o aviso de rascunho até alguém conferir, os porta-vozes e a história do perfil.
const X = T.conta;

export function Perfil({ conta: c, fonte, ir, avisar, conferir, atender }: {
  conta: Conta;
  fonte: FonteDeContas;
  ir: Ir;
  avisar: (frase: string) => void;
  conferir: () => Promise<void>;
  atender: () => Promise<void>;
}) {
  const [gravando, setGravando] = useState(false);
  const [erro, setErro] = useState("");
  const [conflito, setConflito] = useState<{ pedido: "confirmar" | "atender"; mudancas: Mudanca[] } | null>(null);
  const rascunho = c.conferido_em === null;
  const nome = useRef<HTMLHeadingElement>(null);
  useFocoDepoisDeGravar(gravando, nome); // confirmar e se indicar tiram o botão da tela

  async function rodar(pedido: "confirmar" | "atender", fazer: () => Promise<void>) {
    setErro("");
    setConflito(null);
    setGravando(true);
    try {
      await fazer();
    } catch (falha) {
      if (falha instanceof Conflito) setConflito({ pedido, mudancas: falha.mudancas });
      else setErro(fraseDoErro(falha));
    } finally {
      setGravando(false);
    }
  }

  // O que ainda dá para fazer depende do que a outra pessoa gravou: o botão do pedido pode ter saído da tela.
  const N = T.conflito;
  const eAgora = { confirmar: rascunho ? N.confirmar : N.ja_conferido, atender: c.quem_atende === null ? N.atender : preencher(N.outro_atende, { pessoa: c.quem_atende }) };

  return (
    <article>
      <p className="eventos-voltar">
        <LinkInterno para={ENDERECO} ir={ir}>
          {X.voltar}
        </LinkInterno>
      </p>
      <h2 ref={nome} tabIndex={-1}>
        {c.nome}
      </h2>
      <p className={rascunho ? "contas-selo rascunho" : "contas-selo"}>{seloDoPerfil(c)}</p>
      {erro ? <Falha frase={erro} /> : null}
      {conflito ? (
        <OQueMudou mudancas={conflito.mudancas}>
          <p>{eAgora[conflito.pedido]}</p>
        </OQueMudou>
      ) : null}
      <p className="eventos-acoes">
        {rascunho ? (
          <button type="button" className="botao" disabled={gravando} onClick={() => (c.setores ? void rodar("confirmar", conferir) : setErro(T.perfil.sem_setor))}>
            {gravando ? X.gravando : T.perfil.confirmar}
          </button>
        ) : null}
        <button type="button" className={rascunho ? "botao secundario" : "botao"} disabled={gravando} onClick={() => ir(`${enderecoDa(c.marca)}/corrigir`)}>
          {X.corrigir}
        </button>
        {c.quem_atende === null ? (
          <button type="button" className="botao secundario" disabled={gravando} onClick={() => void rodar("atender", atender)}>
            {gravando ? X.gravando : X.atendo}
          </button>
        ) : null}
      </p>

      <section aria-labelledby="co-perfil">
        <h3 id="co-perfil">{X.perfil}</h3>
        <dl className="eventos-dados">
          {CAMPOS.map((campo) => (
            <div key={campo}>
              <dt>{T.campos[campo]}</dt>
              <dd>
                <Valor v={valorDe(campo, c[campo])} vazio={vazioDe(campo)} />
              </dd>
            </div>
          ))}
        </dl>
      </section>

      <PortaVozesDaConta marca={c.marca} fonte={fonte} avisar={avisar} />
      <Historico conta={c} fonte={fonte} />
    </article>
  );
}

/** O que outra pessoa gravou depois que a tela foi aberta. */
export function OQueMudou({ mudancas, children }: { mudancas: Mudanca[]; children: ReactNode }) {
  return (
    <div className="contas-conflito" role="alert">
      <p>
        <strong>{T.conflito.titulo}</strong>
      </p>
      {mudancas.length ? (
        <>
          <p>{T.conflito.mudou}</p>
          <Mudancas mudancas={mudancas} />
        </>
      ) : (
        <p>{T.conflito.nada}</p>
      )}
      {children}
    </div>
  );
}

function Mudancas({ mudancas }: { mudancas: Mudanca[] }) {
  return (
    <ol className="eventos-historico">
      {mudancas.map((m, i) => (
        <li key={i}>
          <span className="pequeno num">{quemMudou(m)}</span>
          {linhasDaMudanca(m).map((linha) => (
            <p key={linha}>{linha}</p>
          ))}
        </li>
      ))}
    </ol>
  );
}

function Historico({ conta, fonte }: { conta: Conta; fonte: FonteDeContas }) {
  const [mudancas, setMudancas] = useState<Mudanca[] | null>(null);
  const [falhou, setFalhou] = useState(false);
  const [tentativa, setTentativa] = useState(0);
  useEffect(() => {
    let vale = true;
    fonte.historico(conta.marca).then(conferirHistorico).then(
      (m) => vale && (setMudancas(m), setFalhou(false)),
      () => vale && setFalhou(true),
    );
    return () => void (vale = false);
  }, [fonte, conta.marca, conta.versao, tentativa]);
  const H = T.historico;
  return (
    <section aria-labelledby="co-historico">
      <h3 id="co-historico">{X.historico}</h3>
      {falhou ? (
        <Falha frase={H.falhou} aoTentar={() => setTentativa((n) => n + 1)} />
      ) : !mudancas ? (
        <p className="eventos-espera">{H.carregando}</p>
      ) : !mudancas.length ? (
        <p>{H.nenhuma}</p>
      ) : (
        <Mudancas mudancas={[...mudancas].reverse()} />
      )}
    </section>
  );
}
