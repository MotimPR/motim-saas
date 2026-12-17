// Números INVENTADOS para o modo de demonstração e os testes do Cockpit de pré-vendas (MOT-455), no formato de
// cockpit.ler_painel_do_dia (migração cockpit_1). Códigos de estratégia fictícios ("exemplo_*"): nenhum dado do banco.
import type { PainelDoCockpit } from "../cockpit/painel";

export const COCKPIT_DEMO: PainelDoCockpit = {
  versao: "cockpit_1",
  dia: "2026-12-15",
  escopo: "time inteiro",
  estado_do_dia: {
    ultima_copia_situacao: "com_divergencia",
    ultima_copia_em_sp: "16/12/2026 06:30",
    ultima_copia_divergencias: 2,
    ultimo_dia_com_envio: "2026-12-15",
    ultimo_dia_com_envio_ate_o_dia: "2026-12-15",
  },
  atividades: {
    toques_do_dia: 21,
    cadencias_com_toque: 2,
    respostas_humanas_do_dia: 3,
    toques_do_dia_por_canal: { WhatsApp: 12, "E-mail": 7, "sem canal": 2 },
    toques_do_dia_por_estrategia: [
      { estrategia: "exemplo_alfa", cadencia: 101, toques: 14, por_canal: { WhatsApp: 12, "sem canal": 2 } },
      { estrategia: "exemplo_beta", cadencia: 102, toques: 7, por_canal: { "E-mail": 7 } },
    ],
    serie_7_dias: [
      { dia: "2026-12-09", toques: 18, por_canal: { "E-mail": 11, WhatsApp: 7 } },
      { dia: "2026-12-10", toques: 25, por_canal: { LinkedIn: 15, "E-mail": 10 } },
      { dia: "2026-12-11", toques: 9, por_canal: { LinkedIn: 9 } },
      { dia: "2026-12-12", toques: 0, por_canal: {} },
      { dia: "2026-12-13", toques: 0, por_canal: {} },
      { dia: "2026-12-14", toques: 30, por_canal: { "sem canal": 30 } },
      { dia: "2026-12-15", toques: 21, por_canal: { WhatsApp: 12, "E-mail": 7, "sem canal": 2 } },
    ],
    sem_dado: { email_de_sequencia: "falta: HubSpot", ligacao: "falta: HubSpot", meta_diaria_por_canal: "sem meta definida" },
  },
  painel: {
    meta_do_mes: {
      mes_de: "2026-12-01",
      meta_realizadas_mes: 10,
      realizadas_com_data_no_mes_ate_o_dia: 3,
      realizadas_sem_data: 1,
      realizada_oficial: "falta: HubSpot",
    },
    funil_acumulado_por_estrategia: [
      {
        estrategia: "exemplo_alfa",
        situacao_estrategia: "em_andamento",
        empresas_trabalhadas: 40,
        contatos_trabalhados: 85,
        contatos_responderam: 12,
        reunioes_pedidas: 6,
        reunioes_marcadas: 4,
        reunioes_realizadas: 3,
      },
      {
        estrategia: "exemplo_beta",
        situacao_estrategia: "encerrada",
        empresas_trabalhadas: 22,
        contatos_trabalhados: 30,
        contatos_responderam: 4,
        reunioes_pedidas: 2,
        reunioes_marcadas: 1,
        reunioes_realizadas: 0,
      },
    ],
  },
};
