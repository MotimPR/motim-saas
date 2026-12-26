import { useCallback, useEffect, useRef, useState } from "react";
import "./eventos.css";
import { hojeEmSaoPaulo } from "../links/lancamento";
import { Agenda, POR_VEZ } from "./Agenda";
import { conferirEventos, erroDeGravacao, erroDeLeitura, SEM_FILTRO, type Evento } from "./regras";
import { Excluidos } from "./Excluidos";
import { Ficha } from "./Ficha";
import { Formulario } from "./Formulario";
import type { FonteDeEventos } from "./fonteEventos";
import { Falha, LinkInterno } from "./pecas";
import T from "./textos.json";

// O módulo Porta-vozes, fase 1A: a agenda de eventos (P-MOT-28). Cada tela tem o seu endereço, para dar para mandar o link.
//   /porta-vozes · /porta-vozes/novo · /porta-vozes/excluidos · /porta-vozes/12 · /porta-vozes/12/corrigir
export type Rota = { tela: "agenda" } | { tela: "novo" } | { tela: "excluidos" } | { tela: "ficha" | "corrigir"; id: number };
export function rotaDo(caminho: string): Rota {
  const [, , a = "", b] = caminho.replace(/\/+$/, "").split("/");
  if (a === "novo" || a === "excluidos") return { tela: a };
  return /^[1-9]\d{0,14}$/.test(a) ? { tela: b === "corrigir" ? "corrigir" : "ficha", id: Number(a) } : { tela: "agenda" };
}

interface Dados {
  emUso: Evento[];
  excluidos: Evento[] | null; // nulo enquanto ninguém precisou deles
}

