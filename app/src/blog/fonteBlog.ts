import type { IndiceDoSite } from "./checagem/regras.mjs";
import { ErroDeGravacao, ErroDeLeitura } from "../fonte";
import { supabase } from "../supabase";

// De onde o módulo Blog lê e onde grava: só as funções do esquema blog (migração saas_blog_1), mais o arquivo da imagem, o
// índice do site e a busca nos textos no ar (saas_blog_2). Tudo vale só para membro; as regras de publicar são do banco.

export type TipoDeTexto = "definicao" | "metodo" | "comparacao" | "lista" | "opiniao" | "historia_de_cliente" | "noticia_da_casa";
export type Modo = "texto" | "correcao";
export type Decisao = "novo" | "atualizar" | "juntar";

export interface Pergunta { pergunta: string; resposta: string }

/** O máximo de textos que o banco devolve numa busca. */
export const LIMITE_DA_BUSCA = 100;

// Os campos que a tela edita. Nulo é vazio; autor nulo quer dizer que a MOTIM assina.
export interface Campos {
  titulo: string | null;
  titulo_seo: string | null;
  descricao: string | null;
  resumo: string | null;
  corpo: string | null;
  imagem: string | null;
  imagem_descricao: string | null;
  grupo: string | null;
  guia: string | null;
  servico: string | null;
  autor: string | null;
  faq: Pergunta[] | null;
  teve_ia: boolean | null;
  relacao_comercial: string | null;
}

export interface Versao extends Omit<Campos, "corpo"> {
  id: number;
  numero: number;
  revisao: number;
  origem: "editor" | "importada" | "link";
  base_no_ar: number | null;
  conteudo_sha256: string;
  criada_por: string | null;
  criada_em: string;
  salva_em: string;
  congelada_em: string | null;
}
export type VersaoInteira = Versao & Campos;
export type VersaoDaLista = Versao & { atual: boolean; no_ar: boolean };

export interface CamposDaFicha {
  titulo_provisorio: string | null;
  perguntas: string[];
  termo_principal: string | null;
  tipo_texto: TipoDeTexto | null;
  natureza: "novo" | "atualizacao" | null;
  leitor: string | null;
  momento: string | null;
  pagina_principal: string | null;
  pagina_destino: string | null;
  angulo: string | null;
  prova: string | null;
  por_que_agora: string | null;
  data_prevista: string | null;
}
export interface Ficha extends CamposDaFicha {
  id: number;
  decisao: Decisao | null;
  texto: number | null;
  texto_nasceu_daqui: boolean;
  fechada_em: string | null;
  falta: string[];
  completa: boolean;
}

export interface Pedido {
  id: number;
  tipo: "publicar" | "atualizar";
  modo: Modo;
  situacao: "na_fila" | "publicando" | "no_ar" | "falhou";
  pedido_por: string;
  pedido_em: string;
  motivo_falha: string | null;
  iniciado_em: string | null;
  concluido_em: string | null; // em "no_ar", quando foi gravado no site
  confirmado_em: string | null; // nulo em "no_ar": gravado no site, e a página ainda não foi vista
  aviso: string | null; // por que a página ainda não foi confirmada
}

export interface TextoDaLista {
  id: number;
  endereco: string | null;
  situacao: "rascunho" | "no_ar";
  publicado: string | null;
  atualizado: string | null;
  titulo: string | null;
  descricao: string | null;
  salva_em: string | null;
  salva_por: string | null;
  tem_mudanca_a_publicar: boolean;
  conferir_com_o_site: boolean;
  ficha: { id: number; tipo_texto: TipoDeTexto | null; termo_principal: string | null; perguntas: string[]; aberta: boolean } | null;
  pedido: Pick<Pedido, "id" | "situacao" | "motivo_falha"> | null;
  editando: string[];
}

