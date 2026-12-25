import { useMemo, useState } from "react";
import type { CamposDaFicha, Decisao, Ficha, FonteDoBlog, TextoDaLista, TipoDeTexto } from "./fonteBlog";
import { parecidos } from "./links";
import { Entrada, Escolha, Falha, preencher, Radios } from "./pecas";
import { faltaNaFicha } from "./regrasDaFicha";
import T from "./textos.json";
import { fraseDoErro } from "./uteis";

const F = T.ficha;
export const FICHA_VAZIA: CamposDaFicha = {
  titulo_provisorio: null, perguntas: [], termo_principal: null, tipo_texto: null, natureza: "novo", leitor: null, momento: null,
  pagina_principal: null, pagina_destino: null, angulo: null, prova: null, por_que_agora: null, data_prevista: null,
};
const daFicha = (f: Ficha): CamposDaFicha => Object.fromEntries(Object.keys(FICHA_VAZIA).map((k) => [k, f[k as keyof CamposDaFicha]])) as unknown as CamposDaFicha;

export function TelaDaFicha({ fonte, ficha, atualizar, textos, temAntigos, ir }: { fonte: FonteDoBlog; ficha: Ficha | null; atualizar: TextoDaLista | null; textos: TextoDaLista[]; temAntigos: boolean; ir: (caminho: string) => void }) {
  const [id, setId] = useState(ficha?.id ?? null);
  const [c, setC] = useState<CamposDaFicha>(() => (ficha ? daFicha(ficha) : atualizar ? { ...FICHA_VAZIA, natureza: "atualizacao", titulo_provisorio: atualizar.titulo, tipo_texto: atualizar.ficha?.tipo_texto ?? null, termo_principal: atualizar.ficha?.termo_principal ?? null, perguntas: atualizar.ficha?.perguntas ?? [] } : FICHA_VAZIA));
  const [perguntas, setPerguntas] = useState(() => c.perguntas.join("\n"));
  const [decisao, setDecisao] = useState<{ o_que: Decisao; texto: number | null } | null>(ficha?.decisao ? { o_que: ficha.decisao, texto: ficha.texto_nasceu_daqui ? null : ficha.texto } : atualizar ? { o_que: "atualizar", texto: atualizar.id } : null);
  const [aviso, setAviso] = useState("");
  const [erro, setErro] = useState("");
  const [ocupado, setOcupado] = useState(false);
  const [descartar, setDescartar] = useState(false);
  const nasceu = ficha?.texto_nasceu_daqui ?? false;
  const doTexto = ficha?.texto ?? atualizar?.id ?? null; // de onde a pessoa veio
  const curta = c.tipo_texto === "noticia_da_casa";
  const campos: CamposDaFicha = { ...c, perguntas: perguntas.split("\n").map((p) => p.trim()).filter(Boolean).slice(0, 5) };
  const falta = faltaNaFicha(campos, decisao?.o_que ?? null, decisao?.texto ?? (nasceu ? ficha!.texto : null));
  const mudar = <K extends keyof CamposDaFicha>(k: K) => (v: CamposDaFicha[K]) => (setAviso(""), setC((x) => ({ ...x, [k]: v })));
  const escrito = (k: "titulo_provisorio" | "termo_principal" | "leitor" | "momento" | "pagina_principal" | "pagina_destino" | "angulo" | "prova" | "por_que_agora" | "data_prevista") => ({ rotulo: F[k], valor: c[k], mudar: (v: string) => mudar(k)(v || null) });

  const busca = `${perguntas} ${c.titulo_provisorio ?? ""}`;
  const proximos = useMemo(() => parecidos({ termo: c.termo_principal ?? "", texto: busca }, textos, ficha?.texto_nasceu_daqui ? ficha.texto : null), [c.termo_principal, busca, textos, ficha]);
  const alvo = decisao?.texto ? textos.find((t) => t.id === decisao.texto) : undefined;
  const opcoes = alvo && !proximos.includes(alvo) ? [alvo, ...proximos] : proximos;
  const pronto = Boolean(c.termo_principal?.trim() && perguntas.trim());

  function decidir(o_que: Decisao, texto: number | null) {
    setAviso("");
    setDecisao({ o_que, texto });
    setC((x) => ({ ...x, natureza: o_que === "novo" ? "novo" : "atualizacao" }));
  }
  async function salvar(): Promise<number | null> {
    setErro("");
    setOcupado(true);
    try {
      const novo = await fonte.salvarFicha(id, campos);
      setId(novo);
      const antes = ficha?.decisao && ficha.natureza === campos.natureza ? { o_que: ficha.decisao, texto: nasceu ? null : ficha.texto } : null;
      if (decisao && JSON.stringify(decisao) !== JSON.stringify(antes)) await fonte.decidirParecido(novo, decisao.o_que, decisao.texto, proximos.map((t) => ({ id: t.id, titulo: t.titulo ?? "" })));
      setAviso(F.salva);
      return novo;
    } catch (e) {
      setErro(fraseDoErro(e));
      return null;
    } finally {
      setOcupado(false);
    }
  }
  async function abrir() {
    const f = await salvar();
    if (f === null) return;
    try {
      ir(`/blog/${decisao?.texto ?? (nasceu ? ficha!.texto! : await fonte.criarTexto(f))}`);
    } catch (e) {
      setErro(fraseDoErro(e));
    }
  }
  return (
    <>
      <div className="linha-modulo">
        <button type="button" className="blog-voltar" onClick={() => ir(doTexto ? `/blog/${doTexto}` : "/blog")}>
          {doTexto ? F.voltar_ao_texto : F.voltar}
        </button>
        <h1>{id ? F.titulo : F.nova}</h1>
      </div>
      <form className="blog-ficha" onSubmit={(e) => (e.preventDefault(), void salvar())}>
        <p className="blog-apoio">{F.apoio}</p>
        <div className="blog-ficha-colunas">
          <div className="blog-campos">
            <Escolha<TipoDeTexto> rotulo={F.tipo_texto} valor={c.tipo_texto} opcoes={T.tipos} mudar={mudar("tipo_texto")} vazio={F.escolha} ajuda={curta ? F.noticia : undefined} />
            <Entrada {...escrito("titulo_provisorio")} max={300} />
            {curta ? null : (
              <>
                <Entrada rotulo={F.perguntas} valor={perguntas} mudar={(v) => (setAviso(""), setPerguntas(v))} linhas={3} max={1500} ajuda={F.perguntas_ajuda} largo />
                <Entrada {...escrito("termo_principal")} max={200} ajuda={F.termo_ajuda} largo />
                <Entrada {...escrito("leitor")} max={500} />
                <Entrada {...escrito("momento")} max={500} />
                <Entrada {...escrito("pagina_principal")} max={300} ajuda={F.pagina_ajuda} />
                <Entrada {...escrito("pagina_destino")} max={300} ajuda={F.pagina_ajuda} />
              </>
            )}
            <Entrada {...escrito("angulo")} max={1000} linhas={3} largo />
            <Entrada {...escrito("prova")} max={2000} linhas={3} largo />
            <Entrada {...escrito("por_que_agora")} max={1000} />
            <Entrada {...escrito("data_prevista")} tipo="date" />
          </div>
          <aside className="blog-parecidos" aria-labelledby="blog-parecidos">
            <h2 id="blog-parecidos">{F.parecidos}</h2>
            {curta ? (
              <Radios rotulo={F.natureza} valor={c.natureza ?? "novo"} opcoes={F.naturezas} mudar={(v) => (v === "novo" ? decidir("novo", null) : mudar("natureza")(v))} />
            ) : null}
            {!temAntigos ? <p className="ajuda">{F.parecidos_antigos}</p> : null}
            {!pronto && !opcoes.length ? <p>{F.parecidos_espera}</p> : !opcoes.length ? <p>{F.parecidos_nenhum}</p> : null}
            <ul>
              {opcoes.map((t) => (
                <li key={t.id} className={decisao?.texto === t.id ? "escolhido" : undefined}>
                  <b>{t.titulo}</b>
                  <span className="ajuda">{t.endereco ? `/blog/${t.endereco}/` : T.lista.situacao.rascunho}</span>
                  {t.situacao === "no_ar" && !nasceu ? (
                    <span className="blog-acoes">
                      {(["atualizar", "juntar"] as const).map((d) => (
                        <button key={d} type="button" aria-pressed={decisao?.texto === t.id && decisao.o_que === d} onClick={() => decidir(d, t.id)}>
                          {F.decisoes[d]}
                        </button>
                      ))}
                    </span>
                  ) : null}
                </li>
              ))}
            </ul>
            {nasceu && ficha?.decisao ? null : (
              <button type="button" className="blog-decisao" aria-pressed={decisao?.o_que === "novo"} disabled={!pronto && !curta} onClick={() => decidir("novo", null)}>
                {F.decisoes.novo}
              </button>
            )}
          </aside>
        </div>
        {erro ? <Falha frase={erro} /> : null}
        <p className="blog-falta" role="status">
          {aviso} {falta.length ? preencher(F.falta, { itens: falta.map((x) => (F.faltas as Record<string, string>)[x]!).join(", ") }) : null}
        </p>
        <div className="blog-acoes">
          <button type="button" className="botao" disabled={ocupado || falta.length > 0} onClick={() => void abrir()}>
            {nasceu || decisao?.texto ? F.abrir_texto : F.abrir}
          </button>
          <button type="submit" className="botao secundario" disabled={ocupado}>
            {F.salvar}
          </button>
          {id && !nasceu ? (
            <button type="button" className="blog-discreto" onClick={() => setDescartar(true)}>
              {F.descartar}
            </button>
          ) : null}
        </div>
        {descartar ? (
          <div className="alerta blog-alerta" role="alert">
            <p>{F.descartar_certeza}</p>
            <span className="blog-acoes">
              <button type="button" className="botao" onClick={() => void fonte.descartarFicha(id!).then(() => ir("/blog"), (e: unknown) => (setDescartar(false), setErro(fraseDoErro(e))))}>
                {F.descartar_sim}
              </button>
              <button type="button" className="botao secundario" onClick={() => setDescartar(false)}>
                {T.cancelar}
              </button>
            </span>
          </div>
        ) : null}
      </form>
    </>
  );
}
