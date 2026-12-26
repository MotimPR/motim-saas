import { useCallback, useEffect, useRef, useState } from "react";
import "./coleta.css";
import { TelaDoEstudo } from "./Estudo";
import type { Estudo, FonteDaColeta, GastoDoMes, Nivel, Prontidao } from "./fonteColeta";
import { Lista, Mes } from "./Lista";
import { Aviso, Ligacao, preencher, Tentar, type Contexto } from "./pecas";
import { TelaDoPedido } from "./Pedido";
import { codigoDe, horaDe, naoLigado, rotaDo } from "./regras";
import T from "./textos.json";

// A Coleta de notícias (MOT-533; desenho aprovado pelo Felipe em 26/12/2026): pedir um estudo, ver o custo, autorizar o
// gasto, acompanhar, parar e ler o resultado. Nome de marca é sigilo: não vai para o endereço, o console nem o armazenamento
// do navegador; o endereço leva só o número do estudo.

const ESPERA = 30_000; // de quanto em quanto tempo a tela relê o estudo que está rodando

type Carga =
  | { tipo: "carregando" }
  | { tipo: "sem_acesso" }
  | { tipo: "nao_liberado" }
  | { tipo: "falha_acesso" }
  | { tipo: "falha"; gasto: GastoDoMes | null }
  | { tipo: "pronto"; nivel: Nivel; prontidao: Prontidao; estudos: Estudo[]; gasto: GastoDoMes | null; lido: Date; velho: boolean };

async function lerTudo(fonte: FonteDaColeta): Promise<Carga> {
  let nivel: Nivel;
  try {
    nivel = await fonte.nivel();
  } catch (e) {
    return { tipo: naoLigado(e) ? "nao_liberado" : "falha_acesso" };
  }
  if (nivel === 0) return { tipo: "sem_acesso" };
  // O gasto falha sozinho: sem ele dá para ver os estudos, só não dá para autorizar.
  const gasto = fonte.gastoDoMes().catch(() => null);
  try {
    const [prontidao, estudos] = await Promise.all([fonte.prontidao(), fonte.listarEstudos()]);
    return { tipo: "pronto", nivel, prontidao, estudos, gasto: await gasto, lido: new Date(), velho: false };
  } catch (e) {
    if (naoLigado(e)) return { tipo: "nao_liberado" };
    return codigoDe(e) === "42501" ? { tipo: "sem_acesso" } : { tipo: "falha", gasto: await gasto };
  }
}

export function Coleta({ fonte }: { fonte: FonteDaColeta }) {
  const [caminho, setCaminho] = useState(() => window.location.pathname);
  const [carga, setCarga] = useState<Carga>({ tipo: "carregando" });
  const [recibo, setRecibo] = useState("");

  const vez = useRef(0);
  const recarregar = useCallback(async () => {
    const esta = ++vez.current; // só a leitura mais nova vale: uma antiga que chega depois não volta a tela atrás
    const nova = await lerTudo(fonte);
    if (esta !== vez.current) return;
    // Falha de rede não apaga o que já foi lido: a tela fica, com a hora da leitura, e sem o gasto não se autoriza.
    setCarga((antes) => (antes.tipo === "pronto" && (nova.tipo === "falha" || nova.tipo === "falha_acesso") ? { ...antes, gasto: null, velho: true } : nova));
  }, [fonte]);
  const tentar = useCallback(() => void recarregar(), [recarregar]);
  useEffect(() => {
    tentar();
    return () => void vez.current++;
  }, [tentar]);
  useEffect(() => {
    const voltar = () => (setCaminho(window.location.pathname), setRecibo(""), tentar());
    window.addEventListener("popstate", voltar);
    return () => window.removeEventListener("popstate", voltar);
  }, [tentar]);
  const ir = useCallback(
    (novo: string, frase = "") => {
      window.history.pushState(null, "", novo);
      setCaminho(novo);
      setRecibo(frase);
      tentar();
      window.scrollTo(0, 0);
      document.getElementById("area-modulo")?.focus();
    },
    [tentar],
  );

  const rota = rotaDo(caminho);
  const aberto = carga.tipo === "pronto" && rota.tela === "estudo" ? carga.estudos.find((e) => e.id === rota.id) : undefined;
  const acompanhar = aberto?.situacao === "rodando" && carga.tipo === "pronto" && carga.prontidao.robo_ligado;
  useEffect(() => {
    if (!acompanhar) return;
    const relogio = setInterval(() => document.visibilityState === "visible" && tentar(), ESPERA);
    return () => clearInterval(relogio);
  }, [acompanhar, tentar]);

  const P = T.portas;
  const corpo = () => {
    switch (carga.tipo) {
      case "carregando":
        return <p>{T.carregando}</p>;
      case "sem_acesso":
        return <Aviso tipo="barrado" {...P.sem_acesso} alerta />;
      case "nao_liberado":
        return <Aviso tipo="espera" {...P.nao_liberado} alerta />;
      case "falha_acesso":
        return <Aviso tipo="falha" {...P.falha_acesso} alerta><Tentar aoTentar={tentar} /></Aviso>;
      case "falha":
        return (
          <>
            <Mes gasto={carga.gasto} aoTentar={tentar} />
            <Aviso tipo="falha" {...P.falha} alerta><Tentar aoTentar={tentar} /></Aviso>
          </>
        );
    }
    const ctx: Contexto = { fonte, nivel: carga.nivel, prontidao: carga.prontidao, gasto: carga.gasto, recarregar, ir };
    return (
      <>
        {carga.velho ? (
          <div className="alerta" role="alert">
            <p>{preencher(T.desatualizado, { hora: horaDe(carga.lido) })}</p>
            <button type="button" className="botao secundario" onClick={tentar}>
              {T.tentar}
            </button>
          </div>
        ) : null}
        {rota.tela === "lista" ? (
          <Lista ctx={ctx} estudos={carga.estudos} recibo={recibo} />
        ) : (
          <>
            <Ligacao para="/coleta" ir={ir} className="coleta-voltar">
              <span aria-hidden="true">← </span>
              {T.voltar}
            </Ligacao>
            {rota.tela === "novo" ? (
              <TelaDoPedido key={caminho} ctx={ctx} igual={rota.igual} antigo={carga.estudos.find((e) => e.id === rota.troca) ?? null} />
            ) : aberto ? (
              <TelaDoEstudo key={aberto.id} ctx={ctx} e={aberto} recibo={recibo} setRecibo={setRecibo} />
            ) : (
              <Aviso tipo="barrado" {...T.sem_estudo} alerta />
            )}
          </>
        )}
      </>
    );
  };

  return (
    <>
      <div className="linha-modulo">
        <h1>{T.titulo}</h1>
        <p className="dado">{T.subtitulo}</p>
      </div>
      <div className="coleta">{corpo()}</div>
    </>
  );
}
