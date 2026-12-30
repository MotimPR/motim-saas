// Números INVENTADOS para o modo de demonstração e os testes do Cockpit de pré-vendas (MOT-455), no formato de
// cockpit.ler_painel_do_dia (migração cockpit_1). Códigos de estratégia fictícios ("exemplo_*"): nenhum dado do banco.
import type { Aberturas } from "../cockpit/aberturas";
import type { FonteDoChat } from "../cockpit/chat";
import type { FilaDoDia } from "../cockpit/fila";
import type { ItemDeRelacionamento, Relacionamentos } from "../cockpit/relacionamentos";
import type { PainelDoCockpit } from "../cockpit/painel";
import type { TaxasDoCockpit } from "../cockpit/taxas";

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

// A Fila de hoje INVENTADA (MOT-477), no formato de cockpit.ler_fila_do_dia (migrações cockpit_2 e cockpit_6). Nomes "Pessoa
// Exemplo", empresas "Empresa Exemplo", e-mails no domínio reservado exemplo.test, telefones 0000 e perfis de exemplo:
// nenhum dado do banco.
export const FILA_DEMO: FilaDoDia = {
  versao: "cockpit_2",
  dia: "2026-12-15",
  escopo: "time inteiro",
  contagens: { ativas: 12, vence_hoje: 2, atrasadas: 3, sem_data: 6, depois_do_dia: 1 },
  sem_data_por_motivo: { nenhum_toque: 2, cadencia_terminada: 4 },
  vence_hoje: [
    {
      inscricao: 9001,
      cadencia: 10,
      estrategia: "exemplo_alfa",
      passo: 3,
      canal: "Telefone",
      vence_em: "2026-12-15",
      dias_de_atraso: 0,
      respondeu: true,
      ultimo_toque_em: "2026-12-12",
      nome: "Pessoa Exemplo Um",
      cargo: "Cargo de exemplo",
      empresa: "Empresa Exemplo Alfa",
      email: "pessoa.um@exemplo.test",
      telefone: "+55 11 0000-0001",
      linkedin: "https://www.linkedin.com/in/perfil-de-exemplo-0001",
    },
    {
      inscricao: 9002,
      cadencia: 10,
      estrategia: "exemplo_alfa",
      passo: 1,
      canal: "sem canal",
      vence_em: "2026-12-15",
      dias_de_atraso: 0,
      respondeu: false,
      ultimo_toque_em: null,
      nome: "Pessoa Exemplo Dois",
      cargo: null,
      empresa: "Empresa Exemplo Beta",
      email: null,
      telefone: null,
      linkedin: "https://www.linkedin.com/in/perfil-de-exemplo-0002",
    },
  ],
  atrasadas: [
    {
      inscricao: 9003,
      cadencia: 102,
      estrategia: "exemplo_beta",
      passo: 2,
      canal: "LinkedIn",
      vence_em: "2026-12-14",
      dias_de_atraso: 1,
      respondeu: true,
      ultimo_toque_em: "2026-12-09",
      nome: "Pessoa Exemplo Três",
      cargo: "Outro cargo de exemplo",
      empresa: null,
      email: "pessoa.tres@exemplo.test",
      telefone: null,
      linkedin: null,
    },
    {
      inscricao: 9004,
      cadencia: 102,
      estrategia: "exemplo_beta",
      passo: 2,
      canal: "WhatsApp",
      vence_em: "2026-12-10",
      dias_de_atraso: 5,
      respondeu: false,
      ultimo_toque_em: "2026-12-08",
      nome: null,
      cargo: null,
      empresa: "Empresa Exemplo Gama",
      email: null,
      telefone: "+55 11 0000-0004",
      linkedin: "https://www.linkedin.com/in/perfil-de-exemplo-0004",
    },
    {
      inscricao: 9005,
      cadencia: 10,
      estrategia: "exemplo_alfa",
      passo: 4,
      canal: "E-mail",
      vence_em: "2026-11-09",
      dias_de_atraso: 36,
      respondeu: false,
      ultimo_toque_em: "2026-10-30",
      nome: "Pessoa Exemplo Cinco",
      cargo: "Cargo de exemplo",
      empresa: "Empresa Exemplo Delta",
      email: "pessoa.cinco@exemplo.test",
      telefone: null,
      linkedin: null,
    },
  ],
  sem_dado: { data_do_proximo_toque: "falta: data do próximo toque", tarefas_hubspot: "falta: HubSpot" },
};

