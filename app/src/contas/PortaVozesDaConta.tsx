import { useCallback, useEffect, useRef, useState, type FormEvent } from "react";
import { Campo, Falha, Valor } from "../eventos/pecas";
import { Rolagem } from "../painel/comum";
import { preencher } from "../painel/numeros";
import { devolverFoco, useFocoDepoisDeGravar } from "./foco";
import type { FonteDeContas } from "./fonteContas";
import { conferirPortaVozes, erroDePessoa, sumiu, type PortaVoz } from "./regras";
import T from "./textos.json";

// Quem pode falar pela empresa (MOT-589): só nome e cargo. É o mesmo cadastro que os Links de PR usam. Quem sai fica na lista, marcado,
// porque os eventos e as matérias dela continuam.
const P = T.pessoas;

export function PortaVozesDaConta({ marca, fonte, avisar }: { marca: string; fonte: FonteDeContas; avisar: (frase: string) => void }) {
  const [pessoas, setPessoas] = useState<PortaVoz[] | null>(null);
  const [falhou, setFalhou] = useState(false);
  const [editando, setEditando] = useState<number | "nova" | null>(null);
  const [mexendo, setMexendo] = useState<number | null>(null);
  const [erro, setErro] = useState("");

  // O formulário que fecha leva o foco com ele: volta para o botão que o abriu, ou para o de incluir se a pessoa saiu da lista.
  const aberto = useRef<number | "nova" | null>(null);
  const botaoIncluir = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    if (editando === null && aberto.current !== null) devolverFoco(document.getElementById(`corrigir-pessoa-${aberto.current}`) ?? botaoIncluir.current);
    aberto.current = editando;
  }, [editando]);

  const vez = useRef(0);
  const ler = useCallback(async () => {
    const esta = ++vez.current;
    try {
      const lidas = conferirPortaVozes(await fonte.portaVozes(marca));
      if (esta === vez.current) (setPessoas(lidas), setFalhou(false));
      return lidas;
    } catch {
      if (esta === vez.current) setFalhou(true);
      return null;
    }
  }, [fonte, marca]);
  useEffect(() => {
    void ler();
    return () => void vez.current++;
  }, [ler]);

  const abrir = (qual: number | "nova" | null) => (setErro(""), avisar(""), setEditando(qual));
  /** Relê antes de gravar e muda só o que a pessoa mudou: a rota grava a linha inteira, e a da tela pode estar velha. */
  async function corrigir(p: PortaVoz, mudanca: Partial<PortaVoz>) {
    const lidas = await ler();
    if (!lidas) throw new Error("sem a lista de agora, gravar poderia desfazer a correção de outra pessoa");
    const atual = { ...p, ...lidas.find((x) => x.id === p.id), ...mudanca };
    try {
      await fonte.corrigirPortaVoz(p.id, atual.nome, atual.cargo, atual.ativo);
    } catch (e) {
      if (sumiu(e)) await ler(); // foi apagada entre a leitura e a gravação: sai da lista
      throw e;
    }
    await ler();
  }
  async function trocar(p: PortaVoz) {
    if (mexendo !== null) return;
    abrir(null);
    setMexendo(p.id);
    try {
      await corrigir(p, { ativo: !p.ativo });
      avisar(preencher(p.ativo ? P.foi_desativada : P.foi_reativada, { nome: p.nome }));
    } catch (e) {
      setErro(`${p.nome}: ${erroDePessoa(e).frase}`);
    } finally {
      setMexendo(null);
    }
  }

  const formulario = (p: PortaVoz | null) => (
    <FormularioDaPessoa
      key={p?.id ?? "nova"}
      pessoa={p}
      pessoas={pessoas ?? []}
      reler={ler}
      cancelar={() => abrir(null)}
      gravar={async (nome, cargo) => {
        if (p) {
          try {
            await corrigir(p, { ...(nome !== p.nome ? { nome } : {}), ...(cargo !== p.cargo ? { cargo } : {}) });
          } catch (e) {
            if (!sumiu(e)) throw e;
            abrir(null);
            setErro(`${p.nome}: ${P.sumiu}`);
            return;
          }
        } else {
          await fonte.incluirPortaVoz(marca, nome, cargo);
          await ler();
        }
        setEditando(null);
        avisar(p ? P.foi_corrigida : preencher(P.foi_incluida, { nome }));
      }}
    />
  );
  const emEdicao = pessoas?.find((p) => p.id === editando);
  const incluir = (
    <button ref={botaoIncluir} type="button" className="botao secundario eventos-mais" onClick={() => abrir("nova")}>
      {P.incluir}
    </button>
  );
  return (
    <section aria-labelledby="co-pessoas">
      <h3 id="co-pessoas">{P.titulo}</h3>
      {falhou ? <Falha frase={P.falhou} aoTentar={() => void ler()} /> : null}
      {erro ? <Falha frase={erro} /> : null}
      {!pessoas ? (
        falhou ? null : <p className="eventos-espera">{P.carregando}</p>
      ) : (
        <>
          {!pessoas.length ? (
            <p>
              {P.vazio} {P.convite}
            </p>
          ) : (
            <Rolagem rotulo={P.rotulo_tabela}>
              <table className="contas-pessoas">
                <thead>
                  <tr>
                    {[P.nome, P.cargo, P.situacao, P.acoes].map((nome) => (
                      <th key={nome} scope="col">
                        {nome}
                      </th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {pessoas.map((p) => (
                    <tr key={p.id} className={p.ativo ? undefined : "inativa"}>
                      <td>{p.nome}</td>
                      <td>
                        <Valor v={p.cargo} />
                      </td>
                      <td>{p.ativo ? P.disponivel : P.inativa}</td>
                      <td className="col-acoes">
                        <button type="button" id={`corrigir-pessoa-${p.id}`} aria-label={`${P.corrigir}: ${p.nome}`} onClick={() => abrir(p.id)}>
                          {P.corrigir}
                        </button>
                        <button type="button" aria-label={`${p.ativo ? P.desativar : P.reativar}: ${p.nome}`} aria-busy={mexendo === p.id} onClick={() => void trocar(p)}>
                          {p.ativo ? P.desativar : P.reativar}
                        </button>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </Rolagem>
          )}
          {editando === "nova" ? formulario(null) : emEdicao ? formulario(emEdicao) : incluir}
        </>
      )}
    </section>
  );
}

function FormularioDaPessoa({ pessoa, pessoas, reler, gravar, cancelar }: {
  pessoa: PortaVoz | null;
  pessoas: PortaVoz[];
  reler: () => Promise<PortaVoz[] | null>;
  gravar: (nome: string, cargo: string | null) => Promise<void>;
  cancelar: () => void;
}) {
  const [nome, setNome] = useState(pessoa?.nome ?? "");
  const [cargo, setCargo] = useState(pessoa?.cargo ?? "");
  const [problema, setProblema] = useState("");
  const [erro, setErro] = useState<{ frase: string; repetida?: true; id?: number } | null>(null);
  const [gravando, setGravando] = useState(false);
  useFocoDepoisDeGravar(gravando);
  const campo = useRef<HTMLInputElement>(null);
  const viva = useRef(true);
  useEffect(() => {
    viva.current = true;
    campo.current?.focus();
    return () => void (viva.current = false);
  }, []);
  const limpo = (t: string) => t.replace(/\s+/g, " ").trim();

  async function enviar(ev: FormEvent) {
    ev.preventDefault();
    if (gravando) return;
    setErro(null);
    const escrito = limpo(nome);
    setProblema(escrito ? "" : P.falta_nome);
    if (!escrito) return campo.current?.focus();
    setGravando(true);
    try {
      await gravar(escrito, limpo(cargo) || null);
    } catch (e) {
      const recusa = erroDePessoa(e);
      if (recusa.repetida) await reler(); // quem já está na lista pode ter entrado depois da leitura
      if (viva.current) setErro(recusa);
    } finally {
      if (viva.current) setGravando(false);
    }
  }
  const igual = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();
  const ja = erro?.repetida ? pessoas.find((p) => (erro.id ? p.id === erro.id : p.id !== pessoa?.id && igual(p.nome, limpo(nome)))) : undefined;
  const titulo = pessoa ? `${P.corrigir}: ${pessoa.nome}` : P.incluir;
  return (
    <form className="formulario-materia contas-pessoa" aria-label={titulo} noValidate onSubmit={(ev) => void enviar(ev)}>
      <h4>{titulo}</h4>
      <div className="campos-materia">
        <Campo rotulo={P.nome} problema={problema || undefined}>
          {(a) => <input {...a} ref={campo} type="text" autoComplete="off" required maxLength={200} value={nome} onChange={(ev) => setNome(ev.target.value)} />}
        </Campo>
        <Campo rotulo={P.cargo}>{(a) => <input {...a} type="text" autoComplete="off" maxLength={200} value={cargo} onChange={(ev) => setCargo(ev.target.value)} />}</Campo>
      </div>
      <p className="pequeno">{P.so_nome_e_cargo}</p>
      {erro ? (
        <Falha frase={erro.frase}>
          {ja ? <p>{preencher(P.repetida_quem, { quem: [ja.nome, ja.cargo, ja.ativo ? null : P.inativa.toLocaleLowerCase("pt-BR")].filter(Boolean).join(", ") })}</p> : null}
        </Falha>
      ) : null}
      <div className="acoes-formulario">
        <button type="submit" className="botao" disabled={gravando}>
          {gravando ? P.gravando : P.gravar}
        </button>
        <button type="button" className="botao secundario" disabled={gravando} onClick={cancelar}>
          {P.cancelar}
        </button>
      </div>
    </form>
  );
}
