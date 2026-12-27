// Relacionamentos do modo de demonstração (MOT-510): os itens INVENTADOS de demo/cockpit.ts, com a gravação em memória, para
// ver a edição, a conversa, a escolha das aberturas (MOT-561) e a reunião que não aconteceu (MOT-569) funcionando sem banco. Imita do banco só o que a tela usa: a
// versão, a aba, a faixa e a abertura que sai da lista quando vira relacionamento.
import type { Aberturas } from "../cockpit/aberturas";
import type { ItemDaFila } from "../cockpit/fila";
import type { ItemDeRelacionamento, Relacionamentos } from "../cockpit/relacionamentos";
import { ErroDeGravacao, type Fonte } from "../fonte";
import { hojeEmSaoPaulo } from "../links/lancamento";
import { ABERTURAS_DEMO, RELACIONAMENTOS_DEMO, VAZIO_REL } from "./cockpit";

export function relacionamentosEmMemoria(): Pick<
  Fonte,
  "lerRelacionamentos" | "gravarRelacionamento" | "registrarInteracao" | "marcarReuniaoNaoRealizada" | "lerAberturas" | "criarRelacionamento"
> & { voltas(dia: string): ItemDaFila[] } {
  const base = structuredClone(RELACIONAMENTOS_DEMO);
  const itens = [...base.retomar, ...base.com_vendas, ...base.historico];
  const escolher = structuredClone(ABERTURAS_DEMO.aberturas);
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
    async marcarReuniaoNaoRealizada(id, versao, { reuniao, situacao_lida, motivo, proximo_passo, retomar_em }) {
      const x = achar(id);
      if (x.reuniao !== reuniao) throw new ErroDeGravacao("indisponível", "P0002");
      if (x.versao_do_registro !== versao || x.reuniao_situacao !== situacao_lida) throw new ErroDeGravacao("outra pessoa gravou antes", "PT409");
      if (motivo === "nao_compareceu" && x.reuniao_em !== null && x.reuniao_em > hojeEmSaoPaulo()) throw new ErroDeGravacao("a reunião ainda não aconteceu", "22023");
      Object.assign(x, { situacao: "retomar", reuniao_situacao: motivo, proximo_passo, retomar_em, retomar_mes: null, versao_do_registro: versao + 1, atualizado_em: base.dia });
      return true;
    },
    // Quem a Fila de exemplo mostra porque a reunião não aconteceu. O exemplo parou no dia dele, e o formulário só aceita de
    // hoje em diante: quem foi marcado para hoje aparece como se vencesse nesse dia.
    voltas(dia) {
      return itens
        .filter((x) => x.situacao === "retomar" && x.retomar_em !== null && x.retomar_em <= hojeEmSaoPaulo() && (x.reuniao_situacao === "nao_compareceu" || x.reuniao_situacao === "cancelada"))
        .map((x) => ({
          inscricao: x.inscricao!,
          cadencia: 10,
          estrategia: x.estrategia,
          passo: null,
          canal: x.canal === "linkedin" ? "LinkedIn" : "sem canal",
          vence_em: dia,
          dias_de_atraso: 0,
          respondeu: true,
          ultimo_toque_em: "2026-12-08",
          nome: x.nome,
          cargo: x.cargo,
          empresa: x.empresa,
          email: x.email,
          telefone: x.telefone,
          linkedin: x.linkedin,
          reuniao_nao_realizada: x.reuniao_situacao!,
          proximo_passo: x.proximo_passo,
        }));
    },
    async lerAberturas(): Promise<Aberturas> {
      return structuredClone({ ...ABERTURAS_DEMO, contagens: { ...ABERTURAS_DEMO.contagens, aberturas: escolher.length }, aberturas: escolher });
    },
    async criarRelacionamento(inscricao, { situacao, motivo }) {
      const existe = itens.find((i) => i.inscricao === inscricao);
      if (existe) return { relacionamento: existe.relacionamento, situacao: existe.situacao, criado: false };
      const i = escolher.findIndex((a) => a.inscricao === inscricao);
      if (i < 0) throw new ErroDeGravacao("indisponível", "P0002");
      const [a] = escolher.splice(i, 1);
      const { analise, canal, estrategia, nome, cargo, empresa } = a!;
      const relacionamento = 8100 + itens.length;
      itens.push({
        ...VAZIO_REL,
        relacionamento,
        inscricao,
        versao_do_registro: 0,
        situacao,
        motivo_abertura: motivo,
        canal: canal === "telefone" ? null : canal,
        contexto: analise,
        atualizado_em: base.dia,
        estrategia,
        nome,
        cargo,
        empresa,
      });
      return { relacionamento, situacao, criado: true };
    },
  };
}
