import { EditorContent, useEditor, useEditorState, type Editor } from "@tiptap/react";
import { useId, useState } from "react";
import type { IndiceDoSite } from "./checagem/regras.mjs";
import { extensoes, htmlDoEditor, type Galeria } from "./editor";
import { enderecoDeLink, limparColado, paraOEditor, RELS } from "./html";
import { Entrada } from "./pecas";
import T from "./textos.json";

export type { Editor };

// O campo do texto, com a barra de formatação. O corpo só é regravado quando alguém escreve: abrir um texto não o muda.
export function useEditorDoBlog({ corpo, galeria, aoMudar, aoColarImagem }: { corpo: string; galeria: Galeria; aoMudar: (html: string) => void; aoColarImagem: () => void }) {
  return useEditor({
    extensions: extensoes(galeria, T.escrever),
    content: paraOEditor(corpo),
    injectCSS: false, // a política de conteúdo do app não aceita estilo escrito na página; as regras estão em blog.css
    editorProps: {
      attributes: { "aria-label": T.escrever.corpo, role: "textbox", "aria-multiline": "true", class: "blog-corpo texto", spellcheck: "true", lang: "pt-BR" },
      transformPastedHTML: (html) => {
        const limpo = limparColado(html);
        if (limpo.imagens) aoColarImagem();
        return limpo.html;
      },
      // Arquivo solto ou colado sem HTML também não entra por aqui.
      handlePaste: (_v, e) => {
        const so = Boolean(e.clipboardData?.files.length) && !e.clipboardData?.getData("text/html") && !e.clipboardData?.getData("text/plain");
        if (so) aoColarImagem();
        return so;
      },
      handleDrop: (_v, e, _f, moveu) => {
        const arquivo = !moveu && Boolean((e as DragEvent).dataTransfer?.files.length);
        if (arquivo) {
          e.preventDefault();
          aoColarImagem();
        }
        return arquivo;
      },
    },
    onUpdate: ({ editor, transaction }) => transaction.docChanged && aoMudar(htmlDoEditor(editor)),
  });
}

export function CampoDoTexto({ editor, indice, aoPedirImagem }: { editor: Editor; indice: IndiceDoSite | null; aoPedirImagem: () => void }) {
  const B = T.barra;
  const [comLink, setComLink] = useState(false);
  const e = useEditorState({
    editor,
    selector: ({ editor: x }) => ({
      h2: x.isActive("heading", { level: 2 }), h3: x.isActive("heading", { level: 3 }), negrito: x.isActive("bold"), italico: x.isActive("italic"), link: x.isActive("link"),
      lista: x.isActive("bulletList"), numerada: x.isActive("orderedList"), tabela: x.isActive("table"), citacao: x.isActive("blockquote"), volta: x.can().undo(), refaz: x.can().redo(),
    }),
  });
  const c = () => editor.chain().focus();
  const botao = (nome: string, agir: () => void, ativo?: boolean, desligado = false) => (
    <button type="button" key={nome} aria-pressed={ativo} disabled={desligado} onMouseDown={(ev) => ev.preventDefault()} onClick={agir}>
      {nome}
    </button>
  );
  return (
    <div className="blog-editor">
      <div className="blog-barra" role="toolbar" aria-label={B.rotulo}>
        {botao(B.h2, () => c().toggleHeading({ level: 2 }).run(), e.h2)}
        {botao(B.h3, () => c().toggleHeading({ level: 3 }).run(), e.h3)}
        {botao(B.negrito, () => c().toggleBold().run(), e.negrito)}
        {botao(B.italico, () => c().toggleItalic().run(), e.italico)}
        {botao(B.link, () => setComLink((v) => !v), e.link)}
        {botao(B.lista, () => c().toggleBulletList().run(), e.lista)}
        {botao(B.numerada, () => c().toggleOrderedList().run(), e.numerada)}
        {botao(B.tabela, () => c().insertTable({ rows: 3, cols: 3, withHeaderRow: true }).run(), e.tabela, e.tabela)}
        {botao(B.imagem, aoPedirImagem)}
        {botao(B.citacao, () => c().toggleBlockquote().run(), e.citacao)}
        {botao(B.desfazer, () => c().undo().run(), undefined, !e.volta)}
        {botao(B.refazer, () => c().redo().run(), undefined, !e.refaz)}
      </div>
      {e.tabela ? (
        <div className="blog-barra menor" role="toolbar" aria-label={B.tabela}>
          {botao(B.linha_mais, () => c().addRowAfter().run())}
          {botao(B.coluna_mais, () => c().addColumnAfter().run())}
          {botao(B.linha_menos, () => c().deleteRow().run())}
          {botao(B.coluna_menos, () => c().deleteColumn().run())}
          {botao(B.tabela_menos, () => c().deleteTable().run())}
        </div>
      ) : null}
      {comLink ? <FormularioDeLink key={editor.state.selection.from} editor={editor} indice={indice} fechar={() => setComLink(false)} /> : null}
      <EditorContent editor={editor} />
    </div>
  );
}

