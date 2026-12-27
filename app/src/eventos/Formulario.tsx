import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { preencher } from "../painel/numeros";
import type { DadosDoEvento } from "./fonteEventos";
import { Campo, Falha, LinkInterno, type Ir } from "./pecas";
import {
  conferir, erroDeGravacao, FORMATOS, limiteDe, oQueMudou, parecidos, preenchidos, quandoE, rascunhoDe, SEGMENTOS, UFS, type CampoDoRascunho, type Evento,
  type Problemas, type TipoDeData,
} from "./regras";
import T from "./textos.json";

// Incluir um evento que a base não tem, ou corrigir um que tem. Na correção, só vai ao banco o campo que mudou desde que o formulário
// abriu: por isso "evento" tem de ser sempre o da abertura, mesmo que a base seja relida no meio.
const F = T.formulario;
const C = T.campos;

export function Formulario({ evento, eventos, hoje, ir, gravar }: {
  evento: Evento | null;
  eventos: Evento[];
  hoje: string;
  ir: Ir;
  gravar: (campos: Partial<DadosDoEvento>) => Promise<void>;
}) {
  const [r, setR] = useState(() => rascunhoDe(evento));
  const [problemas, setProblemas] = useState<Problemas>({});
  const [erro, setErro] = useState<{ frase: string; id?: number } | null>(null);
  const [gravando, setGravando] = useState(false);
  const forma = useRef<HTMLFormElement>(null);
  const mudar = (campo: CampoDoRascunho) => (ev: { target: { value: string } }) => setR((a) => ({ ...a, [campo]: ev.target.value }));
  const voltar = evento ? `/porta-vozes/${evento.id}` : "/porta-vozes";
  const deNome = useMemo(() => (evento ? [] : parecidos(eventos, r.nome)), [evento, eventos, r.nome]);

  // Campo recusado: o foco vai para o primeiro, depois de ele aparecer marcado.
  useEffect(() => {
    if (Object.keys(problemas).length) forma.current?.querySelector<HTMLElement>('[aria-invalid="true"]')?.focus();
  }, [problemas]);

  async function enviar(ev: FormEvent) {
    ev.preventDefault();
    if (gravando) return;
    setErro(null);
    // Data digitada pela metade chega vazia; o navegador só conta isso aqui.
    const pelaMetade = [...forma.current!.querySelectorAll<HTMLInputElement>('input[type="date"]')].filter((i) => i.validity.badInput).map((i) => i.name);
    const c = conferir(r, pelaMetade, evento);
    if (!c.ok) {
      setProblemas(c.problemas);
      setErro({ frase: F.confira });
      return;
    }
    setProblemas({});
    const campos = evento ? oQueMudou(evento, c.dados) : preenchidos(c.dados);
    if (!Object.keys(campos).length) {
      setErro({ frase: F.nada_mudou });
      return;
    }
    setGravando(true);
    try {
      await gravar(campos); // quem grava leva para a ficha
    } catch (falha) {
      setErro(erroDeGravacao(falha, evento !== null));
      setGravando(false);
    }
  }

  const problema = (campo: CampoDoRascunho) => problemas[campo] && F.problemas[problemas[campo]];
  const texto = (campo: "nome" | "link" | "cidade" | "local" | "organizador" | "data_origem" | "porta_link", ajuda?: string, largo?: boolean) => (
    <Campo rotulo={C[campo]} ajuda={ajuda} problema={problema(campo)} largo={largo}>
      {(a) => (
        <input {...a} type={campo.endsWith("link") ? "url" : "text"} required={campo === "nome" || campo === "link"} maxLength={limiteDe(campo)} value={r[campo]} onChange={mudar(campo)} />
      )}
    </Campo>
  );
  const data = (campo: "inicio" | "fim" | "prazo" | "porta_conferida_em", ajuda?: string) => (
    <Campo rotulo={C[campo]} ajuda={ajuda} problema={problema(campo)}>
      {(a) => <input {...a} type="date" name={campo} min="2020-01-01" max="2039-12-31" value={r[campo]} onChange={mudar(campo)} />}
    </Campo>
  );
  const escolha = (campo: CampoDoRascunho & string, rotulo: string, opcoes: Array<[string, string]>, vazio: string | null) => (
    <Campo rotulo={rotulo} problema={problema(campo)}>
      {(a) => (
        <select {...a} value={r[campo] as string} onChange={mudar(campo)}>
          {vazio === null ? null : <option value="">{vazio}</option>}
          {opcoes.map(([v, nome]) => (
            <option key={v} value={v}>
              {nome}
            </option>
          ))}
        </select>
      )}
    </Campo>
  );
  const iguais = (l: string[]): Array<[string, string]> => l.map((x) => [x, x]);
  const ano = Number(hoje.slice(0, 4));
  const anos = [...new Set([...Array.from({ length: 6 }, (_, i) => String(ano + i)), ...(r.ano ? [r.ano] : [])])].sort();
  const titulo = evento ? preencher(F.titulo_corrigir, { nome: evento.nome }) : F.titulo_incluir;

  return (
    <>
      <p className="eventos-voltar">
        <LinkInterno para={voltar} ir={ir}>
          {evento ? evento.nome : T.ficha.voltar}
        </LinkInterno>
      </p>
      <form ref={forma} className="formulario-materia eventos-formulario" aria-label={titulo} noValidate onSubmit={(ev) => void enviar(ev)}>
        <h2>{titulo}</h2>
        <p className="ajuda">{F.ajuda}</p>
        <h3>{F.evento}</h3>
        <div className="campos-materia">
          {texto("nome", undefined, true)}
          {deNome.length ? (
            <div className="eventos-parecidos largo" role="status">
              <p>{F.parecidos}</p>
              <ul>
                {deNome.map((e) => (
                  <li key={e.id}>
                    {/* em outra aba, para não perder o que já foi escrito */}
                    <a href={`/porta-vozes/${e.id}`} target="_blank" rel="noopener">
                      {preencher(F.parecido, { nome: e.nome, data: quandoE(e) ?? T.sem_data.toLocaleLowerCase("pt-BR") })} {T.outra_aba}
                    </a>
                  </li>
                ))}
              </ul>
            </div>
          ) : null}
          {texto("link", F.link_ajuda, true)}
          <fieldset className="eventos-data largo">
            <legend>{F.data}</legend>
            {Object.entries(F.data_opcoes).map(([v, nome]) => (
              <label key={v}>
                <input type="radio" name="data" checked={r.data === v} onChange={() => setR((a) => ({ ...a, data: v as TipoDeData }))} />
                {nome}
              </label>
            ))}
          </fieldset>
          {r.data === "dia" ? (
            <>
              {data("inicio")}
              {data("fim", F.fim_ajuda)}
            </>
          ) : r.data === "previsto" ? (
            <>
              {escolha("ano", F.ano, iguais(anos), T.vazio)}
              {escolha("mes", F.mes, T.meses.map((m, i) => [String(i + 1).padStart(2, "0"), m]), F.mes_vazio)}
            </>
          ) : null}
          {texto("data_origem", F.data_origem_ajuda)}
          {texto("cidade")}
          {escolha("uf", C.uf, iguais(UFS), T.vazia)}
          {texto("local")}
          {escolha("modalidade", C.modalidade, Object.entries(T.modalidades), T.vazia)}
          {escolha("segmento", C.segmento, iguais(SEGMENTOS), T.vazio)}
          {escolha("formato", C.formato, iguais(FORMATOS), T.vazio)}
          {escolha("perfil", C.perfil, Object.entries(T.perfis), null)}
          {texto("organizador")}
          <Campo rotulo={C.observacao} problema={problema("observacao")} largo>
            {(a) => <textarea {...a} rows={2} maxLength={limiteDe("observacao")} value={r.observacao} onChange={mudar("observacao")} />}
          </Campo>
          <details className="detalhe largo" open={r.outros_segmentos.length > 0 || undefined}>
            <summary>{C.outros_segmentos}</summary>
            <fieldset className="eventos-segmentos">
              <legend className="ajuda">{F.outros_ajuda}</legend>
              {SEGMENTOS.filter((s) => s !== r.segmento).map((s) => (
                <label key={s}>
                  <input
                    type="checkbox"
                    checked={r.outros_segmentos.includes(s)}
                    onChange={(ev) => setR((a) => ({ ...a, outros_segmentos: ev.target.checked ? [...a.outros_segmentos, s] : a.outros_segmentos.filter((x) => x !== s) }))}
                  />
                  {s}
                </label>
              ))}
            </fieldset>
          </details>
        </div>
        <h3>{F.porta}</h3>
        <div className="campos-materia">
          {escolha("porta", C.porta, Object.entries(T.portas), T.vazia)}
          {r.porta ? (
            <>
              {escolha("porta_situacao", C.porta_situacao, Object.entries(T.situacoes), T.vazia)}
              {data("prazo", F.prazo_ajuda)}
              {texto("porta_link", F.link_ajuda, true)}
            </>
          ) : null}
          {data("porta_conferida_em", F.conferida_ajuda)}
        </div>
        {erro ? (
          <Falha frase={erro.frase}>
            {erro.id ? (
              <p>
                <a href={`/porta-vozes/${erro.id}`} target="_blank" rel="noopener">
                  {T.erros.ver_repetido} {T.outra_aba}
                </a>
              </p>
            ) : null}
          </Falha>
        ) : null}
        <div className="acoes-formulario">
          <button type="submit" className="botao" disabled={gravando}>
            {gravando ? F.gravando : evento ? F.gravar_corrigir : F.gravar_incluir}
          </button>
          <button type="button" className="botao secundario" disabled={gravando} onClick={() => ir(voltar)}>
            {F.cancelar}
          </button>
        </div>
      </form>
    </>
  );
}
