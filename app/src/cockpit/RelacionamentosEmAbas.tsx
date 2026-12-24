import { useEffect, useId, useRef, useState, type KeyboardEvent } from "react";
import { ErroDeLeitura, type Fonte } from "../fonte";
import { Rolagem, Tabela } from "../painel/comum";
import { ddmmaaaa, preencher } from "../painel/numeros";
import { FormularioDeConversa, FormularioDeEdicao } from "./EditarRelacionamento";
import { linkDoEmail, linkDoLinkedin, linkDoTelefone } from "./fila";
import { numero, type Textos } from "./painel";
import { lerRelacionamentos, mesAno, type ItemDeRelacionamento, type Relacionamentos as Dados } from "./relacionamentos";

// Relacionamentos do Cockpit de pré-vendas, etapa 3 (MOT-496): quem deu abertura, em 3 abas (Retomar contato, Com
// Vendas e Histórico), com nome, empresa e contato. Lê só por cockpit.ler_relacionamentos (migração cockpit_3), sempre
// para hoje em São Paulo (o padrão da função). Fica abaixo da Fila de hoje e tem o próprio estado de carga: "não
// liberado" aqui não derruba a Fila nem o Painel. Editar e registrar conversa (MOT-510) abrem um formulário acima da lista
// (EditarRelacionamento.tsx), só nos itens com versao_do_registro (migração cockpit_8); sem ela, a tela avisa e segue lendo.
// Campo vazio aparece como "falta: …", nunca em branco.

type Carga =
  | { tipo: "carregando" }
  | { tipo: "erro" }
  | { tipo: "nao_liberado" }
  | { tipo: "formato_invalido" }
  | { tipo: "vazio" }
  | { tipo: "pronto"; dados: Dados };

type Aba = "retomar" | "com_vendas" | "historico";
const ABAS: Aba[] = ["retomar", "com_vendas", "historico"];

type Edicao = { tipo: "editar" | "registrar"; item: ItemDeRelacionamento };

