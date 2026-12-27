import { conferirHistorico, diaEHora, FormatoInesperado, semAcento, SEGMENTOS, UFS, type Mudanca } from "../eventos/regras";
import { ErroDeGravacao } from "../fonte";
import { ddmmaaaa, doDicionario, preencher } from "../painel/numeros";
import type { DadosDoPerfil } from "./fonteContas";
import T from "./textos.json";

// As regras da parte das contas do Porta-vozes, sem React: a conferência do que veio do banco, o que mudou numa correção, a junção com
// o que outra pessoa gravou no meio e a tradução dos erros. As frases ficam em textos.json. Nulo é sempre "não encontrado".

export interface Conta extends DadosDoPerfil {
  marca: string;
  nome: string;
  setor_na_ficha: string | null; // só a carga escreve
  conferido_em: string | null; // nulo: rascunho
  conferido_por_nome: string | null;
  versao: number;
}
export interface PortaVoz {
  id: number;
  nome: string;
  cargo: string | null;
  ativo: boolean;
}

// Os endereços: /porta-vozes/contas · /porta-vozes/contas/<marca> · /porta-vozes/contas/<marca>/corrigir
export const ENDERECO = "/porta-vozes/contas";
export type Rota = { tela: "lista" } | { tela: "conta" | "corrigir"; marca: string };
export function rotaDo(caminho: string): Rota {
  const [, , , marca = "", b] = caminho.replace(/\/+$/, "").split("/");
  if (!marca) return { tela: "lista" };
  try {
    return { tela: b === "corrigir" ? "corrigir" : "conta", marca: decodeURIComponent(marca) };
  } catch {
    return { tela: "lista" }; // endereço com % solto
  }
}
export const enderecoDa = (marca: string) => `${ENDERECO}/${encodeURIComponent(marca)}`;

/** Alguém gravou antes: nada foi gravado, e aqui vem a conta como está agora e o que mudou desde a versão que a pessoa leu. */
export class Conflito extends Error {
  constructor(
    readonly agora: Conta,
    readonly mudancas: Mudanca[],
  ) {
    super("conflito");
  }
}

// 1. O que veio do banco -----------------------------------------------------------------------------------------------

const objeto = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const textoOuNulo = (v: unknown) => v === null || typeof v === "string";
const listaOuNula = (v: unknown) => v === null || (Array.isArray(v) && v.every((x) => typeof x === "string"));

/** Coluna que não veio (undefined) é erro de formato: só o null do banco quer dizer "não encontrado". */
export function conferirContas(linhas: unknown[]): Conta[] {
  for (const l of linhas) {
    const certo =
      objeto(l) &&
      [l.marca, l.nome].every((v) => typeof v === "string" && v !== "") &&
      typeof l.versao === "number" &&
      [l.setores, l.setores_de_quem_compra, l.cidades, l.concorrentes].every(listaOuNula) &&
      [l.setor_na_ficha, l.escopo, l.quem_atende, l.conferido_em, l.conferido_por_nome].every(textoOuNulo) &&
      (l.renovacao === null || (typeof l.renovacao === "string" && /^\d{4}-\d{2}-\d{2}$/.test(l.renovacao))) &&
      (l.conferido_em === null) === (l.conferido_por_nome === null);
    if (!certo) throw new FormatoInesperado("listar_contas");
  }
  return linhas as Conta[];
}

export function conferirPortaVozes(linhas: unknown[]): PortaVoz[] {
  for (const l of linhas) {
    const certo = objeto(l) && typeof l.id === "number" && typeof l.nome === "string" && l.nome !== "" && textoOuNulo(l.cargo) && typeof l.ativo === "boolean";
    if (!certo) throw new FormatoInesperado("listar_porta_vozes");
  }
  return linhas as PortaVoz[];
}
export { conferirHistorico };

// 2. Como cada coisa aparece -------------------------------------------------------------------------------------------

export type CampoDoPerfil = keyof typeof T.campos;
export const CAMPOS = Object.keys(T.campos) as CampoDoPerfil[];

