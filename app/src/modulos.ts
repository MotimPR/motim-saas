// Os módulos do SaaS (front_saas.md, no vault-motim, seção 1.3). O Presença em IA, o Cockpit de pré-vendas (MOT-455), os
// Links de PR (MOT-465), a Coleta de notícias (MOT-533), os Sinais (MOT-558), os Porta-vozes (P-MOT-28) e o Blog (MOT-584) têm
// tela; o outro abre a tela do módulo sem tela (seção 1.5), com o texto do desenho.
export interface Modulo {
  caminho: string;
  nome: string;
  subenderecos?: boolean; // o módulo cuida dos endereços abaixo do dele
  emBreve?: { oQue: string; onde: string };
}

export const MODULOS: Modulo[] = [
  { caminho: "/presenca-em-ia", nome: "Presença em IA" },
  { caminho: "/cockpit", nome: "Cockpit de pré-vendas" },
  { caminho: "/links-de-pr", nome: "Links de PR" },
  { caminho: "/coleta", nome: "Coleta de notícias", subenderecos: true },
  { caminho: "/sinais", nome: "Sinais" },
  { caminho: "/porta-vozes", nome: "Porta-vozes", subenderecos: true },
  { caminho: "/blog", nome: "Blog", subenderecos: true },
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
  return MODULOS.find((m) => m.caminho === limpo || (m.subenderecos && limpo.startsWith(`${m.caminho}/`))) ?? MODULO_INICIAL;
}