export function Relacionamentos({ fonte, T }: { fonte: Fonte; T: Textos }) {
  const R = T.relacionamentos;
  const [carga, setCarga] = useState<Carga>({ tipo: "carregando" });
  const [aba, setAba] = useState<Aba>("retomar");
  const [edicao, setEdicao] = useState<Edicao | null>(null);
  const [aviso, setAviso] = useState<string | null>(null);
  const [leitura, setLeitura] = useState(0);
  const [releitura, setReleitura] = useState<"em_dia" | "relendo" | "falhou">("em_dia");
  const [voltarPara, setVoltarPara] = useState<string | null>(null);
  const refAviso = useRef<HTMLParagraphElement>(null);
  const refTitulo = useRef<HTMLHeadingElement>(null);
  const base = useId();

  // Fechado o formulário, o foco volta para o botão que o abriu; depois de gravar, vai para o aviso. Enquanto a lista
  // recarrega o botão está desabilitado: o foco espera no título, e fica nele se o botão não voltar.
  useEffect(() => {
    if (aviso) refAviso.current?.focus();
  }, [aviso]);
  useEffect(() => {
    if (!voltarPara) return;
    const botao = document.getElementById(voltarPara) as HTMLButtonElement | null;
    const naoSaiu = document.activeElement === document.body || document.activeElement === refTitulo.current;
    if (naoSaiu) (botao && !botao.disabled ? botao : refTitulo.current)?.focus();
    if (releitura !== "relendo") setVoltarPara(null);
  }, [voltarPara, releitura]);

  useEffect(() => {
    let vivo = true;
    fonte.lerRelacionamentos(null).then(
      (bruto) => {
        if (!vivo) return;
        setReleitura("em_dia");
        if (bruto === null) return setCarga({ tipo: "vazio" });
        try {
          setCarga({ tipo: "pronto", dados: lerRelacionamentos(bruto) });
        } catch {
          setCarga({ tipo: "formato_invalido" });
        }
      },
      (e: unknown) => {
        if (!vivo) return;
        // Reler depois de gravar: se falhar, a lista de antes fica na tela, com o aviso.
        if (leitura > 0) return setReleitura("falhou");
        // Função ainda não criada ou esquema fora da API: o app foi ao ar antes da migração cockpit_3.
        const codigo = e instanceof ErroDeLeitura ? e.codigo : undefined;
        setCarga({ tipo: codigo === "PGRST106" || codigo === "PGRST202" ? "nao_liberado" : "erro" });
      },
    );
    return () => {
      vivo = false;
    };
  }, [fonte, leitura]);

  if (carga.tipo !== "pronto") {
    const aviso = carga.tipo !== "carregando" && carga.tipo !== "vazio";
    return (
      <section className="bloco-cockpit relacionamentos-cockpit" aria-labelledby="t-relacionamentos">
        <h2 id="t-relacionamentos">{R.titulo}</h2>
        <p className="painel-estado" role={aviso ? "alert" : undefined}>
          {carga.tipo === "carregando"
            ? R.carregando
            : carga.tipo === "vazio"
              ? R.sem_resposta
              : carga.tipo === "nao_liberado"
                ? R.nao_liberado
                : carga.tipo === "formato_invalido"
                  ? R.formato_invalido
                  : R.erro}
        </p>
      </section>
    );
  }

  const d = carga.dados;
  const nomeDaAba: Record<Aba, string> = { retomar: R.aba_retomar, com_vendas: R.aba_com_vendas, historico: R.aba_historico };
  const contagem: Record<Aba, number> = { retomar: d.contagens.retomar, com_vendas: d.contagens.com_vendas, historico: d.contagens.historico };
  const E = R.edicao;
  const reler = () => {
    setReleitura("relendo");
    setLeitura((n) => n + 1);
  };
  const abrir = (tipo: Edicao["tipo"], item: ItemDeRelacionamento) => {
    setAviso(null);
    setEdicao({ tipo, item });
  };
  const gravou = (texto: string) => {
    setEdicao(null);
    setAviso(texto);
    reler();
  };
  const cancelar = () => {
    if (edicao) setVoltarPara(idDoBotao(base, edicao.tipo, edicao.item));
    setEdicao(null);
  };
  const recarregar = () => {
    cancelar();
    reler();
  };
  const semEscrita = [...d.retomar, ...d.com_vendas, ...d.historico].some((x) => x.versao_do_registro === undefined);
  const lista = { T, d, base, abrir, ocupado: edicao !== null || releitura !== "em_dia" };
  const idAba = (a: Aba) => `${base}-aba-${a}`;
  const idPainel = (a: Aba) => `${base}-painel-${a}`;
  // Setas trocam de aba, como pede o padrão de abas (WAI-ARIA).
  const teclar = (e: KeyboardEvent, a: Aba) => {
    const i = ABAS.indexOf(a);
    const prox = e.key === "ArrowRight" ? ABAS[(i + 1) % ABAS.length] : e.key === "ArrowLeft" ? ABAS[(i + ABAS.length - 1) % ABAS.length] : null;
    if (!prox) return;
    e.preventDefault();
    setAba(prox);
    document.getElementById(idAba(prox))?.focus();
  };

  return (
    <section className="bloco-cockpit relacionamentos-cockpit" aria-labelledby="t-relacionamentos">
      <h2 id="t-relacionamentos" tabIndex={-1} ref={refTitulo}>
        {R.titulo}
      </h2>
      <p className="sem-dado">{R.explica}</p>
      {semEscrita ? <p className="sem-dado">{E.nao_liberado}</p> : null}
      {aviso ? (
        <p className="aviso-gravado" role="status" tabIndex={-1} ref={refAviso}>
          {aviso}
        </p>
      ) : null}
      {releitura === "falhou" ? (
        <p className="erro-formulario" role="alert">
          {E.releitura_falhou}
        </p>
      ) : null}
      {edicao?.tipo === "editar" ? (
        <FormularioDeEdicao
          T={T}
          item={edicao.item}
          fonte={fonte}
          aoCancelar={cancelar}
          aoRecarregar={recarregar}
          aoGravar={(situacao) =>
            gravou(preencher(E.gravado, { nome: edicao.item.nome ?? E.sem_nome, aba: nomeDaAba[situacao === "concluido" ? "historico" : (situacao as Aba)] }))
          }
        />
      ) : edicao ? (
        <FormularioDeConversa
          T={T}
          item={edicao.item}
          fonte={fonte}
          aoCancelar={cancelar}
          aoRecarregar={recarregar}
          aoGravar={() => gravou(preencher(E.registrada, { nome: edicao.item.nome ?? E.sem_nome }))}
        />
      ) : null}
      <div className="abas-cockpit" role="tablist" aria-label={R.abas_rotulo}>
        {ABAS.map((a) => (
          <button
            key={a}
            type="button"
            role="tab"
            id={idAba(a)}
            aria-selected={aba === a}
            aria-controls={idPainel(a)}
            tabIndex={aba === a ? 0 : -1}
            onClick={() => setAba(a)}
            onKeyDown={(e) => teclar(e, a)}
          >
            {preencher(R.aba_contagem, { aba: nomeDaAba[a], n: numero(contagem[a]) })}
          </button>
        ))}
      </div>
      <div role="tabpanel" id={idPainel(aba)} aria-labelledby={idAba(aba)}>
        {aba === "retomar" ? (
          <>
            <h3>{R.grupo_ate_hoje}</h3>
            <Lista {...lista} itens={d.retomar.filter((x) => x.faixa === "ate_hoje")} rotulo={R.grupo_ate_hoje} vazio={R.ninguem_ate_hoje} />
            <h3>{R.grupo_agendado}</h3>
            <Lista {...lista} itens={d.retomar.filter((x) => x.faixa === "agendado")} rotulo={R.grupo_agendado} vazio={R.ninguem_agendado} />
            <h3>{R.grupo_sem_data}</h3>
            <Lista {...lista} itens={d.retomar.filter((x) => x.faixa === "sem_data")} rotulo={R.grupo_sem_data} vazio={R.ninguem_sem_data} />
          </>
        ) : aba === "com_vendas" ? (
          <Lista {...lista} itens={d.com_vendas} rotulo={R.aba_com_vendas} vazio={R.ninguem_com_vendas} />
        ) : (
          <Lista {...lista} itens={d.historico} rotulo={R.aba_historico} vazio={R.ninguem_historico} />
        )}
      </div>
    </section>
  );
}

