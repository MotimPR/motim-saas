export type Nivel = "barra" | "avisa" | "informa" | "leitura";
export interface Item { nivel: Nivel; regra: string; mensagem: string; chave: string; trecho?: string; antigo?: boolean }
export interface PostDoSite {
  titulo: string; tituloSeo?: string; descricao: string; resumo?: string; corpo: string; imagem?: string; capaAlt?: string;
  publicado?: string; hora?: string; atualizado?: string; grupo?: string; guia?: string; servico?: string; autor?: string;
  faq?: { pergunta: string; resposta: string }[];
}
export interface IndiceDoSite {
  versao?: number;
  rotas: string[];
  posts: { slug: string; titulo: string; tituloSeo?: string; descricao?: string; publicado?: string; atualizado?: string; links?: string[] }[];
  paginas?: { rota: string; titulo: string }[];
  guias?: string[]; servicos?: string[]; cases?: string[]; autores?: string[];
  redirecionados?: Record<string, string>;
  arquivos?: string[];
}
export interface FichaDaChecagem {
  tipo?: string;
  provas?: { numero?: string; trecho?: string; fonte?: string; case?: boolean; autorizada?: boolean }[];
  exemplos?: string[];
  imagens?: Record<string, string>;
  entradas?: string[];
  linksPagos?: string[];
  relacaoComercial?: boolean;
  autorOk?: boolean;
}
export interface Resultado { versao: number; situacao: string; barrado: boolean; itens: Item[] }
export const VERSAO: number;
export const TIPOS: Record<string, string>;
export function chaveDoNumero(n: string): string;
export function numerosDoTexto(t: string): { numero: string; chave: string; trecho: string }[];
export function checar(entrada: {
  slug: string; post: PostDoSite; site: IndiceDoSite; situacao: "novo" | "atualizacao" | "correcao"; anterior?: PostDoSite;
  ficha?: FichaDaChecagem; medidas?: Record<string, { largura: number; altura: number }>; hoje?: string;
}): Resultado;
