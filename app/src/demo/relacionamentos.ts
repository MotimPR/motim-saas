// Relacionamentos do modo de demonstração (MOT-510): os itens INVENTADOS de demo/cockpit.ts, com a gravação em memória, para
// ver a edição e a conversa funcionando sem banco. Imita do banco só o que a tela usa: a versão, a aba e a faixa.
import type { ItemDeRelacionamento, Relacionamentos } from "../cockpit/relacionamentos";
import { ErroDeGravacao, type Fonte } from "../fonte";
import { RELACIONAMENTOS_DEMO } from "./cockpit";

export function relacionamentosEmMemoria(): Pick<Fonte, "lerRelacionamentos" | "gravarRelacionamento" | "registrarInteracao"> {
  const base = structuredClone(RELACIONAMENTOS_DEMO);
  const itens = [...base.retomar, ...base.com_vendas, ...base.historico];
  let conversas = 0;

  function achar(id: number): ItemDeRelacionamento {
    const x = itens.find((i) => i.relacionamento === id);
    if (!x) throw new ErroDeGravacao("indisponível", "P0002");
    return x;
  }

  function montar(dia: string): Relacionamentos {
    const prontos = itens.map((x): ItemDeRelacionamento => {
      const data = x.retomar_em ?? x.retomar_mes;
      const faixa = x.situacao !== "retomar" ? null : data === null ? "sem_data" : data <= dia ? "ate_hoje" : "agendado";
      const atraso = faixa === "ate_hoje" && x.retomar_em ? Math.round((Date.parse(dia) - Date.parse(x.retomar_em)) / 86_400_000) : null;
      return { ...x, faixa, dias_de_atraso: atraso };
    });
    const retomar = prontos.filter((x) => x.situacao === "retomar");
    const com_vendas = prontos.filter((x) => x.situacao === "com_vendas");
    const historico = prontos.filter((x) => x.situacao === "historico" || x.situacao === "concluido");
    const naFaixa = (f: string) => retomar.filter((x) => x.faixa === f).length;
    return structuredClone({
      ...base,
      dia,
      contagens: {
        retomar: retomar.length,
        retomar_ate_hoje: naFaixa("ate_hoje"),
        retomar_agendados: naFaixa("agendado"),
        retomar_sem_data: naFaixa("sem_data"),
        com_vendas: com_vendas.length,
        historico: historico.length,
      },
      retomar,
      com_vendas,
      historico,
    });
  }

  return {
    async lerRelacionamentos(dia) {
      return montar(dia ?? base.dia);
    },
    async gravarRelacionamento(id, versao, dados) {
      const x = achar(id);
      if (x.versao_do_registro !== versao) throw new ErroDeGravacao("outra pessoa gravou antes", "PT409");
      Object.assign(x, dados, { versao_do_registro: versao + 1, atualizado_em: base.dia });
      return versao + 1;
    },
    async registrarInteracao(id, { dia, canal, resumo }) {
      const x = achar(id);
      x.historico = [{ em: dia, canal, resumo }, ...x.historico].sort((a, b) => b.em.localeCompare(a.em));
      return ++conversas;
    },
  };
}
