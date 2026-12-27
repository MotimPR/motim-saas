import { useCallback, useId, useRef, useState, type FormEvent, type ReactNode } from "react";
import type { Estudo, FonteDaColeta } from "./fonteColeta";
import { Acoes, Aviso, preencher, Tentar, useAcao, useLeitura, useNaTela, type Contexto } from "./pecas";
import { faseDo, formularioDe, formularioVazio, hojeEmSaoPaulo, marcaVazia, MAX_MARCAS, montarPedido, podeCancelar, podePedir, type Formulario, type MarcaDoPedido, type Problemas } from "./regras";
import T from "./textos.json";

// Pedir um estudo. O pedido entra em rascunho e a conta sai logo em seguida; nada é buscado nem pago aqui.

const P = T.pedido;
const semComecar = (e: Estudo) => e.situacao === "rascunho" || e.situacao === "estimado";

export function TelaDoPedido({ ctx, igual, antigo }: { ctx: Contexto; igual: number | null; antigo: Estudo | null }) {
  if (!podePedir(ctx.nivel)) return <Aviso tipo="barrado" {...P.sem_permissao} alerta />;
  if (!ctx.prontidao.fornecedor_pronto) return <Aviso tipo="espera" {...T.portas.sem_fornecedor} alerta />;
  // Só se corrige o que ainda não começou: nos outros casos, o endereço de corrigir vira um pedido igual, e nada é cancelado.
  const troca = antigo && semComecar(antigo) && podeCancelar(ctx.nivel, antigo) ? antigo.id : null;
  if (igual === null) return <Formular ctx={ctx} inicial={formularioVazio(hojeEmSaoPaulo())} troca={null} />;
  return <DeOutro ctx={ctx} id={igual} troca={troca} />;
}

function DeOutro({ ctx, id, troca }: { ctx: Contexto; id: number; troca: number | null }) {
  const { fonte } = ctx;
  const [leitura, tentar] = useLeitura(useCallback(() => fonte.lerPedido(id), [fonte, id]));
  if (leitura.tipo === "carregando") return <p>{T.carregando}</p>;
  if (leitura.tipo !== "pronto") return <Aviso tipo="falha" {...P.falha} alerta><Tentar aoTentar={tentar} /></Aviso>;
  return <Formular ctx={ctx} inicial={formularioDe(leitura.dado)} troca={troca} />;
}

/** Cancela o pedido antigo só se ele ainda não começou: alguém pode ter autorizado enquanto a pessoa corrigia. */
async function cancelarAntigo(fonte: FonteDaColeta, id: number): Promise<boolean> {
  try {
    const agora = (await fonte.listarEstudos()).find((e) => e.id === id);
    if (!agora || !semComecar(agora) || faseDo(agora) === "encerrado") return agora?.situacao === "cancelado";
    await fonte.cancelar(id);
    return true;
  } catch {
    return false;
  }
}

type MarcaNaTela = MarcaDoPedido & { chave: number };