export type OrigemDaImagem = "propria" | "cliente" | "veiculo" | "banco_de_imagens" | "ia" | "outra";
export interface Imagem {
  id: number;
  caminho: string;
  descricao: string | null;
  origem_tipo: OrigemDaImagem | null;
  origem: string | null;
  largura: number | null;
  altura: number | null;
  sha256: string | null;
  tipo_mime: string | null;
}
export interface Presente { email: string; desde: string }

export interface TextoAberto {
  texto: {
    id: number;
    endereco: string | null;
    origem: "saas" | "site";
    situacao: "rascunho" | "no_ar";
    publicado: string | null;
    hora: string | null;
    atualizado: string | null;
    versao_atual: number;
    versao_no_ar: number | null;
    conferir_com_o_site: boolean;
  };
  versao: VersaoInteira;
  no_ar: Versao | null;
  base_desatualizada: boolean;
  ficha: Ficha | null;
  autorizacoes: { id: number; autor: string; ok_de: string; ok_em: string }[];
  imagens: Imagem[];
  pedido: Pedido | null;
  editando: Presente[];
}

export interface LinkDoTexto {
  id: number;
  sentido: "sai" | "entra";
  de_texto: number;
  de_endereco: string | null;
  para_texto: number | null;
  ancora: string | null;
  trecho_antes: string | null;
  trecho_depois: string | null;
  situacao: "sugerido" | "aceito" | "recusado";
  aplicado_em: string | null;
  vai_na_publicacao: boolean;
}
export interface LinkASugerir {
  de_texto: number;
  para_texto: number;
  ancora: string;
  trecho_antes: string;
  trecho_depois: string;
  frase_nova: boolean;
  por_maquina: boolean;
}

export type FonteDoNumero = "publica" | "propria" | "cliente";
export interface CamposDoNumero {
  valor: string;
  exemplo_de_conta: boolean;
  fonte_tipo: FonteDoNumero | null;
  fonte_nome: string | null;
  fonte_url: string | null;
  periodo: string | null;
  autorizado_por: string | null;
  autorizado_em: string | null;
}
export interface Numero extends CamposDoNumero {
  id: number;
  falta: string[];
  usos: { id: number; texto: number; endereco: string | null; onde: string }[];
}

export interface ItemGravado { tipo: "maquina" | "leitura"; nivel: "barra" | "avisa" | "informa" | null; codigo: string; onde: string; detalhe: string }
export interface Gravado { versao: number; numero: number; revisao: number; nova: boolean }
export interface TextoNoAr { id: number; endereco: string; titulo: string; corpo: string }
export interface ArquivoDeImagem { bytes: Uint8Array<ArrayBuffer>; sha256: string; tipo_mime: string }

export interface FonteDoBlog {
  listarTextos(): Promise<TextoDaLista[]>;
  lerTexto(id: number): Promise<TextoAberto>;
  listarVersoes(texto: number): Promise<VersaoDaLista[]>;
  lerVersao(versao: number): Promise<VersaoInteira>;
  listarFichas(): Promise<Ficha[]>;
  lerFicha(id: number): Promise<Ficha>;
  listarLinks(texto: number): Promise<LinkDoTexto[]>;
  listarNumeros(texto: number): Promise<Numero[]>;
  // O índice do site, que a checagem consulta; nulo enquanto ninguém o gravou.
  lerIndice(): Promise<IndiceDoSite | null>;
  // Textos no ar que citam o termo, com o corpo.
  /** Os textos no ar, do mais novo ao mais antigo, cujo corpo tem o termo. O termo vai como está no HTML (termoNoCorpo). */
  buscarNoAr(termo: string): Promise<TextoNoAr[]>;