function idDoBotao(base: string, tipo: Edicao["tipo"], x: ItemDeRelacionamento): string {
  return `${base}-${tipo}-${x.relacionamento}`;
}

function rotuloDe(lista: string[][], chave: string | null): string | null {
  if (chave === null) return null;
  return lista.find((par) => par[0] === chave)?.[1] ?? chave;
}

function Lista({
  T,
  d,
  base,
  abrir,
  ocupado,
  itens,
  rotulo,
  vazio,
}: {
  T: Textos;
  d: Dados;
  base: string;
  abrir: (tipo: Edicao["tipo"], item: ItemDeRelacionamento) => void;
  // Os botões da lista esperam com um formulário aberto (abrir outro perderia o que foi escrito) e com a lista velha na
  // tela, relendo ou depois de a releitura falhar (editar dali daria conflito com a própria gravação).
  ocupado: boolean;
  itens: ItemDeRelacionamento[];
  rotulo: string;
  vazio: string;
}) {
  const R = T.relacionamentos;
  const E = R.edicao;
  const F = T.fila;
  if (!itens.length) return <p className="sem-dado">{vazio}</p>;
  return (
    <Rolagem rotulo={rotulo}>
      <Tabela cabecas={R.colunas} classe="tabela-cockpit tabela-fila tabela-relacionamentos">
        {itens.map((x) => {
          const motivo = rotuloDe(R.motivos, x.motivo_abertura) ?? R.sem_motivo;
          const reuniao = rotuloDe(R.reunioes, x.reuniao_situacao);
          return (
            <tr key={x.relacionamento}>
              <td>
                <Campo valor={x.nome} falta={F.falta_nome} forte />
                <Campo valor={x.cargo} falta={F.falta_cargo} pequeno />
                <span className="pequeno">
                  {preencher(R.estrategia, { estrategia: x.estrategia ?? R.sem_estrategia, motivo })}
                  {x.situacao === "concluido" ? ` · ${R.situacao_concluido}` : ""}
                </span>
                {x.versao_do_registro === undefined ? null : (
                  <span className="acoes-relacionamento">
                    <button
                      type="button"
                      className="botao secundario"
                      id={idDoBotao(base, "editar", x)}
                      aria-label={preencher(E.editar_de, { nome: x.nome ?? E.sem_nome })}
                      disabled={ocupado}
                      onClick={() => abrir("editar", x)}
                    >
                      {E.editar}
                    </button>
                    <button
                      type="button"
                      className="botao secundario"
                      id={idDoBotao(base, "registrar", x)}
                      aria-label={preencher(E.registrar_de, { nome: x.nome ?? E.sem_nome })}
                      disabled={ocupado}
                      onClick={() => abrir("registrar", x)}
                    >
                      {E.registrar}
                    </button>
                  </span>
                )}
              </td>
              <td>
                <Campo valor={x.empresa} falta={F.falta_empresa} />
              </td>
              <td className="contato-fila">
                <Contato valor={x.email} falta={F.falta_email} link={linkDoEmail} />
                <Contato valor={x.telefone} falta={F.falta_telefone} link={linkDoTelefone} />
                <Contato valor={x.linkedin} falta={F.falta_linkedin} link={linkDoLinkedin} texto={F.linkedin} />
              </td>
              <td className="num">
                {x.retomar_em ? (
                  ddmmaaaa(x.retomar_em)
                ) : x.retomar_mes ? (
                  preencher(R.retomar_mes, { mes: mesAno(x.retomar_mes) })
                ) : (
                  <span className="sem-dado-celula">{R.falta_retomada}</span>
                )}
                {x.dias_de_atraso !== null && x.dias_de_atraso > 0 ? (
                  <span className="pequeno">
                    {x.dias_de_atraso === 1 ? R.atraso_um : preencher(R.atraso, { n: numero(x.dias_de_atraso) })}
                  </span>
                ) : null}
                {x.atualizado_em ? <span className="pequeno">{preencher(R.atualizado, { dia: ddmmaaaa(x.atualizado_em) })}</span> : null}
              </td>
              <td>
                <Campo valor={x.proximo_passo} falta={R.falta_proximo_passo} />
                <span className={x.contexto === null ? "pequeno sem-dado-celula" : "pequeno"}>
                  {x.contexto === null ? R.falta_contexto : preencher(R.contexto, { texto: x.contexto })}
                </span>
              </td>
              <td>
                <span className={x.responsavel === null ? "sem-dado-celula" : undefined}>
                  {x.responsavel === null ? d.sem_dado.responsavel : preencher(R.dono, { nome: x.responsavel })}
                </span>
                <span className={x.prometido === null ? "pequeno sem-dado-celula" : "pequeno"}>
                  {x.prometido === null ? d.sem_dado.prometido : preencher(R.prometido, { texto: x.prometido })}
                </span>
              </td>
              <td>
                <span className={reuniao === null ? "sem-dado-celula" : undefined}>
                  {reuniao === null
                    ? R.sem_reuniao
                    : x.reuniao_em
                      ? preencher(R.reuniao, { situacao: reuniao, dia: ddmmaaaa(x.reuniao_em) })
                      : preencher(R.reuniao_sem_dia, { situacao: reuniao })}
                </span>
                <span className="pequeno sem-dado-celula">{d.sem_dado.reuniao_hubspot}</span>
                {x.historico.length ? (
                  <details className="pequeno">
                    <summary>{preencher(R.conversa, { n: numero(x.historico.length) })}</summary>
                    <ul>
                      {x.historico.map((h, i) => (
                        <li key={i}>
                          {preencher(R.conversa_item, { dia: ddmmaaaa(h.em), canal: rotuloDe(R.canais, h.canal) ?? R.sem_canal, resumo: h.resumo })}
                        </li>
                      ))}
                    </ul>
                  </details>
                ) : (
                  <span className="pequeno sem-dado-celula">{d.sem_dado.historico_da_conversa}</span>
                )}
              </td>
            </tr>
          );
        })}
      </Tabela>
    </Rolagem>
  );
}

function Campo({ valor, falta, forte, pequeno }: { valor: string | null; falta: string; forte?: boolean; pequeno?: boolean }) {
  const classe = [valor === null ? "sem-dado-celula" : "", pequeno ? "pequeno" : ""].filter(Boolean).join(" ") || undefined;
  if (valor !== null && forte) return <strong className={classe}>{valor}</strong>;
  return <span className={classe}>{valor ?? falta}</span>;
}

// O contato do banco entra como texto; só vira link o endereço que a tela sabe abrir (cockpit/fila.ts).
function Contato({
  valor,
  falta,
  link,
  texto,
}: {
  valor: string | null;
  falta: string;
  link: (v: string) => string | null;
  texto?: string;
}) {
  if (valor === null) return <span className="pequeno sem-dado-celula">{falta}</span>;
  const href = link(valor);
  if (!href) return <span className="pequeno">{valor}</span>;
  const externo = href.startsWith("https:");
  return (
    <a className="pequeno" href={href} {...(externo ? { target: "_blank", rel: "noopener noreferrer" } : {})}>
      {texto ?? valor}
    </a>
  );
}
