import { useEffect, type ReactNode } from "react";
import { Logo } from "../Logo";
import { ddmm, num, pct, preencher, sinalizado } from "./numeros";
import { escalaBonita } from "./Secao1";
import type {
  IntervaloRelatorio,
  MateriaDoRelatorio,
  PontoDoRelatorio,
  Relatorio,
  Rotulos,
  SecaoDoRelatorio,
  Sinal,
  UsoDeMateria,
} from "./tipos_relatorio";

// A tela do relatório para o cliente (MOT-429): uma folha A4 por seção, impressa pelo navegador em PDF. Lê SÓ o bloco
// `relatorio` do painel, montado no Python por lista do que pode sair (painel_relatorio.py). Todo texto do conteúdo
// vem dele, pronto; aqui só se formata número e desenha. Texto do banco entra como texto do React, nunca como HTML.

export function TelaDoRelatorio({ relatorio, aoVoltar }: { relatorio: Relatorio; aoVoltar: () => void }) {
  const T = relatorio.textos;
  // O nome do arquivo que o navegador sugere ao salvar o PDF é o título da página.
  useEffect(() => {
    const antes = document.title;
    document.title = `${T.titulo} · ${T.marca} · ${relatorio.dias.at(-1) ?? ""}`;
    return () => {
      document.title = antes;
    };
  }, [T.titulo, T.marca, relatorio.dias]);
  return (
    <>
      <div className="barra-relatorio">
        <button type="button" className="botao secundario" onClick={aoVoltar}>
          Voltar ao painel
        </button>
        <button type="button" className="botao" onClick={() => window.print()}>
          Salvar em PDF
        </button>
        <p className="dado">Na janela de impressão, escolha "Salvar como PDF", papel A4.</p>
      </div>
      <Folhas relatorio={relatorio} />
    </>
  );
}

export function Folhas({ relatorio: R }: { relatorio: Relatorio }) {
  const T = R.textos;
  const S = T.secoes;
  return (
    <article className="relatorio" aria-label={`${T.titulo}, ${T.marca}`}>
      <section className="folha capa">
        <Logo altura={32} />
        <h1 className="relatorio-capa">{T.titulo}</h1>
        <p className="relatorio-subtitulo-capa">{T.marca}</p>
        <p className="relatorio-data-capa">{T.periodo}</p>
        <p className="relatorio-data-capa">{T.rodada}</p>
        <div className="capa-texto">
          <p className="relatorio-corpo">{T.metodo}</p>
          <p className="relatorio-corpo">{T.recorte}</p>
          <p className="relatorio-corpo">{T.por_que_o_recorte}</p>
        </div>
        <Rodape texto={T.rodape} />
      </section>

      <SecaoDaFolha secao={S.presenca} rotulos={T.rotulos} rodape={T.rodape} destaque={pct(R.presenca.soma?.metricas.mencionada?.est)}>
        <TabelaDePresenca relatorio={R} />
      </SecaoDaFolha>

      <SecaoDaFolha secao={S.evolucao} rotulos={T.rotulos} rodape={T.rodape}>
        <GraficosDeEvolucao relatorio={R} />
        <PorIa relatorio={R} secao={S.evolucao} />
      </SecaoDaFolha>

      <SecaoDaFolha secao={S.concorrentes} rotulos={T.rotulos} rodape={T.rodape}>
        <TabelaDeConcorrentes relatorio={R} />
      </SecaoDaFolha>

      <SecaoDaFolha secao={S.materias} rotulos={T.rotulos} rodape={T.rodape}>
        <TabelaDeMaterias relatorio={R} />
      </SecaoDaFolha>

      <SecaoDaFolha secao={S.confianca} rotulos={T.rotulos} rodape={T.rodape}>
        <Coleta relatorio={R} />
        <p className="relatorio-corpo">{T.incerteza}</p>
        <h3 className="relatorio-rotulo">{T.rotulos.limites}</h3>
        <ul className="relatorio-corpo lista-relatorio">
          {T.limites.map((l, i) => (
            <li key={i}>{l}</li>
          ))}
        </ul>
        <h3 className="relatorio-rotulo">{T.rotulos.glossario}</h3>
        <dl className="relatorio-tabela glossario-relatorio">
          {T.glossario.map((g) => (
            <div key={g.termo}>
              <dt>{g.termo}</dt>
              <dd>{g.definicao}</dd>
            </div>
          ))}
        </dl>
      </SecaoDaFolha>

    </article>
  );
}

