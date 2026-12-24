import { useCallback, useEffect, useId, useLayoutEffect, useRef, useState, type FormEvent, type KeyboardEvent } from "react";
import { ErroDeLeitura } from "../fonte";
import { doDicionario, preencher } from "../painel/numeros";
import {
  CONVERSAS_POR_VEZ,
  diaDeHoje,
  FormatoInvalido,
  lerConversas,
  lerMensagens,
  perguntar,
  quandoFoi,
  tamanho,
  TETO_PERGUNTA,
  trocasDe,
  type Conversa,
  type Desfecho,
  type Evento,
  type FonteDoChat,
  type Troca,
} from "./chat";
import { numero, type Textos } from "./painel";

// O chat do Cockpit (MOT-552): a pergunta vai para a Edge Function cockpit-chat com o login do membro, e a resposta
// aparece aos poucos. O time lê todas as conversas; só quem começou continua a dela (decisão do Felipe, 18/12/2026).
//
// A resposta do modelo entra só como texto do React: nem HTML, nem imagem, nem link clicável. Uma instrução escondida no
// dado não consegue tirar nada da página por um endereço (MOT-497, desenho, seção 8).
//
// O texto digitado nunca se perde: se a pergunta não entrou, volta para o campo.

type Carga = "pronta" | "lendo" | "erro" | "nao_liberado" | "formato_invalido";
type Aviso = { texto: string; atualizar?: boolean };
type Aberta = { id: number | null; minha: boolean; autor: string | null };

const NOVA: Aberta = { id: null, minha: true, autor: null };
const ANUNCIO_MS = 7000; // depois disso o texto repetido sai, para a leitura da página não passar duas vezes por ele

function cargaDoErro(e: unknown): Carga {
  if (e instanceof FormatoInvalido) return "formato_invalido";
  // Esquema fora da API, tabela ausente ou relação ausente: o app foi ao ar antes da migração.
  const codigo = e instanceof ErroDeLeitura ? e.codigo : undefined;
  return codigo && ["PGRST106", "PGRST200", "PGRST205", "42P01"].includes(codigo) ? "nao_liberado" : "erro";
}

