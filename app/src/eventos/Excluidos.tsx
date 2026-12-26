import { useEffect } from "react";
import { Rolagem } from "../painel/comum";
import { LinkInterno, Valor, type Ir } from "./pecas";
import { diaEHora, quandoE, type Evento } from "./regras";
import T from "./textos.json";

// Os eventos excluídos, do mais novo para o mais velho. Nada se apaga: restaurar fica na ficha de cada um.
export function Excluidos({ eventos, buscar, falhou, ir }: {
  eventos: Evento[] | null;
  buscar: (comExcluidos: boolean) => Promise<void>;
  falhou: boolean;
  ir: Ir;
}) {
  useEffect(() => void buscar(true), [buscar]);
  const X = T.excluidos;
  return (
    <>
      <p className="eventos-voltar">
        <LinkInterno para="/porta-vozes" ir={ir}>
          {X.voltar}
        </LinkInterno>
      </p>
      <h2>{X.titulo}</h2>
      {!eventos ? (
        falhou ? null : <p className="eventos-espera">{T.carregando}</p>
      ) : !eventos.length ? (
        <p className="eventos-espera">{X.nenhum}</p>
      ) : (
        <Rolagem rotulo={X.titulo}>
          <table className="eventos-tabela">
            <thead>
              <tr>
                {Object.entries(X.colunas).map(([k, nome]) => (
                  <th key={k} scope="col">
                    {nome}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {[...eventos]
                .sort((a, b) => Date.parse(b.excluido_em!) - Date.parse(a.excluido_em!))
                .map((e) => (
                  <tr key={e.id}>
                    <td className="col-evento">
                      <LinkInterno para={`/porta-vozes/${e.id}`} ir={ir}>
                        {e.nome}
                      </LinkInterno>
                    </td>
                    <td className="num">
                      <Valor v={quandoE(e)} vazio={T.vazia} />
                    </td>
                    <td className="num">{diaEHora(e.excluido_em!)}</td>
                    <td>{e.motivo_exclusao}</td>
                  </tr>
                ))}
            </tbody>
          </table>
        </Rolagem>
      )}
    </>
  );
}