// Relacionamentos INVENTADOS (MOT-496), no formato de cockpit.ler_relacionamentos (migração cockpit_3). Mesmas regras da
// Fila: nomes "Pessoa Exemplo", empresas "Empresa Exemplo", e-mails exemplo.test, telefones 0000 e perfis de exemplo.
export const VAZIO_REL: Omit<ItemDeRelacionamento, "relacionamento" | "situacao" | "nome"> = {
  motivo_abertura: null,
  canal: null,
  contexto: null,
  proximo_passo: null,
  prometido: null,
  responsavel: null,
  retomar_em: null,
  retomar_mes: null,
  faixa: null,
  dias_de_atraso: null,
  atualizado_em: "2026-12-10",
  estrategia: "exemplo_alfa",
  inscricao: null,
  reuniao_situacao: null,
  reuniao_em: null,
  historico: [],
  cargo: null,
  empresa: null,
  email: null,
  telefone: null,
  linkedin: null,
};

export const RELACIONAMENTOS_DEMO: Relacionamentos = {
  versao: "cockpit_3",
  dia: "2026-12-15",
  escopo: "time inteiro",
  contagens: { retomar: 3, retomar_ate_hoje: 1, retomar_agendados: 1, retomar_sem_data: 1, com_vendas: 1, historico: 0 },
  retomar: [
    {
      ...VAZIO_REL,
      relacionamento: 8001,
      versao_do_registro: 0,
      situacao: "retomar",
      motivo_abertura: "pediu_material",
      canal: "linkedin",
      contexto: "Pediu o material de exemplo depois do segundo toque.",
      proximo_passo: "Mandar o material de exemplo.",
      prometido: "Material de exemplo até sexta.",
      responsavel: "Pessoa do time",
      retomar_em: "2026-12-12",
      faixa: "ate_hoje",
      dias_de_atraso: 3,
      inscricao: 9101,
      reuniao: 6001,
      reuniao_situacao: "marcada",
      reuniao_em: "2026-12-20",
      historico: [
        { em: "2026-12-11", canal: "email", resumo: "Conversa de exemplo, pediu o material." },
        { em: "2026-12-08", canal: "linkedin", resumo: "Conversa de exemplo, respondeu ao convite." },
      ],
      nome: "Pessoa Exemplo Cinco",
      cargo: "Cargo de exemplo",
      empresa: "Empresa Exemplo Alfa",
      email: "pessoa.cinco@exemplo.test",
      telefone: "+55 11 0000-0005",
      linkedin: "https://www.linkedin.com/in/perfil-de-exemplo-0005",
    },
    {
      ...VAZIO_REL,
      relacionamento: 8002,
      versao_do_registro: 0,
      situacao: "retomar",
      motivo_abertura: "mais_para_frente",
      proximo_passo: "Retomar no começo do ano.",
      retomar_mes: "2027-01-01",
      faixa: "agendado",
      nome: "Pessoa Exemplo Seis",
      empresa: "Empresa Exemplo Beta",
    },
    {
      ...VAZIO_REL,
      relacionamento: 8003,
      versao_do_registro: 0,
      situacao: "retomar",
      motivo_abertura: "indicou",
      faixa: "sem_data",
      estrategia: null,
      nome: "Pessoa Exemplo Sete",
    },
  ],
  com_vendas: [
    {
      ...VAZIO_REL,
      relacionamento: 8004,
      versao_do_registro: 0,
      situacao: "com_vendas",
      motivo_abertura: "reuniao_realizada",
      canal: "reuniao",
      contexto: "Reunião de exemplo com a área de comunicação.",
      proximo_passo: "Vendas manda a proposta de exemplo.",
      responsavel: "Pessoa do time",
      inscricao: 9104,
      reuniao: 6004,
      reuniao_situacao: "realizada",
      reuniao_em: "2026-12-09",
      nome: "Pessoa Exemplo Oito",
      cargo: "Outro cargo de exemplo",
      empresa: "Empresa Exemplo Gama",
      email: "pessoa.oito@exemplo.test",
    },
  ],
  historico: [],
  sem_dado: {
    historico_da_conversa: "falta: histórico da conversa",
    prometido: "falta: o que prometemos",
    responsavel: "falta: dono",
    reuniao_hubspot: "falta: reunião realizada no HubSpot",
  },
};

