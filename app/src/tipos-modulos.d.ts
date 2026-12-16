// O design system exporta os arquivos de marca e o CSS sem tipos; o Vite os resolve como endereço e folha de estilo.
declare module "@motim/design-system/marca/*.png" {
  const endereco: string;
  export default endereco;
}
declare module "@motim/design-system/tokens.css";
