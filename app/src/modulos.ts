// Os módulos do SaaS (front_saas.md, no vault-motim, seção 1.3). O Presença em IA, o Cockpit de pré-vendas (MOT-455), os
// Links de PR (MOT-465) e os Sinais (MOT-558) têm tela; o outro abre a tela do módulo sem tela (seção 1.5), com o texto do
// desenho.
export interface Modulo {
  caminho: string;
  nome: string;
  emBreve?: { oQue: string; onde: string };
}

export const MODULOS: Modulo[] = [
  { caminho: "/presenca-em-ia", nome: "Presença em IA" },
  { caminho: "/cockpit", nome: "Cockpit de pré-vendas" },
  { caminho: "/links-de-pr", nome: "Links de PR" },
  { caminho: "/sinais", nome: "Sinais" },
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