  salvarFicha(id: number | null, campos: CamposDaFicha): Promise<number>;
  decidirParecido(ficha: number, decisao: Decisao, texto: number | null, parecidos: { id: number; titulo: string }[]): Promise<void>;
  descartarFicha(ficha: number): Promise<void>;
  // O texto nasce vazio, sem o título provisório da ficha.
  criarTexto(ficha: number): Promise<{ texto: number; versao: number; revisao: number }>;
  definirEndereco(texto: number, endereco: string): Promise<void>;
  // Conflito com outra gravação é ErroDeGravacao MB020.
  salvarRascunho(texto: number, versao: number, revisao: number, campos: Partial<Campos>, novaVersao?: boolean, trouxeONoAr?: number | null): Promise<Gravado>;
  registrarOk(texto: number, autor: string, de: string, em: string): Promise<void>;
  marcarPresenca(texto: number): Promise<Presente[]>;
  sairDoTexto(texto: number): Promise<void>;
  // Guarda o arquivo e registra a imagem no texto.
  enviarImagem(texto: number, arquivo: ArquivoDeImagem, dados: Omit<Imagem, "id" | "sha256" | "tipo_mime">): Promise<number>;
  corrigirImagem(imagem: number, dados: Pick<Imagem, "descricao" | "origem_tipo" | "origem">): Promise<void>;
  removerImagem(imagem: number): Promise<void>;
  baixarImagem(texto: number, imagem: Pick<Imagem, "sha256" | "tipo_mime">): Promise<Blob | null>;
  salvarNumero(id: number | null, campos: CamposDoNumero): Promise<number>;
  usarNumero(numero: number, texto: number): Promise<void>;
  sugerirLink(link: LinkASugerir): Promise<number>;
  decidirLink(link: number, aceita: boolean): Promise<void>;
  registrarChecagem(versao: number, revisao: number, modo: Modo, regras: string, itens: ItemGravado[]): Promise<number>;
  assinarLeitura(checagem: number, codigos: string[], nome: string): Promise<void>;
  pedirPublicacao(texto: number, versao: number, modo: Modo, oQueMudou: string | null): Promise<void>;
  cancelarPedido(pedido: number): Promise<void>;
  /** Chama o robô que leva a fila ao site. O pedido já está guardado: se a chamada falhar, dá para chamar de novo. */
  chamarRobo(): Promise<void>;
}

