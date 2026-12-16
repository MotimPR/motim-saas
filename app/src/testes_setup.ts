import { configure } from "@testing-library/react";

// O findByRole do jsdom percorre a árvore de acessibilidade inteira a cada tentativa, e a seção 1 é grande. Com a
// máquina carregada (testes rodam em prioridade baixa pela fila de carga), o padrão de 1 s estourou uma vez em
// 16/12/2026 sem erro de lógica. 10 s só alonga a espera quando a tela demora; o teste que passa não fica mais lento.
configure({ asyncUtilTimeout: 10000 });
