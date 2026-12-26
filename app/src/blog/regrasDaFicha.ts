import type { CamposDaFicha, Decisao } from "./fonteBlog";

/** O que falta, pela mesma conta do banco (blog.ficha_falta), para a tela dizer antes de gravar. */
export function faltaNaFicha(c: CamposDaFicha, decisao: Decisao | null, texto: number | null): string[] {
  const curta = c.tipo_texto === "noticia_da_casa";
  const vazio = (v: string | null) => !v?.trim();
  return [
    ...(["tipo_texto", "natureza", "angulo", "prova"] as const).filter((k) => vazio(c[k])),
    ...(c.natureza === "atualizacao" && !texto ? ["texto_a_atualizar"] : []),
    ...(curta
      ? []
      : [
          ...(c.perguntas.length ? [] : ["perguntas"]),
          ...(["termo_principal", "leitor", "momento", "pagina_principal", "pagina_destino"] as const).filter((k) => vazio(c[k])),
          ...(decisao ? [] : ["decisao_sobre_parecido"]),
        ]),
  ];
}
