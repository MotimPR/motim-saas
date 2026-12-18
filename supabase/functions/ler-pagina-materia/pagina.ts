// O que a leitura tira da página (MOT-482): título, nome do site e data de publicação. Só esses três textos saem
// daqui; o HTML não vai para log nem para a resposta. Tudo em tempo linear no tamanho da página: busca de texto com
// indexOf, sem expressão regular que volte atrás sobre o HTML inteiro (a mesma preocupação do _trecho_do_titulo da
// checagem).

export interface Metadados {
  titulo: string | null;
  site: string | null;
  publicado_em: string | null; // AAAA-MM-DD, no dia de São Paulo
}

const TETO_TEXTO = 1_000_000; // os metadados ficam no <head>; o resto da página não é lido
const TETO_ATRIBUTOS = 4_000; // tamanho máximo de uma tag <meta> lida
const TETO_JSON_LD = 200_000;
const TETO_BLOCOS_JSON_LD = 20;

// O texto da página no charset que o cabeçalho ou a própria página dizem; sem charset conhecido, utf-8.
export function textoDaPagina(corpo: Uint8Array, tipo: string): string {
  const pedaco = corpo.subarray(0, TETO_TEXTO);
  let charset = /charset=["']?([\w.:-]+)/i.exec(tipo)?.[1];
  if (!charset) {
    const inicio = new TextDecoder("latin1").decode(pedaco.subarray(0, 4096));
    charset = /<meta[^>]{0,200}charset=["']?([\w.:-]+)/i.exec(inicio)?.[1];
  }
  try {
    return new TextDecoder(charset ?? "utf-8").decode(pedaco);
  } catch {
    return new TextDecoder("utf-8").decode(pedaco);
  }
}

const ENTIDADES: Record<string, string> = {
  amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", ndash: "–", mdash: "—", hellip: "…",
  lsquo: "‘", rsquo: "’", ldquo: "“", rdquo: "”", laquo: "«", raquo: "»", ordm: "º", ordf: "ª", deg: "°",
  aacute: "á", Aacute: "Á", agrave: "à", Agrave: "À", acirc: "â", Acirc: "Â", atilde: "ã", Atilde: "Ã", auml: "ä",
  eacute: "é", Eacute: "É", egrave: "è", ecirc: "ê", Ecirc: "Ê", euml: "ë",
  iacute: "í", Iacute: "Í", icirc: "î", iuml: "ï",
  oacute: "ó", Oacute: "Ó", ocirc: "ô", Ocirc: "Ô", otilde: "õ", Otilde: "Õ", ouml: "ö",
  uacute: "ú", Uacute: "Ú", ucirc: "û", uuml: "ü", Uuml: "Ü",
  ccedil: "ç", Ccedil: "Ç", ntilde: "ñ", Ntilde: "Ñ",
};

export function desentidade(s: string): string {
  return s.replace(/&(#x[0-9a-f]{1,6}|#\d{1,7}|[a-z]{2,8});/gi, (inteira, nome: string) => {
    if (nome[0] === "#") {
      const n = nome[1] === "x" || nome[1] === "X" ? parseInt(nome.slice(2), 16) : parseInt(nome.slice(1), 10);
      return n > 0 && n <= 0x10ffff && !(n >= 0xd800 && n <= 0xdfff) ? String.fromCodePoint(n) : " ";
    }
    return ENTIDADES[nome] ?? inteira;
  });
}

// Sem caractere de controle, sem espaço repetido, até "max" caracteres.
export function limpa(s: string, max = 1000): string | null {
  // deno-lint-ignore no-control-regex
  const t = desentidade(s).replace(/[\u0000-\u001f\u007f\ud800-\udfff]/g, " ").replace(/\s+/g, " ").trim();
  return t ? t.slice(0, max) : null;
}

// Os atributos de uma tag ("<meta a="b" c='d' e=f>"), com o nome em minúscula.
export function atributos(tag: string): Map<string, string> {
  const m = new Map<string, string>();
  const re = /([a-zA-Z_:][-\w:.]*)\s*(?:=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?/g;
  let r: RegExpExecArray | null;
  const corpo = tag.replace(/^<\w+/, "");
  while ((r = re.exec(corpo)) !== null) {
    const nome = r[1].toLowerCase();
    if (!m.has(nome)) m.set(nome, r[2] ?? r[3] ?? r[4] ?? "");
  }
  return m;
}

// As tags <meta> da página: chave (property, name ou itemprop, em minúscula) -> content, a primeira de cada chave.
export function metas(texto: string): Map<string, string> {
  const baixo = texto.toLowerCase();
  const achadas = new Map<string, string>();
  let i = baixo.indexOf("<meta");
  while (i >= 0) {
    const fim = baixo.indexOf(">", i);
    if (fim < 0) break;
    if (fim - i <= TETO_ATRIBUTOS) {
      const a = atributos(texto.slice(i, fim + 1));
      const conteudo = a.get("content");
      if (conteudo !== undefined) {
        for (const chave of ["property", "name", "itemprop"]) {
          const v = a.get(chave)?.trim().toLowerCase();
          if (v && !achadas.has(v)) achadas.set(v, conteudo);
        }
      }
    }
    i = baixo.indexOf("<meta", fim);
  }
  return achadas;
}

// O que está entre a primeira <title ...> e o </title seguinte.
export function trechoDoTitulo(texto: string): string | null {
  const baixo = texto.toLowerCase();
  let inicio = baixo.indexOf("<title");
  while (inicio >= 0) {
    const seguinte = baixo[inicio + 6];
    if (seguinte === ">" || seguinte === " " || seguinte === "\t" || seguinte === "\n" || seguinte === "\r") {
      const abre = baixo.indexOf(">", inicio);
      if (abre < 0) return null;
      const fecha = baixo.indexOf("</title", abre);
      if (fecha < 0) return null;
      return texto.slice(abre + 1, fecha);
    }
    inicio = baixo.indexOf("<title", inicio + 6);
  }
  return null;
}

// As datas de publicação que os blocos JSON-LD trazem (datePublished), na ordem em que aparecem.
export function datasDoJsonLd(texto: string): string[] {
  return doJsonLd(texto).datas;
}

// O que os blocos JSON-LD trazem: datas de publicação (datePublished) e títulos (headline), na ordem em que aparecem.
export function doJsonLd(texto: string): { datas: string[]; titulos: string[] } {
  const baixo = texto.toLowerCase();
  const achado = { datas: [] as string[], titulos: [] as string[] };
  let i = baixo.indexOf("application/ld+json");
  let blocos = 0;
  while (i >= 0 && blocos < TETO_BLOCOS_JSON_LD) {
    blocos++;
    const abre = baixo.indexOf(">", i);
    const fecha = abre < 0 ? -1 : baixo.indexOf("</script", abre);
    if (abre < 0 || fecha < 0) break;
    if (fecha - abre <= TETO_JSON_LD) {
      try {
        procurar(JSON.parse(texto.slice(abre + 1, fecha)), achado, 0, { nos: 0 });
      } catch {
        // JSON quebrado na página: ignora o bloco.
      }
    }
    i = baixo.indexOf("application/ld+json", fecha);
  }
  return achado;
}

function procurar(no: unknown, achado: { datas: string[]; titulos: string[] }, profundidade: number, conta: { nos: number }): void {
  if (profundidade > 8 || ++conta.nos > 5000 || no === null || typeof no !== "object") return;
  if (Array.isArray(no)) {
    for (const x of no) procurar(x, achado, profundidade + 1, conta);
    return;
  }
  const o = no as Record<string, unknown>;
  if (typeof o.datePublished === "string") achado.datas.push(o.datePublished);
  if (typeof o.headline === "string") achado.titulos.push(o.headline);
  for (const v of Object.values(o)) if (v && typeof v === "object") procurar(v, achado, profundidade + 1, conta);
}

// A data das tags marcadas com itemprop="datePublished" que não são <meta> (por exemplo <time itemprop="datePublished"
// datetime="...">): o atributo datetime ou content.
export function datasDeItemprop(texto: string): string[] {
  const baixo = texto.toLowerCase();
  const datas: string[] = [];
  let i = baixo.indexOf("datepublished");
  let vistas = 0;
  while (i >= 0 && vistas++ < 50) {
    const janela = Math.max(0, i - TETO_ATRIBUTOS);
    const dentro = baixo.slice(janela, i).lastIndexOf("<");
    const abre = dentro < 0 ? -1 : janela + dentro;
    const fecha = baixo.indexOf(">", i);
    if (abre >= 0 && fecha > i && i - abre <= TETO_ATRIBUTOS && fecha - i <= TETO_ATRIBUTOS && !baixo.slice(abre, i).includes(">")) {
      const a = atributos(texto.slice(abre, fecha + 1));
      if (a.get("itemprop")?.toLowerCase() === "datepublished") {
        const v = a.get("datetime") ?? a.get("content");
        if (v) datas.push(v);
      }
    }
    i = baixo.indexOf("datepublished", i + 13);
  }
  return datas;
}

// Título que é modelo de plugin de SEO não preenchido ("#post_title #separator_sa", "%%title%%", "{{titulo}}").
export function tituloModelo(t: string): boolean {
  return /#post_title|#separator_sa|#site_title|%%[a-z_]+%%|\{\{[^}]*\}\}/i.test(t);
}

const DIA_SP = new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo", year: "numeric", month: "2-digit", day: "2-digit" });

// A data no dia de São Paulo (AAAA-MM-DD). Aceita ISO com hora e fuso, ISO só com o dia e DD/MM/AAAA. Data antes de
// 1990 ou depois de "hoje" (mais um dia de folga para fuso) não serve: null.
export function diaDe(valor: string, agora: Date = new Date()): string | null {
  const v = valor.trim();
  let dia: string | null = null;
  const soDia = /^(\d{4})-(\d{2})-(\d{2})$/.exec(v);
  const br = /^(\d{1,2})\/(\d{1,2})\/(\d{4})/.exec(v);
  if (soDia) dia = `${soDia[1]}-${soDia[2]}-${soDia[3]}`;
  else if (br) dia = `${br[3]}-${br[2].padStart(2, "0")}-${br[1].padStart(2, "0")}`;
  else if (/^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}/.test(v)) {
    const d = new Date(v.replace(" ", "T"));
    if (!Number.isNaN(d.getTime())) dia = DIA_SP.format(d);
  }
  if (!dia || !/^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/.test(dia)) return null;
  const conferida = new Date(dia + "T12:00:00Z");
  if (Number.isNaN(conferida.getTime()) || conferida.toISOString().slice(0, 10) !== dia) return null; // 30/02 etc.
  const amanha = DIA_SP.format(new Date(agora.getTime() + 86_400_000));
  if (dia < "1990-01-01" || dia > amanha) return null;
  return dia;
}

const CHAVES_DE_DATA = [
  "article:published_time",
  "og:article:published_time",
  "datepublished",
  "publishdate",
  "pubdate",
  "publish-date",
  "parsely-pub-date",
  "sailthru.date",
  "dc.date.issued",
  "dcterms.created",
  "date",
];

// Tira do título o nome do site no fim ("Matéria | Veículo", "Matéria - Veículo"), também quando o fim é parte do nome
// do site ("Matéria | Agrolink" com o site "Portal Agrolink").
function semSiteNoFim(titulo: string, site: string | null): string {
  if (!site) return titulo;
  const nome = site.toLowerCase();
  for (const sep of [" | ", " - ", " – ", " — ", " :: "]) {
    const corte = titulo.lastIndexOf(sep);
    if (corte <= 0) continue;
    const fim = titulo.slice(corte + sep.length).trim().toLowerCase();
    if (fim.length >= 3 && nome.includes(fim)) return titulo.slice(0, corte).trim();
  }
  return titulo;
}

export function metadados(texto: string, agora: Date = new Date()): Metadados {
  const m = metas(texto);
  const site = limpa(m.get("og:site_name") ?? m.get("application-name") ?? "", 200);
  const jsonLd = doJsonLd(texto);
  // O primeiro título que não está vazio nem é modelo de plugin: og:title, twitter:title, <title>, headline do JSON-LD.
  const candidatos = [m.get("og:title"), m.get("twitter:title"), trechoDoTitulo(texto), ...jsonLd.titulos];
  let bruto: string | null = null;
  for (const c of candidatos) {
    const t = c === undefined || c === null ? null : limpa(c);
    if (t && !tituloModelo(t)) {
      bruto = t;
      break;
    }
  }
  const titulo = bruto ? semSiteNoFim(bruto, site) : null;
  let publicado_em: string | null = null;
  for (const chave of CHAVES_DE_DATA) {
    const v = m.get(chave);
    if (v && (publicado_em = diaDe(v, agora))) break;
  }
  if (!publicado_em) {
    for (const v of [...jsonLd.datas, ...datasDeItemprop(texto)]) if ((publicado_em = diaDe(v, agora))) break;
  }
  return { titulo, site, publicado_em };
}
