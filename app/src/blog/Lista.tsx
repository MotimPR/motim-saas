import { useMemo, useState } from "react";
import type { Ficha, TextoDaLista } from "./fonteBlog";
import { Entrada, Escolha, nomesDe, preencher } from "./pecas";
import T from "./textos.json";
import { dia, diaEHora, trocarComSetas } from "./uteis";

const L = T.lista;
const ABAS = ["textos", "fichas"] as const;
type Filtro = keyof typeof L.filtros;
const POR_VEZ = 50;

export function situacaoDe(t: TextoDaLista): keyof typeof L.situacao {
  if (t.conferir_com_o_site) return "conferir";
  const p = t.pedido?.situacao;
  if (p === "na_fila" || p === "publicando" || p === "falhou") return p;
  return t.situacao === "rascunho" ? "rascunho" : t.tem_mudanca_a_publicar ? "mudanca" : "no_ar";
}
const cabe = (t: TextoDaLista, f: Filtro) =>
  f === "todos" || (f === "rascunho" ? t.situacao === "rascunho" : f === "no_ar" ? t.situacao === "no_ar" : t.situacao === "no_ar" && t.tem_mudanca_a_publicar);
const semAcento = (s: string) => s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();

export function Lista({ textos, fichas, ir }: { textos: TextoDaLista[]; fichas: Ficha[]; ir: (caminho: string) => void }) {
  const [aba, setAba] = useState<"textos" | "fichas">("textos");
  const [busca, setBusca] = useState("");
  const [filtro, setFiltro] = useState<Filtro>("todos");
  const [quantos, setQuantos] = useState(POR_VEZ);
  const achados = useMemo(() => {
    const b = semAcento(busca.trim());
    return textos.filter((t) => cabe(t, filtro) && (!b || semAcento([t.titulo, t.endereco, t.ficha?.termo_principal].join(" ")).includes(b)));
  }, [textos, busca, filtro]);
  const noAr = textos.filter((t) => t.situacao === "no_ar").length;
  const link = (caminho: string, nome: string) => (
    <a href={caminho} onClick={(e) => !(e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) && (e.preventDefault(), ir(caminho))}>
      {nome}
    </a>
  );
  return (
    <>
      <div className="linha-modulo">
        <h1>{T.titulo}</h1>
        <p className="dado">{preencher(L.contagem, { n: String(noAr), r: String(textos.length - noAr) })}</p>
        <button type="button" className="botao blog-novo" onClick={() => ir("/blog/ficha/nova")}>
          {L.novo}
        </button>
      </div>
      <div className="blog-lista">
        <div className="abas-cockpit" role="tablist" aria-label={T.titulo} onKeyDown={(e) => trocarComSetas(e, ABAS, aba, setAba)}>
          {ABAS.map((a) => (
            <button key={a} type="button" role="tab" aria-selected={aba === a} tabIndex={aba === a ? 0 : -1} onClick={() => setAba(a)}>
              {L.abas[a]} ({a === "textos" ? textos.length : fichas.length})
            </button>
          ))}
        </div>
        {aba === "textos" ? (
          textos.length ? (
            <>
              <div className="blog-filtros">
                <Entrada rotulo={L.busca} tipo="search" valor={busca} mudar={(v) => (setBusca(v), setQuantos(POR_VEZ))} />
                <Escolha<Filtro> rotulo={L.filtro} valor={filtro} opcoes={L.filtros} mudar={(v) => (setFiltro(v ?? "todos"), setQuantos(POR_VEZ))} />
              </div>
              {achados.length ? (
                <div className="rolagem">
                  <table className="blog-tabela" aria-label={L.tabela}>
                    <thead>
                      <tr>{L.colunas.map((c) => <th key={c} scope="col">{c}</th>)}</tr>
                    </thead>
                    <tbody>
                      {achados.slice(0, quantos).map((t) => {
                        const s = situacaoDe(t);
                        return (
                          <tr key={t.id}>
                            <td>
                              {link(`/blog/${t.id}`, t.titulo || T.sem_titulo)}
                              <span className="ajuda">{t.endereco ? `/blog/${t.endereco}/` : L.sem_endereco}</span>
                              {t.editando.length ? <span className="blog-presente">{preencher(L.editando, { quem: nomesDe(t.editando) })}</span> : null}
                            </td>
                            <td>
                              <span className={`blog-selo ${s}`}>{L.situacao[s]}</span>
                            </td>
                            <td>{t.ficha?.tipo_texto ? T.tipos[t.ficha.tipo_texto] : null}</td>
                            <td className="num">
                              {t.publicado ? dia(t.publicado) : null}
                              {t.atualizado && t.atualizado !== t.publicado ? <span className="ajuda">{preencher(L.atualizado, { data: dia(t.atualizado) })}</span> : null}
                            </td>
                            <td className="num">{t.salva_em ? (t.salva_por ? preencher(L.por, { quando: diaEHora(t.salva_em), quem: nomesDe([t.salva_por]) }) : diaEHora(t.salva_em)) : null}</td>
                          </tr>
                        );
                      })}
                    </tbody>
                  </table>
                </div>
              ) : (
                <p className="painel-estado">{L.sem_resultado}</p>
              )}
              {achados.length > quantos ? (
                <button type="button" className="botao secundario" onClick={() => setQuantos((q) => q + POR_VEZ)}>
                  {preencher(L.mostrar_mais, { n: String(Math.min(POR_VEZ, achados.length - quantos)) })}
                </button>
              ) : null}
            </>
          ) : (
            <p className="painel-estado">{L.vazia}</p>
          )
        ) : fichas.length ? (
          <div className="rolagem">
            <table className="blog-tabela" aria-label={L.abas.fichas}>
              <thead>
                <tr>{L.fichas_colunas.map((c) => <th key={c} scope="col">{c}</th>)}</tr>
              </thead>
              <tbody>
                {fichas.map((f) => (
                  <tr key={f.id}>
                    <td>{link(`/blog/ficha/${f.id}`, f.titulo_provisorio || f.perguntas[0] || f.termo_principal || L.ficha_sem_titulo)}</td>
                    <td>{f.tipo_texto ? T.tipos[f.tipo_texto] : null}</td>
                    <td className="num">{f.data_prevista ? dia(f.data_prevista) : null}</td>
                    <td>{f.falta.length ? f.falta.map((x) => (T.ficha.faltas as Record<string, string>)[x] ?? x).join(", ").replace(/^./, (x) => x.toUpperCase()) : f.texto ? L.ficha_com_texto : L.ficha_completa}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          <p className="painel-estado">{L.fichas_vazias}</p>
        )}
      </div>
    </>
  );
}
