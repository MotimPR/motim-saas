import { Component, type ReactNode } from "react";

// Se o desenho de um módulo quebrar (um painel num formato que a conferência não previu), só a área do módulo troca
// por um aviso: a casca, o menu e o Sair ficam de pé (revisão da #66, achado 1). A mensagem é fixa; o erro não aparece
// na tela.
//
// `reiniciarCom`: quando muda, o limite tenta desenhar de novo. Serve para a seção que quebrou num recorte voltar a
// aparecer quando o recorte troca, sem remontar a seção (remontar apagaria a métrica escolhida nela).

const AVISO = "O painel gravado veio num formato que este app não sabe mostrar.";

interface Props {
  children: ReactNode;
  aviso?: string;
  reiniciarCom?: string;
}

interface Estado {
  quebrou: boolean;
  chave?: string;
}

export class LimiteDeErro extends Component<Props, Estado> {
  state: Estado = { quebrou: false, chave: this.props.reiniciarCom };

  static getDerivedStateFromError(): Partial<Estado> {
    return { quebrou: true };
  }

  static getDerivedStateFromProps(props: Props, state: Estado): Partial<Estado> | null {
    if (props.reiniciarCom !== state.chave) return { quebrou: false, chave: props.reiniciarCom };
    return null;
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
