import { useCallback, useEffect, useRef, useState } from "react";
import "./blog.css";
import type { IndiceDoSite } from "./checagem/regras.mjs";
import { AbrirTexto } from "./Escrever";
import type { Ficha, FonteDoBlog, TextoDaLista } from "./fonteBlog";
import { Lista } from "./Lista";
import { Falha } from "./pecas";
import { TelaDaFicha } from "./TelaDaFicha";
import T from "./textos.json";
import { fraseDoErro } from "./uteis";

// O módulo Blog (MOT-584): a lista, a ficha e a tela de escrever, cada uma com o seu endereço.
//   /blog · /blog/12 · /blog/ficha/nova · /blog/ficha/nova/12 (atualizar o texto 12) · /blog/ficha/7
export type Rota = { tela: "lista" } | { tela: "texto"; id: number } | { tela: "ficha"; id: number | null; atualizar: number | null };
export function rotaDo(caminho: string): Rota {
  const [, , a, b, c] = caminho.replace(/\/+$/, "").split("/");
  const id = (v: string | undefined) => (/^[1-9]\d{0,15}$/.test(v ?? "") ? Number(v) : null);
  if (a === "ficha" && b === "nova") return { tela: "ficha", id: null, atualizar: id(c) };
  if (a === "ficha" && id(b)) return { tela: "ficha", id: id(b), atualizar: null };
  return id(a) ? { tela: "texto", id: id(a)! } : { tela: "lista" };
}

interface Dados { textos: TextoDaLista[]; fichas: Ficha[]; indice: IndiceDoSite | null }

export default function Blog({ fonte }: { fonte: FonteDoBlog }) {
  const [caminho, setCaminho] = useState(() => window.location.pathname);
  const [dados, setDados] = useState<Dados | null>(null);
  const [erro, setErro] = useState("");

  const vez = useRef(0);
  const carregar = useCallback(async () => {
    const esta = ++vez.current; // só a leitura mais nova vale: uma antiga que chega depois não volta a lista atrás
    setErro("");
    try {
      // Sem o índice dá para escrever e salvar; só a checagem fica parada, e a tela diz isso.
      const [textos, fichas, indice] = await Promise.all([fonte.listarTextos(), fonte.listarFichas(), fonte.lerIndice().catch(() => null)]);
      if (esta === vez.current) setDados({ textos, fichas: fichas.filter((f) => !f.fechada_em), indice });
    } catch (e) {
      if (esta === vez.current) setErro(fraseDoErro(e));
    }
  }, [fonte]);
  const recarregar = useCallback(() => void carregar(), [carregar]);
  useEffect(recarregar, [recarregar]);
  useEffect(() => {
    const voltar = () => (setCaminho(window.location.pathname), recarregar());
    window.addEventListener("popstate", voltar);
    return () => window.removeEventListener("popstate", voltar);
  }, [recarregar]);
  const ir = useCallback(
    (novo: string) => {
      window.history.pushState(null, "", novo);
      setCaminho(novo);
      recarregar();
      document.getElementById("area-modulo")?.focus();
    },
    [recarregar],
  );

  if (!dados) return erro ? <Falha frase={erro} aoTentar={recarregar} /> : <p className="painel-estado">{T.carregando}</p>;
  const rota = rotaDo(caminho);
  const temAntigos = dados.textos.some((t) => t.situacao === "no_ar");
  return (
    <div className="blog">
      {erro ? <Falha frase={erro} aoTentar={recarregar} /> : null}
      {rota.tela === "texto" ? (
        <AbrirTexto fonte={fonte} id={rota.id} textos={dados.textos} indice={dados.indice} ir={ir} aoMudar={recarregar} />
      ) : rota.tela === "ficha" ? (
        <AbrirFicha key={`${rota.id}-${rota.atualizar}`} fonte={fonte} id={rota.id} atualizar={dados.textos.find((t) => t.id === rota.atualizar) ?? null} textos={dados.textos} temAntigos={temAntigos} ir={ir} />
      ) : (
        <Lista textos={dados.textos} fichas={dados.fichas} ir={ir} />
      )}
    </div>
  );
}

function AbrirFicha({ fonte, id, ...resto }: { fonte: FonteDoBlog; id: number | null; atualizar: TextoDaLista | null; textos: TextoDaLista[]; temAntigos: boolean; ir: (c: string) => void }) {
  const [ficha, setFicha] = useState<Ficha | null>(null);
  const [erro, setErro] = useState("");
  useEffect(() => {
    if (id === null) return;
    let vale = true;
    fonte.lerFicha(id).then((f) => vale && setFicha(f), (e: unknown) => vale && setErro(fraseDoErro(e)));
    return () => void (vale = false);
  }, [fonte, id]);
  if (erro) return <Falha frase={erro} />;
  if (id !== null && !ficha) return <p className="painel-estado">{T.carregando}</p>;
  return <TelaDaFicha fonte={fonte} ficha={ficha} {...resto} />;
}