function FormularioDeLink({ editor, indice, fechar }: { editor: Editor; indice: IndiceDoSite | null; fechar: () => void }) {
  const L = T.link;
  const atual = editor.getAttributes("link") as { href?: string; rel?: string };
  const [destino, setDestino] = useState(atual.href ?? "");
  const [pago, setPago] = useState(/sponsored/.test(atual.rel ?? ""));
  const [erro, setErro] = useState("");
  const lista = useId();
  const paginas = [...(indice?.posts ?? []).map((p) => ({ rota: `/blog/${p.slug}/`, titulo: p.titulo })), ...(indice?.paginas ?? [])];
  const semTexto = editor.state.selection.empty && !editor.isActive("link");

  function por() {
    const achada = paginas.find((p) => p.titulo === destino.trim());
    const href = enderecoDeLink(achada?.rota ?? destino);
    if (!href) return setErro(L.invalido);
    // Só a caixa de patrocinado mexe nesta marca: as outras que o link já tinha ficam.
    const rel = (atual.rel ?? "").split(/\s+/).filter((r) => RELS.includes(r) && r !== "sponsored");
    if (pago) rel.push("sponsored");
    editor.chain().focus().extendMarkRange("link").setLink({ href, rel: rel.join(" ") || null } as { href: string }).run();
    fechar();
  }
  return (
    <div className="blog-form" role="group" aria-label={L.titulo} onKeyDown={(e) => e.key === "Enter" && e.target instanceof HTMLInputElement && (e.preventDefault(), semTexto || por())}>
      {semTexto ? <p>{L.sem_selecao}</p> : null}
      <Entrada rotulo={L.destino} valor={destino} mudar={setDestino} ajuda={L.destino_ajuda} lista={lista} largo />
      <datalist id={lista}>
        {paginas.map((p) => (
          <option key={p.rota} value={p.titulo}>
            {p.rota}
          </option>
        ))}
      </datalist>
      <label className="blog-caixa">
        <input type="checkbox" checked={pago} onChange={(e) => setPago(e.target.checked)} /> {L.patrocinado}
      </label>
      {pago ? <p className="ajuda">{L.patrocinado_ajuda}</p> : null}
      {erro ? <p className="problema" role="alert">{erro}</p> : null}
      <div className="blog-acoes">
        <button type="button" className="botao" disabled={semTexto} onClick={por}>{L.por}</button>
        {atual.href ? (
          <button type="button" className="botao secundario" onClick={() => (editor.chain().focus().extendMarkRange("link").unsetLink().run(), fechar())}>{L.tirar}</button>
        ) : null}
        <button type="button" className="botao secundario" onClick={fechar}>{T.cancelar}</button>
      </div>
    </div>
  );
}

/** Leva o cursor ao bloco em que o trecho está. Devolve falso quando ele não está no corpo. */
export function irAoTrecho(editor: Editor, trecho: string): boolean {
  const limpo = (t: string) => t.replace(/\s+/g, " ").trim();
  const buscado = limpo(trecho).replace(/\.{3}$/, "").slice(0, 60);
  let onde = -1;
  editor.state.doc.descendants((no, pos) => {
    if (onde < 0 && no.isTextblock && buscado && limpo(no.textContent).includes(buscado)) onde = pos + 1;
    return onde < 0;
  });
  if (onde < 0) return false;
  editor.chain().focus().setTextSelection(onde).scrollIntoView().run();
  return true;
}
/** A descrição mudou no cadastro da imagem: muda também em cada lugar do texto. */
export function trocarDescricao(editor: Editor, src: string, alt: string) {
  const { tr } = editor.state;
  editor.state.doc.descendants((no, pos) => {
    if (no.type.name === "figura" && no.attrs.src === src && no.attrs.alt !== alt) tr.setNodeMarkup(pos, undefined, { ...no.attrs, alt });
  });
  if (tr.docChanged) editor.view.dispatch(tr);
}
