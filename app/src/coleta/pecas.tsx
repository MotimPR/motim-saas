import { useCallback, useEffect, useRef, useState, type ReactNode, type RefObject } from "react";
import { doDicionario, preencher } from "../painel/numeros";
import type { Estudo, FonteDaColeta, GastoDoMes, Nivel, Prontidao } from "./fonteColeta";
import { faseDo, fraseDoErro, naoLigado, usd, usdExato, usdLivre } from "./regras";
import T from "./textos.json";

// As peças que as telas da Coleta repetem.

/** O que o módulo passa para cada tela. */
export interface Contexto {
  fonte: FonteDaColeta;
  nivel: Nivel;
  prontidao: Prontidao;
  gasto: GastoDoMes | null; // nulo se a leitura falhou: sem ele não se autoriza
  recarregar: () => Promise<void>;
  /** Abre um endereço do módulo; o recibo é a frase do que acabou de acontecer. */
  ir: (caminho: string, recibo?: string) => void;
}

// Cada tipo de aviso tem símbolo, contorno e título próprios: a cor nunca é a única diferença.
const SIMBOLOS = { vazio: "0", neutro: "II", feito: "✓", falha: "!", barrado: "✕", decide: "$", espera: "…" };
export type TipoDeAviso = keyof typeof SIMBOLOS;
export function Aviso({ tipo, titulo, texto, children, alerta, nivel: H = "h2" }: {
  tipo: TipoDeAviso; titulo: string; texto?: ReactNode; children?: ReactNode; alerta?: boolean; nivel?: "h2" | "h3";
}) {
  return (
    <div className={`coleta-aviso ${tipo}`} role={alerta ? "alert" : undefined}>
      <span className="marca" aria-hidden="true">
        {SIMBOLOS[tipo]}
      </span>
      <div>
        <H>{titulo}</H>
        {texto ? <p>{texto}</p> : null}
        {children}
      </div>
    </div>
  );
}

export const Acoes = ({ children }: { children: ReactNode }) => <div className="coleta-acoes">{children}</div>;
export const Tentar = ({ aoTentar }: { aoTentar: () => void }) => (
  <Acoes>
    <button type="button" className="botao secundario" onClick={aoTentar}>
      {T.tentar}
    </button>
  </Acoes>
);

/** Link de verdade para um endereço do módulo: abre em outra aba com Ctrl, e troca a tela sem recarregar no clique comum. */
export function Ligacao({ para, ir, className, children }: { para: string; ir: Contexto["ir"]; className?: string; children: ReactNode }) {
  return (
    <a
      href={para}
      className={className}
      onClick={(e) => {
        if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey || e.button !== 0) return;
        e.preventDefault();
        ir(para);
      }}
    >
      {children}
    </a>
  );
}

/** Falso depois que a pessoa saiu da tela: uma resposta lenta não fala nem navega por cima de outra. */
export function useNaTela(): RefObject<boolean> {
  const naTela = useRef(true);
  useEffect(() => {
    naTela.current = true;
    return () => void (naTela.current = false);
  }, []);
  return naTela;
}

/** Uma ação por vez. A frase do erro fica até a próxima ação. O botão que agiu desliga ou some, e o navegador larga o foco no
 * começo da página: no fim, ele volta para o botão ou, se ele não existe mais, para a reserva. */
export function useAcao({ reserva, frases }: { reserva?: RefObject<HTMLElement | null>; frases?: Record<string, string> } = {}) {
  const [ocupado, setOcupado] = useState(false);
  const [erro, setErro] = useState("");
  const correndo = useRef(false);
  const quem = useRef<Element | null>(null);
  useEffect(() => {
    const antes = quem.current;
    if (ocupado || !antes) return;
    quem.current = null;
    if (document.activeElement && document.activeElement !== document.body) return; // a pessoa já foi para outro lugar
    (antes instanceof HTMLElement && antes !== document.body && antes.isConnected && !antes.matches(":disabled") ? antes : reserva?.current)?.focus();
  }, [ocupado, reserva]);
  const rodar = useCallback(async (fazer: () => Promise<void>) => {
    if (correndo.current) return; // o segundo clique chega antes de o botão desligar
    correndo.current = true;
    quem.current = document.activeElement;
    setErro("");
    setOcupado(true);
    try {
      await fazer();
    } catch (e) {
      setErro(fraseDoErro(e, frases));
    } finally {
      correndo.current = false;
      setOcupado(false);
    }
  }, [frases]);
  return { ocupado, erro, setErro, rodar };
}

