import { useEffect, useState, useSyncExternalStore } from "react";
import { TIPOS_DE_IMAGEM, type Imagem, type OrigemDaImagem, type VersaoDaLista } from "./fonteBlog";
import { trocarDescricao } from "./CampoDoTexto";
import { enderecoSugerido } from "./links";
import { Entrada, Escolha, Falha, nomesDe, preencher, Radios } from "./pecas";
import { nomeDoAutor } from "./Previa";
import { useAcao, type Tela } from "./tela";
import T from "./textos.json";
import { caminhoDaImagem, dia, diaEHora, emDados, imagemIncompleta, lerArquivo, medir } from "./uteis";

export function PainelGoogle({ tela: { campos, mudar, aberto } }: { tela: Tela }) {
  const G = T.google;
  const titulo = `${campos.titulo_seo || campos.titulo || T.sem_titulo} | MOTIM`;
  const d = campos.descricao ?? "";
  return (
    <div className="blog-campos uma">
      <Entrada rotulo={G.titulo_seo} valor={campos.titulo_seo} mudar={(v) => mudar({ titulo_seo: v })} max={300} conta={preencher(G.tamanho, { n: String(titulo.length), max: "65" })} ajuda={G.titulo_seo_ajuda} />
      {campos.titulo && !campos.titulo_seo ? <button type="button" className="botao secundario" onClick={() => mudar({ titulo_seo: campos.titulo })}>{G.titulo_seo_usar}</button> : null}
      <Entrada rotulo={G.descricao} valor={d} mudar={(v) => mudar({ descricao: v })} linhas={4} max={1000} conta={preencher(G.tamanho_faixa, { n: String(d.length), min: "120", max: "160" })} />
      <section className="blog-google" aria-label={G.previa}>
        <p className="rotulo">{G.previa}</p>
        <p className="endereco">motim.cc › blog › {aberto.texto.endereco ?? "…"}</p>
        <p className="titulo">{titulo.length > 65 ? `${titulo.slice(0, 62)}…` : titulo}</p>
        <p>{d ? (d.length > 160 ? `${d.slice(0, 157)}…` : d) : G.sem_descricao}</p>
        <p className="ajuda">{G.previa_ajuda}</p>
      </section>
    </div>
  );
}

