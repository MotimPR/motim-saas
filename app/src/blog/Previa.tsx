import { createElement, Fragment, useMemo, useSyncExternalStore, type ReactNode } from "react";
import type { IndiceDoSite } from "./checagem/regras.mjs";
import type { Galeria } from "./editor";
import type { Campos } from "./fonteBlog";
import { abrir } from "./html";
import T from "./textos.json";
import { contarPalavras, datasVisiveis, porExtenso } from "./uteis";
import { preencher } from "./pecas";

// A prévia da página, com a cara do modelo do post no site. O corpo entra elemento por elemento, por uma lista de permitidos.

const ETIQUETAS = new Set(["p", "h2", "h3", "h4", "strong", "em", "ul", "ol", "li", "blockquote", "figcaption", "table", "thead", "tbody", "tr", "th", "td", "br"]);
export const nomeDoAutor = (slug: string) => slug.split("-").map((p) => p[0]?.toUpperCase() + p.slice(1)).join(" ");

export function Corpo({ html, galeria }: { html: string; galeria: Galeria }) {
  const versao = useSyncExternalStore(galeria.ouvir, () => galeria.quantas());
  return useMemo(() => {
    void versao;
    const andar = (n: Node, chave: number): ReactNode => {
      if (n.nodeType === 3) return n.nodeValue;
      if (!(n instanceof Element)) return null;
      const nome = n.localName;
      const dentro = () => [...n.childNodes].map(andar);
      if (nome === "a") return <a key={chave} href={n.getAttribute("href") ?? ""} onClick={(e) => e.preventDefault()}>{dentro()}</a>;
      if (nome === "img") {
        const dados = galeria.ler(n.getAttribute("src") ?? "");
        const alt = n.getAttribute("alt") ?? "";
        return dados ? <img key={chave} src={dados} alt={alt} /> : <span key={chave} className="blog-sem-previa">{alt || T.escrever.sem_previa}</span>;
      }
      if (nome === "iframe") return <span key={chave} className="blog-sem-previa">{T.escrever.video} {n.getAttribute("title")}</span>;
      if (nome === "br") return <br key={chave} />;
      if (nome === "figure") return <figure key={chave}>{dentro()}</figure>;
      if (!ETIQUETAS.has(nome)) return <Fragment key={chave}>{dentro()}</Fragment>;
      const vao = (a: string) => Number(n.getAttribute(a)) || undefined;
      // Dentro de tabela e lista, o espaço entre etiquetas não é texto.
      const filhos = /^(table|thead|tbody|tr|ul|ol)$/.test(nome) ? [...n.children].map(andar) : dentro();
      return createElement(nome, { key: chave, ...(nome === "td" || nome === "th" ? { colSpan: vao("colspan"), rowSpan: vao("rowspan") } : {}), ...(nome === "ol" ? { start: vao("start") } : {}) }, ...filhos);
    };
    return <>{[...abrir(html).childNodes].map(andar)}</>;
  }, [html, galeria, versao]);
}

export function Previa({ campos, publicado, atualizado, galeria, indice }: { campos: Campos; publicado: string | null; atualizado: string | null; galeria: Galeria; indice: IndiceDoSite | null }) {
  const P = T.previa;
  const corpo = campos.corpo ?? "";
  const datas = datasVisiveis(publicado, atualizado);
  const partes = useMemo(() => [...abrir(corpo).querySelectorAll("h2")].map((h) => h.textContent ?? "").filter(Boolean), [corpo]);
  const longo = contarPalavras(corpo.replace(/<[^>]*>/g, " ")) >= 1000 && partes.length >= 4;
  const pagina = (rota: string) => indice?.paginas?.find((p) => p.rota === rota)?.titulo ?? rota;
  const leia = [campos.guia && [P.guia, pagina(`/guias/${campos.guia}/`)], campos.servico && [P.servico, pagina(campos.servico)]].filter(Boolean) as [string, string][];
  return (
    <div className="blog-previa" role="region" aria-label={P.rotulo}>
      <p className="blog-previa-aviso">{P.aviso}</p>
      <article>
        <p className="trilha">{P.blog}</p>
        <h1>{campos.titulo || T.sem_titulo}</h1>
        <p className="autoria">
          {preencher(P.por, { nome: campos.autor ? nomeDoAutor(campos.autor) : T.detalhes.motim })}
          {datas.publicado ? ` ${preencher(P.publicado, { data: porExtenso(datas.publicado) })}` : null}
          {datas.atualizado ? ` ${preencher(P.atualizado, { data: porExtenso(datas.atualizado) })}` : null}
        </p>
        {campos.resumo ? (
          <div className="resposta">
            <p className="rotulo">{P.resposta}</p>
            <p className="chamada">{campos.resumo}</p>
          </div>
        ) : null}
        {campos.imagem ? <Capa caminho={campos.imagem} alt={campos.imagem_descricao || campos.titulo || ""} galeria={galeria} /> : null}
        {longo ? (
          <nav className="sumario" aria-label={P.neste_texto}>
            <p className="rotulo">{P.neste_texto}</p>
            <ol>
              {partes.map((p, n) => (
                <li key={n}>{p}</li>
              ))}
            </ol>
          </nav>
        ) : null}
        <div className="texto">{corpo ? <Corpo html={corpo} galeria={galeria} /> : <p>{P.vazio}</p>}</div>
        {campos.faq?.length ? (
          <section className="perguntas">
            <h2>{P.perguntas}</h2>
            {campos.faq.map((f, n) => (
              <details key={n}>
                <summary>{f.pergunta}</summary>
                <p>{f.resposta}</p>
              </details>
            ))}
          </section>
        ) : null}
        {leia.length ? (
          <aside className="leia">
            <h2 className="rotulo">{P.leia}</h2>
            <ul>
              {leia.map(([tipo, nome]) => (
                <li key={tipo}>
                  <span className="rotulo">{tipo}</span> {nome}
                </li>
              ))}
            </ul>
          </aside>
        ) : null}
      </article>
    </div>
  );
}
function Capa({ caminho, alt, galeria }: { caminho: string; alt: string; galeria: Galeria }) {
  const dados = useSyncExternalStore(galeria.ouvir, () => galeria.ler(caminho));
  return dados ? <img className="capa" src={dados} alt={alt} /> : <p className="blog-sem-previa">{alt || T.escrever.sem_previa}</p>;
}