/** O valor de um campo em texto, ou null quando não foi encontrado. Os nomes dos setores têm vírgula: a lista sai com ponto e vírgula. */
export function valorDe(campo: string, v: unknown): string | null {
  if (v === null || v === undefined || v === "") return null;
  if (Array.isArray(v)) return v.length ? v.join("; ") : campo === "setores_de_quem_compra" ? T.nenhum : null;
  return campo === "renovacao" ? ddmmaaaa(String(v)) : String(v);
}
/** O que aparece no lugar do valor que falta. */
export const vazioDe = (campo: string) => (campo === "quem_atende" ? T.perfil.quem_atende_vazio : campo === "renovacao" ? T.vazia : T.vazio);

export const seloDoPerfil = (c: Conta) =>
  c.conferido_em === null ? T.perfil.nao_conferido : preencher(T.perfil.conferido, { pessoa: c.conferido_por_nome ?? T.vazio, data: diaEHora(c.conferido_em).slice(0, 10) });

/** O que uma linha da história conta. Quem conferiu já aparece em "por": dos três campos da conferência, sai uma frase só. */
export function linhasDaMudanca(m: Mudanca): string[] {
  const H = T.historico;
  const saida = m.tipo === "inclusao" ? [H.inclusao] : [];
  for (const campo of CAMPOS) {
    const c = doDicionario(m.campos, campo);
    if (c) saida.push(preencher(H.mudanca, { campo: T.campos[campo], de: valorDe(campo, c.de) ?? vazioDe(campo), para: valorDe(campo, c.para) ?? vazioDe(campo) }));
  }
  const conferencia = doDicionario(m.campos, "conferido_em");
  if (conferencia) saida.push(conferencia.para === null ? H.rascunho : H.conferido);
  return saida;
}
export const quemMudou = (m: Mudanca) => preencher(T.historico.por, { quando: diaEHora(m.quando), quem: m.por_email?.split("@")[0] ?? T.historico.ninguem });

// 3. A lista -----------------------------------------------------------------------------------------------------------

export interface Filtros {
  busca: string;
  situacao: string; // "", rascunho ou conferido
  quem: string; // "", um nome ou NINGUEM
}
export const NINGUEM = " ninguem"; // nenhum texto do banco começa com espaço
export const SEM_FILTRO: Filtros = { busca: "", situacao: "", quem: "" };
export const temFiltro = (f: Filtros) => f.busca.trim() !== "" || f.situacao !== "" || f.quem !== "";

export function filtrar(contas: Conta[], f: Filtros): Conta[] {
  const palavras = semAcento(f.busca).split(/\s+/).filter(Boolean);
  return contas.filter((c) => {
    const texto = semAcento([c.nome, ...(c.setores ?? []), ...(c.cidades ?? [])].join(" "));
    return (
      palavras.every((p) => texto.includes(p)) &&
      (f.situacao === "" || (f.situacao === "conferido") === (c.conferido_em !== null)) &&
      (f.quem === "" || (f.quem === NINGUEM ? c.quem_atende === null : c.quem_atende === f.quem))
    );
  });
}

export const quemAtende = (contas: Conta[]) =>
  [...new Set(contas.flatMap((c) => (c.quem_atende ? [c.quem_atende] : [])))].sort((a, b) => a.localeCompare(b, "pt-BR"));

// 4. A correção --------------------------------------------------------------------------------------------------------

// O que está escrito na tela. As cidades e os concorrentes vão um por linha.
export interface Rascunho {
  quem_atende: string;
  setores: string[];
  compra: string[];
  compra_nenhum: boolean;
  cidades: string;
  concorrentes: string;
  escopo: string;
  renovacao: string;
}
export const rascunhoDe = (c: Conta): Rascunho => ({
  quem_atende: c.quem_atende ?? "",
  setores: c.setores ?? [],
  compra: c.setores_de_quem_compra ?? [],
  compra_nenhum: c.setores_de_quem_compra?.length === 0,
  cidades: (c.cidades ?? []).join("\n"),
  concorrentes: (c.concorrentes ?? []).join("\n"),
  escopo: c.escopo ?? "",
  renovacao: c.renovacao ?? "",
});