const TETO = 5 * 1024 * 1024;
export function PainelImagens({ tela }: { tela: Tela }) {
  const I = T.imagens;
  const { aberto, campos, mudar, editor, galeria, fonte } = tela;
  const [arquivo, setArquivo] = useState<File | null>(null);
  const [vez, setVez] = useState(0); // esvazia o campo de arquivo depois do envio
  const [d, setD] = useState({ descricao: "", origem_tipo: null as OrigemDaImagem | null, origem: "" });
  const [uso, setUso] = useState<"corpo" | "capa">("corpo");
  const { ocupado, erro, setErro, rodar } = useAcao();

  const noTexto = (i: Imagem) => editor.chain().focus().insertContent({ type: "figura", attrs: { src: i.caminho, alt: i.descricao ?? "", width: i.largura && String(i.largura), height: i.altura && String(i.altura) } }).run();
  const naCapa = (i: Imagem) => mudar({ imagem: i.caminho, imagem_descricao: i.descricao });

  async function enviar() {
    if (!arquivo) return;
    if (arquivo.size > TETO) return setErro(I.grande);
    if (!d.descricao.trim() || !d.origem_tipo || (d.origem_tipo !== "propria" && !d.origem.trim())) return setErro(I.falta);
    const lido = await lerArquivo(arquivo);
    if (!TIPOS_DE_IMAGEM.includes(lido.tipo_mime)) return setErro(I.tipo_ruim);
    const dados = await emDados(new Blob([lido.bytes], { type: lido.tipo_mime }));
    const medidas = await medir(dados).catch(() => null);
    if (!medidas) return setErro(I.tipo_ruim);
    const nova = { caminho: caminhoDaImagem(aberto.texto.endereco ?? arquivo.name, lido, tela.hoje), descricao: d.descricao.trim(), origem_tipo: d.origem_tipo, origem: d.origem.trim() || null, ...medidas };
    const deu = await rodar(async () => {
      const id = await fonte.enviarImagem(aberto.texto.id, lido, nova);
      galeria.por(nova.caminho, dados);
      const imagem = { ...nova, id, sha256: lido.sha256, tipo_mime: lido.tipo_mime };
      if (uso === "capa") naCapa(imagem);
      else noTexto(imagem);
      await tela.recarregar();
    });
    if (deu) {
      setArquivo(null);
      setVez((v) => v + 1);
      setD({ descricao: "", origem_tipo: null, origem: "" });
    }
  }
  return (
    <>
      <div className="blog-form" role="group" aria-label={I.enviar}>
        <div className="campo">
          <label htmlFor="blog-arquivo">{I.arquivo}</label>
          <input key={vez} id="blog-arquivo" type="file" accept={TIPOS_DE_IMAGEM.join(",")} onChange={(e) => (setErro(""), setArquivo(e.target.files?.[0] ?? null))} />
        </div>
        <Entrada rotulo={I.descricao} valor={d.descricao} mudar={(v) => setD((x) => ({ ...x, descricao: v }))} ajuda={I.descricao_ajuda} max={500} />
        <Escolha<OrigemDaImagem> rotulo={I.origem_tipo} valor={d.origem_tipo} opcoes={I.origens} vazio={T.ficha.escolha} mudar={(v) => setD((x) => ({ ...x, origem_tipo: v }))} />
        {d.origem_tipo && d.origem_tipo !== "propria" ? <Entrada rotulo={I.origem} valor={d.origem} mudar={(v) => setD((x) => ({ ...x, origem: v }))} max={500} /> : null}
        <Radios rotulo={I.usar} valor={uso} opcoes={I.usos} mudar={setUso} />
        {erro ? <p className="problema" role="alert">{erro}</p> : null}
        <button type="button" className="botao" disabled={!arquivo || ocupado} onClick={() => void enviar()}>{ocupado ? I.enviando : I.por}</button>
      </div>
      {aberto.imagens.length ? (
        <ul className="blog-imagens">
          {aberto.imagens.map((i) => (
            <UmaImagem
              key={i.id}
              i={i}
              tela={tela}
              capa={campos.imagem === i.caminho}
              emUso={campos.imagem === i.caminho || (campos.corpo ?? "").includes(`"${i.caminho}"`)}
              noTexto={() => noTexto(i)}
              naCapa={() => (campos.imagem === i.caminho ? mudar({ imagem: null, imagem_descricao: null }) : naCapa(i))}
            />
          ))}
        </ul>
      ) : (
        <p>{I.nenhuma}</p>
      )}
    </>
  );
}
function UmaImagem({ i, tela, capa, emUso, noTexto, naCapa }: { i: Imagem; tela: Tela; capa: boolean; emUso: boolean; noTexto: () => void; naCapa: () => void }) {
  const I = T.imagens;
  const dados = useSyncExternalStore(tela.galeria.ouvir, () => tela.galeria.ler(i.caminho));
  const [d, setD] = useState({ descricao: i.descricao ?? "", origem_tipo: i.origem_tipo, origem: i.origem ?? "" });
  const { ocupado, erro, setErro, rodar } = useAcao();
  const mudou = d.descricao !== (i.descricao ?? "") || d.origem_tipo !== i.origem_tipo || d.origem !== (i.origem ?? "");
  const salvar = () =>
    rodar(async () => {
      const descricao = d.descricao.trim() || null;
      await tela.fonte.corrigirImagem(i.id, { descricao, origem_tipo: d.origem_tipo, origem: d.origem.trim() || null });
      // A descrição vai escrita no texto e na capa: muda nos dois.
      trocarDescricao(tela.editor, i.caminho, descricao ?? "");
      if (capa) tela.mudar({ imagem_descricao: descricao });
      await tela.recarregar();
    });
  return (
    <li>
      {dados ? <img src={dados} alt={i.descricao ?? ""} /> : <p className="blog-sem-previa">{T.escrever.sem_previa}</p>}
      <span className="ajuda">
        {i.caminho.split("/").at(-1)} {i.largura && i.altura ? `${i.largura} × ${i.altura}` : null} {capa ? <b>{I.capa}</b> : null}
      </span>
      {imagemIncompleta(i) ? <p className="problema">{I.falta}</p> : null}
      <Entrada rotulo={I.descricao} valor={d.descricao} mudar={(v) => setD((x) => ({ ...x, descricao: v }))} max={500} />
      <Escolha<OrigemDaImagem> rotulo={I.origem_tipo} valor={d.origem_tipo} opcoes={I.origens} vazio={T.ficha.escolha} mudar={(v) => setD((x) => ({ ...x, origem_tipo: v }))} />
      <Entrada rotulo={I.origem} valor={d.origem} mudar={(v) => setD((x) => ({ ...x, origem: v }))} max={500} />
      {erro ? <p className="problema" role="alert">{erro}</p> : null}
      <span className="blog-acoes">
        {mudou ? <button type="button" disabled={ocupado} onClick={() => void salvar()}>{I.salvar}</button> : null}
        <button type="button" onClick={noTexto}>{I.no_texto}</button>
        <button type="button" onClick={naCapa}>{capa ? I.capa_tirar : I.capa_por}</button>
        <button type="button" disabled={ocupado} onClick={() => (emUso ? setErro(I.em_uso) : void rodar(async () => (await tela.fonte.removerImagem(i.id), tela.recarregar())))}>{I.remover}</button>
      </span>
    </li>
  );
}