// O rodapé vai em toda folha: o atendimento pode colar uma página solta no relatório de PR, e ela leva a assinatura.
function Rodape({ texto }: { texto: string }) {
  return <footer className="relatorio-legenda rodape-relatorio">{texto}</footer>;
}

function SecaoDaFolha({
  secao,
  rotulos,
  rodape,
  destaque,
  children,
}: {
  secao: SecaoDoRelatorio;
  rotulos: Rotulos;
  rodape: string;
  destaque?: string;
  children: ReactNode;
}) {
  return (
    <section className="folha">
      <h2 className="relatorio-titulo">{secao.titulo}</h2>
      {destaque ? <p className="relatorio-numero-destaque">{destaque}</p> : null}
      <p className="relatorio-subtitulo">{secao.resposta}</p>
      <ForcaDoSinal sinal={secao.sinal} rotulo={rotulos.sinal} />
      {secao.apoio ? <p className="relatorio-corpo">{secao.apoio}</p> : null}
      {children}
      <Rodape texto={rodape} />
    </section>
  );
}

function ForcaDoSinal({ sinal, rotulo }: { sinal: Sinal; rotulo: string }) {
  return (
    <p className="relatorio-legenda sinal-relatorio">
      <span className="relatorio-rotulo">{rotulo}</span>{" "}
      <span className="barras" aria-hidden="true">
        {[1, 2, 3].map((b) => (
          <span key={b} className={b <= sinal.barras ? "barra cheia" : "barra"} />
        ))}
      </span>{" "}
      {sinal.texto}
    </p>
  );
}

function faixa(r: Rotulos, iv: IntervaloRelatorio | undefined | null): string {
  return iv && iv.baixo !== null && iv.alto !== null ? preencher(r.moldes.faixa, { baixo: pct(iv.baixo), alto: pct(iv.alto) }) : "";
}

function linhas(R: Relatorio): string[] {
  return R.motores.length > 1 ? [...R.motores, "soma"] : [...R.motores];
}

function TabelaDePresenca({ relatorio: R }: { relatorio: Relatorio }) {
  const T = R.textos;
  const r = T.rotulos;
  return (
    <table className="relatorio-tabela tabela-relatorio">
      <thead>
        <tr>
          <th scope="col">{r.ia}</th>
          <th scope="col" className="numero">{r.presenca}</th>
          <th scope="col">{r.faixa}</th>
          <th scope="col">{r.mudanca}</th>
        </tr>
      </thead>
      <tbody>
        {linhas(R).map((m) => {
          const p = R.presenca[m];
          const iv = p?.metricas.mencionada;
          const c = p?.comparacao.mencionada;
          const valor = c && c.est !== null ? sinalizado(c.est, r.unidades.ponto) : "";
          const mudanca = c && valor && !c.significativa ? preencher(r.moldes.oscilacao, { mudanca: valor }) : valor;
          return (
            <tr key={m} className={m === "soma" ? "soma" : undefined}>
              <th scope="row">{T.ias[m]}</th>
              <td className="numero">{iv ? pct(iv.est) : r.sem_medida}</td>
              <td>{faixa(r, iv)}</td>
              <td>{mudanca}</td>
            </tr>
          );
        })}
      </tbody>
    </table>
  );
}

function PorIa({ relatorio: R, secao }: { relatorio: Relatorio; secao: SecaoDoRelatorio }) {
  if (!secao.por_ia) return null;
  return (
    <>
      <h3 className="relatorio-rotulo">{R.textos.rotulos.por_ia}</h3>
      <ul className="relatorio-corpo lista-relatorio">
        {R.motores.map((m) =>
          secao.por_ia?.[m] ? (
            <li key={m}>
              <strong>{R.textos.ias[m]}.</strong> {secao.por_ia[m].resposta}
            </li>
          ) : null,
        )}
      </ul>
    </>
  );
}

const LARGURA = 220;
const ALTURA = 110;
const ESQ = 34;
const DIR = 6;
const CIMA = 8;
const BAIXO = 18;

