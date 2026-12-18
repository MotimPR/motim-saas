import { useId, useRef, useState, type FormEvent, type ReactNode } from "react";
import type { DadosDaMateria, LeituraDaPagina, Materia } from "../fonte";
import { preencher } from "../painel/numeros";
import {
  conferir,
  erroDaTela,
  hojeEmSaoPaulo,
  RASCUNHO_VAZIO,
  rascunhoDe,
  TIPOS_DE_CONTEUDO,
  type MateriaGravada,
  type Problema,
  type Rascunho,
} from "./lancamento";
import { motivoDaLeitura, preencherComLeitura, veiculoPeloLink } from "./leitura";
import { tituloUtil, type Textos } from "./materias";
import { RECUSADOS, tipoDeLink } from "./tiposDeLink";

// O formulário de lançar uma matéria no cliente escolhido ou de corrigir uma já lançada (MOT-481). Só membro grava: o
// banco recusa os outros (42501), e a tela diz isso. A recusa do link repetido também é do banco (23505); a tela mostra
// qual matéria já tem o link.
//
// Colar o link (MOT-482): com lerPagina, colar o link no campo vazio (ou o botão "Buscar dados do link") lê a página
// pela Edge Function ler-pagina-materia e preenche título, veículo e data, só nos campos ainda vazios, para a pessoa
// conferir antes de lançar. O veículo vem das matérias já lançadas pelo domínio (materiasDoVeiculo, de todos os
// clientes); sem nenhuma, o nome do site. Quando não dá para ler, a tela diz o motivo, e a pessoa preenche à mão.

