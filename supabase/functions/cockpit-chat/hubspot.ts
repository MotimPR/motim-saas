// A leitura do HubSpot (MOT-563), só de leitura. A chave é a do segredo HUBSPOT_TOKEN_LEITURA, sem nenhuma permissão de
// escrita, e este arquivo é o único lugar que a vê.
//
// O que garante:
//   - o endereço é fixo: o servidor do HubSpot mais um dos caminhos de ROTAS. Nada que o modelo ou o HubSpot escrevem
//     vira endereço, e a paginação vai sempre no corpo do pedido (o "link" da resposta nunca é seguido);
//   - a chave só vai no cabeçalho, e só para esse servidor: redirecionamento é erro, não é seguido;
//   - nenhum erro leva para fora o corpo da resposta nem a mensagem da rede: só o motivo, o status e, no caso de
//     permissão que falta, a categoria e os nomes das permissões pedidas (é o que prova o item 1 do card);
//   - cada pergunta tem um teto de chamadas (comCota), e cada chamada tem prazo e teto de tamanho.

export const BASE_HUBSPOT = "https://api.hubapi.com";
export const TETO_CHAMADAS = 20; // por pergunta (desenho do MOT-497)
export const PRAZO_CHAMADA_MS = 8_000;
export const TETO_RESPOSTA = 4 * 1024 * 1024;

// Os únicos endereços que esta function chama no HubSpot.
export const ROTAS = {
  buscarTarefas: { metodo: "POST", caminho: "/crm/v3/objects/tasks/search" },
  buscarNegocios: { metodo: "POST", caminho: "/crm/v3/objects/deals/search" },
  contatosDasTarefas: { metodo: "POST", caminho: "/crm/v4/associations/tasks/contacts/batch/read" },
  lerContatos: { metodo: "POST", caminho: "/crm/v3/objects/contacts/batch/read" },
  donos: { metodo: "GET", caminho: "/crm/v3/owners?limit=100&archived=false" },
} as const;
export type Rota = keyof typeof ROTAS;

export type Motivo =
  | "sem_permissao" // 401 ou 403: chave errada, vencida ou sem a permissão
  | "limite_de_uso" // 429
  | "fora_do_ar" // 5xx, rede ou redirecionamento
  | "prazo"
  | "resposta_invalida" // outro 4xx, JSON quebrado ou resposta grande demais
  | "chamadas_demais" // passou do teto da pergunta
  | "leitura_parcial" // o HubSpot respondeu, mas não deu para ler tudo o que a conta precisa
  | "contatos_demais" // o HubSpot respondeu, mas os contatos das tarefas não cabem numa conferência só no banco
  | "chave_ilegivel" // o HubSpot respondeu, mas um e-mail ou perfil de um contato não veio, ou não dá para ler
  | "chaves_demais"; // o HubSpot respondeu, mas um contato tem e-mails ou perfis demais, ou longos demais, para a conferência no banco

export class FalhaHubspot extends Error {
  constructor(readonly motivo: Motivo, readonly status: number | null = null) {
    super(`hubspot ${motivo}`);
  }
}

// A resposta que deu certo: o status (200 ou 207) e o JSON.
export type Volta = { status: number; corpo: Record<string, unknown> };
export type Hubspot = (rota: Rota, corpo: unknown, sinal: AbortSignal) => Promise<Volta>;

async function textoComTeto(r: Response, teto: number): Promise<string | null> {
  if (!r.body) return "";
  const leitor = r.body.getReader();
  const partes: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await leitor.read();
    if (done) break;
    total += value.byteLength;
    if (total > teto) {
      await leitor.cancel().catch(() => {});
      return null;
    }
    partes.push(value);
  }
  const junto = new Uint8Array(total);
  let pos = 0;
  for (const p of partes) {
    junto.set(p, pos);
    pos += p.byteLength;
  }
  return new TextDecoder().decode(junto);
}