// Um gráfico pequeno por IA, todos na mesma escala, só com a presença no texto: o ponto de cada dia, em cinza, e a
// média de 5 dias, a linha roxa. O fundo cinza marca as 4 semanas do relatório; antes dele, as 4 anteriores, que são
// a base da comparação da frase; a linha tracejada, a troca de modelo. Sem interação: vai para o papel.
function GraficosDeEvolucao({ relatorio: R }: { relatorio: Relatorio }) {
  const series = R.motores.map((m) => ({ m, pontos: R.evolucao.ias[m] ?? [] })).filter((s) => s.pontos.length > 1);
  if (!series.length) return null;
  let max = 0;
  for (const s of series) {
    for (const p of s.pontos) {
      const v = p.mencionada;
      max = Math.max(max, v?.valor?.[1] ?? 0, v?.media?.[0] ?? 0);
    }
  }
  const topo = escalaBonita(max);
  return (
    <figure className="graficos-relatorio">
      <div className="pequenos-multiplos">
        {series.map((s) => (
          <GraficoDaIa
            key={s.m}
            nome={R.textos.ias[s.m] ?? s.m}
            valor={R.presenca[s.m]?.metricas.mencionada?.est ?? null}
            pontos={s.pontos}
            trocas={R.evolucao.trocas_de_modelo[s.m] ?? []}
            topo={topo}
            inicio={R.evolucao.inicio_do_periodo}
          />
        ))}
      </div>
      <figcaption className="relatorio-legenda">{R.textos.rotulos.grafico}</figcaption>
    </figure>
  );
}

// O número ao lado do nome é o das 4 semanas, o mesmo da tabela da seção 1, não o último ponto da média.
function GraficoDaIa({
  nome,
  valor,
  pontos,
  trocas,
  topo,
  inicio,
}: {
  nome: string;
  valor: number | null;
  pontos: PontoDoRelatorio[];
  trocas: string[];
  topo: number;
  inicio: string | null;
}) {
  const n = pontos.length;
  const x = (i: number) => ESQ + ((LARGURA - ESQ - DIR) * i) / Math.max(1, n - 1);
  const y = (v: number) => CIMA + (ALTURA - CIMA - BAIXO) * (1 - Math.min(1, v / topo));
  const iInicio = inicio ? pontos.findIndex((p) => p.dia >= inicio) : -1;
  let caminho = "";
  pontos.forEach((p, i) => {
    const media = p.mencionada?.media?.[0];
    if (media === undefined || media === null) return;
    caminho += (caminho ? " L" : "M") + x(i).toFixed(1) + " " + y(media).toFixed(1);
  });
  return (
    <div className="grafico-ia">
      <p className="relatorio-corpo-forte">
        {nome} <span className="relatorio-numero">{valor !== null ? pct(valor) : ""}</span>
      </p>
      <svg viewBox={`0 0 ${LARGURA} ${ALTURA}`} role="img" aria-label={nome}>
        {iInicio >= 0 ? (
          <rect
            x={x(iInicio)}
            y={CIMA}
            width={x(n - 1) - x(iInicio)}
            height={ALTURA - CIMA - BAIXO}
            style={{ fill: "var(--fundo-cinza)", fillOpacity: 0.6 }}
          />
        ) : null}
        {[0, topo].map((v) => (
          <g key={v}>
            <line x1={ESQ} x2={LARGURA - DIR} y1={y(v)} y2={y(v)} style={{ stroke: "var(--cinza-claro)", strokeWidth: 0.75 }} />
            <text x={ESQ - 4} y={y(v) + 3} textAnchor="end" className="eixo">
              {pct(v)}
            </text>
          </g>
        ))}
        {trocas.map((dia) => {
          const i = pontos.findIndex((p) => p.dia === dia);
          return i < 0 ? null : (
            <line
              key={dia}
              x1={x(i)}
              x2={x(i)}
              y1={CIMA}
              y2={ALTURA - BAIXO}
              style={{ stroke: "var(--grafite)", strokeWidth: 1, strokeDasharray: "3 3" }}
            />
          );
        })}
        {pontos.map((p, i) => {
          const v = p.mencionada?.valor?.[1];
          return v === undefined || v === null ? null : (
            <circle key={p.dia} cx={x(i)} cy={y(v)} r={1.6} style={{ fill: "var(--cinza-texto)" }} />
          );
        })}
        <path d={caminho} style={{ fill: "none", stroke: "var(--roxo-motim)", strokeWidth: 2, strokeLinejoin: "round", strokeLinecap: "round" }} />
        <text x={ESQ} y={ALTURA - 4} className="eixo">
          {ddmm(pontos[0]!.dia)}
        </text>
        <text x={LARGURA - DIR} y={ALTURA - 4} textAnchor="end" className="eixo">
          {ddmm(pontos[n - 1]!.dia)}
        </text>
      </svg>
    </div>
  );
}

