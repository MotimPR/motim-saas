import { useId, type ReactNode } from "react";
import { linkSeguro } from "./regras";
import T from "./textos.json";

// As peças que a agenda, a ficha e o formulário repetem.

export type Ir = (caminho: string) => void;

/** Troca de tela sem recarregar a página. Com Ctrl, Shift ou o botão do meio, o navegador abre outra aba, como em todo link. */
export function LinkInterno({ para, ir, id, children }: { para: string; ir: Ir; id?: string; children: ReactNode }) {
  return (
    <a
      id={id}
      href={para}
      onClick={(e) => {
        if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
        e.preventDefault();
        ir(para);
      }}
    >
      {children}
    </a>
  );
}

/** O link de fora, com o endereço à vista. O que não for http ou https fica como texto. */
export function LinkExterno({ url }: { url: string }) {
  const seguro = linkSeguro(url);
  if (!seguro) return <span className="eventos-endereco">{url}</span>;
  return (
    <a className="eventos-endereco" href={seguro} target="_blank" rel="noopener noreferrer" aria-label={`${url} ${T.outra_aba}`}>
      {url.replace(/^https?:\/\/(www\.)?/i, "").replace(/\/$/, "")}
    </a>
  );
}

/** O valor, ou "não encontrado" em cinza. */
export function Valor({ v, vazio = T.vazio }: { v: ReactNode; vazio?: string }) {
  return v === null || v === undefined || v === "" ? <span className="sem-dado-celula">{vazio}</span> : <>{v}</>;
}

export function Falha({ frase, aoTentar, children }: { frase: string; aoTentar?: () => void; children?: ReactNode }) {
  return (
    <div className="eventos-falha" role="alert">
      <p>{frase}</p>
      {children}
      {aoTentar ? (
        <button type="button" className="botao secundario" onClick={aoTentar}>
          {T.tentar_de_novo}
        </button>
      ) : null}
    </div>
  );
}

/** Um campo com rótulo, ajuda e problema ligados a ele para o leitor de tela. */
export function Campo({ rotulo, ajuda, problema, largo, children }: {
  rotulo: string;
  ajuda?: string;
  problema?: string;
  largo?: boolean;
  children: (a: { id: string; "aria-describedby": string | undefined; "aria-invalid": boolean }) => ReactNode;
}) {
  const id = useId();
  const descritos = [ajuda ? `${id}-a` : "", problema ? `${id}-p` : ""].filter(Boolean).join(" ") || undefined;
  return (
    <div className={largo ? "campo largo" : "campo"}>
      <label htmlFor={id}>{rotulo}</label>
      {children({ id, "aria-describedby": descritos, "aria-invalid": problema !== undefined })}
      {ajuda ? (
        <span id={`${id}-a`} className="pequeno ajuda">
          {ajuda}
        </span>
      ) : null}
      {problema ? (
        <span id={`${id}-p`} className="pequeno problema">
          {problema}
        </span>
      ) : null}
    </div>
  );
}
