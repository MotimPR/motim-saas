import { useId, type ReactNode } from "react";
import { preencher } from "../painel/numeros";
import T from "./textos.json";

// As peças que as telas do Blog repetem.

export function Entrada({
  rotulo, valor, mudar, ajuda, tipo = "text", max, linhas, conta, largo, ...resto
}: {
  rotulo: string; valor: string | null; mudar: (v: string) => void; ajuda?: ReactNode; tipo?: "text" | "date" | "url" | "search"; max?: number; linhas?: number; conta?: string;
  largo?: boolean; lista?: string; desligado?: boolean;
}) {
  const id = useId();
  const comum = { id, value: valor ?? "", maxLength: max, disabled: resto.desligado, "aria-describedby": ajuda || conta ? `${id}-a` : undefined };
  return (
    <div className={largo ? "campo largo" : "campo"}>
      <label htmlFor={id}>{rotulo}</label>
      {linhas ? <textarea {...comum} rows={linhas} onChange={(e) => mudar(e.target.value)} /> : <input {...comum} type={tipo} list={resto.lista} onChange={(e) => mudar(e.target.value)} />}
      {ajuda || conta ? (
        <span className="ajuda" id={`${id}-a`}>
          {conta ? <b className="num">{conta}</b> : null} {ajuda}
        </span>
      ) : null}
    </div>
  );
}

export function Escolha<V extends string>({ rotulo, valor, opcoes, mudar, ajuda, vazio }: { rotulo: string; valor: V | null; opcoes: Record<string, string>; mudar: (v: V | null) => void; ajuda?: string; vazio?: string }) {
  const id = useId();
  return (
    <div className="campo">
      <label htmlFor={id}>{rotulo}</label>
      <select id={id} value={valor ?? ""} onChange={(e) => mudar((e.target.value || null) as V | null)} aria-describedby={ajuda ? `${id}-a` : undefined}>
        {vazio !== undefined ? <option value="">{vazio}</option> : null}
        {Object.entries(opcoes).map(([v, nome]) => (
          <option key={v} value={v}>
            {nome}
          </option>
        ))}
      </select>
      {ajuda ? (
        <span className="ajuda" id={`${id}-a`}>
          {ajuda}
        </span>
      ) : null}
    </div>
  );
}

export function Radios<V extends string>({ rotulo, valor, opcoes, mudar, ajuda }: { rotulo: string; valor: V; opcoes: Record<V, string>; mudar: (v: V) => void; ajuda?: string }) {
  const nome = useId();
  return (
    <fieldset className="blog-radios">
      <legend>{rotulo}</legend>
      {(Object.entries(opcoes) as [V, string][]).map(([v, texto]) => (
        <label key={v}>
          <input type="radio" name={nome} checked={v === valor} onChange={() => mudar(v)} /> {texto}
        </label>
      ))}
      {ajuda ? <p className="ajuda">{ajuda}</p> : null}
    </fieldset>
  );
}

export function Falha({ frase, aoTentar }: { frase: string; aoTentar?: () => void }) {
  return (
    <div className="alerta blog-alerta" role="alert">
      <p>{frase}</p>
      {aoTentar ? (
        <button type="button" className="botao secundario" onClick={aoTentar}>
          {T.tentar_de_novo}
        </button>
      ) : null}
    </div>
  );
}

export const nomesDe = (emails: string[]) => emails.map((e) => e.split("@")[0]!).join(", ");
export { preencher };
