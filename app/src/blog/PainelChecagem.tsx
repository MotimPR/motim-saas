import { useMemo, useState } from "react";
import type { Item } from "./checagem/regras.mjs";
import { mudanca } from "./checar";
import { irAoTrecho } from "./CampoDoTexto";
import type { FonteDoNumero } from "./fonteBlog";
import { abrir } from "./html";
import { Entrada, preencher, Radios } from "./pecas";
import { useAcao, type Tela } from "./tela";
import T from "./textos.json";

const C = T.checagem;
const NIVEIS = ["barra", "leitura", "avisa", "informa"] as const;
const limpo = (t: string) => t.replace(/\s+/g, " ").trim();
export const numeroDoItem = (i: Item) => (i.regra === "numero-sem-fonte" ? (i.mensagem.match(/^O número (.+?)(?:, no campo .+?,)? não /)?.[1] ?? "") : "");

export function PainelChecagem({ tela }: { tela: Tela }) {
  const { aberto, noAr, campos, itens, modo, setModo, editor, numeros } = tela;
  const [fonteDe, setFonteDe] = useState<string | null>(null);
  const texto = useMemo(() => limpo(abrir(campos.corpo ?? "").textContent ?? ""), [campos.corpo]);
  const mudou = useMemo(() => (noAr ? mudanca(noAr, campos) : null), [noAr, campos]);
  const temTrecho = (i: Item) => Boolean(i.trecho) && texto.includes(limpo(i.trecho!).replace(/\.{3}$/, "").slice(0, 60));
  if (!itens) return <p>{C.sem_indice}</p>;
  return (
    <>
      {aberto.texto.situacao === "no_ar" ? (
        <>
          <Radios rotulo={C.modo} valor={modo} opcoes={C.modos} mudar={setModo} ajuda={C.modo_ajuda[modo]} />
          {modo === "correcao" && mudou?.grande ? <p className="blog-nota">{preencher(C.grande, { n: String(mudou.palavras) })}</p> : null}
        </>
      ) : null}
      {itens.some((i) => i.nivel === "barra") ? null : <p className="blog-ok">{C.nenhum}</p>}
      {NIVEIS.map((nivel) => {
        const deste = itens.filter((i) => i.nivel === nivel);
        return deste.length ? (
          <section key={nivel} className="blog-nivel" aria-label={C.niveis[nivel]}>
            <h3>
              <span className={`blog-selo ${nivel}`}>{C.niveis[nivel]}</span> <span className="num">{deste.length}</span>
            </h3>
            {nivel === "leitura" ? <p className="ajuda">{C.leitura_ajuda}</p> : null}
            <ul>
              {deste.map((i, n) => {
                const numero = numeroDoItem(i);
                return (
                  <li key={`${i.chave}-${n}`}>
                    {i.mensagem} {i.antigo ? <span className="ajuda">({C.antigo})</span> : null}
                    {i.trecho ? <q>…{i.trecho}</q> : null}
                    {numero || temTrecho(i) ? (
                      <span className="blog-acoes">
                        {temTrecho(i) ? <button type="button" onClick={() => irAoTrecho(editor, i.trecho!)}>{C.ir}</button> : null}
                        {numero ? <button type="button" aria-expanded={fonteDe === i.chave} onClick={() => setFonteDe((v) => (v === i.chave ? null : i.chave))}>{C.fonte}</button> : null}
                      </span>
                    ) : null}
                    {numero && fonteDe === i.chave ? <FormularioDaFonte tela={tela} valor={numero} fechar={() => setFonteDe(null)} /> : null}
                  </li>
                );
              })}
            </ul>
          </section>
        ) : null;
      })}
      {numeros.length ? (
        <section className="blog-nivel">
          <h3>{T.fonte.registradas}</h3>
          <ul>
            {numeros.map((n) => (
              <li key={n.id}>
                <b className="num">{n.valor}</b> {n.exemplo_de_conta ? T.fonte.tipos.exemplo : [n.fonte_nome, n.periodo].filter(Boolean).join(", ")}
              </li>
            ))}
          </ul>
        </section>
      ) : null}
    </>
  );
}

function FormularioDaFonte({ tela, valor, fechar }: { tela: Tela; valor: string; fechar: () => void }) {
  const F = T.fonte;
  const [tipo, setTipo] = useState<"exemplo" | FonteDoNumero>("publica");
  const [c, setC] = useState({ fonte_nome: "", fonte_url: "", periodo: "", autorizado_por: "", autorizado_em: "" });
  const { ocupado, erro, setErro, rodar } = useAcao();
  const por = (k: keyof typeof c) => (v: string) => setC((x) => ({ ...x, [k]: v }));
  const publica = tipo === "publica";

  async function salvar() {
    const pede: (keyof typeof c)[] = tipo === "exemplo" ? [] : ["fonte_nome", "periodo", ...(publica ? (["fonte_url"] as const) : (["autorizado_por", "autorizado_em"] as const))];
    if (pede.some((k) => !c[k].trim())) return setErro(F.falta);
    if (publica && !/^https:\/\/\S+$/.test(c.fonte_url.trim())) return setErro(F.url_ruim);
    const v = (k: keyof typeof c) => (pede.includes(k) ? c[k].trim() : null);
    const deu = await rodar(async () => {
      const id = await tela.fonte.salvarNumero(null, {
        valor, exemplo_de_conta: tipo === "exemplo", fonte_tipo: tipo === "exemplo" ? null : tipo, fonte_nome: v("fonte_nome"), fonte_url: v("fonte_url"),
        periodo: v("periodo"), autorizado_por: v("autorizado_por"), autorizado_em: v("autorizado_em"),
      });
      await tela.fonte.usarNumero(id, tela.aberto.texto.id);
      await tela.recarregar();
    });
    if (deu) fechar();
  }
  return (
    <div className="blog-form" role="group" aria-label={preencher(F.titulo, { valor })}>
      <Radios rotulo={preencher(F.titulo, { valor })} valor={tipo} opcoes={F.tipos} mudar={setTipo} ajuda={tipo === "exemplo" ? F.exemplo_ajuda : undefined} />
      {tipo === "exemplo" ? null : (
        <>
          <Entrada rotulo={F.nome} valor={c.fonte_nome} mudar={por("fonte_nome")} max={300} />
          {publica ? <Entrada rotulo={F.url} tipo="url" valor={c.fonte_url} mudar={por("fonte_url")} max={2000} /> : null}
          <Entrada rotulo={F.periodo} valor={c.periodo} mudar={por("periodo")} max={200} />
          {publica ? null : (
            <>
              <Entrada rotulo={F.por} valor={c.autorizado_por} mudar={por("autorizado_por")} max={200} />
              <Entrada rotulo={F.em} tipo="date" valor={c.autorizado_em} mudar={por("autorizado_em")} />
            </>
          )}
        </>
      )}
      {erro ? <p className="problema" role="alert">{erro}</p> : null}
      <div className="blog-acoes">
        <button type="button" className="botao" disabled={ocupado} onClick={() => void salvar()}>{F.salvar}</button>
        <button type="button" className="botao secundario" onClick={fechar}>{T.cancelar}</button>
      </div>
    </div>
  );
}
