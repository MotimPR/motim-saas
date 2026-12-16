import { useId } from "react";
import { partes } from "./numeros";
import type { Filtro, Janela, Leitura } from "./tipos";

// Os seletores do recorte (período, perguntas e IA), na frase "Você está vendo …" do painel estático. A frase, os
// rótulos e as opções vêm prontos do JSON (textos.pagina.recorte); aqui só se põe um seletor no lugar de cada marcador.

export interface Recorte {
  janela: Janela;
  filtro: Filtro;
  motor: string;
}

type Campo = keyof Recorte;
const CAMPOS: Campo[] = ["janela", "filtro", "motor"];

export function recorteInicial(L: Leitura): Recorte {
  const p = L.textos.pagina.recorte.padrao;
  return { janela: p.janela, filtro: p.filtro, motor: p.motor };
}

export function SeletoresDoRecorte({
  leitura: L,
  recorte,
  aoMudar,
}: {
  leitura: Leitura;
  recorte: Recorte;
  aoMudar: (r: Recorte) => void;
}) {
  const R = L.textos.pagina.recorte;
  const idPorque = useId();
  return (
    <div className="recorte">
      {partes(R.frase).map((p, i) => {
        if ("texto" in p) return <span key={i}>{p.texto}</span>;
        const campo = p.marcador as Campo;
        if (!CAMPOS.includes(campo)) return <span key={i}>{"{" + p.marcador + "}"}</span>;
        return (
          <span className="escolha" key={i}>
            <select
              aria-label={R.rotulos[campo]}
              value={recorte[campo]}
              onChange={(e) => aoMudar({ ...recorte, [campo]: e.target.value })}
            >
              {R.opcoes[campo].map(([valor, rotulo]) => (
                <option key={valor} value={valor}>
                  {rotulo}
                </option>
              ))}
            </select>
          </span>
        );
      })}
      <span className="periodo">{R.periodo[recorte.janela]}</span>
      <details className="porque" id={idPorque}>
        <summary>{R.por_que.titulo}</summary>
        <p>{R.por_que.texto}</p>
      </details>
    </div>
  );
}
