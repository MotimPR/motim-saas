import { useMemo, useState } from "react";
import { links as linksDoHtml } from "./checagem/html.mjs";
import { defeitosDoLink } from "./checar";
import { LIMITE_DA_BUSCA, type LinkASugerir, type LinkDoTexto } from "./fonteBlog";
import { comFraseNova, linkDoLugar, lugaresParaOLink, paragrafosDe, termoNoCorpo, type Lugar } from "./links";
import { Entrada, Escolha, Falha, preencher } from "./pecas";
import { useAcao, type Tela } from "./tela";
import T from "./textos.json";

const L = T.links;

export function PainelLinks({ tela }: { tela: Tela }) {
  const { aberto, campos, indice, links, fonte, textos } = tela;
  const { id, endereco } = aberto.texto;
  const saem = useMemo(() => linksDoHtml(campos.corpo ?? ""), [campos.corpo]);
  const caminho = (href: string) => href.replace(/^https?:\/\/(www\.)?motim\.cc(?=\/)/i, "").replace(/[?#].*$/, "");
  const tem = (rotas: string[]) => saem.some((l) => rotas.includes(caminho(l.href)));
  const pedidos: [string, string | null, boolean][] = [
    ...(aberto.ficha?.pagina_principal ? [[L.principal, aberto.ficha.pagina_principal, tem([aberto.ficha.pagina_principal])] as [string, string, boolean]] : []),
    ...(aberto.ficha?.pagina_destino ? [[L.destino, aberto.ficha.pagina_destino, tem([aberto.ficha.pagina_destino])] as [string, string, boolean]] : []),
    [L.servico, null, tem(indice?.servicos ?? [])],
    [L.guia, null, tem(indice?.guias ?? [])],
  ];
  const nome = (texto: number, outro: string | null) => textos.find((t) => t.id === texto)?.titulo ?? outro ?? "";

  const [termo, setTermo] = useState(aberto.ficha?.termo_principal ?? "");
  const [achados, setAchados] = useState<Lugar[] | null>(null);
  const [cheia, setCheia] = useState(false); // a busca bateu no teto do banco: há textos mais antigos que não vieram
  const busca = useAcao();
  const noCorpo = termoNoCorpo(termo);
  const buscar = () =>
    busca.rodar(async () => {
      const textosNoAr = await fonte.buscarNoAr(noCorpo);
      setCheia(textosNoAr.length >= LIMITE_DA_BUSCA);
      setAchados(lugaresParaOLink(textosNoAr, [termo], endereco!));
    });
  const decide = useAcao();
  const entram = links.filter((l) => l.sentido === "entra" && l.situacao !== "recusado");
  const vistos = (l: Lugar) => links.some((x) => x.de_texto === l.texto.id && (x.situacao === "recusado" ? x.trecho_antes === l.antes : true));
  const lugares = achados?.filter((l) => !vistos(l)) ?? null;

  /** O que o link estragaria no outro texto. O robô faz a mesma conferência e pararia a publicação. */
  async function defeito(l: Pick<LinkDoTexto, "de_texto" | "trecho_antes" | "trecho_depois">) {
    const { texto, no_ar } = await fonte.lerTexto(l.de_texto);
    if (!indice || !endereco || !no_ar || !l.trecho_antes || !l.trecho_depois) return "";
    const antes = await fonte.lerVersao(no_ar.id);
    const partes = (antes.corpo ?? "").split(l.trecho_antes);
    if (partes.length !== 2) return ""; // o outro texto mudou: o banco recusa, com a frase dele
    const itens = defeitosDoLink(texto, antes, { ...antes, corpo: partes.join(l.trecho_depois) }, { ...campos, endereco }, indice, tela.hoje);
    return itens.map((i) => i.mensagem).join(" ");
  }
  async function aceitar(l: Pick<LinkDoTexto, "de_texto" | "trecho_antes" | "trecho_depois">, numero: () => Promise<number>) {
    let motivo = "";
    const certo = await decide.rodar(async () => {
      motivo = await defeito(l);
      if (motivo) return;
      await fonte.decidirLink(await numero(), true);
      await tela.recarregar();
    });
    if (motivo) decide.setErro(preencher(L.estraga, { motivo }));
    return certo && !motivo;
  }
  const decidir = (l: LinkASugerir, aceita: boolean) =>
    aceita
      ? aceitar(l, () => fonte.sugerirLink(l))
      : decide.rodar(async () => {
          await fonte.decidirLink(await fonte.sugerirLink(l), false);
          await tela.recarregar();
        });
  const situacao = (l: LinkDoTexto) => (l.aplicado_em ? L.no_site : l.vai_na_publicacao ? L.aceito : l.situacao === "aceito" ? L.aceito_parado : null);

  return (
    <>
      <section className="blog-nivel">
        <h3>{L.saem}</h3>
        <ul className="blog-pedidos">
          {pedidos.map(([rotulo, rota, ok]) => (
            <li key={rotulo}>
              {rotulo} {rota ? <span className="ajuda">{rota}</span> : null}
              <b className={ok ? "ok" : "falta"}>{ok ? L.tem : L.nao_tem}</b>
            </li>
          ))}
        </ul>
        {saem.length ? (
          <details>
            <summary>
              {L.outros} (<span className="num">{saem.length}</span>)
            </summary>
            <ul>
              {saem.map((l, n) => (
                <li key={n}>
                  {l.texto} <span className="ajuda">{l.href}</span>
                </li>
              ))}
            </ul>
          </details>
        ) : (
          <p>{L.saem_nenhum}</p>
        )}
      </section>
      <section className="blog-nivel">
        <h3>{L.entram}</h3>
        <p className="ajuda">{L.entram_ajuda}</p>
        {entram.length ? (
          <ul>
            {entram.map((l) => (
              <li key={l.id}>
                {L.em} <b>{nome(l.de_texto, l.de_endereco)}</b>{l.ancora ? <>: <q>{l.ancora}</q></> : null}
                <span className="blog-acoes">
                  {situacao(l) ? <span className={`blog-selo ${l.vai_na_publicacao || l.aplicado_em ? "no_ar" : "falhou"}`}>{situacao(l)}</span> : null}
                  {l.situacao === "sugerido" ? <button type="button" disabled={decide.ocupado} onClick={() => void aceitar(l, () => Promise.resolve(l.id))}>{L.por}</button> : null}
                  {l.aplicado_em ? null : (
                    <button type="button" disabled={decide.ocupado} onClick={() => void decide.rodar(async () => (await fonte.decidirLink(l.id, false), tela.recarregar()))}>
                      {l.situacao === "sugerido" ? L.nao_serve : L.desfazer}
                    </button>
                  )}
                </span>
              </li>
            ))}
          </ul>
        ) : null}
        {decide.erro ? <Falha frase={decide.erro} /> : null}
        {!endereco ? (
          <p className="blog-nota">{L.sem_endereco}</p>
        ) : (
          <>
            <Entrada rotulo={L.termo} valor={termo} mudar={setTermo} max={200} ajuda={termo.trim() ? undefined : L.sem_termo} />
            <button
              type="button"
              className="botao secundario"
              disabled={busca.ocupado || termo.trim().length < 3 || noCorpo.length > 200}
              onClick={() => void buscar()}
            >
              {busca.ocupado ? L.buscando : L.buscar}
            </button>
            {busca.erro ? <Falha frase={busca.erro} /> : null}
            {lugares && !lugares.length ? <p>{cheia ? L.nenhum_nos_novos : L.nenhum_lugar}</p> : null}
            {lugares?.length ? (
              <ul>
                {lugares.slice(0, 12).map((l) => (
                  <li key={`${l.texto.id}`}>
                    {L.em} <b>{l.texto.titulo}</b>
                    <q>
                      {l.contexto[0]}
                      <mark>{l.ancora}</mark>
                      {l.contexto[1]}
                    </q>
                    <span className="blog-acoes">
                      <button type="button" disabled={decide.ocupado} onClick={() => void decidir(linkDoLugar(l, id), true)}>{L.por}</button>
                      <button type="button" disabled={decide.ocupado} onClick={() => void decidir(linkDoLugar(l, id), false)}>{L.nao_serve}</button>
                    </span>
                  </li>
                ))}
              </ul>
            ) : null}
            <FraseNova tela={tela} endereco={endereco} pronta={(l) => decidir(l, true)} />
          </>
        )}
      </section>
    </>
  );
}

function FraseNova({ tela, endereco, pronta }: { tela: Tela; endereco: string; pronta: (l: LinkASugerir) => Promise<boolean> }) {
  const { id } = tela.aberto.texto;
  const [de, setDe] = useState<string | null>(null);
  const [paragrafos, setParagrafos] = useState<{ html: string; texto: string }[]>([]);
  const [qual, setQual] = useState<string | null>(null);
  const [frase, setFrase] = useState("");
  const [ancora, setAncora] = useState("");
  const { erro, setErro, rodar, ocupado } = useAcao();
  const opcoes = Object.fromEntries(tela.textos.filter((t) => t.situacao === "no_ar" && t.id !== id).map((t) => [String(t.id), t.titulo ?? t.endereco ?? ""]));

  function escolher(texto: string | null) {
    setDe(texto);
    setQual(null);
    setParagrafos([]);
    if (texto)
      void rodar(async () => {
        const { no_ar } = await tela.fonte.lerTexto(Number(texto));
        if (no_ar) setParagrafos(paragrafosDe((await tela.fonte.lerVersao(no_ar.id)).corpo ?? ""));
      });
  }
  async function por() {
    const antes = paragrafos[Number(qual)]?.html;
    if (!antes || !de) return;
    const depois = comFraseNova(antes, frase, ancora, endereco);
    if (!depois) return setErro(T.links.frase_erro);
    if (await pronta({ de_texto: Number(de), para_texto: id, ancora: ancora.trim(), trecho_antes: antes, trecho_depois: depois, frase_nova: true, por_maquina: false })) {
      escolher(null);
      setFrase("");
      setAncora("");
    }
  }
  return (
    <details className="blog-frase">
      <summary>{L.frase_nova}</summary>
      <div className="blog-form">
        <Escolha rotulo={L.frase_texto} valor={de} opcoes={opcoes} mudar={escolher} vazio={T.ficha.escolha} />
        {paragrafos.length ? (
          <Escolha rotulo={L.frase_paragrafo} valor={qual} opcoes={Object.fromEntries(paragrafos.map((p, n) => [String(n), p.texto.length > 90 ? `${p.texto.slice(0, 90)}…` : p.texto]))} mudar={setQual} vazio={T.ficha.escolha} />
        ) : null}
        <Entrada rotulo={L.frase} valor={frase} mudar={setFrase} linhas={2} max={600} />
        <Entrada rotulo={L.frase_ancora} valor={ancora} mudar={setAncora} max={300} />
        {erro ? <p className="problema" role="alert">{erro}</p> : null}
        <button type="button" className="botao secundario" disabled={ocupado || qual === null || !frase.trim() || !ancora.trim()} onClick={() => void por()}>{L.frase_por}</button>
      </div>
    </details>
  );
}