// O que do corpo de um erro pode ir para o log: a categoria e, na permissão que falta, os nomes das permissões. São
// palavras do próprio HubSpot sobre a chave, nunca dado de contato. Tudo o mais do corpo é jogado fora.
function doErro(texto: string | null): { categoria?: string; permissoes?: string[] } {
  try {
    const e = JSON.parse(texto ?? "") as { category?: unknown; errors?: unknown };
    const categoria = typeof e.category === "string" && /^[A-Z_]{1,40}$/.test(e.category) ? e.category : undefined;
    if (categoria !== "MISSING_SCOPES" || !Array.isArray(e.errors)) return { categoria };
    const permissoes = e.errors
      .flatMap((x) => (x as { context?: { requiredGranularScopes?: unknown } })?.context?.requiredGranularScopes ?? [])
      .filter((s): s is string => typeof s === "string" && /^[a-z0-9._-]{1,60}$/.test(s))
      .slice(0, 12);
    return { categoria, permissoes };
  } catch {
    return {};
  }
}

export function hubspotComChave(
  chave: string, buscar: typeof fetch = fetch, base: string = BASE_HUBSPOT, prazoMs: number = PRAZO_CHAMADA_MS,
): Hubspot {
  return async (rota, corpo, sinal) => {
    const { metodo, caminho } = ROTAS[rota];
    const prazo = AbortSignal.timeout(prazoMs);
    let r: Response;
    let texto: string | null;
    try {
      r = await buscar(`${base}${caminho}`, {
        method: metodo,
        headers: { authorization: `Bearer ${chave}`, accept: "application/json", ...(metodo === "POST" ? { "content-type": "application/json" } : {}) },
        ...(metodo === "POST" ? { body: JSON.stringify(corpo) } : {}),
        redirect: "error", // a chave não segue para outro endereço
        signal: AbortSignal.any([sinal, prazo]),
      });
      texto = await textoComTeto(r, TETO_RESPOSTA);
    } catch {
      sinal.throwIfAborted(); // a pergunta foi cancelada: não é falha do HubSpot
      const motivo: Motivo = prazo.aborted ? "prazo" : "fora_do_ar";
      console.error(JSON.stringify({ hubspot: rota, erro: motivo }));
      throw new FalhaHubspot(motivo);
    }
    if (r.status !== 200 && r.status !== 207) {
      const motivo: Motivo = r.status === 401 || r.status === 403
        ? "sem_permissao"
        : r.status === 429
        ? "limite_de_uso"
        : r.status >= 500 || (r.status >= 300 && r.status < 400)
        ? "fora_do_ar"
        : "resposta_invalida";
      // se o HubSpot devolvesse a própria chave num desses campos, a linha sairia sem eles
      const linha = JSON.stringify({ hubspot: rota, erro: motivo, status: r.status, ...doErro(texto) });
      console.error(linha.includes(chave) ? JSON.stringify({ hubspot: rota, erro: motivo, status: r.status }) : linha);
      throw new FalhaHubspot(motivo, r.status);
    }
    try {
      if (texto === null) throw new Error("grande demais");
      const j = JSON.parse(texto) as unknown;
      if (typeof j !== "object" || j === null || Array.isArray(j)) throw new Error("não é objeto");
      return { status: r.status, corpo: j as Record<string, unknown> };
    } catch {
      console.error(JSON.stringify({ hubspot: rota, erro: "resposta_invalida", status: r.status }));
      throw new FalhaHubspot("resposta_invalida", r.status);
    }
  };
}

// O teto de chamadas de uma pergunta. A chamada que passaria do teto nem sai.
export function comCota(h: Hubspot, teto: number = TETO_CHAMADAS): Hubspot & { feitas(): number } {
  let feitas = 0;
  const f: Hubspot = (rota, corpo, sinal) => {
    if (feitas >= teto) {
      console.error(JSON.stringify({ hubspot: rota, erro: "chamadas_demais" }));
      return Promise.reject(new FalhaHubspot("chamadas_demais"));
    }
    feitas++;
    return h(rota, corpo, sinal);
  };
  return Object.assign(f, { feitas: () => feitas });
}
