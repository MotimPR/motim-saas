import { useCallback, useDeferredValue, useEffect, useMemo, useRef, useState } from "react";
import type { IndiceDoSite } from "./checagem/regras.mjs";
import { checarTexto, semFonte, type Contexto } from "./checar";
import { Galeria } from "./editor";
import { CampoDoTexto, useEditorDoBlog } from "./CampoDoTexto";
import type { Campos, FonteDoBlog, LinkDoTexto, Modo, Numero, Presente, TextoAberto, TextoDaLista, VersaoInteira } from "./fonteBlog";
import { esquecer, guardadas, saidas, type GuardadaDoTexto } from "./guardadas";
import { paraOEditor } from "./html";
import { trazerLinks } from "./links";
import { PainelChecagem } from "./PainelChecagem";
import { PainelDetalhes, PainelGoogle, PainelImagens, PainelVersoes } from "./PaineisDeApoio";
import { PainelLinks } from "./PainelLinks";
import { Entrada, Falha, nomesDe, preencher } from "./pecas";
import { Previa } from "./Previa";
import { emAndamento, nadaNovo, oQueFalta, Publicar, type Falta } from "./Publicar";
import { useRascunho } from "./rascunho";
import { useAcao, type Tela } from "./tela";
import T from "./textos.json";
import { contarPalavras, diaEHora, emDados, fraseDoErro, hojeEmSaoPaulo, hora, igual, mostrar, mudaram, soCampos, trocarComSetas } from "./uteis";

const E = T.escrever;
export const PRESENCA = 45_000;
export const ACOMPANHAR = 15_000;
type Aba = "checagem" | "links" | "google" | "imagens" | "detalhes" | "versoes";
const ABAS: Aba[] = ["checagem", "links", "google", "imagens", "detalhes", "versoes"];

interface Dados { aberto: TextoAberto; noAr: VersaoInteira | null; links: LinkDoTexto[]; numeros: Numero[] }
async function lerTudo(fonte: FonteDoBlog, id: number, antes?: Dados): Promise<Dados> {
  const [aberto, links, numeros] = await Promise.all([fonte.lerTexto(id), fonte.listarLinks(id), fonte.listarNumeros(id)]);
  const v = aberto.no_ar?.id;
  return { aberto, links, numeros, noAr: v === undefined ? null : antes?.noAr?.id === v ? antes.noAr : await fonte.lerVersao(v) };
}

export function AbrirTexto({ fonte, id, ...resto }: { fonte: FonteDoBlog; id: number; textos: TextoDaLista[]; indice: IndiceDoSite | null; ir: (caminho: string) => void; aoMudar: () => void }) {
  const [dados, setDados] = useState<Dados | null>(null);
  const [erro, setErro] = useState("");
  const [vez, setVez] = useState(0);
  useEffect(() => {
    let vale = true;
    setErro("");
    // A gravação de quem acabou de sair deste texto termina antes de ele ser lido de novo.
    (saidas.get(id) ?? Promise.resolve()).then(() => lerTudo(fonte, id)).then((d) => vale && setDados(d), (e: unknown) => vale && setErro(fraseDoErro(e)));
    return () => void (vale = false);
  }, [fonte, id, vez]);
  if (erro) return <Falha frase={erro} aoTentar={() => setVez((v) => v + 1)} />;
  if (!dados) return <p className="painel-estado">{T.carregando}</p>;
  return <Escrever key={id} fonte={fonte} inicial={dados} {...resto} />;
}

