// O robots.txt (RFC 9309) para a leitura de uma página (MOT-482). Vale o grupo do nosso robô (MotimNews) quando houver,
// senão o grupo "*". Dentro do grupo, ganha a regra de caminho mais longo; empate, Allow. "*" casa qualquer sequência e
// "$" no fim prende ao fim do caminho. Sem grupo que nos atinja, tudo liberado. O /robots.txt em si é sempre liberado.

interface Regra {
  permite: boolean;
  padrao: string;
}

export interface Robots {
  permite(caminho: string): boolean;
}

const TETO_LINHAS = 20_000;
// Tetos contra robots.txt hostil (pré-revisão do MOT-482): regras guardadas e tamanho de cada padrão.
const TETO_REGRAS = 2_000;
const TETO_PADRAO = 500;

export function lerRobots(texto: string, robo: string): Robots {
  const nosso = robo.toLowerCase();
  const grupos: { agentes: string[]; regras: Regra[] }[] = [];
  let atual: { agentes: string[]; regras: Regra[] } | null = null;
  let ultimaFoiAgente = false;
  const linhas = texto.split(/\r\n|\r|\n/, TETO_LINHAS);
  for (const bruta of linhas) {
    const linha = bruta.replace(/#.*$/, "").trim();
    const doisPontos = linha.indexOf(":");
    if (doisPontos <= 0) continue;
    const chave = linha.slice(0, doisPontos).trim().toLowerCase();
    const valor = linha.slice(doisPontos + 1).trim();
    if (chave === "user-agent") {
      if (!atual || !ultimaFoiAgente) {
        atual = { agentes: [], regras: [] };
        grupos.push(atual);
      }
      atual.agentes.push(valor.toLowerCase());
      ultimaFoiAgente = true;
    } else if (chave === "allow" || chave === "disallow") {
      ultimaFoiAgente = false;
      if (!atual) continue;
      if (chave === "disallow" && valor === "") continue; // Disallow vazio = nada proibido
      if (valor.length > TETO_PADRAO || atual.regras.length >= TETO_REGRAS) continue;
      // O padrão é normalizado uma vez aqui; o caminho, uma vez por consulta.
      atual.regras.push({ permite: chave === "allow", padrao: normalizaPadrao(valor) });
    } else {
      // Crawl-delay, Sitemap e afins não separam grupos nem mudam a leitura de uma página só.
      ultimaFoiAgente = false;
    }
  }
  // O grupo do nosso robô: o agente do grupo aparece no nome do robô (o mesmo critério do RobotFileParser da checagem).
  const nossos = grupos.filter((g) => g.agentes.some((a) => a !== "*" && a !== "" && nosso.includes(a)));
  const escolhidos = nossos.length ? nossos : grupos.filter((g) => g.agentes.includes("*"));
  const regras = escolhidos.flatMap((g) => g.regras).slice(0, TETO_REGRAS);
  return {
    permite(caminho: string): boolean {
      if (caminho === "/robots.txt") return true;
      const c = normaliza(caminho);
      let melhor: Regra | null = null;
      for (const r of regras) {
        if (!casaNormalizado(r.padrao, c)) continue;
        if (
          !melhor ||
          r.padrao.length > melhor.padrao.length ||
          (r.padrao.length === melhor.padrao.length && r.permite && !melhor.permite)
        ) {
          melhor = r;
        }
      }
      return melhor ? melhor.permite : true;
    },
  };
}

// Casa o padrão do robots.txt com o caminho, sem expressão regular (tempo linear por "*", sem retrocesso explosivo).
export function casa(padrao: string, caminho: string): boolean {
  return casaNormalizado(normalizaPadrao(padrao), normaliza(caminho));
}

function normalizaPadrao(padrao: string): string {
  const ancorado = padrao.endsWith("$");
  return normaliza(ancorado ? padrao.slice(0, -1) : padrao) + (ancorado ? "$" : "");
}

function casaNormalizado(padrao: string, c: string): boolean {
  const ancorado = padrao.endsWith("$");
  const p = ancorado ? padrao.slice(0, -1) : padrao;
  const pedacos = p.split("*");
  // O primeiro pedaço precisa estar no começo.
  if (!c.startsWith(pedacos[0])) return false;
  let pos = pedacos[0].length;
  for (let i = 1; i < pedacos.length; i++) {
    const pedaco = pedacos[i];
    if (i === pedacos.length - 1 && ancorado) {
      return c.length - pedaco.length >= pos && c.endsWith(pedaco);
    }
    const achou = c.indexOf(pedaco, pos);
    if (achou < 0) return false;
    pos = achou + pedaco.length;
  }
  return ancorado ? pos === c.length : true;
}

// Compara caminhos na forma codificada, com as letras dos %XX em maiúscula (a RFC compara octetos).
function normaliza(caminho: string): string {
  let s: string;
  try {
    s = encodeURI(decodeURI(caminho));
  } catch {
    s = caminho;
  }
  return s.replace(/%[0-9a-f]{2}/gi, (m) => m.toUpperCase());
}