export function Chat({ chat, T, id, aberto, aoFechar }: { chat: FonteDoChat; T: Textos; id: string; aberto: boolean; aoFechar: () => void }) {
  const C = T.chat;
  const [vista, setVista] = useState<"conversa" | "lista">("conversa");
  const [conversa, setConversa] = useState<Aberta>(NOVA);
  const [trocas, setTrocas] = useState<Troca[]>([]);
  const [carga, setCarga] = useState<Carga>("pronta");
  const [rascunho, setRascunho] = useState("");
  const [andamento, setAndamento] = useState<string | null>(null); // o que a pergunta está fazendo; null = nenhuma no ar
  const [aviso, setAviso] = useState<Aviso | null>(null);
  const [limite, setLimite] = useState<{ dia: string; texto: string } | null>(null);
  const [anuncio, setAnuncio] = useState("");
  const emCurso = useRef<AbortController | null>(null);
  const leitura = useRef(0); // a leitura da vez: a que chega atrasada não troca a conversa na tela
  const novas = useRef(0);
  const campo = useRef<HTMLTextAreaElement>(null);
  const fio = useRef<HTMLDivElement>(null);
  const noFim = useRef(true);
  const avisoDoLimite = useRef<HTMLParagraphElement>(null);
  const idTitulo = useId();
  const idCampo = useId();
  const idDica = useId();

  useEffect(() => () => emCurso.current?.abort(), []);

  useEffect(() => {
    if (aberto) (campo.current ?? fio.current)?.focus();
  }, [aberto]);

  useEffect(() => {
    if (!anuncio) return;
    const t = setTimeout(() => setAnuncio(""), ANUNCIO_MS);
    return () => clearTimeout(t);
  }, [anuncio]);

  // O limite volta à meia-noite de São Paulo, com a página aberta ou não.
  useEffect(() => {
    if (!limite) return;
    avisoDoLimite.current?.focus(); // o campo desabilitado perde o foco do teclado
    const t = setInterval(() => {
      if (diaDeHoje(Date.now()) !== limite.dia) setLimite(null);
    }, 30_000);
    return () => clearInterval(t);
  }, [limite]);

  // Acompanha a resposta enquanto a pessoa está no fim; se ela subiu para reler, não puxa de volta.
  useLayoutEffect(() => {
    if (noFim.current && fio.current) fio.current.scrollTop = fio.current.scrollHeight;
  }, [trocas, andamento, aviso, vista]);

  const largar = useCallback(() => {
    emCurso.current?.abort();
    emCurso.current = null;
    setAndamento(null);
  }, []);

  function novaConversa() {
    largar();
    leitura.current++;
    setConversa(NOVA);
    setTrocas([]);
    setCarga("pronta");
    setAviso(null);
    setVista("conversa");
    setTimeout(() => campo.current?.focus());
  }

  async function ler(idDaConversa: number, atualizando: boolean) {
    const vez = ++leitura.current;
    if (!atualizando) setCarga("lendo");
    try {
      const lidas = trocasDe(lerMensagens(await chat.listarMensagens(idDaConversa)), Date.now());
      if (vez !== leitura.current) return;
      setTrocas(lidas);
      setCarga("pronta");
      const ultima = lidas[lidas.length - 1];
      setAviso(ultima?.situacao === "andando" ? { texto: C.ainda_andando, atualizar: true } : null);
      if (atualizando && ultima?.situacao === "pronta") setAnuncio(preencher(C.anuncio, { texto: ultima.resposta!.texto }));
    } catch (e) {
      if (vez !== leitura.current) return;
      if (atualizando) setAviso({ texto: C.erro_conversa, atualizar: true });
      else setCarga(cargaDoErro(e));
    }
  }

  function abrirConversa(c: Conversa, minha: boolean) {
    largar();
    setConversa({ id: c.id, minha, autor: c.autor });
    setTrocas([]);
    setAviso(null);
    setVista("conversa");
    noFim.current = true;
    setTimeout(() => fio.current?.focus());
    void ler(c.id, false);
  }

  const caracteres = tamanho(rascunho);
  const podeEnviar = andamento === null && !limite && carga === "pronta" && caracteres > 0 && caracteres <= TETO_PERGUNTA;

  async function enviar(e?: FormEvent) {
    e?.preventDefault();
    if (!podeEnviar) return;
    const texto = rascunho.trim();
    const controle = new AbortController();
    emCurso.current = controle;
    leitura.current++;
    let idDaConversa = conversa.id;
    const dia = diaDeHoje(Date.now()); // o dia em que a pergunta saiu: a recusa pode chegar depois da meia-noite
    const chave = `nova-${++novas.current}`;
    const mudar = (f: (t: Troca) => Troca) => setTrocas((ts) => ts.map((t) => (t.chave === chave ? f(t) : t)));
    const devolver = () => setRascunho((r) => (r.trim() ? `${texto}\n\n${r}` : texto));

    noFim.current = true;
    // Enviado pelo botão, que desliga em seguida: sem isto o foco cairia fora do chat, e o Esc não fecharia. Vai para a
    // conversa, e não para o campo, para não reabrir o teclado do celular em cima da resposta.
    if (document.activeElement !== campo.current) fio.current?.focus();
    setRascunho("");
    setAviso(null);
    setAndamento(C.pensando);
    setAnuncio(C.pensando);
    setTrocas((ts) => [
      ...ts,
      { chave, autor: null, quando: null, pergunta: { texto, mascarada: false }, resposta: null, situacao: "escrevendo" },
    ]);

    let escrito = "";
    const aoEvento = (ev: Evento) => {
      if (ev.tipo === "inicio") {
        idDaConversa = ev.conversa;
        setConversa({ id: ev.conversa, minha: true, autor: null });
      } else if (ev.tipo === "ferramenta") {
        const frase = doDicionario<string>(C.ferramentas, ev.nome) ?? C.ferramenta_outra;
        setAndamento(frase);
        setAnuncio(frase);
      } else if (ev.tipo === "texto") {
        escrito += ev.texto;
        const ate = escrito;
        setAndamento(C.escrevendo);
        mudar((t) => ({ ...t, resposta: { texto: ate, mascarada: false } }));
      }
    };
    const d: Desfecho = await perguntar(chat, texto, conversa.id, aoEvento, controle.signal);
    if (controle.signal.aborted) return; // a pessoa saiu desta conversa: a tela já é outra
    emCurso.current = null;
    setAndamento(null);

    if (d.tipo === "fim") {
      mudar((t) => ({ ...t, situacao: "pronta" }));
      setAnuncio(preencher(C.anuncio, { texto: escrito }));
    } else if (d.tipo === "erro") {
      mudar((t) => ({ ...t, situacao: "parada" }));
      devolver();
      setAviso({ texto: d.erro ?? C.erro });
    } else if (d.tipo === "queda") {
      mudar((t) => ({ ...t, situacao: "andando" }));
      setAviso({ texto: idDaConversa === null ? C.queda_sem_conversa : C.queda, atualizar: idDaConversa !== null });
    } else if (d.tipo === "recusa" || d.tipo === "sem_conexao") {
      setTrocas((ts) => ts.filter((t) => t.chave !== chave));
      devolver();
      if (d.tipo === "recusa" && d.status === 429) setLimite({ dia, texto: d.erro ?? C.limite });
      else setAviso({ texto: d.tipo === "sem_conexao" ? C.sem_conexao : recusa(d.status, d.erro, conversa.id !== null) });
    }
  }

  function recusa(status: number, erro: string | null, continuando: boolean): string {
    if (status === 422) return erro ?? C.recusas.mascarada;
    if (status === 401) return C.recusas.sem_login;
    if (status === 403) return continuando ? C.recusas.de_outra_pessoa : C.recusas.sem_acesso;
    if (status === 400) return C.recusas.formato;
    if (status === 413) return C.recusas.grande;
    return C.recusas.fora_do_ar;
  }

  function teclaNoCampo(e: KeyboardEvent<HTMLTextAreaElement>) {
    if (e.key !== "Enter" || e.shiftKey || e.nativeEvent.isComposing) return;
    e.preventDefault();
    void enviar();
  }

  const quem = (autor: string | null) => (conversa.minha ? C.voce : (autor ?? conversa.autor ?? C.alguem));

  return (
    <section
      id={id}
      className="chat-cockpit"
      aria-labelledby={idTitulo}
      hidden={!aberto}
      onKeyDown={(e) => {
        if (e.key === "Escape" && !e.nativeEvent.isComposing) aoFechar();
      }}
    >
      <div className="chat-topo">
        <h2 id={idTitulo}>{C.titulo}</h2>
        <button type="button" className="chat-botao" onClick={aoFechar}>
          {C.fechar}
        </button>
      </div>
      <div className="chat-acoes">
        <button type="button" className="chat-botao" onClick={novaConversa}>
          {C.nova}
        </button>
        <button type="button" className="chat-botao" onClick={() => setVista(vista === "lista" ? "conversa" : "lista")}>
          {vista === "lista" ? C.voltar : C.conversas}
        </button>
      </div>
      <p className="chat-so-leitor" role="status">
        {anuncio}
      </p>

      {vista === "lista" ? (
        <Lista chat={chat} T={T} aoAbrir={abrirConversa} />
      ) : (
        <>
          <div
            className="chat-fio"
            ref={fio}
            tabIndex={0}
            role="group"
            aria-label={C.fio}
            onScroll={(e) => {
              const el = e.currentTarget;
              noFim.current = el.scrollHeight - el.scrollTop - el.clientHeight < 40;
            }}
          >
            {carga !== "pronta" ? <Estado carga={carga} C={C} lendo={C.lendo_conversa} erro={C.erro_conversa} /> : null}
            {carga === "pronta" && !trocas.length ? <p className="sem-dado">{C.vazio}</p> : null}
            {trocas.map((t) => (
              <article key={t.chave} className="chat-troca" aria-label={preencher(C.troca, { quem: quem(t.autor) })}>
                <div className="chat-pergunta">
                  <p className="pequeno">
                    <strong>{quem(t.autor)}</strong>
                    {t.quando ? <span> · {quandoFoi(t.quando)}</span> : null}
                  </p>
                  <p className={t.pergunta.mascarada ? "chat-texto sem-dado-celula" : "chat-texto"}>{t.pergunta.texto}</p>
                </div>
                {t.resposta ? (
                  <div className="chat-resposta">
                    <p className="pequeno">
                      <strong>{C.resposta}</strong>
                    </p>
                    <p className={t.resposta.mascarada ? "chat-texto sem-dado-celula" : "chat-texto"}>{t.resposta.texto}</p>
                  </div>
                ) : null}
                {/* "andando" com texto é o pedaço que a queda cortou: sem a marca, "foram 2" passaria por resposta inteira */}
                {t.resposta && (t.situacao === "parada" || t.situacao === "andando") ? <p className="linha-sem-dado">{C.interrompida}</p> : null}
                {!t.resposta && t.situacao === "parada" ? <p className="linha-sem-dado">{C.sem_resposta}</p> : null}
              </article>
            ))}
            {andamento !== null ? <p className="chat-andamento">{andamento}</p> : null}
            {aviso ? (
              <div className="aviso-cockpit chat-aviso" role="alert">
                <p>{aviso.texto}</p>
                {aviso.atualizar && conversa.id !== null ? (
                  <button
                    type="button"
                    className="chat-botao"
                    onClick={() => {
                      fio.current?.focus(); // o botão some quando a resposta chega
                      void ler(conversa.id!, true);
                    }}
                  >
                    {C.atualizar}
                  </button>
                ) : null}
              </div>
            ) : null}
          </div>

          {conversa.minha ? (
            <form className="chat-campo" onSubmit={(e) => void enviar(e)}>
              {limite ? (
                <p className="aviso-cockpit" role="alert" tabIndex={-1} ref={avisoDoLimite}>
                  {limite.texto}
                </p>
              ) : null}
              <label htmlFor={idCampo}>{C.campo}</label>
              <textarea
                id={idCampo}
                ref={campo}
                rows={3}
                value={rascunho}
                disabled={limite !== null}
                autoComplete="off"
                aria-describedby={idDica}
                aria-invalid={caracteres > TETO_PERGUNTA}
                onChange={(e) => setRascunho(e.target.value)}
                onKeyDown={teclaNoCampo}
              />
              <div className="chat-envio">
                <p id={idDica} className={caracteres > TETO_PERGUNTA ? "pequeno chat-passou" : "pequeno"}>
                  {caracteres > TETO_PERGUNTA
                    ? preencher(C.passou, { n: numero(caracteres), teto: numero(TETO_PERGUNTA) })
                    : C.dica}
                </p>
                <button type="submit" className="botao" disabled={!podeEnviar}>
                  {C.enviar}
                </button>
              </div>
            </form>
          ) : (
            <div className="chat-campo">
              <p>{preencher(C.so_o_dono, { quem: conversa.autor ?? C.alguem })}</p>
              <button type="button" className="botao" onClick={novaConversa}>
                {C.nova}
              </button>
            </div>
          )}
        </>
      )}
    </section>
  );
}

