import { useEffect, useId, useRef, useState, type FormEvent, type ReactNode } from "react";
import type { Fonte } from "../fonte";
import { hojeEmSaoPaulo } from "../links/lancamento";
import { ddmmaaaa, preencher } from "../painel/numeros";
import {
  conferirConversa,
  conferirEdicao,
  conferirReuniao,
  erroDaEdicao,
  LIMITES,
  rascunhoDoItem,
  type DadosDaConversa,
  type DadosDaReuniao,
  type ErroDaEdicao,
  type RascunhoDaEdicao,
} from "./edicao";
import type { Abertura, DadosDaAbertura, RelacionamentoCriado } from "./aberturas";
import type { Textos } from "./painel";
import type { ItemDeRelacionamento } from "./relacionamentos";

// Os formulários dos Relacionamentos: editar próximo passo, promessa, dono, retomada e situação, registrar uma conversa
// (MOT-510), criar o relacionamento de uma abertura (MOT-561) e marcar a reunião que não aconteceu (MOT-569). Conflito de
// versão e relacionamento indisponível oferecem recarregar a lista; o que a pessoa escreveu fica no formulário até ela
// decidir.

type E = Textos["relacionamentos"]["edicao"];
type Problemas = Record<string, keyof E["problemas"] | undefined>;

interface Comum {
  T: Textos;
  fonte: Fonte;
  aoCancelar: () => void;
  aoRecarregar: () => void;
}

type DoItem = Comum & { item: ItemDeRelacionamento };

export function FormularioDeEdicao({ aoGravar, ...p }: DoItem & { aoGravar: (situacao: string) => void }) {
  const E = p.T.relacionamentos.edicao;
  const [r, setR] = useState<RascunhoDaEdicao>(() => rascunhoDoItem(p.item));
  const mudar = (campo: keyof RascunhoDaEdicao) => (valor: string) => setR((atual) => ({ ...atual, [campo]: valor }));
  return (
    <Moldura
      {...p}
      nome={p.item.nome}
      titulo={E.titulo_editar}
      enviar={() => {
        const c = conferirEdicao(r);
        if (!c.ok) return c.problemas;
        return async () => {
          await p.fonte.gravarRelacionamento(p.item.relacionamento, p.item.versao_do_registro!, c.dados);
          aoGravar(c.dados.situacao);
        };
      }}
    >
      {(problemas) => (
        <>
          <Escolha E={E} rotulo={E.situacao} opcoes={E.situacoes} valor={r.situacao} mudar={mudar("situacao")} />
          <Texto E={E} rotulo={E.proximo_passo} valor={r.proximo_passo} mudar={mudar("proximo_passo")} max={LIMITES.proximo_passo} problema={problemas.proximo_passo} />
          <Texto E={E} rotulo={E.prometido} valor={r.prometido} mudar={mudar("prometido")} max={LIMITES.prometido} problema={problemas.prometido} />
          <Entrada E={E} rotulo={E.dono} ajuda={E.dono_ajuda} valor={r.responsavel} mudar={mudar("responsavel")} max={LIMITES.responsavel} problema={problemas.responsavel} />
          <Escolha E={E} rotulo={E.retomada} opcoes={E.retomadas} valor={r.retomada} mudar={mudar("retomada")} />
          {r.retomada === "dia" ? <Entrada E={E} tipo="date" rotulo={E.dia} valor={r.dia} mudar={mudar("dia")} problema={problemas.dia} /> : null}
          {r.retomada === "mes" ? <Entrada E={E} tipo="month" rotulo={E.mes} ajuda={E.mes_ajuda} valor={r.mes} mudar={mudar("mes")} problema={problemas.mes} /> : null}
        </>
      )}
    </Moldura>
  );
}

export function FormularioDeConversa({ aoGravar, ...p }: DoItem & { aoGravar: () => void }) {
  const R = p.T.relacionamentos;
  const E = R.edicao;
  const [c, setC] = useState<DadosDaConversa>(() => ({ dia: hojeEmSaoPaulo(), canal: "", resumo: "" }));
  const mudar = (campo: keyof DadosDaConversa) => (valor: string) => setC((atual) => ({ ...atual, [campo]: valor }));
  return (
    <Moldura
      {...p}
      nome={p.item.nome}
      titulo={E.titulo_registrar}
      enviar={() => {
        const conferida = conferirConversa(c, hojeEmSaoPaulo());
        if (!conferida.ok) return conferida.problemas;
        return async () => {
          await p.fonte.registrarInteracao(p.item.relacionamento, conferida.dados);
          aoGravar();
        };
      }}
    >
      {(problemas) => (
        <>
          <Entrada E={E} tipo="date" rotulo={E.conversa_dia} valor={c.dia} mudar={mudar("dia")} problema={problemas.dia} />
          <Escolha E={E} rotulo={E.canal} opcoes={[["", E.canal_vazio], ...R.canais]} valor={c.canal} mudar={mudar("canal")} problema={problemas.canal} />
          <Texto E={E} rotulo={E.resumo} ajuda={E.resumo_ajuda} valor={c.resumo} mudar={mudar("resumo")} max={LIMITES.resumo} problema={problemas.resumo} />
        </>
      )}
    </Moldura>
  );
}

