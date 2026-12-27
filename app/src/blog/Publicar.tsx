import { useEffect, useState } from "react";
import { checarTexto, codigoDaRegra, itensParaGravar, REGRAS, type Contexto } from "./checar";
import type { Campos, Pedido } from "./fonteBlog";
import { Entrada, Falha, nomesDe, preencher } from "./pecas";
import { useAcao, type Tela } from "./tela";
import T from "./textos.json";
import { diaEHora, hora, imagemIncompleta, mudouOPost } from "./uteis";

const P = T.publicar;
const MINUTO = 60_000;
const DEMORA = 5 * MINUTO; // na fila há mais que isto, a chamada ao robô pode ter se perdido
const PARADO = 30 * MINUTO; // o mesmo prazo em que o banco deixa cancelar uma publicação em andamento
const passou = (desde: string | null, prazo: number) => desde !== null && Date.now() - Date.parse(desde) > prazo;
/** O pedido ainda vai mudar sozinho: a tela acompanha até a página aparecer ou o robô dizer por que não apareceu. */
export const emAndamento = (p: Pedido | null) => p?.situacao === "na_fila" || p?.situacao === "publicando" || (p?.situacao === "no_ar" && p.confirmado_em === null);
export interface Falta { frase: string; ir: "checagem" | "links" | "detalhes" | "imagens" | "ficha" | "base" | null }

/** Tudo o que o banco e o site vão exigir, dito antes de a pessoa tentar. */
export function oQueFalta(t: Pick<Tela, "aberto" | "campos" | "itens" | "modo" | "noAr" | "links">): Falta[] {
  const { aberto, campos, itens, modo, noAr, links } = t;
  const { texto, ficha } = aberto;
  const E = T.erros;
  if (!itens) return [{ frase: T.checagem.sem_indice, ir: "checagem" }];
  if (texto.conferir_com_o_site) return [{ frase: E.MB073, ir: null }];
  // Sem mudança aqui ainda há o que publicar quando um link aceito espera para entrar no texto de origem.
  const levaLink = links.some((l) => l.sentido === "entra" && l.vai_na_publicacao);
  if (noAr && !levaLink && !mudouOPost(noAr, campos)) return [{ frase: P.igual, ir: null }];
  const onde: Record<string, Falta["ir"]> = { endereco: "detalhes", autor: "detalhes", entrada: "links", imagem: "imagens" };
  const faltas: Falta[] = itens.filter((i) => i.nivel === "barra").map((i) => ({ frase: i.mensagem, ir: onde[i.regra] ?? "checagem" }));
  if (aberto.base_desatualizada) faltas.push({ frase: E.MB013, ir: "base" });
  if (modo === "texto") {
    if (!ficha) faltas.push({ frase: P.ficha_nova, ir: "ficha" });
    else if (!ficha.completa) faltas.push({ frase: preencher(T.ficha.falta, { itens: ficha.falta.map((f) => (T.ficha.faltas as Record<string, string>)[f] ?? f).join(", ") }), ir: "ficha" });
  }
  if (texto.situacao === "rascunho" && ficha?.tipo_texto !== "noticia_da_casa" && !levaLink && !faltas.some((f) => f.ir === "links")) faltas.push({ frase: E.MB009, ir: "links" });
  // A regra do site dispensa o OK quando quem assina já assinava no ar; o banco pede o registro em toda publicação.
  if (campos.autor && !aberto.autorizacoes.some((a) => a.autor === campos.autor) && !itens.some((i) => i.nivel === "barra" && i.regra === "autor")) faltas.push({ frase: E.MB010, ir: "detalhes" });
  // O banco olha todas as imagens guardadas, e não só as que estão em uso; a capa que muda precisa da descrição e do registro.
  const capaSemRegistro = campos.imagem !== null && campos.imagem !== (noAr?.imagem ?? null) && (!campos.imagem_descricao || !aberto.imagens.some((i) => i.caminho === campos.imagem));
  if ((capaSemRegistro || aberto.imagens.some(imagemIncompleta)) && !faltas.some((f) => f.ir === "imagens")) faltas.push({ frase: E.MB015, ir: "imagens" });
  return faltas;
}

/** O texto está igual ao do ar: não há o que publicar, e também não há o que resolver. */
export const nadaNovo = (faltas: Falta[]) => faltas.length === 1 && faltas[0]!.frase === P.igual;