// As aberturas INVENTADAS (MOT-561), no formato de cockpit.ler_aberturas (migração cockpit_9).
export const ABERTURAS_DEMO: Aberturas = {
  versao: "aberturas_1",
  contagens: { aberturas: 3, sem_pessoa: 1 },
  aberturas: [
    {
      inscricao: 7001,
      respondeu_em: "2026-12-14",
      interesse: "interessado",
      canal: "linkedin",
      analise: "Quer ver um caso do setor de exemplo antes de marcar conversa.",
      estrategia: "exemplo_alfa",
      nome: "Pessoa Exemplo Nove",
      cargo: "Cargo de exemplo",
      empresa: "Empresa Exemplo Alfa",
    },
    {
      inscricao: 7002,
      respondeu_em: "2026-12-11",
      interesse: "indicou",
      canal: "telefone",
      analise: "Indicou outra pessoa do time de exemplo.",
      estrategia: "exemplo_beta",
      nome: "Pessoa Exemplo Dez",
      cargo: null,
      empresa: "Empresa Exemplo Beta",
    },
    {
      inscricao: 7003,
      respondeu_em: null,
      interesse: "interessado",
      canal: null,
      analise: null,
      estrategia: null,
      nome: null,
      cargo: null,
      empresa: null,
    },
  ],
};

// As taxas INVENTADAS (MOT-522), no formato de cockpit.ler_taxas (migração cockpit_5). Qualificadores "Qualificador Alfa"
// e "Qualificador Beta": nenhum dado do banco.
export const TAXAS_DEMO: TaxasDoCockpit = {
  versao: "cockpit_5",
  dia: "2026-12-15",
  de: "2026-11-16",
  escopo: "time inteiro",
  time: { tocadas: 80, responderam: 12, com_reuniao: 5, so_resposta_sem_data: 3 },
  por_cadencia: [
    { cadencia: 101, estrategia: "exemplo_alfa", situacao: "em_andamento", tocadas: 52, responderam: 9, com_reuniao: 4 },
    { cadencia: 102, estrategia: "exemplo_beta", situacao: "encerrada", tocadas: 29, responderam: 3, com_reuniao: 1 },
    { cadencia: 103, estrategia: null, situacao: "em_pausa", tocadas: 1, responderam: 0, com_reuniao: 0 },
  ],
  por_qualificador: [
    { qualificador: "Qualificador Alfa", tocadas: 41, responderam: 8, com_reuniao: 4 },
    { qualificador: "Qualificador Beta", tocadas: 12, responderam: 1, com_reuniao: 0 },
    { qualificador: null, tocadas: 30, responderam: 3, com_reuniao: 1 },
  ],
};

// O chat (MOT-552), INVENTADO, no formato das tabelas saas.chat_* e do SSE da cockpit-chat. A pergunta com uma destas
// palavras mostra o caso: "limite" (429), "excluída" (422), "queda", "erro" ou "fora" (função fora do ar).
const EU = "00000000-0000-4000-8000-000000000001";
const OUTRA = "00000000-0000-4000-8000-000000000002";
const RESPOSTA_DO_CHAT =
  "Ontem, 15/12/2026, foram 21 toques em 2 cadências e 3 respostas humanas.\n\n- exemplo_alfa: 14 toques, 12 por WhatsApp\n- exemplo_beta: 7 toques, todos por e-mail\n\nA reunião oficial é a do HubSpot, que este chat ainda não lê.";

export const CONVERSAS_DEMO = [
  { id: 3, criada_por: OUTRA, criada_em: "2026-12-15T18:40:00+00:00", titulo: "Quem está atrasado na Fila?", chat_mensagens: [{ autor_email: "pessoa.dois@exemplo.test" }] },
  { id: 2, criada_por: EU, criada_em: "2026-12-15T13:05:00+00:00", titulo: "Como foi a semana por canal?", chat_mensagens: [{ autor_email: "pessoa.um@exemplo.test" }] },
  { id: 1, criada_por: OUTRA, criada_em: "2026-12-14T12:00:00+00:00", titulo: "[removido por pedido de exclusão]", chat_mensagens: [{ autor_email: "pessoa.dois@exemplo.test" }] },
];

