import { useLayoutEffect, useRef, useState, type PointerEvent as PointerEventReact } from "react";
import { contagem, ddmm, ddmmaaaa, doDicionario, pct, preencher } from "./numeros";
import { escalaBonita } from "./Secao1";
import { Abas, Bloco, Detalhe, maiuscula, nomeDaIa, Rolagem, Tabela, type Contexto } from "./comum";
import { METRICAS, type Metrica } from "./tipos";
import type { Evento } from "./tipos_secoes";

// Seção 2, "Está melhorando?" (painel_pagina.html, evolucaoSecao e grafico): um gráfico por IA com o valor de cada
// dia, a média móvel e a faixa dela, os eventos (troca de modelo, de configuração) e o período escolhido em cinza.

interface Dica {
  texto: string;
  x: number;
  y: number;
}

export function Secao2Evolucao({ ctx }: { ctx: Contexto }) {
  const { L, P, recorte } = ctx;
  const EV = P.evolucao;
  const DEF = P.presenca.metricas;
  const disponiveis = METRICAS.filter((m) => L.metricas_evolucao.includes(m));
  const [escolhida, setEscolhida] = useState<Metrica>("mencionada");
  const metrica: Metrica = disponiveis.includes(escolhida) ? escolhida : "mencionada";
  const [dica, setDica] = useState<Dica | null>(null);
  const motores = ctx.ias;
  const porFiltro = L.evolucao[recorte.filtro] ?? {};

  let max = 0;
  for (const m of motores) {
    const dm = porFiltro[m];
    if (!dm || ctx.semMedida(m, metrica)) continue;
    for (const p of dm.pontos) {
      const v = p[metrica] as number[] | undefined;
      if (p.n && v && v[1] !== null && v[1] !== undefined) max = Math.max(max, v[1]);
    }
    for (const v of dm.medias[metrica] ?? []) if (v) max = Math.max(max, v[2]);
  }
  const teto = escalaBonita(max);
  const temEvento = L.eventos.gerais.length > 0 || motores.some((m) => (L.eventos.por_motor[m] ?? []).length > 0);
  const dias = L.dias;

  return (
    <Bloco ctx={ctx} id="evolucao" comoLer={EV.como_ler}>
      <Abas
        rotulo={EV.aba_rotulo}
        opcoes={disponiveis.map((m) => [m, DEF[m].nome] as [Metrica, string])}
        atual={metrica}
        aoEscolher={setEscolhida}
      />
      <p className="definicao">{DEF[metrica].definicao + EV.definicao_extra}</p>
      <div className="graficos">
        {motores.map((m) => (
          <Grafico key={m} ctx={ctx} motor={m} metrica={metrica} teto={teto} aoDica={setDica} />
        ))}
      </div>
      <div className="legenda-grafico">
        <span className="l-ponto">{EV.legenda.ponto}</span>
        <span className="l-linha">{EV.legenda.linha}</span>
        <span className="l-faixa">{EV.legenda.faixa}</span>
        {temEvento ? <span className="l-evento">{EV.legenda.evento}</span> : null}
        {recorte.janela !== "tudo" ? <span className="l-periodo">{EV.legenda.periodo}</span> : null}
        <span className="l-vazio">{EV.legenda.vazio}</span>
      </div>
      <Detalhe rotulo={EV.tabela.titulo}>
        <Rolagem rotulo={P.comum.tabela}>
          <Tabela cabecas={[EV.tabela.dia, ...motores.map((m) => [nomeDaIa(L, m), "d"] as [string, string])]}>
            {dias
              .map((dia, i) => (
                <tr key={dia}>
                  <td>{ddmmaaaa(dia)}</td>
                  {motores.map((m) => {
                    if (ctx.semMedida(m, metrica)) {
                      return (
                        <td key={m} className="d">
                          {EV.tabela.sem_medida}
                        </td>
                      );
                    }
                    const dm = porFiltro[m];
                    const p = dm?.pontos[i];
                    const v = p?.[metrica] as Array<number | null> | undefined;
                    const mm = dm?.medias[metrica]?.[i];
                    return (
                      <td key={m} className="d num">
                        {p && p.n && v
                          ? preencher(EV.tabela.valor, { est: pct(v[1]), x: String(v[0]), n: String(p.n) })
                          : EV.tabela.sem_resposta}
                        <span className="pequeno">{mm ? preencher(EV.tabela.media, { est: pct(mm[0]) }) : EV.tabela.sem_media}</span>
                      </td>
                    );
                  })}
                </tr>
              ))
              .reverse()}
          </Tabela>
        </Rolagem>
      </Detalhe>
      <DicaFlutuante dica={dica} />
    </Bloco>
  );
}

