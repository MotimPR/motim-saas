import { Component, type ReactNode } from "react";

// Se o desenho de um módulo quebrar (um painel num formato que a conferência não previu), só a área do módulo troca
// por um aviso: a casca, o menu e o Sair ficam de pé (revisão da #66, achado 1). A mensagem é fixa; o erro não aparece
// na tela.

const AVISO = "O painel gravado veio num formato que este app não sabe mostrar.";

export class LimiteDeErro extends Component<{ children: ReactNode; aviso?: string }, { quebrou: boolean }> {
  state = { quebrou: false };

  static getDerivedStateFromError(): { quebrou: boolean } {
    return { quebrou: true };
  }

  render() {
    if (this.state.quebrou) {
      return (
        <p className="painel-estado" role="alert">
          {this.props.aviso ?? AVISO}
        </p>
      );
    }
    return this.props.children;
  }
}