export function PainelDetalhes({ tela }: { tela: Tela }) {
  const D = T.detalhes;
  const { aberto, campos, mudar, indice, fonte, hoje } = tela;
  const { texto } = aberto;
  const [endereco, setEndereco] = useState(texto.endereco ?? enderecoSugerido(campos.titulo ?? ""));
  const [ok, setOk] = useState({ de: "", em: hoje });
  const { ocupado, erro, setErro, rodar } = useAcao();
  const comOk = aberto.autorizacoes.find((a) => a.autor === campos.autor);
  const pagina = (rota: string) => indice?.paginas?.find((p) => p.rota === rota)?.titulo ?? rota;
  // Valor que o índice não tem continua na lista: trocar de campo não pode apagar o que estava escrito.
  const comAtual = (o: Record<string, string>, atual: string | null, nome: (v: string) => string = (v) => v) => (atual && !(atual in o) ? { ...o, [atual]: nome(atual) } : o);
  const definir = () => {
    if (!/^[a-z0-9]+(-[a-z0-9]+)*$/.test(endereco) || endereco.length > 120) return setErro(D.endereco_ruim);
    void rodar(async () => (await fonte.definirEndereco(texto.id, endereco), tela.recarregar()));
  };
  const parados = aberto.texto.situacao === "rascunho" && tela.links.some((l) => l.sentido === "entra" && l.situacao === "aceito" && texto.endereco && !l.trecho_depois?.includes(`/blog/${texto.endereco}/`));
  return (
    <div className="blog-campos uma">
      {texto.situacao === "no_ar" ? (
        <p>
          <b>{D.endereco}</b>: /blog/{texto.endereco}/ <span className="ajuda">{D.endereco_fixo}</span>
        </p>
      ) : (
        <>
          <Entrada rotulo={D.endereco} valor={endereco} mudar={setEndereco} max={120} ajuda={D.endereco_ajuda} />
          {endereco && endereco !== texto.endereco ? <button type="button" className="botao secundario" disabled={ocupado} onClick={definir}>{D.endereco_salvar}</button> : null}
          {parados ? <p className="blog-nota">{D.endereco_links}</p> : null}
        </>
      )}
      {erro ? <Falha frase={erro} /> : null}
      <Escolha rotulo={D.autor} valor={campos.autor} vazio={D.motim} opcoes={comAtual(Object.fromEntries((indice?.autores ?? []).map((a) => [a, nomeDoAutor(a)])), campos.autor, nomeDoAutor)} mudar={(v) => mudar({ autor: v })} />
      {campos.autor ? (
        comOk ? (
          <p>{preencher(D.ok_feito, { quem: comOk.ok_de, quando: dia(comOk.ok_em) })}</p>
        ) : (
          <div className="blog-form" role="group" aria-label={D.ok_titulo}>
            <p>{D.ok_falta}</p>
            <Entrada rotulo={D.ok_de} valor={ok.de} mudar={(v) => setOk((x) => ({ ...x, de: v }))} max={120} />
            <Entrada rotulo={D.ok_em} tipo="date" valor={ok.em} mudar={(v) => setOk((x) => ({ ...x, em: v }))} />
            <button type="button" className="botao secundario" disabled={ocupado || ok.de.trim().length < 2 || !ok.em} onClick={() => void rodar(async () => (await fonte.registrarOk(texto.id, campos.autor!, ok.de.trim(), ok.em), tela.recarregar()))}>
              {D.ok_salvar}
            </button>
          </div>
        )
      ) : null}
      <Escolha
        rotulo={D.guia}
        valor={campos.guia}
        vazio={D.nenhum}
        opcoes={comAtual(Object.fromEntries((indice?.guias ?? []).map((g) => [g.split("/")[2] ?? g, pagina(g)])), campos.guia)}
        mudar={(v) => mudar({ guia: v })}
      />
      <Escolha rotulo={D.servico} valor={campos.servico} vazio={D.nenhum} opcoes={comAtual(Object.fromEntries((indice?.servicos ?? []).map((s) => [s, pagina(s)])), campos.servico)} mudar={(v) => mudar({ servico: v })} />
      <Radios rotulo={D.teve_ia} valor={campos.teve_ia === null ? "vazio" : campos.teve_ia ? "sim" : "nao"} opcoes={D.respostas} mudar={(v) => mudar({ teve_ia: v === "vazio" ? null : v === "sim" })} />
      <Entrada rotulo={D.relacao} valor={campos.relacao_comercial} mudar={(v) => mudar({ relacao_comercial: v })} linhas={2} max={500} ajuda={D.relacao_ajuda} />
    </div>
  );
}