const pergunta = (id: number, autor_email: string, texto: string, criada_em: string, situacao = "respondida", mascarada_em: string | null = null) => ({
  id, papel: "pergunta", pergunta_id: null, autor_email, texto, criada_em, mascarada_em, chat_uso: { situacao },
});
const resposta = (id: number, pergunta_id: number, texto: string, criada_em: string, mascarada_em: string | null = null) => ({
  id, papel: "resposta", pergunta_id, autor_email: null, texto, criada_em, mascarada_em, chat_uso: null,
});

export const MENSAGENS_DEMO: Record<number, unknown[]> = {
  3: [
    pergunta(31, "pessoa.dois@exemplo.test", "Quem está atrasado na Fila?", "2026-12-15T18:40:00+00:00"),
    resposta(32, 31, "Uma pessoa está atrasada: Pessoa Exemplo Três, da Empresa Exemplo, com 2 dias de atraso.", "2026-12-15T18:40:21+00:00"),
    pergunta(33, "pessoa.dois@exemplo.test", "E amanhã?", "2026-12-15T18:42:00+00:00", "falhou"),
  ],
  2: [
    pergunta(21, "pessoa.um@exemplo.test", "Como foi a semana por canal?", "2026-12-15T13:05:00+00:00"),
    resposta(22, 21, "De 09/12 a 15/12: E-mail 28, LinkedIn 24, WhatsApp 19 e sem canal 32.", "2026-12-15T13:05:18+00:00"),
  ],
  1: [
    pergunta(11, "pessoa.dois@exemplo.test", "[removido por pedido de exclusão]", "2026-12-14T12:00:00+00:00", "respondida", "2026-12-14T15:00:00+00:00"),
    resposta(12, 11, "[removido por pedido de exclusão]", "2026-12-14T12:00:20+00:00", "2026-12-14T15:00:00+00:00"),
  ],
};

function fluxoDemo(texto: string, sinal: AbortSignal): ReadableStream<Uint8Array> {
  const sse = (nome: string, dado: unknown) => new TextEncoder().encode(`event: ${nome}\ndata: ${JSON.stringify(dado)}\n\n`);
  const espera = (ms: number) => new Promise((r) => setTimeout(r, ms));
  return new ReadableStream({
    async start(c) {
      c.enqueue(sse("inicio", { conversa: 2, pergunta: 23 }));
      await espera(900);
      c.enqueue(sse("ferramenta", { nome: "painel_do_dia" }));
      await espera(1500);
      const palavras = RESPOSTA_DO_CHAT.split(/(?<= )/);
      const corta = /queda|erro/i.test(texto) ? 12 : palavras.length;
      for (const p of palavras.slice(0, corta)) {
        if (sinal.aborted) return;
        c.enqueue(sse("texto", { texto: p }));
        await espera(50);
      }
      if (/erro/i.test(texto)) c.enqueue(sse("erro", { erro: "O modelo está ocupado agora. Tente de novo em um minuto.", motivo: "modelo_ocupado" }));
      else if (!/queda/i.test(texto)) c.enqueue(sse("fim", { resposta: 24 }));
      if (!sinal.aborted) c.close();
    },
  });
}

export const CHAT_DEMO: FonteDoChat = {
  async perguntar(texto, _conversa, sinal) {
    if (/fora/i.test(texto)) return { tipo: "sem_conexao" };
    if (/limite/i.test(texto)) {
      const erro = "Você chegou ao limite de hoje do chat (US$ 2,00). Ele volta à meia-noite. O painel e a Fila continuam funcionando.";
      return { tipo: "recusa", status: 429, corpo: { erro, limite_usd: 2, gasto_hoje_usd: 1.95 } };
    }
    if (/exclu[ií]da/i.test(texto)) {
      const erro = "Essa pergunta cita alguém que pediu para sair do nosso banco. Ela não foi enviada ao modelo.";
      return { tipo: "recusa", status: 422, corpo: { erro, motivo: "mascarada" } };
    }
    return { tipo: "fluxo", corpo: fluxoDemo(texto, sinal) };
  },
  async listarConversas(antesDe) {
    return antesDe === null ? CONVERSAS_DEMO : [];
  },
  async listarMensagens(conversa) {
    return MENSAGENS_DEMO[conversa] ?? [];
  },
  async minhaConta() {
    return EU;
  },
};