// Os mesmos limites dos checks de eventos.contas.
export const LIMITES = { quem_atende: 120, cidade: 100, concorrente: 120, escopo: 1000, linhas: 50 };

const limpo = (t: string) => t.replace(/\s+/g, " ").trim();
/** As linhas preenchidas, sem repetir. */
function linhasDe(t: string): string[] {
  const vistas = new Set<string>();
  return t.split("\n").map(limpo).filter((l) => l !== "" && !vistas.has(l.toLowerCase()) && vistas.add(l.toLowerCase()));
}
/** "Recife/PE", "Recife, pe" e "Recife - PE" viram Recife/PE. Null: não dá para saber a cidade ou a UF. */
export function cidadeDe(linha: string): string | null {
  const m = /^([^/]*[^/\s,-])\s*[/,-]\s*([a-z]{2})$/i.exec(limpo(linha));
  const uf = m?.[2]!.toUpperCase();
  return m && UFS.includes(uf!) ? `${m[1]}/${uf}` : null;
}

export type Problemas = Partial<Record<keyof DadosDoPerfil, string>>;
export type Conferencia = { ok: true; dados: DadosDoPerfil } | { ok: false; problemas: Problemas };

/** Confere antes de mandar. "dataPelaMetade": o navegador entrega vazia a data digitada pela metade, e sem isto ela seria apagada.
 * "semSetor": a conta pode continuar sem setor, porque só muda quem atende. */
export function conferir(r: Rascunho, dataPelaMetade = false, semSetor = false): Conferencia {
  const P = T.formulario.problemas;
  const problemas: Problemas = {};
  if (!r.setores.length && !semSetor) problemas.setores = T.perfil.sem_setor;
  const texto = (c: "quem_atende" | "escopo"): string | null => {
    const v = limpo(r[c]);
    if (v.length > LIMITES[c]) problemas[c] = P.longo;
    return v || null;
  };
  const lista = (c: "cidades" | "concorrentes", tamanho: number): string[] | null => {
    const itens = linhasDe(r[c]);
    if (itens.length > LIMITES.linhas) problemas[c] = preencher(P.muitas, { n: String(LIMITES.linhas) });
    else if (itens.some((i) => i.length > tamanho)) problemas[c] = P.longo;
    return itens.length ? itens : null;
  };
  let cidades = lista("cidades", LIMITES.cidade);
  if (cidades && !problemas.cidades) {
    const errada = cidades.find((l) => cidadeDe(l) === null);
    if (errada) problemas.cidades = preencher(P.cidade, { linha: errada });
    else cidades = linhasDe(cidades.map(cidadeDe).join("\n"));
  }
  if (dataPelaMetade || (r.renovacao && (r.renovacao < "2020-01-01" || r.renovacao > "2039-12-31"))) problemas.renovacao = P.data;
  const dados: DadosDoPerfil = {
    quem_atende: texto("quem_atende"),
    setores: r.setores.length ? naOrdem(r.setores) : null,
    setores_de_quem_compra: r.compra.length ? naOrdem(r.compra) : r.compra_nenhum ? [] : null,
    cidades,
    concorrentes: lista("concorrentes", LIMITES.concorrente),
    escopo: texto("escopo"),
    renovacao: r.renovacao || null,
  };
  return Object.keys(problemas).length ? { ok: false, problemas } : { ok: true, dados };
}
const naOrdem = (setores: string[]) => SEGMENTOS.filter((s) => setores.includes(s));

const igual = (campo: string, a: unknown, b: unknown) => {
  const chave = (v: unknown) => JSON.stringify(Array.isArray(v) && campo.startsWith("setores") ? [...v].sort() : v);
  return chave(a) === chave(b);
};