export function PainelVersoes({ tela, versao, ver }: { tela: Tela; versao: number; ver: (id: number) => Promise<void> }) {
  const V = T.versoes;
  const [versoes, setVersoes] = useState<VersaoDaLista[] | null>(null);
  const { erro, rodar } = useAcao();
  const { fonte, aberto } = tela;
  const texto = aberto.texto.id;
  useEffect(() => {
    let vale = true;
    void rodar(async () => {
      const lista = await fonte.listarVersoes(texto);
      if (vale) setVersoes(lista);
    });
    return () => void (vale = false);
  }, [fonte, texto, versao, rodar]);
  if (erro) return <Falha frase={erro} />;
  if (!versoes) return <p>{T.carregando}</p>;
  return (
    <ul className="blog-versoes">
      {versoes.map((v) => (
        <li key={v.id}>
          <b>{preencher(V.linha, { n: String(v.numero) })}</b> {v.atual ? <span className="blog-selo">{V.atual}</span> : null} {v.no_ar ? <span className="blog-selo no_ar">{V.no_ar}</span> : null}
          <span className="ajuda">
            {v.origem === "editor" && v.criada_por ? preencher(V.quem, { quando: diaEHora(v.salva_em), quem: nomesDe([v.criada_por]) }) : preencher(v.origem === "link" ? V.link : V.importada, { quando: diaEHora(v.criada_em) })}
          </span>
          {v.atual ? null : <button type="button" aria-label={preencher(V.ver_rotulo, { n: String(v.numero) })} onClick={() => void rodar(() => ver(v.id))}>{V.ver}</button>}
        </li>
      ))}
    </ul>
  );
}