function Escrever({ fonte, inicial, textos, indice, ir, aoMudar }: { fonte: FonteDoBlog; inicial: Dados; textos: TextoDaLista[]; indice: IndiceDoSite | null; ir: (caminho: string) => void; aoMudar: () => void }) {
  const [dados, setDados] = useState(inicial);
  const { aberto, noAr, links, numeros } = dados;
  const { texto, ficha, pedido } = aberto;
  const rascunho = useRascunho(fonte, inicial.aberto, aoMudar);
  const { campos, mudar } = rascunho;
  const atuais = useRef(campos);
  atuais.current = campos;
  const [galeria] = useState(() => new Galeria());
  const [hoje] = useState(hojeEmSaoPaulo);
  const [aba, setAba] = useState<Aba>("checagem");
  const [publicando, setPublicando] = useState(false);
  const [chamadas, setChamadas] = useState(0); // quantas vezes outra parte da tela mandou para uma aba
  const abaAgora = useRef(aba);
  abaAgora.current = aba;
  const [vista, setVista] = useState<"editar" | "previa">("editar");
  const [vendo, setVendo] = useState<VersaoInteira | null>(null);
  const [modo, setModo] = useState<Modo>(texto.situacao === "rascunho" || ficha ? "texto" : "correcao");
  const [presentes, setPresentes] = useState<Presente[]>(aberto.editando);
  const [colou, setColou] = useState(false);
  const [trocando, setTrocando] = useState(false);
  // O que esta pessoa escreveu aqui antes e não foi salvo. Se o banco já tem igual, não há o que recuperar.
  const [porRecuperar, setPorRecuperar] = useState(() => guardadas().filter((g): g is GuardadaDoTexto => g.tipo === "texto" && g.id === texto.id && Object.keys(mudaram(soCampos(aberto.versao), g.dados)).length > 0));
  const acao = useAcao();
  const repetir = useRef(() => {}); // no conflito, a última ação pedida: é ela que "Tentar de novo" repete

  const editor = useEditorDoBlog({ corpo: campos.corpo ?? "", galeria, aoMudar: (corpo) => mudar({ corpo }), aoColarImagem: () => setColou(true) });
  const porNoEditor = (c: Campos) => editor?.commands.setContent(paraOEditor(c.corpo ?? ""), { emitUpdate: false });
  const dadosAgora = useRef(dados);
  dadosAgora.current = dados;
  const recarregar = useCallback(async () => {
    setDados(await lerTudo(fonte, texto.id, dadosAgora.current));
    aoMudar();
  }, [fonte, texto.id, aoMudar]);

  useEffect(() => {
    let vale = true;
    const marcar = () => void fonte.marcarPresenca(texto.id).then((p) => vale && setPresentes(p), () => undefined); // presença é aviso: falhar não atrapalha
    marcar();
    const relogio = setInterval(marcar, PRESENCA);
    return () => {
      vale = false;
      clearInterval(relogio);
      void fonte.sairDoTexto(texto.id).catch(() => undefined);
    };
  }, [fonte, texto.id]);

  // Enquanto o robô trabalha, a tela olha o pedido e só relê o texto inteiro quando algo mudou.
  const acompanhar = emAndamento(pedido) || texto.conferir_com_o_site;
  useEffect(() => {
    if (!acompanhar) return;
    const relogio = setInterval(
      () =>
        void fonte.lerTexto(texto.id).then((t) => {
          const antes = dadosAgora.current.aberto;
          if (!igual(t.pedido, antes.pedido) || t.texto.conferir_com_o_site !== antes.texto.conferir_com_o_site) return recarregar();
        }).catch(() => undefined), // olhar de novo daqui a pouco resolve
      ACOMPANHAR,
    );
    return () => clearInterval(relogio);
  }, [acompanhar, fonte, texto.id, recarregar]);

  const { imagens } = aberto;
  useEffect(() => {
    for (const i of imagens)
      if (i.sha256 && !galeria.ler(i.caminho))
        void fonte.baixarImagem(texto.id, i).then(async (b) => b && galeria.por(i.caminho, await emDados(b)), () => undefined);
  }, [fonte, galeria, imagens, texto.id]);

  const contexto = useMemo<Contexto | null>(
    () => indice && { aberto, noAr, links, numeros, indice, hoje, enderecos: new Map(textos.flatMap((t) => (t.endereco ? [[t.id, t.endereco]] : []))) },
    [indice, aberto, noAr, links, numeros, hoje, textos],
  );
  const adiados = useDeferredValue(campos);
  const itens = useMemo(() => contexto && checarTexto(adiados, modo, contexto), [adiados, modo, contexto]);
  const antigos = useMemo(() => (contexto && noAr ? semFonte(checarTexto(noAr, "correcao", contexto)).length : 0), [contexto, noAr]);

  useEffect(() => void (publicando && mostrar("blog-publicar")), [publicando]);
  useEffect(() => void (chamadas && mostrar(`blog-aba-${abaAgora.current}`, "blog-abas")), [chamadas]);
  useEffect(() => void (vendo && mostrar("blog-folha")), [vendo]);

  if (!editor) return null;
  const tela: Tela = { fonte, aberto, noAr, campos, mudar, textos, indice, links, numeros, itens, modo, setModo, galeria, editor, hoje, recarregar };
  const faltas = oQueFalta(tela);
  const naFila = pedido?.situacao === "na_fila" || pedido?.situacao === "publicando";

  const abrirAba = (a: Aba) => (setPublicando(false), setAba(a), setChamadas((n) => n + 1));
  const irAFicha = () => ir(ficha ? `/blog/ficha/${ficha.id}` : `/blog/ficha/nova/${texto.id}`);
  const irAFalta = (f: Falta["ir"]) => (f === "ficha" ? irAFicha() : f === "base" ? document.getElementById("blog-base")?.focus() : f && abrirAba(f));
  // Até a troca terminar ninguém escreve: o que entrasse no meio iria para o banco sem aparecer na tela, ou o contrário.
  const trocarTudo = async (c: Campos, trouxeONoAr?: number, aoTrocar?: () => void) => {
    repetir.current = () => void trocarTudo(c, trouxeONoAr, aoTrocar);
    let trocou = false;
    await acao.rodar(async () => {
      setTrocando(true);
      editor.setEditable(false, false);
      try {
        trocou = await rascunho.insistir({ campos: c, trouxeONoAr });
        if (trocou && !editor.isDestroyed) porNoEditor(c);
      } finally {
        editor.setEditable(true, false);
        setTrocando(false);
      }
      if (!trocou) return;
      aoTrocar?.();
      setVendo(null);
      await recarregar();
    });
  };
  const resolver = (g: GuardadaDoTexto) => (esquecer(g.chave), setPorRecuperar((l) => l.filter((x) => x !== g)));
  const salvarAMinha = () => {
    repetir.current = salvarAMinha;
    void acao.rodar(async () => (await rascunho.insistir()) && recarregar());
  };
  const salvo = { salvo: preencher(E.salvo, { hora: hora(rascunho.salvaEm) }), por_salvar: E.por_salvar, salvando: E.salvando, erro: E.nao_salvou, conflito: E.nao_salvou }[rascunho.situacao];

  return (
    <div className="blog-escrever">
      <div className="linha-modulo">
        <button type="button" className="blog-voltar" onClick={() => ir("/blog")}>{E.voltar}</button>
        <h1>{campos.titulo || T.sem_titulo}</h1>
        <p className="dado" role="status">
          {preencher(E.versao, { n: String(rascunho.numero) })}, {salvo}
        </p>
        <span className="blog-topo">
          {ficha || texto.situacao === "no_ar" ? <button type="button" className="botao secundario" onClick={irAFicha}>{E.ver_ficha}</button> : null}
          <button type="button" className="botao secundario" onClick={() => setVista((v) => (v === "editar" ? "previa" : "editar"))}>{vista === "editar" ? E.previa : E.editar}</button>
          <button type="button" className="botao" aria-expanded={publicando} onClick={() => setPublicando((v) => !v)}>
            {faltas.length && !naFila && !nadaNovo(faltas) ? preencher(E.publicar_falta, { n: String(faltas.length) }) : E.publicar}
          </button>
        </span>
      </div>

      <div className="blog-avisos">
        {presentes.length ? <p className="blog-nota">{preencher(presentes.length > 1 ? E.presentes_varios : E.presentes, { quem: nomesDe(presentes.map((p) => p.email)) })}</p> : null}
        {porRecuperar.map((g) => (
          <div key={g.chave} className="alerta blog-alerta" role="alert">
            <p>{preencher(T.guardadas.no_texto, { quando: diaEHora(g.quando) })}</p>
            <span className="blog-acoes">
              <button type="button" className="botao" disabled={acao.ocupado} onClick={() => void trocarTudo(soCampos(g.dados), undefined, () => resolver(g))}>{T.guardadas.usar}</button>
              <button type="button" className="botao secundario" disabled={acao.ocupado} onClick={() => resolver(g)}>{T.guardadas.descartar}</button>
            </span>
            <p className="ajuda">{T.guardadas.ajuda}</p>
          </div>
        ))}
        {rascunho.situacao === "conflito" && rascunho.erro ? <Falha frase={rascunho.erro} aoTentar={() => repetir.current()} /> : null}
        {rascunho.situacao === "erro" ? <Falha frase={rascunho.erro} aoTentar={() => void rascunho.salvar()} /> : null}
        {rascunho.situacao === "conflito" ? (
          <div className="alerta blog-alerta" role="alert">
            <p>{E.conflito}</p>
            <span className="blog-acoes">
              <button type="button" className="botao" disabled={acao.ocupado} onClick={salvarAMinha}>{E.conflito_minha}</button>
              <button type="button" className="botao secundario" disabled={acao.ocupado} onClick={() => void acao.rodar(async () => setVendo((await fonte.lerTexto(texto.id)).versao))}>{E.conflito_dela}</button>
            </span>
            <p className="ajuda">{E.conflito_ajuda}</p>
          </div>
        ) : null}
        {texto.conferir_com_o_site ? <p className="alerta">{E.conferir}</p> : null}
        {naFila ? <p className="blog-nota">{E.travado}</p> : null}
        {aberto.base_desatualizada && noAr && !vendo ? (
          <div className="alerta blog-alerta" id="blog-base" tabIndex={-1}>
            <p>{E.base}</p>
            <span className="blog-acoes">
              {aberto.no_ar?.origem === "link" ? (
                <button
                  type="button"
                  className="botao"
                  disabled={acao.ocupado}
                  onClick={() => {
                    const c = atuais.current;
                    const { corpo, faltou } = trazerLinks(c.corpo ?? "", noAr.corpo ?? "", links);
                    if (faltou) acao.setErro(preencher(E.base_faltou, { n: String(faltou) }));
                    else void trocarTudo({ ...c, corpo }, noAr.id);
                  }}
                >
                  {E.base_links}
                </button>
              ) : null}
              <button type="button" className="botao secundario" disabled={acao.ocupado} onClick={() => void trocarTudo(soCampos(noAr), noAr.id)}>{E.base_recomecar}</button>
            </span>
            <p className="ajuda">{E.base_ajuda}</p>
          </div>
        ) : null}
        {antigos ? (
          <p className="blog-nota">
            {preencher(E.antigo_sem_fonte, { n: String(antigos) })} <button type="button" className="blog-discreto" onClick={() => abrirAba("checagem")}>{E.antigo_ver}</button>
          </p>
        ) : null}
        {colou ? (
          <p className="blog-nota" role="status">
            {E.colou_imagem} <button type="button" className="blog-discreto" onClick={() => setColou(false)}>{T.fechar}</button>
          </p>
        ) : null}
        {acao.erro ? <Falha frase={acao.erro} /> : null}
      </div>

      <div className="blog-colunas" inert={trocando}>
        <div className="blog-folha" id="blog-folha" tabIndex={-1}>
          {vendo ? (
            <>
              <div className="blog-nota">
                {preencher(T.versoes.vendo, { n: String(vendo.numero) })}{" "}
                <span className="blog-acoes">
                  <button type="button" disabled={acao.ocupado} onClick={() => void trocarTudo(soCampos(vendo))}>{T.versoes.voltar}</button>
                  <button type="button" onClick={() => setVendo(null)}>{T.versoes.sair}</button>
                </span>
              </div>
              <Previa campos={vendo} publicado={texto.publicado} atualizado={texto.atualizado} galeria={galeria} indice={indice} />
            </>
          ) : vista === "previa" ? (
            <Previa campos={campos} publicado={texto.publicado ?? hoje} atualizado={modo === "texto" ? hoje : texto.atualizado} galeria={galeria} indice={indice} />
          ) : (
            <div className="blog-campos uma">
              <Entrada rotulo={E.titulo} valor={campos.titulo} mudar={(v) => mudar({ titulo: v })} max={300} />
              <Entrada rotulo={E.resumo} valor={campos.resumo} mudar={(v) => mudar({ resumo: v })} linhas={3} max={2000} conta={preencher(E.palavras, { n: String(contarPalavras(campos.resumo ?? "")) })} ajuda={E.resumo_ajuda} />
              <CampoDoTexto editor={editor} indice={indice} aoPedirImagem={() => abrirAba("imagens")} />
              <Perguntas faq={campos.faq ?? []} mudar={(faq) => mudar({ faq: faq.length ? faq : null })} />
            </div>
          )}
        </div>
        <aside className="blog-lado">
          {publicando ? <Publicar tela={tela} contexto={contexto} lerCampos={() => atuais.current} faltas={faltas} ir={irAFalta} salvar={rascunho.salvar} /> : null}
          <div className="blog-abas" id="blog-abas" role="tablist" aria-label={T.abas.rotulo} onKeyDown={(e) => trocarComSetas(e, ABAS, aba, setAba)}>
            {ABAS.map((a) => (
              <button key={a} type="button" role="tab" id={`blog-aba-${a}`} aria-selected={aba === a} tabIndex={aba === a ? 0 : -1} aria-controls="blog-painel" onClick={() => setAba(a)}>
                {T.abas[a]}
                {a === "checagem" && itens?.some((i) => i.nivel === "barra") ? <b className="num"> {itens.filter((i) => i.nivel === "barra").length}</b> : null}
              </button>
            ))}
          </div>
          <div id="blog-painel" role="tabpanel" aria-labelledby={`blog-aba-${aba}`} className="blog-painel">
            {aba === "checagem" ? <PainelChecagem tela={tela} /> : null}
            {aba === "links" ? <PainelLinks tela={tela} /> : null}
            {aba === "google" ? <PainelGoogle tela={tela} /> : null}
            {aba === "imagens" ? <PainelImagens tela={tela} /> : null}
            {aba === "detalhes" ? <PainelDetalhes key={texto.endereco} tela={tela} /> : null}
            {aba === "versoes" ? <PainelVersoes tela={tela} versao={rascunho.versao} ver={async (v) => setVendo(await fonte.lerVersao(v))} /> : null}
          </div>
        </aside>
      </div>
    </div>
  );
}

