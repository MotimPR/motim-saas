import { ErroDeGravacao, type DadosDaMateria } from "../fonte";
import type { MateriaDoMes } from "./mes";
import { RECUSADOS, tipoDeLink } from "./tiposDeLink";

// O formulário de lançar e corrigir uma matéria (MOT-481; PRD do SaaS, funcionalidade 2), sem React: o que a pessoa
// digita, a conferência antes de mandar ao banco e a tradução do erro do banco. As frases vêm de textos.json (bloco
// "formulario"); aqui só as chaves.

// A matéria como clipping.listar_materias devolve, com os campos que a correção leva de volta como estão (a mídia e o
// tier, que o formulário não tem) ou mostra para editar (alcance, fonte e backlink). O alcance é bigint: pode vir como
// texto. Opcionais porque a demonstração e os testes antigos não têm.
export type MateriaGravada = MateriaDoMes & { midia?: string | null; backlink?: boolean | null };

export const TIPOS_DE_CONTEUDO = ["materia", "conteudo_de_marca", "release", "post_do_veiculo"] as const;

// Os campos como texto, do jeito que estão nos campos da tela.
export interface Rascunho {
  publicado_em: string; // AAAA-MM-DD
  veiculo: string;
  titulo: string;
  url: string;
  tipo_conteudo: string;
  alcance: string; // só dígitos; "" = sem alcance
  alcance_fonte: string;
  backlink: "" | "sim" | "nao"; // "" = não informado
}

export const RASCUNHO_VAZIO: Rascunho = {
  publicado_em: "",
  veiculo: "",
  titulo: "",
  url: "",
  tipo_conteudo: "materia",
  alcance: "",
  alcance_fonte: "",
  backlink: "",
};

export function rascunhoDe(m: MateriaGravada): Rascunho {
  return {
    publicado_em: m.publicado_em.slice(0, 10),
    veiculo: m.veiculo,
    titulo: m.titulo ?? "",
    url: m.url_original,
    tipo_conteudo: m.tipo_conteudo,
    alcance: m.alcance === null || m.alcance === undefined ? "" : String(m.alcance).trim(),
    alcance_fonte: m.alcance_fonte ?? "",
    backlink: m.backlink === true ? "sim" : m.backlink === false ? "nao" : "",
  };
}

// As chaves dos problemas, a mesma chave em textos.json (formulario.problemas).
export type Problema =
  | "data"
  | "data_futura"
  | "veiculo"
  | "titulo"
  | "url"
  | "url_drive"
  | "url_encurtador"
  | "tipo"
  | "alcance"
  | "alcance_fonte"
  | "fonte_sem_alcance";

export type Conferencia = { ok: true; dados: DadosDaMateria } | { ok: false; problemas: Partial<Record<keyof Rascunho, Problema>> };

// Confere o rascunho. "hoje" é o dia de hoje (AAAA-MM-DD), para recusar data no futuro. Na correção, a mídia e o tier,
// que o formulário não tem, voltam como estavam na matéria; no lançamento, vazios.
export function conferir(r: Rascunho, hoje: string, original?: MateriaGravada): Conferencia {
  const problemas: Partial<Record<keyof Rascunho, Problema>> = {};
  const data = r.publicado_em.trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(data) || data < "1990-01-01") problemas.publicado_em = "data";
  else if (data > hoje) problemas.publicado_em = "data_futura";
  const veiculo = r.veiculo.trim();
  if (!veiculo || veiculo.length > 200) problemas.veiculo = "veiculo";
  const titulo = r.titulo.trim();
  if (!titulo || titulo.length > 1000) problemas.titulo = "titulo";
  const url = r.url.trim();
  if (!/^https?:\/\/[^\s/?#]+/i.test(url) || url.length > 2000) problemas.url = "url";
  else {
    const tipo = tipoDeLink(url);
    // Na correção, o link que já estava gravado passa como está, mesmo de Drive ou encurtador: corrigir o título de uma
    // matéria antiga não obriga a trocar o link. Link novo (no lançamento, ou trocado na correção) segue a regra.
    const mesmoLink = original !== undefined && url === original.url_original.trim();
    if (!mesmoLink && (RECUSADOS as readonly string[]).includes(tipo)) problemas.url = tipo === "drive" ? "url_drive" : "url_encurtador";
  }
  if (!(TIPOS_DE_CONTEUDO as readonly string[]).includes(r.tipo_conteudo)) problemas.tipo_conteudo = "tipo";
  // Ponto e espaço só como separador de milhar ("2.500.000", "2 500 000"); "1.5" e "1,5" não são alcance, para não
  // virar 15 em silêncio.
  const alcanceBruto = r.alcance.trim();
  const alcanceTexto = /^\d{1,3}([.\s]\d{3})+$/.test(alcanceBruto) ? alcanceBruto.replace(/[.\s]/g, "") : alcanceBruto;
  const fonte = r.alcance_fonte.trim();
  let alcance: number | null = null;
  if (alcanceTexto) {
    if (!/^\d{1,15}$/.test(alcanceTexto)) problemas.alcance = "alcance";
    else {
      alcance = Number(alcanceTexto);
      if (!fonte || fonte.length > 200) problemas.alcance_fonte = "alcance_fonte";
    }
  } else if (fonte) problemas.alcance_fonte = "fonte_sem_alcance";
  if (Object.keys(problemas).length) return { ok: false, problemas };
  return {
    ok: true,
    dados: {
      veiculo,
      url,
      titulo,
      publicado_em: data,
      tipo_conteudo: r.tipo_conteudo,
      midia: original?.midia ?? null,
      tier: original?.tier ?? null,
      alcance,
      alcance_fonte: alcance === null ? null : fonte,
      backlink: r.backlink === "sim" ? true : r.backlink === "nao" ? false : null,
    },
  };
}

// O erro do banco na chave de textos.json (formulario.erros), mais o id da matéria que já tem o link, quando é repetido.
export type ErroDaTela = {
  chave: "duplicado" | "url" | "sem_permissao" | "sem_cliente" | "sumiu" | "dados" | "outro";
  id?: number;
  texto?: string; // a frase que o próprio erro traz para a tela (a fonte de exemplo do modo dev:demo, que não grava)
};

export function erroDaTela(e: unknown): ErroDaTela {
  // Só erro que não veio do banco pode trazer a própria frase: o do banco é sempre ErroDeGravacao e usa os textos da tela.
  if (!(e instanceof ErroDeGravacao) && e instanceof Error) {
    const texto = (e as { textoDaTela?: unknown }).textoDaTela;
    if (typeof texto === "string" && texto) return { chave: "outro", texto };
  }
  if (!(e instanceof ErroDeGravacao)) return { chave: "outro" };
  switch (e.codigo) {
    case "23505": {
      const m = /\bid (\d+)\b/.exec(e.detalhe ?? "");
      return m ? { chave: "duplicado", id: Number(m[1]) } : { chave: "duplicado" };
    }
    case "22023":
      return { chave: "url" };
    case "42501":
      return { chave: "sem_permissao" };
    case "23503":
      return { chave: "sem_cliente" };
    case "P0002":
      return { chave: "sumiu" };
    case "23514":
    case "22P02":
    case "22001":
      return { chave: "dados" };
    default:
      return { chave: "outro" };
  }
}

// O dia de hoje em São Paulo, AAAA-MM-DD.
export function hojeEmSaoPaulo(agora: Date = new Date()): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo", year: "numeric", month: "2-digit", day: "2-digit" }).format(agora);
}
