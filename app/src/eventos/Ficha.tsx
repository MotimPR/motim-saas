import { useEffect, useRef, useState, type FormEvent, type ReactNode } from "react";
import { ddmmaaaa, doDicionario, preencher } from "../painel/numeros";
import type { FonteDeEventos } from "./fonteEventos";
import { Campo, Falha, LinkExterno, LinkInterno, Valor, type Ir } from "./pecas";
import {
  conferirHistorico, diaEHora, erroDeGravacao, nomeDaModalidade, nomeDaPorta, nomeDaSituacao, nomeDoPerfil, quandoE, valorDoHistorico, type Evento,
  type Mudanca,
} from "./regras";
import T from "./textos.json";

// A ficha de um evento: por onde se entra, até quando, de onde veio a informação e quem mudou o quê.
const X = T.ficha;
const C = T.campos;

export function Ficha({ evento: e, fonte, ir, acompanhar, excluir, restaurar }: {
  evento: Evento;
  fonte: FonteDeEventos;
  ir: Ir;
  acompanhar: (sim: boolean) => Promise<void>;
  excluir: (motivo: string) => Promise<void>;
  restaurar: () => Promise<void>;
}) {
  const [gravando, setGravando] = useState(false);
  const [erro, setErro] = useState<{ frase: string; id?: number } | null>(null);
  const [excluindo, setExcluindo] = useState(false);
  const [motivo, setMotivo] = useState("");
  const campoDoMotivo = useRef<HTMLTextAreaElement>(null);
  useEffect(() => {
    if (excluindo) campoDoMotivo.current?.focus();
  }, [excluindo]);

  async function rodar(fazer: () => Promise<void>) {
    if (gravando) return;
    setErro(null);
    setGravando(true);
    try {
      await fazer();
      setExcluindo(false);
      setMotivo("");
    } catch (falha) {
      setErro(erroDeGravacao(falha));
    } finally {
      setGravando(false);
    }
  }
  const motivoCurto = motivo.replace(/\s+/g, " ").trim().length < 3;

  return (
    <article className="eventos-ficha">
      <p className="eventos-voltar">
        <LinkInterno para="/porta-vozes" ir={ir}>
          {X.voltar}
        </LinkInterno>
      </p>
      <h2>{e.nome}</h2>
      <p className="eventos-quando num">
        <Valor v={quandoE(e)} vazio={T.sem_data} />
      </p>
      {e.excluido_em ? (
        <p className="eventos-excluido">{preencher(X.excluido, { quando: diaEHora(e.excluido_em), motivo: e.motivo_exclusao ?? T.vazio })}</p>
      ) : null}
      {erro ? (
        <Falha frase={erro.frase}>
          {erro.id ? (
            <p>
              <LinkInterno para={`/porta-vozes/${erro.id}`} ir={ir}>
                {T.erros.ver_repetido}
              </LinkInterno>
            </p>
          ) : null}
        </Falha>
      ) : null}
      {excluindo ? (
        <form
          className="formulario-materia"
          onSubmit={(ev: FormEvent) => {
            ev.preventDefault();
            if (!motivoCurto) void rodar(() => excluir(motivo));
          }}
        >
          <div className="campos-materia">
            <Campo rotulo={X.motivo} ajuda={X.motivo_ajuda} largo>
              {(a) => <textarea {...a} ref={campoDoMotivo} rows={2} maxLength={300} value={motivo} onChange={(ev) => setMotivo(ev.target.value)} />}
            </Campo>
          </div>
          <div className="acoes-formulario">
            <button type="submit" className="botao" disabled={gravando || motivoCurto}>
              {gravando ? X.gravando : X.confirmar_excluir}
            </button>
            <button type="button" className="botao secundario" disabled={gravando} onClick={() => setExcluindo(false)}>
              {X.cancelar}
            </button>
          </div>
        </form>
      ) : (
        <p className="eventos-acoes">
          {e.excluido_em ? (
            <button type="button" className="botao" disabled={gravando} onClick={() => void rodar(restaurar)}>
              {gravando ? X.gravando : X.restaurar}
            </button>
          ) : (
            <>
              <button type="button" className="botao" onClick={() => ir(`/porta-vozes/${e.id}/corrigir`)}>
                {X.corrigir}
              </button>
              <button type="button" className="botao secundario" disabled={gravando} onClick={() => void rodar(() => acompanhar(!e.acompanhado))}>
                {gravando ? X.gravando : e.acompanhado ? X.deixar : X.acompanhar}
              </button>
              <button type="button" className="botao secundario" disabled={gravando} onClick={() => setExcluindo(true)}>
                {X.excluir}
              </button>
            </>
          )}
        </p>
      )}

      <section aria-labelledby="ev-porta">
        <h3 id="ev-porta">{X.porta}</h3>
        <dl className="eventos-dados">
          {e.porta ? (
            <>
              <Dado nome={C.porta}>{nomeDaPorta(e.porta)}</Dado>
              <Dado nome={C.porta_situacao}>
                <Valor v={e.porta_situacao && nomeDaSituacao(e.porta_situacao)} vazio={T.vazia} />
              </Dado>
              <Dado nome={C.prazo}>
                <Valor v={e.prazo && ddmmaaaa(e.prazo)} />
              </Dado>
              <Dado nome={C.porta_link}>{e.porta_link ? <LinkExterno url={e.porta_link} /> : <Valor v={null} />}</Dado>
              <Dado nome={C.porta_conferida_em}>
                <Valor v={e.porta_conferida_em && ddmmaaaa(e.porta_conferida_em)} />
              </Dado>
            </>
          ) : (
            <Dado nome={C.porta}>
              <Valor v={null} vazio={e.porta_conferida_em ? preencher(X.porta_procurada, { dia: ddmmaaaa(e.porta_conferida_em) }) : X.porta_nunca} />
            </Dado>
          )}
        </dl>
      </section>

      <section aria-labelledby="ev-evento">
        <h3 id="ev-evento">{X.evento}</h3>
        <dl className="eventos-dados">
          <Dado nome={C.cidade}>
            <Valor v={e.cidade} vazio={e.modalidade === "online" ? T.modalidades.online : T.vazia} />
          </Dado>
          <Dado nome={C.uf}>
            <Valor v={e.uf} vazio={e.modalidade === "online" ? T.modalidades.online : T.vazia} />
          </Dado>
          <Dado nome={C.local}>
            <Valor v={e.local} />
          </Dado>
          <Dado nome={C.modalidade}>
            <Valor v={e.modalidade && nomeDaModalidade(e.modalidade)} vazio={T.vazia} />
          </Dado>
          <Dado nome={C.segmento}>
            <Valor v={e.segmento} />
          </Dado>
          {e.outros_segmentos.length ? <Dado nome={C.outros_segmentos}>{e.outros_segmentos.join("; ")}</Dado> : null}
          <Dado nome={C.formato}>
            <Valor v={e.formato} />
          </Dado>
          <Dado nome={C.perfil}>{nomeDoPerfil(e.perfil)}</Dado>
          <Dado nome={C.organizador}>
            <Valor v={e.organizador} />
          </Dado>
          {e.observacao ? <Dado nome={C.observacao}>{e.observacao}</Dado> : null}
        </dl>
      </section>

      <section aria-labelledby="ev-fonte">
        <h3 id="ev-fonte">{X.fonte}</h3>
        <dl className="eventos-dados">
          <Dado nome={C.link}>
            <LinkExterno url={e.link} />
          </Dado>
          <Dado nome={C.data_origem}>
            <Valor v={e.data_origem} />
          </Dado>
          {e.fontes.length ? <Dado nome={C.fontes}>{e.fontes.join("; ")}</Dado> : null}
        </dl>
      </section>

      <Historico evento={e} fonte={fonte} />
    </article>
  );
}