export type Leitura<D> = { tipo: "carregando" } | { tipo: "erro" } | { tipo: "nao_ligado" } | { tipo: "pronto"; dado: D };
/** Uma leitura da tela, com a falha separada do vazio. A função que lê tem de ser estável (useCallback). */
export function useLeitura<D>(ler: () => Promise<D>): [Leitura<D>, () => void] {
  const [leitura, setLeitura] = useState<Leitura<D>>({ tipo: "carregando" });
  const [vez, setVez] = useState(0);
  useEffect(() => {
    let vivo = true;
    setLeitura({ tipo: "carregando" });
    ler().then(
      (dado) => vivo && setLeitura({ tipo: "pronto", dado }),
      (e: unknown) => vivo && setLeitura({ tipo: naoLigado(e) ? "nao_ligado" : "erro" }),
    );
    return () => {
      vivo = false;
    };
  }, [ler, vez]);
  return [leitura, useCallback(() => setVez((v) => v + 1), [])];
}

/** Um detalhe que só lê o que mostra quando a pessoa abre, e lê de novo a cada abertura. */
export function DetalheQueLe<D>({ titulo, ler, falha, children }: { titulo: string; ler: () => Promise<D>; falha: string; children: (dado: D) => ReactNode }) {
  const [aberto, setAberto] = useState(false);
  return (
    <details className="detalhe" onToggle={(e) => setAberto(e.currentTarget.open)}>
      <summary>{titulo}</summary>
      {aberto ? <Conteudo ler={ler} falha={falha}>{children}</Conteudo> : null}
    </details>
  );
}
function Conteudo<D>({ ler, falha, children }: { ler: () => Promise<D>; falha: string; children: (dado: D) => ReactNode }) {
  const [leitura] = useLeitura(ler);
  if (leitura.tipo === "pronto") return <>{children(leitura.dado)}</>;
  return leitura.tipo === "carregando" ? <p className="nota">{T.carregando}</p> : <p className="coleta-problema" role="alert">{falha}</p>;
}

export const motivoDe = (motivo: string | null): string => doDicionario<string>(T.motivos, motivo ?? "") ?? T.motivo_outro;
export const quemPediu = (e: Estudo): string => (e.meu ? T.lista.voce : e.pedido_por_email);

export function Selo({ e, robo }: { e: Estudo; robo: boolean }) {
  const S = T.selos;
  const [classe, texto] = ((): [string, string] => {
    const fase = faseDo(e);
    if (e.situacao === "cancelado") return ["", S.cancelado];
    if (e.situacao === "concluido") return e.buscas_com_falha ? ["atencao", S.com_falhas] : e.completo ? ["", S.concluido] : ["atencao", S.incompleto];
    if (e.situacao === "rodando") return robo ? ["andando", S.rodando] : ["contorno", S.sem_robo];
    if (e.situacao === "parado") {
      if (fase !== "pode_comecar") return ["pede", S.parado_pede_ok];
      // Com OK novo depois de uma parada por dinheiro, só falta retomar.
      return ["preco_mudou", "custo_acima_da_reserva", "teto_do_estudo", "sem_aprovacao"].includes(e.parada_motivo ?? "") ? ["contorno", S.parado_autorizado] : ["parou", S.parado];
    }
    if (fase === "sem_conta") return ["pede", S.sem_conta];
    if (fase === "conta_vencida") return ["pede", S.conta_vencida];
    return e.situacao === "aprovado" ? ["contorno", S.aprovado] : ["pede", S.espera_ok];
  })();
  return <span className={`coleta-selo ${classe}`}>{texto}</span>;
}

export const Cifra = ({ valor, texto, menor }: { valor: string; texto: string; menor?: boolean }) => (
  <div className={menor ? "menor" : undefined}>
    <strong>{valor}</strong>
    {texto}
  </div>
);
export { preencher, usd, usdExato, usdLivre };