// A reunião que não aconteceu (MOT-569). O próximo passo começa vazio de propósito: o de antes era o da reunião, e a ajuda
// mostra o que vai ser trocado. O banco devolve false quando marcou a reunião e não gravou o próximo passo (a pessoa pediu
// para sair no meio): o aviso não diz o motivo.
export function FormularioDaReuniao({ aoGravar, lida, ...p }: DoItem & { lida: Pick<DadosDaReuniao, "reuniao" | "situacao_lida">; aoGravar: (dia: string | null) => void }) {
  const R = p.T.relacionamentos;
  const E = R.edicao;
  const N = R.reuniao_nao;
  const [r, setR] = useState<DadosDaReuniao>(() => ({ ...lida, motivo: "", proximo_passo: "", retomar_em: "" }));
  const mudar = (campo: "motivo" | "proximo_passo" | "retomar_em") => (valor: string) => setR((atual) => ({ ...atual, [campo]: valor }));
  const antes = p.item.proximo_passo;
  return (
    <Moldura
      {...p}
      nome={p.item.nome}
      titulo={N.titulo}
      indisponivel={N.indisponivel}
      enviar={() => {
        const c = conferirReuniao(r, hojeEmSaoPaulo(), p.item.reuniao_em);
        if (!c.ok) return c.problemas;
        return async () => {
          const voltou = await p.fonte.marcarReuniaoNaoRealizada(p.item.relacionamento, p.item.versao_do_registro!, c.dados);
          aoGravar(voltou ? c.dados.retomar_em : null);
        };
      }}
    >
      {(problemas) => (
        <>
          <Escolha
            E={E}
            rotulo={N.motivo}
            ajuda={p.item.reuniao_em ? preencher(N.dia_da_reuniao, { dia: ddmmaaaa(p.item.reuniao_em) }) : N.reuniao_sem_data}
            opcoes={[["", N.motivo_vazio], ...N.motivos]}
            valor={r.motivo}
            mudar={mudar("motivo")}
            problema={problemas.motivo}
          />
          <Entrada E={E} tipo="date" rotulo={E.dia} ajuda={N.dia_ajuda} valor={r.retomar_em} mudar={mudar("retomar_em")} problema={problemas.retomar_em} />
          <Texto
            E={E}
            rotulo={E.proximo_passo}
            ajuda={antes === null ? undefined : preencher(N.passo_ajuda, { texto: antes })}
            valor={r.proximo_passo}
            mudar={mudar("proximo_passo")}
            max={LIMITES.proximo_passo}
            problema={problemas.proximo_passo}
          />
        </>
      )}
    </Moldura>
  );
}

// O motivo é opcional e já vem em "indicou" quando a resposta foi uma indicação (decisão do Felipe, 24/12/2026).
export function FormularioDaAbertura({
  aoGravar,
  abertura,
  situacao,
  ...p
}: Comum & { abertura: Abertura; situacao: DadosDaAbertura["situacao"]; aoGravar: (r: RelacionamentoCriado) => void }) {
  const R = p.T.relacionamentos;
  const A = R.aberturas;
  const [motivo, setMotivo] = useState(abertura.interesse === "indicou" ? "indicou" : "");
  return (
    <Moldura
      {...p}
      nome={abertura.nome}
      titulo={situacao === "retomar" ? A.titulo_criar : A.titulo_guardar}
      indisponivel={A.indisponivel}
      enviar={() => async () => aoGravar(await p.fonte.criarRelacionamento(abertura.inscricao, { situacao, motivo: motivo || null }))}
    >
      {() => <Escolha E={R.edicao} rotulo={A.motivo} ajuda={A.motivo_ajuda} opcoes={[["", A.motivo_vazio], ...R.motivos]} valor={motivo} mudar={setMotivo} />}
    </Moldura>
  );
}