function Formular({ ctx, inicial, troca }: { ctx: Contexto; inicial: Formulario; troca: number | null }) {
  const { fonte, ir, recarregar } = ctx;
  const { ocupado, erro, rodar } = useAcao({ frases: T.erros_do_pedido });
  const naTela = useNaTela();
  const proxima = useRef(inicial.marcas.length);
  const [marcas, setMarcas] = useState<MarcaNaTela[]>(() => inicial.marcas.map((m, chave) => ({ ...m, chave })));
  const [f, setF] = useState(inicial);
  const [problemas, setProblemas] = useState<Problemas>({});
  const id = useId();
  const mudar = (chave: number, parte: Partial<MarcaDoPedido>) => setMarcas((ms) => ms.map((m) => (m.chave === chave ? { ...m, ...parte } : m)));
  const [principal, ...concorrentes] = marcas;
  const mesDeHoje = hojeEmSaoPaulo().slice(0, 7);

  const enviar = (ev: FormEvent) => {
    ev.preventDefault();
    const r = montarPedido({ ...f, marcas }, hojeEmSaoPaulo());
    if ("problemas" in r) {
      setProblemas(r.problemas);
      // O foco vai para o primeiro campo com problema, na ordem da tela.
      const campo = r.problemas.nome ? "nome" : r.problemas.repetida || r.problemas.termos ? "concorrentes" : r.problemas.periodo ? "de" : "noticias";
      document.getElementById(`${id}-${campo}`)?.focus();
      return;
    }
    setProblemas({});
    void rodar(async () => {
      const novo = await fonte.pedir(r.pedido);
      // Daqui em diante o pedido existe: falha nos próximos passos se conta na tela dele, e não convida a pedir de novo.
      const avisos: string[] = [];
      let calculado = true;
      try {
        await fonte.planejar(novo);
      } catch {
        calculado = false;
        avisos.push(T.recibos.sem_custo);
      }
      if (troca !== null) avisos.push((await cancelarAntigo(fonte, troca)) ? T.recibos.corrigido : T.recibos.antigo_ficou);
      if (calculado) avisos.push(T.recibos.calculado);
      // Quem já saiu do formulário não é levado de volta: o estudo novo aparece na lista.
      if (naTela.current) ir(`/coleta/${novo}`, avisos.join(" "));
      else await recarregar();
    });
  };

  return (
    <form className="coleta-pedido" onSubmit={enviar} noValidate>
      <h2>{troca === null ? P.titulo : P.titulo_corrigir}</h2>
      <p>{P.intro}</p>
      {troca === null ? null : <p>{P.intro_corrigir}</p>}

      <fieldset>
        <legend>{P.marca}</legend>
        <Campo id={`${id}-nome`} rotulo={P.nome} valor={principal!.nome} mudar={(nome) => mudar(principal!.chave, { nome })} problema={problemas.nome} max={120} />
        <Extras m={principal!} mudar={mudar} />
      </fieldset>

      <fieldset id={`${id}-concorrentes`} tabIndex={-1}>
        <legend>{P.concorrentes}</legend>
        <p className="ajuda">{P.concorrentes_ajuda}</p>
        <Problema texto={problemas.repetida} />
        <Problema texto={problemas.termos} />
        {concorrentes.map((m, i) => (
          <div key={m.chave} className="concorrente">
            <div className="linha-nome">
              <Campo rotulo={preencher(P.concorrente, { n: String(i + 1) })} valor={m.nome} mudar={(nome) => mudar(m.chave, { nome })} max={120} />
              <button
                type="button"
                className="coleta-link"
                aria-label={preencher(P.tirar_rotulo, { n: String(i + 1) })}
                onClick={() => {
                  setMarcas((ms) => ms.filter((x) => x.chave !== m.chave));
                  document.getElementById(`${id}-concorrentes`)?.focus();
                }}
              >
                {P.tirar}
              </button>
            </div>
            <details className="detalhe" open={Boolean(m.variacoes || m.vozes || m.excluir) || undefined}>
              <summary>{P.mais_campos}</summary>
              <Extras m={m} mudar={mudar} />
            </details>
          </div>
        ))}
        {marcas.length < MAX_MARCAS ? (
          <Acoes>
            <button type="button" className="botao secundario" onClick={() => setMarcas((ms) => [...ms, { ...marcaVazia(), chave: proxima.current++ }])}>
              {P.acrescentar}
            </button>
          </Acoes>
        ) : (
          <p className="ajuda">{P.maximo}</p>
        )}
      </fieldset>

      <fieldset>
        <legend>{P.periodo}</legend>
        <div className="dupla">
          <Campo id={`${id}-de`} rotulo={P.de} tipo="month" valor={f.de} max={mesDeHoje} mudar={(de) => setF({ ...f, de })} problema={problemas.periodo} />
          <Campo rotulo={P.ate} tipo="month" valor={f.ate} max={mesDeHoje} mudar={(ate) => setF({ ...f, ate })} />
        </div>
        <p className="ajuda">{P.periodo_ajuda}</p>
      </fieldset>

      <fieldset>
        <legend>{P.onde}</legend>
        <Problema texto={problemas.onde} />
        <Opcao id={`${id}-noticias`} rotulo={P.noticias} ajuda={P.noticias_ajuda} marcada={f.noticias} mudar={(noticias) => setF({ ...f, noticias })} />
        <Opcao id={`${id}-geral`} rotulo={P.geral} ajuda={P.geral_ajuda} marcada={f.geral} mudar={(geral) => setF({ ...f, geral })} />
        <p className="ajuda">{P.onde_ajuda}</p>
      </fieldset>

      <Problema texto={erro} />
      <Acoes>
        <button type="submit" className="botao" disabled={ocupado}>
          {P.calcular}
        </button>
        <span className="ajuda">{P.calcular_ajuda}</span>
      </Acoes>
    </form>
  );
}

const Problema = ({ texto, id }: { texto: string | undefined; id?: string }) =>
  texto ? (
    <p className="coleta-problema" role="alert" id={id}>
      {texto}
    </p>
  ) : null;

function Campo({ id: dado, rotulo, valor, mudar, ajuda, problema, max, tipo = "text" }: {
  id?: string; rotulo: string; valor: string; mudar: (v: string) => void; ajuda?: string; problema?: string; max?: number | string; tipo?: "text" | "month";
}) {
  const proprio = useId();
  const id = dado ?? proprio;
  const descricao = [ajuda ? `${id}-a` : "", problema ? `${id}-p` : ""].filter(Boolean).join(" ");
  const limite = tipo === "month" ? { max } : { maxLength: max as number | undefined };
  return (
    <div className="campo">
      <label htmlFor={id}>{rotulo}</label>
      <input id={id} type={tipo} autoComplete="off" value={valor} {...limite} aria-invalid={problema ? true : undefined} aria-describedby={descricao || undefined} onChange={(ev) => mudar(ev.target.value)} />
      {ajuda ? (
        <p className="ajuda" id={`${id}-a`}>
          {ajuda}
        </p>
      ) : null}
      <Problema texto={problema} id={`${id}-p`} />
    </div>
  );
}

function Extras({ m, mudar }: { m: MarcaNaTela; mudar: (chave: number, parte: Partial<MarcaDoPedido>) => void }) {
  return (
    <>
      <Campo rotulo={P.variacoes} ajuda={P.variacoes_ajuda} valor={m.variacoes} mudar={(variacoes) => mudar(m.chave, { variacoes })} />
      <div className="dupla">
        <Campo rotulo={P.vozes} ajuda={P.vozes_ajuda} valor={m.vozes} mudar={(vozes) => mudar(m.chave, { vozes })} />
        <Campo rotulo={P.excluir} ajuda={P.excluir_ajuda} valor={m.excluir} mudar={(excluir) => mudar(m.chave, { excluir })} />
      </div>
    </>
  );
}

function Opcao({ id, rotulo, ajuda, marcada, mudar }: { id: string; rotulo: ReactNode; ajuda: string; marcada: boolean; mudar: (v: boolean) => void }) {
  return (
    <div className="opcao">
      <input id={id} type="checkbox" checked={marcada} aria-describedby={`${id}-a`} onChange={(ev) => mudar(ev.target.checked)} />
      <div>
        <label htmlFor={id}>{rotulo}</label>
        <p className="ajuda" id={`${id}-a`}>
          {ajuda}
        </p>
      </div>
    </div>
  );
}