export function PortaVozes({ fonte, hoje = hojeEmSaoPaulo() }: { fonte: FonteDeEventos; hoje?: string }) {
  const [caminho, setCaminho] = useState(() => window.location.pathname);
  const [dados, setDados] = useState<Dados | null>(null);
  const [falha, setFalha] = useState<keyof typeof T.leitura | null>(null);
  const [aviso, setAviso] = useState("");
  // Os filtros ficam aqui para a agenda voltar como estava depois de abrir um evento.
  const [filtros, setFiltros] = useState(SEM_FILTRO);
  const [quantos, setQuantos] = useState(POR_VEZ);
  const ultimo = useRef<number | null>(null); // o evento aberto por último: na volta, o foco cai nele

  const vez = useRef(0);
  const lendo = useRef(0);
  // A tela aberta depende dos excluídos: toda leitura os traz, inclusive a que substitui outra e a que vem depois de uma que falhou.
  const naTela = useRef(false);
  const recarregar = useCallback(
    async (comExcluidos = false): Promise<void> => {
      const esta = ++vez.current; // só a leitura mais nova vale
      const todos = comExcluidos || naTela.current;
      lendo.current++;
      try {
        const [a, b] = await Promise.all([fonte.listar(false), todos ? fonte.listar(true) : null]);
        const emUso = conferirEventos(a);
        const excluidos = b && conferirEventos(b);
        if (esta !== vez.current) return;
        setDados((d) => ({ emUso, excluidos: excluidos ?? d?.excluidos ?? null }));
        setFalha(null);
      } catch (e) {
        if (esta === vez.current) setFalha(erroDeLeitura(e));
      } finally {
        lendo.current--;
      }
    },
    [fonte],
  );
  useEffect(() => void recarregar(), [recarregar]);

  useEffect(() => {
    const voltar = () => (setCaminho(window.location.pathname), setAviso(""));
    window.addEventListener("popstate", voltar);
    return () => window.removeEventListener("popstate", voltar);
  }, []);
  const ir = useCallback((novo: string) => {
    window.history.pushState(null, "", novo);
    setCaminho(novo);
    setAviso("");
    const area = document.getElementById("area-modulo");
    area?.focus();
    area?.scrollIntoView?.();
  }, []);

  // Muda a cada troca de tela e ao sair do módulo: quem espera uma gravação sabe se a pessoa ainda está ali.
  const visita = useRef(0);
  useEffect(() => () => void visita.current++, [caminho]);
  /** Grava, leva para a tela seguinte e avisa. Quem já trocou de tela não é puxado de volta, nem lê o aviso no evento errado. */
  const concluir = async (acao: () => Promise<string | void>, frase: string) => {
    const esta = visita.current;
    setAviso("");
    const para = await acao();
    if (esta !== visita.current) return;
    if (para) ir(para);
    setAviso(frase);
  };
  /** O erro que diz que a lista lida está velha manda reler: sem isso, a pessoa procura na agenda o que não vai achar. */
  const conferida = useCallback(
    <V,>(gravacao: Promise<V>) =>
      gravacao.catch((e: unknown) => {
        if (erroDeGravacao(e).reler) void recarregar(true);
        throw e;
      }),
    [recarregar],
  );

  /** Marca ou desmarca sem reler a base inteira: o banco já confirmou, e só esta linha muda. */
  const acompanhar = useCallback(
    async (id: number, sim: boolean) => {
      await conferida(fonte.acompanhar(id, sim));
      setDados((d) => d && { ...d, emUso: d.emUso.map((e) => (e.id === id ? { ...e, acompanhado: sim } : e)) });
      if (lendo.current) await recarregar(); // uma leitura que começou antes traria a marca antiga
    },
    [fonte, recarregar, conferida],
  );

  const rota = rotaDo(caminho);
  if ("id" in rota) ultimo.current = rota.id;
  const acharEvento = (id: number) => dados?.emUso.find((e) => e.id === id) ?? dados?.excluidos?.find((e) => e.id === id);
  const evento = "id" in rota ? acharEvento(rota.id) : undefined;
  naTela.current = dados !== null && (rota.tela === "excluidos" || ("id" in rota && !evento));
  // A correção fica com o evento como estava ao abrir: uma releitura no meio não pode virar "mudança", nem fechar o formulário com o
  // que a pessoa já escreveu.
  const aberto = useRef<Evento | null>(null);
  if (rota.tela !== "corrigir") aberto.current = null;
  else if (aberto.current?.id !== rota.id) aberto.current = evento && !evento.excluido_em ? evento : null;
  const emCorrecao = aberto.current;

  return (
    <div className="eventos">
      <div className="linha-modulo">
        <h1>{T.titulo}</h1>
        <p className="dado">{T.subtitulo}</p>
      </div>
      <div className="eventos-corpo">
        <p className={aviso ? "eventos-aviso" : "so-leitor"} role="status">
          {aviso}
        </p>
        {falha ? <Falha frase={T.leitura[dados && falha === "falhou" ? "desatualizada" : falha]} aoTentar={() => void recarregar(rota.tela !== "agenda")} /> : null}
        {!dados ? (
          falha ? null : <p className="eventos-espera">{T.carregando}</p>
        ) : rota.tela === "agenda" ? (
          <Agenda
            eventos={dados.emUso}
            hoje={hoje}
            filtros={filtros}
            setFiltros={(f) => (setFiltros(f), setQuantos(POR_VEZ))}
            quantos={quantos}
            setQuantos={setQuantos}
            ultimo={ultimo.current}
            acompanhar={acompanhar}
            ir={ir}
          />
        ) : rota.tela === "novo" ? (
          <Formulario
            evento={null}
            eventos={dados.emUso}
            hoje={hoje}
            ir={ir}
            gravar={(campos) =>
              concluir(async () => {
                const id = await conferida(fonte.incluir(campos));
                await recarregar();
                return `/porta-vozes/${id}`;
              }, T.ficha.incluido)
            }
          />
        ) : rota.tela === "excluidos" ? (
          <Excluidos eventos={dados.excluidos} buscar={recarregar} falhou={falha !== null} ir={ir} />
        ) : emCorrecao ? (
          <Formulario
            key={emCorrecao.id}
            evento={emCorrecao}
            eventos={dados.emUso}
            hoje={hoje}
            ir={ir}
            gravar={(campos) =>
              concluir(async () => {
                await conferida(fonte.corrigir(emCorrecao.id, campos));
                await recarregar();
                return `/porta-vozes/${emCorrecao.id}`;
              }, T.ficha.corrigido)
            }
          />
        ) : !evento ? (
          <Procurar key={rota.id} excluidos={dados.excluidos} buscar={recarregar} falhou={falha !== null} ir={ir} />
        ) : (
          <Ficha
            key={evento.id}
            evento={evento}
            fonte={fonte}
            ir={ir}
            acompanhar={(sim) => concluir(() => acompanhar(evento.id, sim), sim ? T.ficha.passou_a_acompanhar : T.ficha.deixou_de_acompanhar)}
            excluir={(motivo) =>
              concluir(async () => {
                await conferida(fonte.excluir(evento.id, motivo));
                await recarregar(true);
              }, T.ficha.foi_excluido)
            }
            restaurar={() =>
              concluir(async () => {
                await conferida(fonte.restaurar(evento.id));
                await recarregar(true);
              }, T.ficha.foi_restaurado)
            }
          />
        )}
      </div>
    </div>
  );
}

/** O evento do endereço não está na lista lida: pode estar excluído, ou ter entrado depois. Relê antes de dizer que não há, e só diz
 * quando chega uma lista de excluídos mais nova que a de quando a procura começou. */
function Procurar({ excluidos, buscar, falhou, ir }: {
  excluidos: Evento[] | null;
  buscar: (comExcluidos: boolean) => Promise<void>;
  falhou: boolean;
  ir: (c: string) => void;
}) {
  const [antes] = useState(excluidos);
  useEffect(() => void buscar(true), [buscar]);
  return (
    <>
      <p className="eventos-voltar">
        <LinkInterno para="/porta-vozes" ir={ir}>
          {T.ficha.voltar}
        </LinkInterno>
      </p>
      {falhou ? null : <p role="status">{excluidos === antes ? T.ficha.procurando : T.ficha.nao_existe}</p>}
    </>
  );
}