// O que os quatro têm em comum: conferir, gravar uma vez só, mostrar a recusa e levar o foco ao formulário quando ele abre.
function Moldura({
  T,
  nome: pessoa,
  titulo,
  indisponivel,
  enviar,
  aoCancelar,
  aoRecarregar,
  children,
}: Omit<Comum, "fonte"> & { nome: string | null; titulo: string; indisponivel?: string; enviar: () => Problemas | (() => Promise<void>); children: (problemas: Problemas) => ReactNode }) {
  const E = T.relacionamentos.edicao;
  const [problemas, setProblemas] = useState<Problemas>({});
  const [erro, setErro] = useState<ErroDaEdicao | null>(null);
  const [gravando, setGravando] = useState(false);
  const cabeca = useRef<HTMLHeadingElement>(null);
  const refErro = useRef<HTMLParagraphElement>(null);
  useEffect(() => cabeca.current?.focus(), []);
  // O botão de gravar fica desabilitado durante a gravação e perde o foco: na recusa, ele vai para o aviso.
  useEffect(() => {
    if (erro) refErro.current?.focus();
  }, [erro]);

  async function submeter(e: FormEvent) {
    e.preventDefault();
    if (gravando) return;
    setErro(null);
    const pronto = enviar();
    if (typeof pronto !== "function") return setProblemas(pronto);
    setProblemas({});
    setGravando(true);
    try {
      await pronto();
    } catch (falha) {
      setGravando(false);
      setErro(erroDaEdicao(falha));
    }
  }

  const nome = preencher(titulo, { nome: pessoa ?? E.sem_nome });
  // Depois destas duas recusas, gravar de novo daria o mesmo erro: só recarregar resolve.
  const precisaRecarregar = erro === "conflito" || erro === "indisponivel";
  return (
    <form className="formulario-materia formulario-relacionamento" onSubmit={submeter} aria-label={nome} noValidate>
      <h3 ref={cabeca} tabIndex={-1}>
        {nome}
      </h3>
      <div className="campos-materia">{children(problemas)}</div>
      {erro ? (
        <p className="erro-formulario" role="alert" tabIndex={-1} ref={refErro}>
          {(erro === "indisponivel" && indisponivel) || E.erros[erro]}
        </p>
      ) : null}
      <div className="acoes-formulario">
        {precisaRecarregar ? (
          <button type="button" className="botao" onClick={aoRecarregar}>
            {E.recarregar}
          </button>
        ) : (
          <button type="submit" className="botao" disabled={gravando}>
            {gravando ? E.gravando : E.gravar}
          </button>
        )}
        <button type="button" className="botao secundario" onClick={aoCancelar} disabled={gravando}>
          {E.cancelar}
        </button>
      </div>
    </form>
  );
}

interface DoCampo {
  E: E;
  rotulo: string;
  valor: string;
  mudar: (valor: string) => void;
  ajuda?: string;
  problema?: keyof E["problemas"];
}

function Campo({ E, rotulo, ajuda, problema, largo, children }: Omit<DoCampo, "valor" | "mudar"> & { largo?: boolean; children: (id: string, descrito: string | undefined) => ReactNode }) {
  const id = useId();
  const descrito = [ajuda ? `${id}-ajuda` : "", problema ? `${id}-problema` : ""].filter(Boolean).join(" ") || undefined;
  return (
    <span className={largo ? "campo largo" : "campo"}>
      <label htmlFor={id}>{rotulo}</label>
      {children(id, descrito)}
      {ajuda ? (
        <span id={`${id}-ajuda`} className="pequeno ajuda">
          {ajuda}
        </span>
      ) : null}
      {problema ? (
        <span id={`${id}-problema`} className="pequeno problema">
          {E.problemas[problema]}
        </span>
      ) : null}
    </span>
  );
}

function Texto({ valor, mudar, max, ...c }: DoCampo & { max: number }) {
  return (
    <Campo {...c} largo>
      {(id, descrito) => (
        <textarea id={id} rows={3} maxLength={max} value={valor} aria-describedby={descrito} aria-invalid={!!c.problema} onChange={(e) => mudar(e.target.value)} />
      )}
    </Campo>
  );
}

function Entrada({ valor, mudar, max, tipo = "text", ...c }: DoCampo & { max?: number; tipo?: "text" | "date" | "month" }) {
  return (
    <Campo {...c}>
      {(id, descrito) => (
        <input id={id} type={tipo} maxLength={max} value={valor} aria-describedby={descrito} aria-invalid={!!c.problema} onChange={(e) => mudar(e.target.value)} />
      )}
    </Campo>
  );
}

function Escolha({ valor, mudar, opcoes, ...c }: DoCampo & { opcoes: string[][] }) {
  return (
    <Campo {...c}>
      {(id, descrito) => (
        <select id={id} value={valor} aria-describedby={descrito} aria-invalid={!!c.problema} onChange={(e) => mudar(e.target.value)}>
          {opcoes.map(([chave, texto]) => (
            <option key={chave} value={chave}>
              {texto}
            </option>
          ))}
        </select>
      )}
    </Campo>
  );
}