const BALDE = "blog-imagens";
const EXTENSAO: Record<string, string> = { "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "image/avif": "avif", "image/gif": "gif" };
export const TIPOS_DE_IMAGEM = Object.keys(EXTENSAO);
export const extensaoDe = (tipo: string) => EXTENSAO[tipo] ?? "";
const objeto = (texto: number, i: { sha256: string | null; tipo_mime: string | null }) => `${texto}/${i.sha256}.${extensaoDe(i.tipo_mime ?? "")}`;

async function pedir(funcao: string, args: object): Promise<{ data: unknown; error: { message: string; code?: string; details?: string | null } | null }> {
  return supabase().schema("blog").rpc(funcao, args);
}
async function ler<T>(funcao: string, args: object = {}): Promise<T> {
  const { data, error } = await pedir(funcao, args);
  if (error) throw new ErroDeLeitura(error.message, error.code);
  return data as T;
}
async function gravar<T = void>(funcao: string, args: object): Promise<T> {
  const { data, error } = await pedir(funcao, args);
  if (error) throw new ErroDeGravacao(error.message, error.code, error.details ?? undefined);
  return data as T;
}

export const blogSupabase: FonteDoBlog = {
  listarTextos: () => ler("listar_textos"),
  lerTexto: (id) => ler("ler_texto", { p_texto: id }),
  listarVersoes: (texto) => ler("listar_versoes", { p_texto: texto }),
  lerVersao: (versao) => ler("ler_versao", { p_versao: versao }),
  listarFichas: () => ler("listar_fichas"),
  lerFicha: (id) => ler("ler_ficha", { p_ficha: id }),
  listarLinks: (texto) => ler("listar_links", { p_texto: texto }),
  listarNumeros: (texto) => ler("listar_numeros", { p_texto: texto }),
  lerIndice: async () => (await ler<{ indice: IndiceDoSite } | null>("ler_indice_do_site"))?.indice ?? null,
  buscarNoAr: (termo) => ler("buscar_no_ar", { p_termo: termo, p_limite: LIMITE_DA_BUSCA }),

  salvarFicha: (id, campos) => gravar("salvar_ficha", { p_id: id, p_campos: campos }),
  decidirParecido: (ficha, decisao, texto, parecidos) =>
    gravar("registrar_decisao_parecido", { p_ficha: ficha, p_decisao: decisao, p_texto: texto, p_parecidos: parecidos }),
  descartarFicha: (ficha) => gravar("descartar_ficha", { p_ficha: ficha }),
  criarTexto: (ficha) => gravar("criar_texto", { p_ficha: ficha }),
  definirEndereco: (texto, endereco) => gravar("definir_endereco", { p_texto: texto, p_endereco: endereco }),
  salvarRascunho: (texto, versao, revisao, campos, novaVersao = false, trouxeONoAr = null) =>
    gravar("salvar_rascunho", { p_texto: texto, p_versao: versao, p_revisao: revisao, p_campos: campos, p_nova_versao: novaVersao, p_trouxe_o_no_ar: trouxeONoAr }),
  registrarOk: (texto, autor, de, em) => gravar("registrar_ok_de_autoria", { p_texto: texto, p_autor: autor, p_ok_de: de, p_ok_em: em }),
  marcarPresenca: (texto) => gravar("marcar_presenca", { p_texto: texto }),
  sairDoTexto: (texto) => gravar("sair_do_texto", { p_texto: texto }),
  async enviarImagem(texto, arquivo, dados) {
    const { error } = await supabase()
      .storage.from(BALDE)
      .upload(objeto(texto, arquivo), new Blob([arquivo.bytes], { type: arquivo.tipo_mime }), { contentType: arquivo.tipo_mime, upsert: false });
    // O nome vem do conteúdo: arquivo que já está lá é o mesmo, de um envio anterior.
    if (error && !/exists|duplicate/i.test(error.message)) throw new ErroDeGravacao(error.message, "IMAGEM");
    return gravar("registrar_imagem", {
      p_texto: texto,
      p_campos: { ...dados, sha256: arquivo.sha256, tipo_mime: arquivo.tipo_mime, bytes: arquivo.bytes.length },
    });
  },
  corrigirImagem: (imagem, dados) => gravar("corrigir_imagem", { p_imagem: imagem, p_campos: dados }),
  removerImagem: (imagem) => gravar("remover_imagem", { p_imagem: imagem }),
  async baixarImagem(texto, imagem) {
    if (!imagem.sha256 || !imagem.tipo_mime) return null;
    const { data, error } = await supabase().storage.from(BALDE).download(objeto(texto, imagem));
    return error ? null : data;
  },
  salvarNumero: (id, campos) => gravar("salvar_numero", { p_id: id, p_campos: campos }),
  usarNumero: (numero, texto) => gravar("usar_numero", { p_numero: numero, p_texto: texto }),
  sugerirLink: (link) => gravar("sugerir_link", { p_campos: link }),
  decidirLink: (link, aceita) => gravar("decidir_link", { p_link: link, p_aceita: aceita }),
  registrarChecagem: (versao, revisao, modo, regras, itens) =>
    gravar("registrar_checagem", { p_versao: versao, p_revisao: revisao, p_modo: modo, p_regras: regras, p_itens: itens }),
  assinarLeitura: (checagem, codigos, nome) => gravar("assinar_leitura", { p_checagem: checagem, p_codigos: codigos, p_nome: nome }),
  pedirPublicacao: (texto, versao, modo, oQueMudou) =>
    gravar("pedir_publicacao", { p_texto: texto, p_versao: versao, p_modo: modo, p_o_que_mudou: oQueMudou }),
  cancelarPedido: (pedido) => gravar("cancelar_pedido", { p_pedido: pedido }),
  async chamarRobo() {
    const { error } = await supabase().functions.invoke("blog-publicar", { method: "POST" });
    if (error) throw new ErroDeGravacao("blog-publicar", "ROBO");
  },
};