/** Só o que mudou vai ao banco: o resto do perfil não é decisão de quem corrigiu. */
export const oQueMudou = (antes: Conta, dados: DadosDoPerfil): Partial<DadosDoPerfil> =>
  Object.fromEntries(Object.entries(dados).filter(([k, v]) => !igual(k, antes[k as keyof DadosDoPerfil], v)));

// Os campos da tela que guardam cada campo do banco.
const DA_TELA: Record<keyof DadosDoPerfil, Array<keyof Rascunho>> = {
  quem_atende: ["quem_atende"], setores: ["setores"], setores_de_quem_compra: ["compra", "compra_nenhum"], cidades: ["cidades"],
  concorrentes: ["concorrentes"], escopo: ["escopo"], renovacao: ["renovacao"],
};
export const mexido = (r: Rascunho, antes: Conta, campo: keyof DadosDoPerfil) => DA_TELA[campo].some((k) => !igual("setores", r[k], rascunhoDe(antes)[k]));
export const temMudanca = (r: Rascunho, antes: Conta) => (Object.keys(DA_TELA) as Array<keyof DadosDoPerfil>).some((c) => mexido(r, antes, c));

/** Só mudou quem atende. Isso não confere o perfil, e o banco aceita mesmo na conta que ainda está sem setor. */
export const soQuemAtende = (r: Rascunho, antes: Conta) =>
  mexido(r, antes, "quem_atende") && !(Object.keys(DA_TELA) as Array<keyof DadosDoPerfil>).some((c) => c !== "quem_atende" && mexido(r, antes, c));

/** Outra pessoa gravou no meio: o que a pessoa escreveu fica, e o resto passa a mostrar o valor novo. "nosDois" são os campos que as
 * duas mudaram, para valores diferentes. */
export function juntar(r: Rascunho, antes: Conta, agora: Conta): { rascunho: Rascunho; nosDois: Array<keyof DadosDoPerfil> } {
  const novo = rascunhoDe(agora);
  const saida: Rascunho = { ...r };
  const nosDois: Array<keyof DadosDoPerfil> = [];
  for (const campo of Object.keys(DA_TELA) as Array<keyof DadosDoPerfil>) {
    if (!mexido(r, antes, campo)) Object.assign(saida, Object.fromEntries(DA_TELA[campo].map((k) => [k, novo[k]])));
    else if (!igual(campo, antes[campo], agora[campo]) && mexido(r, agora, campo)) nosDois.push(campo);
  }
  return { rascunho: saida, nosDois };
}

// 5. Erros -------------------------------------------------------------------------------------------------------------

const codigoDe = (e: unknown) => (e instanceof ErroDeGravacao ? e.codigo : undefined);
/** Alguém, ou a carga, mudou o perfil depois da versão que a tela leu. */
export const eConflito = (e: unknown) => codigoDe(e) === "PT409";
/** O cadastro não existe mais: a lista na tela está velha. */
export const sumiu = (e: unknown) => codigoDe(e) === "P0002";

/** O erro da gravação do perfil em português. Código que a tela não conhece vira a frase geral, e nunca o texto do banco. */
export function fraseDoErro(e: unknown): string {
  const E = T.erros;
  const codigo = codigoDe(e);
  if (codigo === "42501") return E.sem_acesso;
  if (sumiu(e)) return E.sumiu;
  if (eConflito(e)) return E.conflito_sem_leitura;
  if (codigo === "23514" || codigo?.startsWith("22")) return E.regra;
  return codigo === "PGRST106" || codigo === "PGRST202" ? E.nao_ligado : E.geral;
}

/** O erro da gravação de um porta-voz. O nome repetido traz o id de quem já está na lista, quando o banco diz. */
export function erroDePessoa(e: unknown): { frase: string; repetida?: true; id?: number } {
  const codigo = codigoDe(e);
  if (codigo === "23505") {
    const id = /^id (\d+)$/.exec((e as ErroDeGravacao).detalhe ?? "")?.[1];
    return { frase: T.pessoas.repetida, repetida: true, ...(id ? { id: Number(id) } : {}) };
  }
  return { frase: codigo === "P0002" ? T.pessoas.sumiu : fraseDoErro(e) };
}
