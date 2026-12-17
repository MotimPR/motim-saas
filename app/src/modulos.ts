// Os quatro módulos do SaaS (front_saas.md, no vault-motim, seção 1.3). Só o Presença em IA tem tela na primeira versão; os
// outros abrem a tela do módulo sem tela (seção 1.5), com o texto do desenho.
export interface Modulo {
  caminho: string;
  nome: string;
  emBreve?: { oQue: string; onde: string };
}

export const MODULOS: Modulo[] = [
  { caminho: "/presenca-em-ia", nome: "Presença em IA" },
  {
    caminho: "/cockpit",
    nome: "Cockpit de pré-vendas",
    emBreve: {
      oQue: "Fila do dia, follow-ups, copies e relacionamentos do time de pré-vendas, sobre o banco central.",
      onde: "As telas de referência são as do Danilo (25/11/2026). O trabalho está no MOT-212.",
    },
  },
  {
    caminho: "/links-de-pr",
    nome: "Links de PR",
    emBreve: {
      oQue: "As matérias conquistadas pelo time de PR, cruzadas com as fontes que as IAs citam.",
      onde: "O cadastro das 650 matérias da MOTIM já existe; a tela vem depois do coletor de notícias.",
    },
  },
  {
    caminho: "/radar-de-pautas",
    nome: "Radar de pautas",
    emBreve: {
      oQue: "Lista semanal por cliente, até 5 itens, com fonte e link, para a reunião de pautas.",
      onde: "Hoje só existe a especificação de 14/11/2026.",
    },
  },
];

export const MODULO_INICIAL = MODULOS[0]!;

// Endereço desconhecido (inclusive a raiz, para onde o login volta) abre o módulo inicial.
export function moduloDoCaminho(caminho: string): Modulo {
  const limpo = caminho.replace(/\/+$/, "") || "/";
  return MODULOS.find((m) => m.caminho === limpo) ?? MODULO_INICIAL;
}