function Perguntas({ faq, mudar }: { faq: { pergunta: string; resposta: string }[]; mudar: (f: { pergunta: string; resposta: string }[]) => void }) {
  const por = (n: number, parte: Partial<{ pergunta: string; resposta: string }>) => mudar(faq.map((f, i) => (i === n ? { ...f, ...parte } : f)));
  return (
    <fieldset className="blog-faq">
      <legend>{E.faq}</legend>
      <p className="ajuda">{E.faq_ajuda}</p>
      {faq.map((f, n) => (
        <div key={n} className="blog-campos uma">
          <Entrada rotulo={preencher(E.pergunta, { n: String(n + 1) })} valor={f.pergunta} mudar={(v) => por(n, { pergunta: v })} max={500} />
          <Entrada rotulo={preencher(E.resposta, { n: String(n + 1) })} valor={f.resposta} mudar={(v) => por(n, { resposta: v })} linhas={3} max={5000} />
          <button type="button" className="blog-discreto" onClick={() => mudar(faq.filter((_, i) => i !== n))}>{preencher(E.faq_tirar, { n: String(n + 1) })}</button>
        </div>
      ))}
      {faq.length < 20 ? <button type="button" className="botao secundario" onClick={() => mudar([...faq, { pergunta: "", resposta: "" }])}>{E.faq_mais}</button> : null}
    </fieldset>
  );
}