export function Publicar({ tela, contexto, lerCampos, faltas, ir, salvar }: {
  tela: Tela; contexto: Contexto | null; lerCampos: () => Campos; faltas: Falta[]; ir: (f: Falta["ir"]) => void; salvar: () => Promise<{ versao: number; revisao: number } | null>;
}) {
  const { aberto, itens, modo, fonte, textos, links } = tela;
  const { pedido, texto } = aberto;
  const [marcados, setMarcados] = useState<string[]>([]);
  const [nome, setNome] = useState("");
  const [mudou, setMudou] = useState("");
  const { ocupado, erro, setErro, rodar } = useAcao();
  const [chamadoEm, setChamadoEm] = useState<string | null>(null);
  const chamado = chamadoEm !== null && !passou(chamadoEm, PARADO);
  const [, setRelogio] = useState(0); // o prazo passa com a tela parada
  useEffect(() => {
    const r = setInterval(() => setRelogio((n) => n + 1), MINUTO);
    return () => clearInterval(r);
  }, []);
  // A situação é lida de novo mesmo se a chamada falhar: outra pessoa pode ter chamado o robô antes.
  const chamar = () =>
    rodar(async () => {
      setChamadoEm(null);
      try {
        await fonte.chamarRobo();
        setChamadoEm(new Date().toISOString());
      } finally {
        await tela.recarregar();
      }
    });
  const botaoDoRobo = (rotulo: string) => <button type="button" className="botao secundario" disabled={ocupado} onClick={() => void chamar()}>{rotulo}</button>;
  const pedeMudou = texto.situacao === "no_ar" && modo === "texto";
  const leitura = (itens ?? []).filter((i) => i.nivel === "leitura");
  // A marca vale para o que a pessoa leu: se a frase muda, ela lê de novo.
  const chave = (i: { regra: string; mensagem: string }) => `${i.regra}|${i.mensagem}`;
  const lido = leitura.every((i) => marcados.includes(chave(i)));

  // Gravado no site, sem confirmação e sem aviso: a execução foi cortada antes de conferir a página.
  const semConferir = pedido?.situacao === "no_ar" && !pedido.aviso && passou(pedido.concluido_em, PARADO);

  if (pedido?.situacao === "na_fila" || pedido?.situacao === "publicando") {
    const naFila = pedido.situacao === "na_fila";
    const parado = !naFila && passou(pedido.iniciado_em, PARADO);
    return (
      <section className="blog-publicar" id="blog-publicar" tabIndex={-1} aria-label={P.titulo}>
        <h2>{P.titulo}</h2>
        <p role="status">
          {naFila ? preencher(P.na_fila, { hora: hora(pedido.pedido_em), quem: nomesDe([pedido.pedido_por]) }) : parado ? preencher(P.parado, { hora: hora(pedido.iniciado_em!) }) : P.em_andamento}
        </p>
        {naFila ? <p className="ajuda">{P.na_fila_espera}</p> : null}
        {erro ? <Falha frase={erro} /> : null}
        <span className="blog-acoes">
          {parado || (naFila && (erro || passou(pedido.pedido_em, DEMORA))) ? botaoDoRobo(P.chamar) : null}
          {naFila || parado ? (
            <button type="button" className="botao secundario" disabled={ocupado} onClick={() => void rodar(async () => (await fonte.cancelarPedido(pedido.id), tela.recarregar()))}>
              {P.cancelar}
            </button>
          ) : null}
        </span>
      </section>
    );
  }
  if (texto.conferir_com_o_site)
    return (
      <section className="blog-publicar" id="blog-publicar" tabIndex={-1} aria-label={P.titulo}>
        <h2>{P.titulo}</h2>
        <p>{P.conferir}</p>
        {chamado ? <p className="ajuda" role="status">{P.chamado}</p> : null}
        {erro ? <Falha frase={erro} /> : null}
        {botaoDoRobo(P.conferir_chamar)}
      </section>
    );

  async function publicar() {
    if (!contexto) return; // sem o índice do site há sempre uma falta na lista, e o formulário nem aparece
    // O banco pede a assinatura de quem publica mesmo quando não há item de leitura.
    if (!lido || nome.trim().length < 2) return setErro(P.falta_marcar);
    if (pedeMudou && !mudou.trim()) return setErro(T.erros.MB011);
    await rodar(async () => {
      const salva = await salvar();
      if (!salva) return setErro(T.escrever.nao_salvou);
      // A checagem que vai ao banco é a do texto como ficou salvo, e não a da tela de um instante antes.
      const agora = checarTexto(lerCampos(), modo, contexto);
      if (agora.some((i) => i.nivel === "barra")) return setErro(T.erros.MB006);
      if (agora.some((i) => i.nivel === "leitura" && !marcados.includes(chave(i)))) return setErro(P.falta_marcar);
      const gravar = itensParaGravar(agora);
      const checagem = await fonte.registrarChecagem(salva.versao, salva.revisao, modo, REGRAS, gravar);
      const codigos = [...new Set(gravar.filter((i) => i.tipo === "leitura").map((i) => i.codigo))];
      await fonte.assinarLeitura(checagem, codigos, nome.trim());
      await fonte.pedirPublicacao(texto.id, salva.versao, modo, mudou.trim() || null);
      // O pedido já está no banco. Se o robô não responder, a tela mostra o pedido na fila e o erro, com o botão de chamar de novo.
      try {
        await fonte.chamarRobo();
      } finally {
        await tela.recarregar();
      }
    });
  }
  const juntos = links.filter((l) => l.sentido === "entra" && l.vai_na_publicacao).map((l) => textos.find((t) => t.id === l.de_texto)?.titulo ?? l.de_endereco ?? "");
  return (
    <section className="blog-publicar" id="blog-publicar" tabIndex={-1} aria-label={P.titulo}>
      <h2>{P.titulo}</h2>
      {pedido?.situacao === "no_ar" && pedido.confirmado_em ? <p className="ajuda">{preencher(P.no_ar, { hora: diaEHora(pedido.confirmado_em) })}</p> : null}
      {pedido?.situacao === "no_ar" && pedido.confirmado_em === null ? (
        <div className="blog-nota">
          <p role="status">{pedido.aviso ?? (semConferir ? P.conferencia_parada : P.conferindo)}</p>
          {chamado ? <p className="ajuda" role="status">{P.chamado}</p> : null}
          {erro && faltas.length ? <Falha frase={erro} /> : null}
          {pedido.aviso || semConferir ? botaoDoRobo(P.chamar) : null}
        </div>
      ) : null}
      {pedido?.situacao === "falhou" ? <p className="blog-nota">{preencher(P.falhou, { motivo: pedido.motivo_falha ?? "" })}</p> : null}
      {nadaNovo(faltas) ? (
        <p>{P.igual}</p>
      ) : faltas.length ? (
        <>
          <p>{P.falta}</p>
          <ul>
            {faltas.slice(0, 8).map((f, n) => (
              <li key={n}>{f.ir ? <button type="button" className="blog-discreto" onClick={() => ir(f.ir)}>{f.frase}</button> : f.frase}</li>
            ))}
          </ul>
          {faltas.length > 8 ? <button type="button" className="botao secundario" onClick={() => ir("checagem")}>{P.tudo}</button> : null}
        </>
      ) : (
        <form className="blog-campos uma" onSubmit={(e) => (e.preventDefault(), void publicar())}>
          {pedeMudou ? <Entrada rotulo={P.mudou} valor={mudou} mudar={setMudou} linhas={2} max={2000} ajuda={P.mudou_ajuda} /> : null}
          {leitura.length ? (
            <fieldset className="blog-leitura">
              <legend>{P.ler}</legend>
              {leitura.map((i) => {
                const k = chave(i);
                return (
                  <label key={k} data-codigo={codigoDaRegra(i.regra)}>
                    <input type="checkbox" checked={marcados.includes(k)} onChange={(e) => setMarcados((m) => (e.target.checked ? [...m, k] : m.filter((x) => x !== k)))} />
                    <span>{i.mensagem}</span>
                  </label>
                );
              })}
            </fieldset>
          ) : null}
          <Entrada rotulo={P.nome} valor={nome} mudar={setNome} max={120} />
          {juntos.length ? <p className="ajuda">{preencher(P.links, { textos: juntos.join("; ") })}</p> : null}
          {erro ? <Falha frase={erro} /> : null}
          <button type="submit" className="botao" disabled={ocupado}>{ocupado ? P.publicando : P.assinar}</button>
        </form>
      )}
    </section>
  );
}
