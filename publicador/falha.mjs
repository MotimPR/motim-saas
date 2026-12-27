// Uma falha que a pessoa precisa entender: a etapa, o motivo em português e nada do texto. Vai para o banco, e a tela mostra.
export class Falha extends Error {
  constructor(etapa, motivo) {
    super(etapa);
    this.etapa = etapa;
    this.motivo = motivo;
  }
}

/** O que se pode dizer de um erro num log público: a etapa, o código e o lugar no código. Nunca a mensagem. */
export function semConteudo(erro) {
  const lugar = String(erro?.stack ?? "").match(/([\w-]+\.mjs:\d+)/)?.[1];
  const codigo = [erro?.etapa, erro?.code, erro?.name].find((c) => typeof c === "string" && /^[\w.-]{1,40}$/.test(c));
  return [codigo ?? "erro", lugar].filter(Boolean).join(" em ");
}