const Dado = ({ nome, children }: { nome: string; children: ReactNode }) => (
  <div>
    <dt>{nome}</dt>
    <dd>{children}</dd>
  </div>
);

function Historico({ evento, fonte }: { evento: Evento; fonte: FonteDeEventos }) {
  const [mudancas, setMudancas] = useState<Mudanca[] | null>(null);
  const [falhou, setFalhou] = useState(false);
  const [tentativa, setTentativa] = useState(0);
  // o evento é outro objeto a cada gravação: a história relê junto
  useEffect(() => {
    let vale = true;
    fonte.historico(evento.id).then(conferirHistorico).then(
      (m) => vale && (setMudancas(m), setFalhou(false)),
      () => vale && setFalhou(true),
    );
    return () => void (vale = false);
  }, [fonte, evento, tentativa]);
  const H = T.historico;
  return (
    <section aria-labelledby="ev-historico">
      <h3 id="ev-historico">{X.historico}</h3>
      {falhou ? (
        <Falha frase={H.falhou} aoTentar={() => setTentativa((n) => n + 1)} />
      ) : !mudancas ? (
        <p className="eventos-espera">{H.carregando}</p>
      ) : !mudancas.length ? (
        <p>{H.nenhuma}</p>
      ) : (
        <ol className="eventos-historico">
          {[...mudancas].reverse().map((m, i) => (
            <li key={mudancas.length - i}>
              <span className="pequeno num">{preencher(H.por, { quando: diaEHora(m.quando), quem: m.por_email?.split("@")[0] ?? H.ninguem })}</span>
              {m.tipo === "inclusao" ? <p>{H.inclusao}</p> : null}
              {emOrdem(m.campos).map(([campo, { de, para }]) => (
                <p key={campo}>
                  {preencher(H.mudanca, { campo: doDicionario(C, campo) ?? campo, de: valorDoHistorico(campo, de), para: valorDoHistorico(campo, para) })}
                </p>
              ))}
            </li>
          ))}
        </ol>
      )}
    </section>
  );
}

const ORDEM = Object.keys(C);
const emOrdem = (campos: Mudanca["campos"]) => Object.entries(campos).sort((a, b) => ORDEM.indexOf(a[0]) - ORDEM.indexOf(b[0]));
