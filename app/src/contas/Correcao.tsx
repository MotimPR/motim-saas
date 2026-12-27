import { useEffect, useRef, useState, type FormEvent } from "react";
import { Campo, Falha, LinkInterno, type Ir } from "../eventos/pecas";
import { SEGMENTOS, type Mudanca } from "../eventos/regras";
import { preencher } from "../painel/numeros";
import { useFocoDepoisDeGravar } from "./foco";
import type { DadosDoPerfil } from "./fonteContas";
import { OQueMudou } from "./Perfil";
import { conferir, Conflito, enderecoDa, fraseDoErro, juntar, LIMITES, mexido, oQueMudou, rascunhoDe, soQuemAtende, temMudanca, type Conta, type Problemas, type Rascunho } from "./regras";
import { useAvisoAoSair } from "./saida";
import T from "./textos.json";

// Corrigir o perfil. Só vai ao banco o campo que mudou desde que o formulário abriu. Se outra pessoa gravou no meio, o banco recusa: a
// tela mostra o que mudou, guarda o que a pessoa escreveu e passa a partir da versão nova.
const F = T.formulario;
const C = T.campos;

export function Correcao({ conta, eu, ir, gravar }: {
  conta: Conta;
  eu: string;
  ir: Ir;
  gravar: (lida: Conta, dados: Partial<DadosDoPerfil>) => Promise<void>;
}) {
  const [lida, setLida] = useState(conta);
  const [r, setR] = useState(() => rascunhoDe(conta));
  const [problemas, setProblemas] = useState<Problemas>({});
  const [erro, setErro] = useState("");
  const [gravando, setGravando] = useState(false);
  useFocoDepoisDeGravar(gravando);
  const [conflito, setConflito] = useState<{ mudancas: Mudanca[]; nosDois: Array<keyof DadosDoPerfil> } | null>(null);
  const forma = useRef<HTMLFormElement>(null);
  const podeSair = useAvisoAoSair(temMudanca(r, lida), gravando ? F.sair_gravando : F.sair);
  const por = (parte: Partial<Rascunho>) => setR((a) => ({ ...a, ...parte }));
  const voltar = enderecoDa(conta.marca);

  // Campo recusado: o foco vai para o primeiro, depois de ele aparecer marcado.
  useEffect(() => {
    if (Object.keys(problemas).length) forma.current?.querySelector<HTMLElement>('[aria-invalid="true"], [data-problema] input')?.focus();
  }, [problemas]);
  useEffect(() => {
    if (conflito) forma.current?.querySelector(".contas-conflito")?.scrollIntoView?.({ block: "center" });
  }, [conflito]);

  async function enviar(ev: FormEvent) {
    ev.preventDefault();
    if (gravando) return;
    setErro("");
    const c = conferir(r, forma.current!.querySelector<HTMLInputElement>('input[type="date"]')!.validity.badInput, soQuemAtende(r, lida));
    if (!c.ok) {
      setProblemas(c.problemas);
      setErro(F.confira);
      return;
    }
    setProblemas({});
    const dados = oQueMudou(lida, c.dados);
    if (!Object.keys(dados).length) {
      setErro(F.nada_mudou);
      return;
    }
    setGravando(true);
    try {
      await gravar(lida, dados); // quem grava leva para a página da conta
    } catch (falha) {
      if (falha instanceof Conflito) {
        const { rascunho, nosDois } = juntar(r, lida, falha.agora);
        setR(rascunho);
        setLida(falha.agora);
        // no segundo conflito seguido, o campo do primeiro ainda está por cima do valor da outra pessoa
        const ainda = (conflito?.nosDois ?? []).filter((k) => !nosDois.includes(k) && mexido(rascunho, falha.agora, k));
        setConflito({ mudancas: falha.mudancas, nosDois: [...ainda, ...nosDois] });
      } else setErro(fraseDoErro(falha));
      setGravando(false);
    }
  }

  const setores = (campo: "setores" | "setores_de_quem_compra", escolhidos: string[], mudar: (l: string[]) => void, ajuda?: string) => (
    <fieldset className="eventos-segmentos contas-setores largo" data-problema={problemas[campo] ? "" : undefined} aria-describedby={problemas[campo] ? `problema-${campo}` : undefined}>
      <legend>
        {C[campo]}
        {ajuda ? <span className="pequeno ajuda">{ajuda}</span> : null}
        {problemas[campo] ? (
          <span id={`problema-${campo}`} className="pequeno problema">
            {problemas[campo]}
          </span>
        ) : null}
      </legend>
      {SEGMENTOS.map((s) => (
        <label key={s}>
          <input type="checkbox" checked={escolhidos.includes(s)} onChange={(ev) => mudar(ev.target.checked ? [...escolhidos, s] : escolhidos.filter((x) => x !== s))} />
          {s}
        </label>
      ))}
      {campo === "setores_de_quem_compra" ? (
        <label>
          <input type="checkbox" checked={r.compra_nenhum} onChange={(ev) => por({ compra_nenhum: ev.target.checked, ...(ev.target.checked ? { compra: [] } : {}) })} />
          {F.compra_nenhum}
        </label>
      ) : null}
    </fieldset>
  );
  const linhas = (campo: "cidades" | "concorrentes", ajuda: string) => (
    <Campo rotulo={C[campo]} ajuda={ajuda} problema={problemas[campo]} largo>
      {(a) => <textarea {...a} rows={Math.min(10, Math.max(3, r[campo].split("\n").length + 1))} value={r[campo]} onChange={(ev) => por({ [campo]: ev.target.value })} />}
    </Campo>
  );
  const titulo = preencher(F.titulo, { nome: conta.nome });

  return (
    <>
      <p className="eventos-voltar">
        <LinkInterno para={voltar} ir={ir}>
          {conta.nome}
        </LinkInterno>
      </p>
      <form ref={forma} className="formulario-materia eventos-formulario" aria-label={titulo} noValidate onSubmit={(ev) => void enviar(ev)}>
        <h2>{titulo}</h2>
        <p className="ajuda">{F.ajuda}</p>
        <div className="campos-materia contas-campos">
          <Campo rotulo={C.quem_atende} ajuda={F.quem_atende_ajuda} problema={problemas.quem_atende}>
            {(a) => <input {...a} type="text" maxLength={LIMITES.quem_atende} value={r.quem_atende} onChange={(ev) => por({ quem_atende: ev.target.value })} />}
          </Campo>
          <p className="contas-sou-eu">
            <button type="button" className="botao secundario" disabled={r.quem_atende === eu} onClick={() => por({ quem_atende: eu })}>
              {F.sou_eu}
            </button>
          </p>
          {setores("setores", r.setores, (l) => por({ setores: l }), conta.setor_na_ficha ? preencher(F.setor_na_ficha, { setor: conta.setor_na_ficha }) : undefined)}
          {setores("setores_de_quem_compra", r.compra, (l) => por({ compra: l, ...(l.length ? { compra_nenhum: false } : {}) }), F.compra_ajuda)}
          {linhas("cidades", F.cidades_ajuda)}
          {linhas("concorrentes", F.concorrentes_ajuda)}
          <Campo rotulo={C.escopo} problema={problemas.escopo} largo>
            {(a) => <textarea {...a} rows={3} maxLength={LIMITES.escopo} value={r.escopo} onChange={(ev) => por({ escopo: ev.target.value })} />}
          </Campo>
          <Campo rotulo={C.renovacao} problema={problemas.renovacao}>
            {(a) => <input {...a} type="date" min="2020-01-01" max="2039-12-31" value={r.renovacao} onChange={(ev) => por({ renovacao: ev.target.value })} />}
          </Campo>
        </div>
        {conflito ? (
          <OQueMudou mudancas={conflito.mudancas}>
            <p>{T.conflito.nos_outros}</p>
            {conflito.nosDois.length ? <p>{preencher(T.conflito.nos_dois, { campos: conflito.nosDois.map((k) => C[k]).join("; ") })}</p> : null}
          </OQueMudou>
        ) : null}
        {erro ? <Falha frase={erro} /> : null}
        <div className="acoes-formulario">
          <button type="submit" className="botao" disabled={gravando}>
            {gravando ? F.gravando : conflito ? T.conflito.gravar : F.gravar}
          </button>
          <button type="button" className="botao secundario" disabled={gravando} onClick={() => podeSair() && ir(voltar)}>
            {F.cancelar}
          </button>
        </div>
      </form>
    </>
  );
}