function Estado({ carga, C, lendo, erro }: { carga: Carga; C: Textos["chat"]; lendo: string; erro: string }) {
  return (
    <p className="sem-dado" role={carga === "lendo" ? undefined : "alert"}>
      {carga === "lendo" ? lendo : carga === "nao_liberado" ? C.nao_liberado : carga === "formato_invalido" ? C.formato_invalido : erro}
    </p>
  );
}

function Lista({ chat, T, aoAbrir }: { chat: FonteDoChat; T: Textos; aoAbrir: (c: Conversa, minha: boolean) => void }) {
  const C = T.chat;
  const [conversas, setConversas] = useState<Conversa[]>([]);
  const [eu, setEu] = useState<string | null>(null);
  const [carga, setCarga] = useState<Carga>("lendo");
  const [temMais, setTemMais] = useState(false);
  const titulo = useRef<HTMLHeadingElement>(null);
  const vivo = useRef(true);

  const ler = useCallback(
    async (antesDe: number | null) => {
      setCarga("lendo");
      try {
        const [bruto, conta] = await Promise.all([chat.listarConversas(antesDe), chat.minhaConta()]);
        const lote = lerConversas(bruto);
        if (!vivo.current) return;
        setEu(conta);
        setConversas((antes) => (antesDe === null ? lote : [...antes, ...lote]));
        setTemMais(lote.length === CONVERSAS_POR_VEZ);
        setCarga("pronta");
      } catch (e) {
        if (vivo.current) setCarga(cargaDoErro(e));
      }
    },
    [chat],
  );

  useEffect(() => {
    vivo.current = true;
    titulo.current?.focus();
    void ler(null);
    return () => {
      vivo.current = false;
    };
  }, [ler]);

  return (
    <div className="chat-fio">
      <h3 tabIndex={-1} ref={titulo}>
        {C.conversas}
      </h3>
      <p className="pequeno">{C.conversas_explica}</p>
      <ul className="chat-lista">
        {conversas.map((c) => {
          const minha = eu !== null && c.criada_por === eu;
          return (
            <li key={c.id}>
              <button type="button" onClick={() => aoAbrir(c, minha)}>
                <span className="chat-titulo">{c.titulo}</span>
                <span className="pequeno">
                  {minha ? C.voce : (c.autor ?? C.alguem)} · {quandoFoi(c.criada_em)}
                </span>
              </button>
            </li>
          );
        })}
      </ul>
      {carga !== "pronta" ? <Estado carga={carga} C={C} lendo={C.lendo_conversas} erro={C.erro_conversas} /> : null}
      {carga === "pronta" && !conversas.length ? <p className="sem-dado">{C.nenhuma_conversa}</p> : null}
      {(carga === "pronta" && temMais) || carga === "erro" ? (
        <button type="button" className="chat-botao" onClick={() => void ler(conversas[conversas.length - 1]?.id ?? null)}>
          {carga === "erro" ? C.tentar_de_novo : C.mais_antigas}
        </button>
      ) : null}
    </div>
  );
}