// Dica que segue o ponteiro (ou o foco do teclado) e não sai da janela.
function DicaFlutuante({ dica }: { dica: Dica | null }) {
  const ref = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const no = ref.current;
    if (!no || !dica) return;
    let x = dica.x + 14;
    let y = dica.y + 14;
    const w = no.offsetWidth;
    const h = no.offsetHeight;
    if (x + w > window.innerWidth - 8) x = Math.max(8, x - w - 28);
    if (y + h > window.innerHeight - 8) y = Math.max(8, y - h - 28);
    no.style.left = x + "px";
    no.style.top = y + "px";
  }, [dica]);
  return (
    <div ref={ref} className="dica" role="status" aria-live="polite" style={{ display: dica ? "block" : "none" }}>
      {dica?.texto ?? ""}
    </div>
  );
}

const LARGURA = 360;
const ALTURA = 170;
const ESQ = 36;
const DIR = 46;
const CIMA = 24;
const BAIXO = 24;

function Grafico({
  ctx,
  motor,
  metrica,
  teto,
  aoDica,
}: {
  ctx: Contexto;
  motor: string;
  metrica: Metrica;
  teto: number;
  aoDica: (d: Dica | null) => void;
}) {
  const { L, P, recorte } = ctx;
  const EV = P.evolucao;
  const DEF = P.presenca.metricas;
  const nome = nomeDaIa(L, motor);
  const svgRef = useRef<SVGSVGElement>(null);
  const [mira, setMira] = useState<number | null>(null);
  const foco = useRef<number | null>(null);
  const dm = L.evolucao[recorte.filtro]?.[motor];

  if (ctx.semMedida(motor, metrica)) {
    return (
      <figure>
        <figcaption>
          <strong>{nome}</strong>
        </figcaption>
        <p className="sem-medida">{EV.sem_medida[motor]}</p>
      </figure>
    );
  }
  if (!dm) return null;

  const dias = L.dias;
  const n = dias.length;
  const medias = dm.medias[metrica] ?? [];
  const passo = n > 1 ? (LARGURA - ESQ - DIR) / (n - 1) : 0;
  const x = (i: number) => ESQ + (n === 1 ? (LARGURA - ESQ - DIR) / 2 : i * passo);
  const y = (v: number) => CIMA + (1 - Math.max(0, Math.min(v, teto)) / teto) * (ALTURA - CIMA - BAIXO);
  const valor = (i: number) => dm.pontos[i]?.[metrica] as Array<number | null> | undefined;

  // O período escolhido no alto, em cinza atrás da série inteira.
  const jd = ctx.diasDaJanela;
  let periodo: { x: number; w: number } | null = null;
  if (recorte.janela !== "tudo" && jd.length) {
    const i0 = dias.indexOf(jd[0]!);
    const i1 = dias.indexOf(jd[jd.length - 1]!);
    if (i0 >= 0 && i1 >= 0) periodo = { x: x(i0) - passo / 2 - 3, w: Math.max(6, x(i1) - x(i0) + passo + 6) };
  }

  // Faixa da média, por trechos contínuos: a média recomeça na troca de modelo.
  const faixas: string[] = [];
  let trecho: Array<[number, number[]]> = [];
  const fechar = () => {
    if (trecho.length > 1) {
      const ida = trecho.map(([i, v]) => x(i).toFixed(1) + "," + y(v[2]!).toFixed(1));
      const volta = [...trecho].reverse().map(([i, v]) => x(i).toFixed(1) + "," + y(v[1]!).toFixed(1));
      faixas.push([...ida, ...volta].join(" "));
    }
    trecho = [];
  };
  medias.forEach((v, i) => {
    if (v) trecho.push([i, v]);
    else fechar();
  });
  fechar();

  const eventos: Evento[] = [...(L.eventos.por_motor[motor] ?? []), ...L.eventos.gerais];
  const porDia = new Map<string, Evento[]>();
  for (const ev of eventos) if (dias.includes(ev.dia)) porDia.set(ev.dia, [...(porDia.get(ev.dia) ?? []), ev]);

  let caminho = "";
  let aberto = false;
  let ultimo: number | null = null;
  medias.forEach((v, i) => {
    if (!v) {
      aberto = false;
      return;
    }
    caminho += (aberto ? "L" : "M") + x(i).toFixed(1) + "," + y(v[0]).toFixed(1);
    aberto = true;
    ultimo = i;
  });
  const fim = ultimo as number | null;
  const mediaFim = fim !== null ? medias[fim] : null;

  const textoDia = (i: number): string => {
    // Dia sem ponto (pontos mais curto que dias) mostra a dica sem valor, em vez de lançar dentro do handler, onde o
    // limite de erro da seção não alcança.
    const p = dm.pontos[i];
    const v = valor(i);
    const mm = medias[i];
    const linhas = [
      preencher(EV.dica.dia, { dia: ddmmaaaa(dias[i]!), nome }),
      p?.n && v
        ? preencher(EV.dica.valor, {
            metrica: DEF[metrica].nome,
            est: pct(v[1]),
            x: String(v[0]),
            n: String(p.n),
            baixo: pct(v[2]),
            alto: pct(v[3]),
          })
        : preencher(EV.dica.sem_valor, { metrica: DEF[metrica].nome }),
      mm
        ? preencher(EV.dica.media, { est: pct(mm[0]), x: String(mm[3]), n: String(mm[4]), baixo: pct(mm[1]), alto: pct(mm[2]) })
        : EV.dica.sem_media,
    ];
    if (p?.recusadas) linhas.push(preencher(EV.dica.recusas, { recusas: contagem(p.recusadas, P.unidades.recusa) }));
    for (const ev of eventos) if (ev.dia === dias[i]) linhas.push(maiuscula(ev.texto));
    return linhas.join("\n");
  };
  const indice = (ev: PointerEventReact<SVGRectElement>) => {
    const r = svgRef.current!.getBoundingClientRect();
    const px = ((ev.clientX - r.left) * LARGURA) / (r.width || LARGURA);
    return n === 1 ? 0 : Math.max(0, Math.min(n - 1, Math.round((px - ESQ) / passo)));
  };
  const mostrar = (i: number, cx: number, cy: number) => {
    foco.current = i;
    setMira(i);
    aoDica({ texto: textoDia(i), x: cx, y: cy });
  };
  const esconder = () => {
    setMira(null);
    aoDica(null);
  };

  const item = L.visao_geral[recorte.janela]?.[recorte.filtro]?.[motor];
  const c = item?.comparacao?.[metrica];
  const agora = item?.metricas[metrica];
  const legenda =
    c && !("insuficiente" in c) && c.anterior && agora
      ? preencher(EV.legenda_mudanca, { antes: pct(c.anterior.taxa), agora: pct(agora.est) })
      : mediaFim
        ? preencher(EV.legenda_media, { est: pct(mediaFim[0]) })
        : "";
  const trocas = (L.eventos.por_motor[motor] ?? []).length > 0;

  return (
    <figure data-ia={motor}>
      <figcaption>
        <strong>{nome}</strong>
        <span>{legenda}</span>
      </figcaption>
      <svg
        ref={svgRef}
        viewBox={`0 0 ${LARGURA} ${ALTURA}`}
        role="img"
        aria-label={preencher(EV.grafico_aria, { nome, metrica: DEF[metrica].nome })}
      >
        {periodo ? (
          <rect x={periodo.x} y={CIMA} width={periodo.w} height={ALTURA - CIMA - BAIXO} style={{ fill: "var(--fundo-cinza)", fillOpacity: 0.55 }} />
        ) : null}
        {[0, teto / 2, teto].map((v, k) => (
          <g key={k}>
            <line
              x1={ESQ}
              x2={LARGURA - DIR}
              y1={y(v)}
              y2={y(v)}
              style={{ stroke: v ? "var(--fundo-cinza)" : "var(--cinza-claro)", strokeWidth: 1 }}
            />
            <text x={ESQ - 6} y={y(v) + 4} textAnchor="end" style={{ fontSize: 12, fill: "var(--cinza-legenda)" }}>
              {pct(v)}
            </text>
          </g>
        ))}
        {faixas.map((pontos, k) => (
          <polygon key={k} points={pontos} style={{ fill: "var(--painel-faixa-incerteza)" }} />
        ))}
        {[...porDia.entries()].map(([dia, evs]) => {
          const xe = x(dias.indexOf(dia)) - passo / 2;
          const nomes: string[] = [];
          for (const ev of evs) {
            const r = doDicionario(P.evolucao.eventos, ev.tipo) || ev.tipo;
            if (!nomes.includes(r)) nomes.push(r);
          }
          const direita = xe > LARGURA - 120;
          return (
            <g key={dia}>
              <line x1={xe} x2={xe} y1={CIMA - 4} y2={ALTURA - BAIXO} style={{ stroke: "var(--grafite)", strokeWidth: 1, strokeDasharray: "3 3" }} />
              <text x={xe + (direita ? -5 : 5)} y={CIMA - 8} textAnchor={direita ? "end" : "start"} style={{ fontSize: 11, fill: "var(--grafite)" }}>
                {nomes.join(", ")}
              </text>
            </g>
          );
        })}
        {dm.pontos.map((p, i) => {
          const v = valor(i);
          if (!p.n || !v || v[1] === null || v[1] === undefined) {
            return (
              <text key={i} x={x(i)} y={y(0) - 3} textAnchor="middle" style={{ fontSize: 10, fill: "var(--grafite)" }}>
                ×
              </text>
            );
          }
          return <circle key={i} cx={x(i)} cy={y(v[1])} r={2.4} style={{ fill: "var(--cinza-claro)" }} />;
        })}
        {caminho ? (
          <path d={caminho} style={{ fill: "none", stroke: "var(--roxo-motim)", strokeWidth: 2.5, strokeLinejoin: "round", strokeLinecap: "round" }} />
        ) : null}
        {fim !== null && mediaFim ? (
          <>
            <circle cx={x(fim)} cy={y(mediaFim[0])} r={4} style={{ fill: "var(--roxo-motim)" }} />
            <text x={x(fim) + 8} y={y(mediaFim[0]) + 4} style={{ fontSize: 13, fontWeight: 900, fill: "var(--tinta)" }}>
              {pct(mediaFim[0])}
            </text>
          </>
        ) : null}
        {(n === 1 ? [0] : [0, n - 1]).map((i, k) => (
          <text
            key={k}
            x={x(i)}
            y={ALTURA - 6}
            textAnchor={n === 1 ? "middle" : k ? "end" : "start"}
            style={{ fontSize: 12, fill: "var(--cinza-legenda)" }}
          >
            {ddmm(dias[i]!)}
          </text>
        ))}
        <line
          x1={mira !== null ? x(mira) : 0}
          x2={mira !== null ? x(mira) : 0}
          y1={CIMA}
          y2={ALTURA - BAIXO}
          visibility={mira !== null ? "visible" : "hidden"}
          style={{ stroke: "var(--grafite)", strokeWidth: 1 }}
        />
        <rect
          x={ESQ - 4}
          y={CIMA}
          width={LARGURA - ESQ - DIR + 8}
          height={ALTURA - CIMA - BAIXO}
          tabIndex={0}
          style={{ fill: "transparent" }}
          aria-label={EV.setas}
          onPointerMove={(ev) => mostrar(indice(ev), ev.clientX, ev.clientY)}
          onPointerLeave={esconder}
          onFocus={() => setMira(foco.current ?? n - 1)}
          onBlur={esconder}
          onKeyDown={(ev) => {
            const atual = foco.current ?? n - 1;
            let i: number;
            if (ev.key === "ArrowLeft") i = Math.max(0, atual - 1);
            else if (ev.key === "ArrowRight") i = Math.min(n - 1, atual + 1);
            else return;
            ev.preventDefault();
            const r = svgRef.current!.getBoundingClientRect();
            mostrar(i, r.left + (x(i) * (r.width || LARGURA)) / LARGURA, r.top + 10);
          }}
        />
      </svg>
      {dm.falta_media ? (
        <p className="falta">
          {(dm.falta_media === 1 ? EV.falta.um : preencher(EV.falta.varios, { n: String(dm.falta_media) })) +
            (trocas ? EV.falta.fim_troca : EV.falta.fim)}
        </p>
      ) : null}
    </figure>
  );
}
