import { useEffect, useState } from "react";
import { ErroDeLeitura, type Fonte } from "../fonte";
import { Rolagem, Tabela } from "../painel/comum";
import { ddmmaaaa, preencher } from "../painel/numeros";
import { lerAberturas, type Abertura, type Aberturas, type DadosDaAbertura } from "./aberturas";
import { Campo, rotuloDe } from "./celulas";
import { numero, type Textos } from "./painel";

// A aba "Aberturas para escolher" dos Relacionamentos (MOT-561): quem respondeu com interesse ou indicou alguém e ainda não
// virou relacionamento. Lê por cockpit.ler_aberturas (migração cockpit_9) e tem o próprio estado de carga: "não liberado"
// aqui não derruba as outras abas. Cada linha tem dois botões, que abrem o formulário acima das abas
// (EditarRelacionamento.tsx): criar em Retomar contato, ou guardar direto no Histórico.

export type CargaDasAberturas = { tipo: "carregando" | "vazio" | "nao_liberado" | "formato_invalido" | "erro" } | { tipo: "pronto"; dados: Aberturas };

// Lê de novo a cada releitura dos relacionamentos. Enquanto relê, e também se a releitura falhar, a lista de antes fica na
// tela com os botões esperando.
export function useAberturas(fonte: Fonte, leitura: number): { carga: CargaDasAberturas; relendo: boolean; falhou: boolean } {
  const [lida, setLida] = useState<{ carga: CargaDasAberturas; leitura: number; falhou: boolean }>({ carga: { tipo: "carregando" }, leitura, falhou: false });
  useEffect(() => {
    let vivo = true;
    const mostrar = (carga: CargaDasAberturas) => vivo && setLida({ carga, leitura, falhou: false });
    fonte.lerAberturas().then(
      (bruto) => {
        if (bruto === null) return mostrar({ tipo: "vazio" });
        try {
          mostrar({ tipo: "pronto", dados: lerAberturas(bruto) });
        } catch {
          mostrar({ tipo: "formato_invalido" });
        }
      },
      (e: unknown) => {
        // Função ainda não criada ou esquema fora da API: o app foi ao ar antes da migração cockpit_9.
        const codigo = e instanceof ErroDeLeitura ? e.codigo : undefined;
        const tipo = codigo === "PGRST106" || codigo === "PGRST202" ? "nao_liberado" : "erro";
        if (vivo) setLida((antes) => (antes.carga.tipo === "pronto" ? { ...antes, leitura, falhou: true } : { carga: { tipo }, leitura, falhou: false }));
      },
    );
    return () => {
      vivo = false;
    };
  }, [fonte, leitura]);
  return { carga: lida.carga, relendo: lida.leitura !== leitura, falhou: lida.falhou };
}

export function idDaAbertura(base: string, situacao: DadosDaAbertura["situacao"], x: Abertura): string {
  return `${base}-${situacao}-${x.inscricao}`;
}

export function ListaDeAberturas({
  T,
  carga,
  base,
  ocupado,
  falhou,
  abrir,
}: {
  T: Textos;
  carga: CargaDasAberturas;
  base: string;
  ocupado: boolean;
  falhou: boolean;
  abrir: (situacao: DadosDaAbertura["situacao"], abertura: Abertura) => void;
}) {
  const R = T.relacionamentos;
  const A = R.aberturas;
  const F = T.fila;
  if (carga.tipo !== "pronto") {
    const aviso = carga.tipo !== "carregando" && carga.tipo !== "vazio";
    const texto = {
      carregando: A.carregando,
      vazio: A.sem_resposta,
      nao_liberado: A.nao_liberado,
      formato_invalido: A.formato_invalido,
      erro: A.erro,
    }[carga.tipo];
    return (
      <p className="painel-estado" role={aviso ? "alert" : undefined}>
        {texto}
      </p>
    );
  }
  const { aberturas, contagens } = carga.dados;
  const botoes = [
    ["retomar", A.criar, A.criar_de],
    ["historico", A.guardar, A.guardar_de],
  ] as const;
  return (
    <>
      {falhou ? (
        <p className="erro-formulario" role="alert">
          {A.releitura_falhou}
        </p>
      ) : null}
      <p className="sem-dado">{A.explica}</p>
      {contagens.sem_pessoa > 0 ? (
        <p className="sem-dado">{contagens.sem_pessoa === 1 ? A.sem_pessoa_uma : preencher(A.sem_pessoa, { n: numero(contagens.sem_pessoa) })}</p>
      ) : null}
      {aberturas.length === 0 ? (
        <p className="sem-dado">{A.ninguem}</p>
      ) : (
        <Rolagem rotulo={A.aba}>
          <Tabela cabecas={A.colunas} classe="tabela-cockpit tabela-fila tabela-relacionamentos">
            {aberturas.map((x) => (
              <tr key={x.inscricao}>
                <td>
                  <Campo valor={x.nome} falta={F.falta_nome} forte />
                  <Campo valor={x.cargo} falta={F.falta_cargo} pequeno />
                  <span className="pequeno">{x.estrategia ?? R.sem_estrategia}</span>
                  <span className="acoes-relacionamento">
                    {botoes.map(([situacao, rotulo, de]) => (
                      <button
                        key={situacao}
                        type="button"
                        className="botao secundario"
                        id={idDaAbertura(base, situacao, x)}
                        aria-label={preencher(de, { nome: x.nome ?? R.edicao.sem_nome })}
                        disabled={ocupado}
                        onClick={() => abrir(situacao, x)}
                      >
                        {rotulo}
                      </button>
                    ))}
                  </span>
                </td>
                <td>
                  <Campo valor={x.empresa} falta={F.falta_empresa} />
                </td>
                <td>
                  <span>{rotuloDe(A.interesses, x.interesse)}</span>
                  <Campo valor={x.respondeu_em && ddmmaaaa(x.respondeu_em)} falta={A.falta_dia} pequeno />
                  <span className="pequeno">{rotuloDe(R.canais, x.canal) ?? R.sem_canal}</span>
                </td>
                <td>
                  <Campo valor={x.analise} falta={A.falta_analise} />
                </td>
              </tr>
            ))}
          </Tabela>
        </Rolagem>
      )}
    </>
  );
}
