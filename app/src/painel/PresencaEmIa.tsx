import { useEffect, useId, useMemo, useState, type ReactNode } from "react";
import { rodadasComPainel, type Fonte, type Painel, type Rodada } from "../fonte";
import { LimiteDeErro } from "../LimiteDeErro";
import { ddmm, ddmmaaaa } from "./numeros";
import { recorteInicial, SeletoresDoRecorte, type Recorte } from "./Recorte";
import { Secao1 } from "./Secao1";
import { conferirLeitura, type Leitura } from "./tipos";

// O módulo Presença em IA (front_saas.md, no vault-motim, seção 1.4): a linha do módulo com os seletores de marca e rodada, o
// recorte e a seção 1. Lê só pelas funções do banco (geo.listar_rodadas e geo.ler_painel).

type Carga<T> = { tipo: "carregando" } | { tipo: "erro"; mensagem: string } | { tipo: "pronto"; valor: T };

const ERRO_LEITURA = "Não deu para ler o painel agora. Tente de novo em instantes.";

// O nome de exibição da marca vem do painel lido (marca.nome); enquanto ele não chega, o identificador do banco.
function nomeDaMarca(painel: Carga<Painel | null>, marca: string): string {
  if (painel.tipo !== "pronto" || !painel.valor || painel.valor.marca !== marca) return marca;
  const conferido = conferirLeitura(painel.valor.leitura);
  return conferido.ok ? conferido.leitura.marca.nome : marca;
}

// "Atualizado em" no dia de Brasília, como o painel estático (toLocaleDateString); o gerado_em vem em UTC.
export function diaEmBrasilia(instante: string): string {
  const d = new Date(instante);
  if (Number.isNaN(d.getTime())) return instante.slice(0, 10);
  return new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo", year: "numeric", month: "2-digit", day: "2-digit" }).format(d);
}

// O nome da rodada é a data (AAAA-MM-DD), às vezes com um sufixo (rodadas.py); a data vem na frente.
function dataDaRodada(rodada: string): string {
  return ddmm(rodada.slice(0, 10)) + (rodada.length > 10 ? " " + rodada.slice(11) : "");
}

export function PresencaEmIa({ fonte }: { fonte: Fonte }) {
  const [rodadas, setRodadas] = useState<Carga<Rodada[]>>({ tipo: "carregando" });
  const [marca, setMarca] = useState<string | null>(null);
  const [rodada, setRodada] = useState<string | null>(null);
  const [painel, setPainel] = useState<Carga<Painel | null>>({ tipo: "carregando" });
  const idMarca = useId();
  const idRodada = useId();

  useEffect(() => {
    let vivo = true;
    fonte.listarRodadas().then(
      (lista) => vivo && setRodadas({ tipo: "pronto", valor: lista }),
      () => vivo && setRodadas({ tipo: "erro", mensagem: ERRO_LEITURA }),
    );
    return () => {
      vivo = false;
    };
  }, [fonte]);

  const porMarca = useMemo(
    () => (rodadas.tipo === "pronto" ? rodadasComPainel(rodadas.valor) : new Map<string, Rodada[]>()),
    [rodadas],
  );
  const marcas = useMemo(() => [...porMarca.keys()].sort(), [porMarca]);
  const marcaAtual = marca && porMarca.has(marca) ? marca : (marcas[0] ?? null);
  const rodadasDaMarca = marcaAtual ? (porMarca.get(marcaAtual) ?? []) : [];
  const rodadaAtual = rodada && rodadasDaMarca.some((r) => r.rodada === rodada) ? rodada : (rodadasDaMarca[0]?.rodada ?? null);

  useEffect(() => {
    if (!marcaAtual || !rodadaAtual) return;
    let vivo = true;
    setPainel({ tipo: "carregando" });
    fonte.lerPainel(marcaAtual, rodadaAtual).then(
      (p) => vivo && setPainel({ tipo: "pronto", valor: p }),
      () => vivo && setPainel({ tipo: "erro", mensagem: ERRO_LEITURA }),
    );
    return () => {
      vivo = false;
    };
  }, [fonte, marcaAtual, rodadaAtual]);

  const cabecalho = (extra?: ReactNode) => (
    <div className="linha-modulo">
      <h1>Presença em IA</h1>
      {extra}
    </div>
  );

  if (rodadas.tipo === "carregando") return <>{cabecalho(<span className="dado">Carregando…</span>)}</>;
  if (rodadas.tipo === "erro") return <>{cabecalho(<p className="dado" role="alert">{rodadas.mensagem}</p>)}</>;
  if (!marcaAtual || !rodadaAtual) {
    return (
      <>
        {cabecalho()}
        <div className="vazio">
          <p>Nenhuma rodada com painel gravado ainda. O painel aparece aqui depois da próxima rodada do monitor de GEO.</p>
        </div>
      </>
    );
  }

  return (
    <>
      {cabecalho(
        <>
          <label className="dado" htmlFor={idMarca}>
            Marca{" "}
            <select id={idMarca} value={marcaAtual} onChange={(e) => setMarca(e.target.value)} disabled={marcas.length < 2}>
              {marcas.map((m) => (
                <option key={m} value={m}>
                  {nomeDaMarca(painel, m)}
                </option>
              ))}
            </select>
          </label>
          <label className="dado" htmlFor={idRodada}>
            Rodada{" "}
            <select id={idRodada} value={rodadaAtual} onChange={(e) => setRodada(e.target.value)}>
              {rodadasDaMarca.map((r) => (
                <option key={r.rodada} value={r.rodada}>
                  {dataDaRodada(r.rodada)}
                </option>
              ))}
            </select>
          </label>
          {painel.tipo === "pronto" && painel.valor ? (
            <span className="dado">Atualizado em {ddmmaaaa(diaEmBrasilia(painel.valor.gerado_em))}</span>
          ) : null}
        </>,
      )}
      <CorpoDoPainel painel={painel} />
    </>
  );
}

function CorpoDoPainel({ painel }: { painel: Carga<Painel | null> }) {
  if (painel.tipo === "carregando") return <p className="painel-estado">Carregando o painel…</p>;
  if (painel.tipo === "erro") {
    return (
      <p className="painel-estado" role="alert">
        {painel.mensagem}
      </p>
    );
  }
  if (!painel.valor) return <p className="painel-estado">Esta rodada não tem painel gravado.</p>;
  const conferido = conferirLeitura(painel.valor.leitura);
  if (!conferido.ok) {
    return (
      <p className="painel-estado" role="alert">
        {conferido.motivo}
      </p>
    );
  }
  const chave = painel.valor.marca + "/" + painel.valor.rodada + "/" + painel.valor.gerado_em;
  return (
    <LimiteDeErro key={chave}>
      <PainelDesenhado leitura={conferido.leitura} />
    </LimiteDeErro>
  );
}

function PainelDesenhado({ leitura }: { leitura: Leitura }) {
  const [recorte, setRecorte] = useState<Recorte>(() => recorteInicial(leitura));
  return (
    <div className="painel">
      {leitura.aviso ? (
        <p className="aviso-painel" role="note">
          {leitura.aviso}
        </p>
      ) : null}
      <SeletoresDoRecorte leitura={leitura} recorte={recorte} aoMudar={setRecorte} />
      <Secao1 leitura={leitura} recorte={recorte} />
    </div>
  );
}