function TabelaDeConcorrentes({ relatorio: R }: { relatorio: Relatorio }) {
  const r = R.textos.rotulos;
  const bloco = R.concorrentes.soma;
  if (!bloco) return null;
  const marcas = [...bloco.marcas].sort((a, b) => b.aparicoes - a.aparicoes || a.nome.localeCompare(b.nome, "pt-BR"));
  return (
    <table className="relatorio-tabela tabela-relatorio">
      <thead>
        <tr>
          <th scope="col">{r.marca}</th>
          <th scope="col" className="numero">{r.presenca}</th>
          <th scope="col" className="numero">{r.fatia}</th>
        </tr>
      </thead>
      <tbody>
        {marcas.map((m) => (
          <tr key={m.nome} className={m.papel === "marca" ? "destaque" : undefined}>
            <th scope="row">{m.nome}</th>
            <td className="numero">{bloco.respostas ? pct(m.aparicoes / bloco.respostas) : r.sem_medida}</td>
            <td className="numero">{m.fatia_de_mencoes ? pct(m.fatia_de_mencoes.est) : ""}</td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}

function TabelaDeMaterias({ relatorio: R }: { relatorio: Relatorio }) {
  const r = R.textos.rotulos;
  const soma = R.materias.por_ia.soma;
  const usos: UsoDeMateria[] = soma && "usos" in soma ? soma.usos : [];
  if (!usos.length) return R.materias.cadastradas ? <p className="relatorio-corpo">{r.nenhuma_materia}</p> : null;
  return (
    <table className="relatorio-tabela tabela-relatorio">
      <thead>
        <tr>
          <th scope="col">{r.materia}</th>
          <th scope="col">{r.publicado}</th>
          <th scope="col" className="numero">{r.lida_em}</th>
          <th scope="col">{r.citada}</th>
          <th scope="col">{r.ias}</th>
        </tr>
      </thead>
      <tbody>
        {usos.map((u) => {
          const m: MateriaDoRelatorio | undefined = R.materias.lista[u.materia];
          if (!m) return null;
          return (
            <tr key={u.materia}>
              <th scope="row">
                <span className="relatorio-legenda">{m.veiculo}</span>
                <br />
                {linkSeguro(m.url) ? <a href={m.url!}>{m.titulo}</a> : m.titulo}
              </th>
              <td>{m.publicado ? ddmm(m.publicado) + "/" + m.publicado.slice(0, 4) : ""}</td>
              <td className="numero">{num(u.respostas)}</td>
              <td>{u.citada ? r.sim : r.nao}</td>
              <td>{u.ias.map((ia) => R.textos.ias[ia] ?? ia).join(", ")}</td>
            </tr>
          );
        })}
      </tbody>
    </table>
  );
}

// Só http e https viram link no PDF.
function linkSeguro(url: string | null): boolean {
  return !!url && /^https?:\/\//i.test(url);
}

function Coleta({ relatorio: R }: { relatorio: Relatorio }) {
  const c = R.textos.rotulos.coleta;
  const itens: Array<[string, number]> = [
    [c.esperadas, R.confianca.esperadas],
    [c.recebidas, R.confianca.recebidas],
    [c.faltas, R.confianca.faltas],
    [c.rodadas, R.confianca.rodadas],
  ];
  return (
    <dl className="coleta-relatorio">
      {itens.map(([rotulo, valor]) => (
        <div key={rotulo}>
          <dt className="relatorio-legenda">{rotulo}</dt>
          <dd className="relatorio-numero">{num(valor)}</dd>
        </div>
      ))}
    </dl>
  );
}