export function Formulario({
  T,
  cliente,
  original,
  materias,
  gravar,
  aoGravar,
  aoCancelar,
  aoMudarGravando,
  lerPagina,
  materiasDoVeiculo,
}: {
  T: Textos;
  cliente: string; // o nome do cliente, só para o título
  original: MateriaGravada | null; // null = lançar
  materias: Materia[]; // as do cliente, para sugerir o veículo e nomear a matéria que já tem o link
  gravar: (dados: DadosDaMateria) => Promise<number>;
  aoGravar: (id: number) => void;
  aoCancelar: () => void;
  aoMudarGravando?: (gravando: boolean) => void; // a tela trava a troca de cliente enquanto grava
  lerPagina?: (url: string) => Promise<LeituraDaPagina>; // sem ela, o formulário não oferece a leitura
  materiasDoVeiculo?: ReadonlyArray<{ url_original: string; veiculo: string }>; // as de todos os clientes; sem elas, as do cliente
}) {
  const F = T.formulario;
  const [r, setR] = useState<Rascunho>(original ? rascunhoDe(original) : RASCUNHO_VAZIO);
  const [problemas, setProblemas] = useState<Partial<Record<keyof Rascunho, Problema>>>({});
  const [erro, setErro] = useState<string | null>(null);
  const [gravando, setGravando] = useState(false);
  const [leitura, setLeitura] = useState<{ tipo: "parada" } | { tipo: "lendo" } | { tipo: "aviso"; texto: string; erro: boolean }>({ tipo: "parada" });
  // O rascunho de agora, para a leitura que termina depois preencher só o que ainda está vazio.
  const atual = useRef(r);
  atual.current = r;
  const lendo = useRef<string | null>(null);
  const idVeiculos = useId();
  const idLeitura = useId();
  const veiculos = [...new Set(materias.map((m) => m.veiculo))].sort((a, b) => a.localeCompare(b, "pt-BR"));
  const veiculoDigitado = r.veiculo.trim().toLocaleLowerCase("pt-BR");
  const veiculoNovo = veiculoDigitado !== "" && !veiculos.some((v) => v.trim().toLocaleLowerCase("pt-BR") === veiculoDigitado);
  const mudar = (campo: keyof Rascunho) => (valor: string) => setR((atual) => ({ ...atual, [campo]: valor }));

  async function lerLink(texto: string) {
    if (!lerPagina || gravando) return;
    const url = texto.trim();
    if (!/^https?:\/\/[^\s/?#]+/i.test(url) || url.length > 2000) {
      setLeitura({ tipo: "aviso", texto: F.leitura.url, erro: true });
      return;
    }
    const tipo = tipoDeLink(url);
    if ((RECUSADOS as readonly string[]).includes(tipo)) {
      setProblemas((p) => ({ ...p, url: tipo === "drive" ? "url_drive" : "url_encurtador" }));
      setLeitura({ tipo: "parada" });
      return;
    }
    lendo.current = url;
    setLeitura({ tipo: "lendo" });
    let l: LeituraDaPagina;
    try {
      l = await lerPagina(url);
    } catch {
      l = { ok: false, motivo: "indisponivel" }; // a fonte já não lança; se lançar, o botão não fica preso
    }
    // Link trocado (ou outra leitura pedida) enquanto lia: esta leitura não vale mais.
    if (lendo.current !== url || atual.current.url.trim() !== url) {
      // Esta era a leitura da vez, mas o link mudou (digitado, sem leitura nova): o botão volta a valer.
      if (lendo.current === url) {
        lendo.current = null;
        setLeitura({ tipo: "parada" });
      }
      return;
    }
    lendo.current = null;
    if (!l.ok) {
      const { rascunho, campos } = veiculoPeloLink(atual.current, materiasDoVeiculo ?? materias);
      if (campos.length) setR(rascunho);
      const motivo = F.leitura[motivoDaLeitura(l.motivo)];
      setLeitura({ tipo: "aviso", texto: campos.length ? `${motivo} ${F.veiculo_pelo_dominio}` : motivo, erro: true });
      return;
    }
    const { rascunho, campos } = preencherComLeitura(atual.current, l, materiasDoVeiculo ?? materias);
    setR(rascunho);
    setLeitura({
      tipo: "aviso",
      texto: campos.length ? preencher(F.lido, { campos: campos.map((c) => F.campos_lidos[c]).join(", ") }) : F.lido_nada_novo,
      erro: false,
    });
  }

  async function enviar(e: FormEvent) {
    e.preventDefault();
    if (gravando) return;
    setErro(null);
    const c = conferir(r, hojeEmSaoPaulo(), original ?? undefined);
    if (!c.ok) {
      setProblemas(c.problemas);
      return;
    }
    setProblemas({});
    setGravando(true);
    aoMudarGravando?.(true);
    try {
      const id = await gravar(c.dados);
      setGravando(false);
      aoMudarGravando?.(false);
      aoGravar(id);
    } catch (falha) {
      setGravando(false);
      aoMudarGravando?.(false);
      const t = erroDaTela(falha);
      const ja = t.id === undefined ? undefined : materias.find((m) => m.id === t.id);
      const titulo = ja ? (tituloUtil(ja.titulo) ?? ja.veiculo) : null;
      setErro(
        t.texto !== undefined
          ? t.texto
          : t.chave !== "duplicado"
            ? F.erros[t.chave]
            : titulo
              ? preencher(F.erros.duplicado_com, { titulo })
              : t.id !== undefined
                ? F.erros.duplicado_fora_da_lista
                : F.erros.duplicado,
      );
    }
  }

  const titulo = preencher(original ? F.titulo_corrigir : F.titulo_lancar, { cliente });
  return (
    <form className="formulario-materia" onSubmit={enviar} aria-label={titulo} noValidate>
      <h2>{titulo}</h2>
      <div className="campos-materia">
        <Campo rotulo={F.data} problema={problemas.publicado_em} T={T}>
          {(id, ajuda) => (
            <input id={id} type="date" required value={r.publicado_em} aria-describedby={ajuda} aria-invalid={!!problemas.publicado_em} onChange={(e) => mudar("publicado_em")(e.target.value)} />
          )}
        </Campo>
        <Campo rotulo={F.veiculo} problema={problemas.veiculo} ajuda={veiculoNovo ? `${F.veiculo_ajuda} ${F.veiculo_novo}` : F.veiculo_ajuda} T={T}>
          {(id, ajuda) => (
            <>
              <input id={id} type="text" required list={idVeiculos} maxLength={200} value={r.veiculo} aria-describedby={ajuda} aria-invalid={!!problemas.veiculo} onChange={(e) => mudar("veiculo")(e.target.value)} />
              <datalist id={idVeiculos}>
                {veiculos.map((v) => (
                  <option key={v} value={v} />
                ))}
              </datalist>
            </>
          )}
        </Campo>
        <Campo rotulo={F.titulo} problema={problemas.titulo} classe="largo" T={T}>
          {(id, ajuda) => (
            <input id={id} type="text" required maxLength={1000} value={r.titulo} aria-describedby={ajuda} aria-invalid={!!problemas.titulo} onChange={(e) => mudar("titulo")(e.target.value)} />
          )}
        </Campo>
        <Campo rotulo={F.url} problema={problemas.url} ajuda={F.url_ajuda} classe="largo" T={T}>
          {(id, ajuda) => (
            <>
              <input
                id={id}
                type="url"
                required
                maxLength={2000}
                value={r.url}
                aria-describedby={[ajuda, lerPagina ? idLeitura : ""].filter(Boolean).join(" ") || undefined}
                aria-invalid={!!problemas.url}
                onChange={(e) => mudar("url")(e.target.value)}
                onPaste={(e) => {
                  // Colar no campo vazio já busca os dados; colar no meio de um link digitado, não.
                  const colado = e.clipboardData.getData("text");
                  if (!r.url.trim() && colado.trim()) {
                    setProblemas((p) => ({ ...p, url: undefined }));
                    void lerLink(colado);
                  }
                }}
              />
              {lerPagina ? (
                <span className="leitura-link">
                  <button type="button" className="botao secundario" onClick={() => void lerLink(r.url)} disabled={gravando || leitura.tipo === "lendo"}>
                    {leitura.tipo === "lendo" ? F.lendo : F.ler}
                  </button>
                  <span id={idLeitura} className={"pequeno" + (leitura.tipo === "aviso" && leitura.erro ? " problema" : "")} role="status">
                    {leitura.tipo === "aviso" ? leitura.texto : leitura.tipo === "lendo" ? F.lendo : ""}
                  </span>
                </span>
              ) : null}
            </>
          )}
        </Campo>
        <Campo rotulo={F.tipo} problema={problemas.tipo_conteudo} T={T}>
          {(id, ajuda) => (
            <select id={id} value={r.tipo_conteudo} aria-describedby={ajuda} onChange={(e) => mudar("tipo_conteudo")(e.target.value)}>
              {TIPOS_DE_CONTEUDO.map((t) => (
                <option key={t} value={t}>
                  {T.tipos[t]}
                </option>
              ))}
            </select>
          )}
        </Campo>
        <Campo rotulo={F.alcance} problema={problemas.alcance} T={T}>
          {(id, ajuda) => (
            <input id={id} type="text" inputMode="numeric" value={r.alcance} aria-describedby={ajuda} aria-invalid={!!problemas.alcance} onChange={(e) => mudar("alcance")(e.target.value)} />
          )}
        </Campo>
        <Campo rotulo={F.alcance_fonte} problema={problemas.alcance_fonte} ajuda={F.alcance_ajuda} T={T}>
          {(id, ajuda) => (
            <input id={id} type="text" maxLength={200} value={r.alcance_fonte} aria-describedby={ajuda} aria-invalid={!!problemas.alcance_fonte} onChange={(e) => mudar("alcance_fonte")(e.target.value)} />
          )}
        </Campo>
        <Campo rotulo={F.backlink} T={T}>
          {(id, ajuda) => (
            <select id={id} value={r.backlink} aria-describedby={ajuda} onChange={(e) => mudar("backlink")(e.target.value)}>
              {(["", "sim", "nao"] as const).map((b) => (
                <option key={b} value={b}>
                  {F.backlink_opcoes[b]}
                </option>
              ))}
            </select>
          )}
        </Campo>
      </div>
      {erro ? (
        <p className="erro-formulario" role="alert">
          {erro}
        </p>
      ) : null}
      <div className="acoes-formulario">
        <button type="submit" className="botao" disabled={gravando}>
          {gravando ? F.gravando : original ? F.gravar_correcao : F.gravar}
        </button>
        <button type="button" className="botao secundario" onClick={aoCancelar} disabled={gravando}>
          {F.cancelar}
        </button>
      </div>
    </form>
  );
}

function Campo({
  T,
  rotulo,
  problema,
  ajuda,
  classe,
  children,
}: {
  T: Textos;
  rotulo: string;
  problema?: Problema;
  ajuda?: string;
  classe?: string;
  children: (id: string, ajuda: string | undefined) => ReactNode;
}) {
  const id = useId();
  const idAjuda = useId();
  const idProblema = useId();
  const descritos = [ajuda ? idAjuda : "", problema ? idProblema : ""].filter(Boolean).join(" ") || undefined;
  return (
    <span className={"campo" + (classe ? " " + classe : "")}>
      <label htmlFor={id}>{rotulo}</label>
      {children(id, descritos)}
      {ajuda ? (
        <span id={idAjuda} className="pequeno ajuda">
          {ajuda}
        </span>
      ) : null}
      {problema ? (
        <span id={idProblema} className="pequeno problema">
          {T.formulario.problemas[problema]}
        </span>
      ) : null}
    </span>
  );
}
