import { Node, type Editor, type Extensions } from "@tiptap/core";
import { Table, TableCell, TableHeader, TableRow } from "@tiptap/extension-table";
import { DOMSerializer } from "@tiptap/pm/model";
import StarterKit from "@tiptap/starter-kit";
import { enderecoDeLink, imagemDoSite, serializar, videoPermitido } from "./html";

// O editor (Tiptap, versão gratuita) só com o que o site aceita: três níveis de subtítulo, parágrafo, negrito, itálico, link,
// listas, citação, tabela, imagem com legenda e vídeo do YouTube. O que não cabe aqui não entra nem colado.

// Onde a tela guarda a imagem já baixada, para o editor mostrar: a imagem mora no site ou no Supabase, e a política de
// conteúdo do app não carrega nenhum dos dois direto.
export class Galeria {
  private dados = new Map<string, string>();
  private ouvintes = new Set<() => void>();
  private vezes = 0;
  ler = (caminho: string) => this.dados.get(caminho);
  quantas = () => this.vezes;
  por(caminho: string, dados: string) {
    this.dados.set(caminho, dados);
    this.vezes++;
    this.ouvintes.forEach((f) => f());
  }
  ouvir = (f: () => void) => {
    this.ouvintes.add(f);
    return () => void this.ouvintes.delete(f);
  };
}

const atributo = (nome: string, no = nome) => ({ [nome]: { default: null, parseHTML: (e: HTMLElement) => (e.matches("img, iframe") ? e : (e.querySelector("img, iframe") ?? e)).getAttribute(no) } });

const Figura = Node.create<{ galeria: Galeria; semPrevia: string }>({
  name: "figura",
  group: "block",
  content: "inline*",
  isolating: true,
  draggable: true,
  addOptions: () => ({ galeria: new Galeria(), semPrevia: "" }),
  addAttributes: () => ({ ...atributo("src"), ...atributo("alt"), ...atributo("width"), ...atributo("height"), ...atributo("href", "data-href"), ...atributo("rel", "data-rel"), solta: { default: false, rendered: false } }),
  parseHTML: () => [
    { tag: "figure", getAttrs: (e) => (imagemDoSite(e.querySelector("img")?.getAttribute("src") ?? "") ? null : false), contentElement: (e) => (e as HTMLElement).querySelector("figcaption") ?? document.createElement("figcaption") },
    { tag: "img[src]", getAttrs: (e) => (imagemDoSite(e.getAttribute("src") ?? "") ? { solta: true } : false), contentElement: () => document.createElement("figcaption") },
  ],
  renderHTML({ HTMLAttributes, node }) {
    const { href, rel, src, alt, width, height } = HTMLAttributes;
    const img = ["img", { src, alt: alt ?? "", width, height }] as const;
    const midia = href ? (["a", { href, rel }, img] as const) : img;
    return node.attrs.solta && !node.content.size && !href ? ["div", img, ["span", 0]] : ["figure", midia, ["figcaption", 0]];
  },
  addNodeView() {
    const { galeria, semPrevia } = this.options;
    return ({ node }) => {
      let atual = node;
      const dom = document.createElement("figure");
      const quadro = document.createElement("div");
      const legenda = document.createElement("figcaption");
      quadro.contentEditable = "false";
      quadro.className = "blog-quadro";
      dom.append(quadro, legenda);
      const desenhar = () => {
        const dados = galeria.ler(atual.attrs.src);
        const alt = atual.attrs.alt ?? "";
        legenda.classList.toggle("vazia", !atual.content.size);
        if (dados) {
          const img = document.createElement("img");
          img.src = dados;
          img.alt = alt;
          quadro.replaceChildren(img);
        } else {
          const caixa = document.createElement("p");
          caixa.className = "blog-sem-previa";
          caixa.textContent = alt || semPrevia;
          quadro.replaceChildren(caixa);
        }
      };
      desenhar();
      const parar = galeria.ouvir(desenhar);
      return {
        dom,
        contentDOM: legenda,
        update(novo) {
          if (novo.type !== atual.type) return false;
          atual = novo;
          desenhar();
          return true;
        },
        ignoreMutation: (m) => m.type !== "selection" && !legenda.contains(m.target),
        destroy: parar,
      };
    };
  },
});

const Video = Node.create<{ rotulo: string }>({
  name: "video",
  group: "block",
  atom: true,
  draggable: true,
  addOptions: () => ({ rotulo: "" }),
  addAttributes: () => ({ ...atributo("src"), ...atributo("title"), emFigura: { default: false, rendered: false, parseHTML: (e) => e.localName === "figure" } }),
  parseHTML: () => [
    { tag: "figure", priority: 60, getAttrs: (e) => (videoPermitido(e.querySelector("iframe")?.getAttribute("src") ?? "") ? null : false) },
    { tag: "iframe[src]", getAttrs: (e) => (videoPermitido(e.getAttribute("src") ?? "") ? null : false) },
  ],
  renderHTML: ({ HTMLAttributes, node }) => (node.attrs.emFigura ? ["figure", ["iframe", HTMLAttributes]] : ["iframe", HTMLAttributes]),
  addNodeView() {
    const { rotulo } = this.options;
    return ({ node }) => {
      const dom = document.createElement("p");
      dom.className = "blog-sem-previa";
      dom.textContent = `${rotulo} ${node.attrs.title ?? ""}`;
      return { dom };
    };
  },
});

// A tabela do pacote escreve largura em estilo, que o site e a política de conteúdo do app não aceitam.
const Tabela = Table.extend({ renderHTML: () => ["table", {}, ["tbody", 0]], addNodeView: () => null });
const semLargura = { colspan: { default: 1 }, rowspan: { default: 1 }, colwidth: { default: null, rendered: false, parseHTML: () => null } };

export function extensoes(galeria: Galeria, frases: { sem_previa: string; video: string }): Extensions {
  return [
    StarterKit.configure({
      heading: { levels: [2, 3, 4] },
      code: false,
      codeBlock: false,
      strike: false,
      underline: false,
      horizontalRule: false,
      trailingNode: false, // abriria o texto já mudado, com um parágrafo a mais
      link: {
        openOnClick: false,
        autolink: false,
        linkOnPaste: true,
        HTMLAttributes: { target: null, rel: null, class: null },
        isAllowedUri: (u) => enderecoDeLink(u ?? "") !== "",
      },
    }),
    Figura.configure({ galeria, semPrevia: frases.sem_previa }),
    Video.configure({ rotulo: frases.video }),
    Tabela.configure({ resizable: false }),
    TableRow,
    TableHeader.extend({ addAttributes: () => semLargura }),
    TableCell.extend({ addAttributes: () => semLargura }),
  ];
}

/** O texto do editor no formato do arquivo do site. */
export function htmlDoEditor(e: Pick<Editor, "schema" | "state">): string {
  const div = document.createElement("div");
  div.append(DOMSerializer.fromSchema(e.schema).serializeFragment(e.state.doc.content));
  return serializar(div);
}
