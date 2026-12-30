import type { IndiceDoSite } from "../blog/checagem/regras.mjs";
import { LIMITE_DA_BUSCA } from "../blog/fonteBlog";
import type { Campos, CamposDaFicha, Ficha, FonteDoBlog, Imagem, LinkDoTexto, Numero, Pedido, TextoAberto, TextoDaLista, Versao, VersaoInteira } from "../blog/fonteBlog";
import { faltaNaFicha } from "../blog/regrasDaFicha";
import { CAMPOS, igual, imagemIncompleta, mudouOPost } from "../blog/uteis";
import { ErroDeGravacao, ErroDeLeitura } from "../fonte";

// O banco do Blog em memória, para a demonstração e para os testes da tela. Imita as regras de saas_blog_1 que a tela
// enxerga (conflito de gravação, versão congelada, trecho disputado, o que barra a publicação). Quem vale é o banco: a prova
// contra o Postgres de verdade é o ensaio de banco_central/testes/saas_blog. Textos e números são inventados.

const EU = "ana@exemplo.test";
const OUTRA = "bruno@exemplo.test";
// Os tamanhos que o banco aceita em cada campo do rascunho.
const LIMITES: Partial<Record<keyof Campos, number>> = { titulo: 300, titulo_seo: 300, descricao: 1000, resumo: 2000, corpo: 600000, imagem: 500, imagem_descricao: 500, relacao_comercial: 500 };
const recusar = (codigo: string, detalhe?: string): never => {
  throw new ErroDeGravacao(codigo, codigo, detalhe);
};

type TextoGuardado = TextoAberto["texto"] & { ficha: number | null };
interface FichaGuardada extends Omit<Ficha, "falta" | "completa"> { parecidos: { id: number; titulo: string }[] }
interface LinkGuardado extends Omit<LinkDoTexto, "sentido" | "vai_na_publicacao" | "de_endereco"> { id: number }

const vazios: Campos = {
  titulo: null, titulo_seo: null, descricao: null, resumo: null, corpo: null, imagem: null, imagem_descricao: null, grupo: null, guia: null, servico: null, autor: null, faq: null,
  teve_ia: null, relacao_comercial: null,
};
const p = (...linhas: string[]) => linhas.join("\n");

const NO_AR: { endereco: string; publicado: string; atualizado?: string; campos: Partial<Campos> }[] = [
  {
    endereco: "o-que-e-share-of-voice", publicado: "2026-08-12",
    campos: {
      titulo: "O que é share of voice", descricao: "Share of voice é a parte da conversa que cabe à sua marca. Veja como a conta é feita e o que ela diz sobre a presença na imprensa.",
      corpo: p(
        "<p>Share of voice é a parte das menções de um setor que fala da sua marca.</p>", "<h2>Como a conta é feita</h2>",
        "<p>Some as menções da marca e divida pelo total de menções do setor no mesmo período. Quem trabalha com assessoria de imprensa costuma fazer essa conta por mês.</p>",
        "<h2>O que ela não diz</h2>", "<p>Ela não diz se a menção foi boa. Para isso, leia também o tom de cada matéria.</p>",
      ),
    },
  },
  {
    endereco: "como-escolher-um-porta-voz", publicado: "2026-09-03", atualizado: "2026-12-02",
    campos: {
      titulo: "Como escolher um porta-voz", descricao: "O porta-voz certo conhece o assunto e tem agenda para atender. Veja quatro critérios para escolher quem fala pela empresa.",
      corpo: p(
        "<p>O porta-voz é quem fala pela empresa quando a imprensa liga.</p>", "<h2>Quatro critérios</h2>", "<ul>", "<li>Conhece o assunto sem consultar ninguém</li>", "<li>Tem agenda para responder no mesmo dia</li>",
        "<li>Fala sem jargão</li>", "<li>Aceita treinar</li>", "</ul>", "<p>Uma boa assessoria de imprensa prepara essa pessoa antes da primeira entrevista.</p>",
      ),
    },
  },
  {
    endereco: "press-release-que-o-jornalista-le", publicado: "2026-10-20",
    campos: {
      titulo: "Press release que o jornalista lê", descricao: "O release que funciona traz a notícia no título e o dado no primeiro parágrafo. Veja o que cortar e o que deixar.",
      corpo: p(
        "<p>O release bom entrega a notícia no título.</p>", "<h2>O que cortar</h2>", "<p>Corte o adjetivo e a frase sobre a história da empresa. Segundo a pesquisa, 7 em cada 10 releases são apagados sem leitura.</p>",
        "<h2>O que deixar</h2>", "<p>Deixe o dado, a fonte e o telefone de quem atende.</p>",
      ),
    },
  },
  {
    endereco: "quanto-tempo-leva-para-sair-na-imprensa", publicado: "2026-11-05",
    campos: {
      titulo: "Quanto tempo leva para sair na imprensa", descricao: "A primeira matéria depende da pauta, e não do calendário. Veja o que acelera e o que atrasa a conversa com a redação.",
      corpo: p("<p>A primeira matéria depende da pauta.</p>", "<h2>O que acelera</h2>", "<p>Um dado próprio acelera a conversa. É ele que a assessoria de imprensa leva para a redação. A área de P&amp;D costuma ter um.</p>"),
    },
  },
];

export const INDICE_DEMO: IndiceDoSite = {
  rotas: ["/", "/blog/", "/contato/", "/assessoria-de-imprensa/", "/geo/", "/guias/", "/guias/guia-de-assessoria-de-imprensa/", "/guias/guia-de-geo/", "/clientes/", ...NO_AR.map((t) => `/blog/${t.endereco}/`)],
  posts: NO_AR.map((t) => ({ slug: t.endereco, titulo: t.campos.titulo!, publicado: t.publicado, atualizado: t.atualizado ?? t.publicado })),
  paginas: [
    { rota: "/assessoria-de-imprensa/", titulo: "Assessoria de imprensa" },
    { rota: "/geo/", titulo: "Presença em respostas de IA" },
    { rota: "/guias/guia-de-assessoria-de-imprensa/", titulo: "Guia de assessoria de imprensa" },
    { rota: "/guias/guia-de-geo/", titulo: "Guia de GEO" },
    { rota: "/contato/", titulo: "Contato" },
  ],
  guias: ["/guias/guia-de-assessoria-de-imprensa/", "/guias/guia-de-geo/"],
  servicos: ["/assessoria-de-imprensa/", "/geo/"],
  cases: [],
  autores: ["pessoa-exemplo"],
  redirecionados: {},
  arquivos: [],
};

export function bancoDoBlog({ indice = INDICE_DEMO as IndiceDoSite | null, agora = () => new Date() } = {}): FonteDoBlog & { outraPessoaGrava: (texto: number, campos: Partial<Campos>) => void; robo: (texto: number, mudar: Partial<Pedido>) => void; marcarParaConferir: (texto: number, sim: boolean) => void } {
  let serie = 0;
  const novoId = () => ++serie;
  const quando = () => agora().toISOString();
  const textos: TextoGuardado[] = [];
  const versoes: (VersaoInteira & { texto: number })[] = [];
  const fichas: FichaGuardada[] = [];
  const links: LinkGuardado[] = [];
  const numeros: Omit<Numero, "falta">[] = [];
  const imagens: (Imagem & { texto: number })[] = [];
  const arquivos = new Map<string, Blob>();
  const pedidos: (Pedido & { texto: number; versao: number })[] = [];
  const checagens: { id: number; versao: number; revisao: number; modo: string; barra: boolean; leitura: string[]; assinada: boolean }[] = [];
  const autorizacoes: (TextoAberto["autorizacoes"][number] & { texto: number })[] = [];

  const texto = (id: number) => textos.find((t) => t.id === id) ?? recusar("P0002");
  const versao = (id: number) => versoes.find((v) => v.id === id) ?? recusar("P0002");
  const ficha = (id: number) => fichas.find((f) => f.id === id) ?? recusar("P0002");
  const pedidoAberto = (id: number) => pedidos.find((x) => x.texto === id && (x.situacao === "na_fila" || x.situacao === "publicando"));
  const criarVersao = (t: number, campos: Campos, por: string | null, origem: Versao["origem"], base: number | null, em = quando()) => {
    const v = {
      ...campos, id: novoId(), texto: t, numero: versoes.filter((x) => x.texto === t).length + 1, revisao: 1, origem, base_no_ar: base, conteudo_sha256: "0".repeat(64), criada_por: por, criada_em: em,
      salva_em: em, congelada_em: null as string | null,
    };
    versoes.push(v);
    return v;
  };
  const fichaInteira = (f: FichaGuardada): Ficha => {
    const falta = faltaNaFicha(f, f.decisao, f.texto);
    return { ...f, falta, completa: !falta.length };
  };
  const daFicha = (t: TextoGuardado) => fichas.find((f) => f.id === t.ficha && !f.fechada_em) ?? fichas.find((f) => f.texto === t.id && !f.fechada_em) ?? null;
  const corpoNoAr = (id: number) => {
    const no = texto(id).versao_no_ar;
    return no ? (versao(no).corpo ?? "") : "";
  };
  const vai = (l: LinkGuardado) =>
    l.situacao === "aceito" && !l.aplicado_em && l.para_texto !== null && corpoNoAr(l.de_texto).split(l.trecho_antes!).length === 2 && Boolean(l.trecho_depois?.includes(`/blog/${texto(l.para_texto).endereco}/`));
  const semCorpo = ({ corpo: _c, texto: _t, ...v }: VersaoInteira & { texto: number }): Versao => v;
  const inteira = ({ texto: _t, ...v }: VersaoInteira & { texto: number }): VersaoInteira => ({ ...v });
  const faltaNoNumero = (n: Omit<Numero, "falta">) =>
    n.exemplo_de_conta ? [] : (["fonte_tipo", "fonte_nome", "periodo", ...(n.fonte_tipo === "publica" ? ["fonte_url"] : ["autorizado_por", "autorizado_em"])] as (keyof typeof n)[]).filter((k) => !n[k]).map(String);

  function semear() {
    for (const s of NO_AR) {
      const id = novoId();
      const v = criarVersao(id, { ...vazios, ...s.campos }, null, "importada", null, `${s.publicado}T13:00:00Z`);
      v.congelada_em = v.criada_em;
      textos.push({
        id, endereco: s.endereco, origem: "site", situacao: "no_ar", publicado: s.publicado, hora: "10:00", atualizado: s.atualizado ?? s.publicado, versao_atual: v.id, versao_no_ar: v.id, conferir_com_o_site: false, ficha: null,
      });
    }
    const f: FichaGuardada = {
      id: novoId(), titulo_provisorio: "Como medir a assessoria de imprensa", perguntas: ["Como medir o resultado da assessoria de imprensa?", "Como saber se a assessoria de imprensa funciona?"], termo_principal: "assessoria de imprensa",
      tipo_texto: "metodo", natureza: "novo", leitor: "Quem cuida do marketing numa empresa média", momento: "Já contrata e precisa mostrar resultado", pagina_principal: "/assessoria-de-imprensa/", pagina_destino: "/contato/",
      angulo: "A MOTIM mede por matéria e por mensagem, e não por centímetro de coluna.", prova: "Planilha própria de acompanhamento, com o período de cada conta.", por_que_agora: null, data_prevista: "2027-01-12",
      decisao: "novo", texto: null, texto_nasceu_daqui: true, fechada_em: null, parecidos: [],
    };
    fichas.push(f);
    const id = novoId();
    f.texto = id;
    const v = criarVersao(
      id,
      {
        ...vazios, titulo: "Como medir o resultado da assessoria de imprensa", resumo: "Meça três coisas: quantas matérias saíram, o que elas disseram da marca e o que mudou na busca pelo nome da empresa.",
        corpo: p(
          "<p>Medir assessoria de imprensa é comparar o que saiu com o que a empresa queria dizer.</p>", "<h2>Comece pela mensagem</h2>",
          "<p>Escreva as três mensagens da marca antes de contar matérias. No nosso acompanhamento, 62% das matérias trouxeram ao menos uma delas.</p>", "<h2>O que olhar todo mês</h2>", "<table>",
          "<thead><tr><th>Medida</th><th>O que ela responde</th></tr></thead>", "<tbody>", "<tr><td>Matérias publicadas</td><td>A marca apareceu?</td></tr>", "<tr><td>Mensagem presente</td><td>Disseram o que importa?</td></tr>", "</tbody>", "</table>",
          "<p>Veja como a MOTIM trabalha em <a href=\"/assessoria-de-imprensa/\">assessoria de imprensa</a>.</p>",
        ),
      },
      EU, "editor", null,
    );
    textos.push({ id, endereco: "como-medir-assessoria-de-imprensa", origem: "saas", situacao: "rascunho", publicado: null, hora: null, atualizado: null, versao_atual: v.id, versao_no_ar: null, conferir_com_o_site: false, ficha: f.id });
    fichas.push({
      id: novoId(), titulo_provisorio: "MOTIM abre inscrições para a oficina de porta-vozes", perguntas: [], termo_principal: null, tipo_texto: "noticia_da_casa", natureza: "novo", leitor: null, momento: null, pagina_principal: null,
      pagina_destino: null, angulo: "Oficina feita com os roteiros que a equipe usa.", prova: null, por_que_agora: null, data_prevista: "2027-01-20", decisao: null, texto: null, texto_nasceu_daqui: false, fechada_em: null, parecidos: [],
    });
  }
  semear();

  // Tudo passa por cópia, como passaria pela rede.
  const responder = async <T>(fazer: () => T): Promise<T> => structuredClone(fazer());

  const banco: FonteDoBlog = {
    listarTextos: () =>
      responder(() =>
        textos
          .map((t): TextoDaLista => {
            const v = versao(t.versao_atual);
            const f = daFicha(t) ?? fichas.find((x) => x.id === t.ficha) ?? null;
            const pd = pedidos.filter((x) => x.texto === t.id).at(-1);
            return {
              id: t.id, endereco: t.endereco, situacao: t.situacao, publicado: t.publicado, atualizado: t.atualizado, titulo: v.titulo, descricao: v.descricao, salva_em: v.salva_em, salva_por: v.criada_por,
              tem_mudanca_a_publicar: t.versao_no_ar !== null && t.versao_no_ar !== t.versao_atual, conferir_com_o_site: t.conferir_com_o_site,
              ficha: f && { id: f.id, tipo_texto: f.tipo_texto, termo_principal: f.termo_principal, perguntas: f.perguntas, aberta: !f.fechada_em },
              pedido: pd ? { id: pd.id, situacao: pd.situacao, motivo_falha: pd.motivo_falha } : null, editando: [],
            };
          })
          .sort((a, b) => (b.salva_em ?? "").localeCompare(a.salva_em ?? "")),
      ),
    lerTexto: (id) =>
      responder(() => {
        const t = textos.find((x) => x.id === id);
        if (!t) throw new ErroDeLeitura("P0002", "P0002");
        const atual = versao(t.versao_atual);
        const f = daFicha(t);
        const { ficha: _f, ...dados } = t;
        return {
          texto: dados, versao: inteira(atual), no_ar: t.versao_no_ar ? semCorpo(versao(t.versao_no_ar)) : null,
          base_desatualizada: t.versao_no_ar !== null && t.versao_no_ar !== t.versao_atual && atual.base_no_ar !== t.versao_no_ar, ficha: f && fichaInteira(f),
          autorizacoes: autorizacoes.filter((a) => a.texto === id).map(({ texto: _t, ...a }) => a), imagens: imagens.filter((i) => i.texto === id).map(({ texto: _t, ...i }) => i),
          pedido: pedidos.filter((x) => x.texto === id).at(-1) ?? null, editando: [],
        };
      }),
    listarVersoes: (id) =>
      responder(() => {
        const t = texto(id);
        return versoes.filter((v) => v.texto === id).reverse().map((v) => ({ ...semCorpo(v), atual: v.id === t.versao_atual, no_ar: v.id === t.versao_no_ar }));
      }),
    lerVersao: (id) => responder(() => inteira(versao(id))),
    listarFichas: () => responder(() => fichas.filter((f) => !f.fechada_em).map(fichaInteira)),
    lerFicha: (id) => responder(() => fichaInteira(ficha(id))),
    listarLinks: (id) =>
      responder(() => links.filter((l) => l.de_texto === id || l.para_texto === id).map((l) => ({ ...l, sentido: l.de_texto === id ? ("sai" as const) : ("entra" as const), de_endereco: texto(l.de_texto).endereco, vai_na_publicacao: l.para_texto === id && vai(l) }))),
    listarNumeros: (id) => responder(() => numeros.filter((n) => n.usos.some((u) => u.texto === id)).map((n) => ({ ...n, falta: faltaNoNumero(n) }))),
    lerIndice: () => responder(() => indice),
    buscarNoAr: (termo) =>
      responder(() => {
        if (termo.length < 3 || termo.length > 200) recusar("22023");
        return textos
          .filter((t) => t.versao_no_ar && corpoNoAr(t.id).toLowerCase().includes(termo.toLowerCase()))
          .sort((a, b) => b.publicado!.localeCompare(a.publicado!))
          .slice(0, LIMITE_DA_BUSCA)
          .map((t) => ({ id: t.id, endereco: t.endereco!, titulo: versao(t.versao_no_ar!).titulo ?? "", corpo: corpoNoAr(t.id) }));
      }),

    salvarFicha: (id, campos: CamposDaFicha) =>
      responder(() => {
        if (id === null) {
          const nova: FichaGuardada = { ...campos, id: novoId(), decisao: null, texto: null, texto_nasceu_daqui: false, fechada_em: null, parecidos: [] };
          fichas.push(nova);
          return nova.id;
        }
        const f = ficha(id);
        if (f.fechada_em) recusar("MB030");
        if (f.texto_nasceu_daqui && campos.natureza !== f.natureza) recusar("MB031");
        if (campos.natureza !== f.natureza) Object.assign(f, { decisao: null, texto: null });
        Object.assign(f, campos);
        return id;
      }),
    decidirParecido: (id, decisao, alvo, parecidos) =>
      responder(() => {
        const f = ficha(id);
        if (f.fechada_em) recusar("MB030");
        if (decisao === "novo" ? f.natureza !== "novo" || alvo !== null : f.natureza !== "atualizacao" || alvo === null) recusar("MB032");
        if (alvo !== null) {
          if (texto(alvo).situacao !== "no_ar") recusar("MB033");
          if (fichas.some((x) => x.id !== id && x.texto === alvo && !x.fechada_em)) recusar("MB034");
        }
        Object.assign(f, { decisao, parecidos }, f.texto_nasceu_daqui ? {} : { texto: alvo });
      }),
    descartarFicha: (id) => responder(() => void Object.assign(ficha(id), { fechada_em: quando() })),
    criarTexto: (id) =>
      responder(() => {
        const f = ficha(id);
        if (f.texto) recusar("MB035");
        if (f.natureza !== "novo") recusar("MB032");
        if (!fichaInteira(f).completa) recusar("MB008");
        const t = novoId();
        const v = criarVersao(t, vazios, EU, "editor", null);
        textos.push({ id: t, endereco: null, origem: "saas", situacao: "rascunho", publicado: null, hora: null, atualizado: null, versao_atual: v.id, versao_no_ar: null, conferir_com_o_site: false, ficha: id });
        Object.assign(f, { texto: t, texto_nasceu_daqui: true });
        return { texto: t, versao: v.id, revisao: v.revisao };
      }),
    definirEndereco: (id, endereco) =>
      responder(() => {
        const t = texto(id);
        if (t.publicado) recusar("MB093");
        if (pedidoAberto(id)) recusar("MB002");
        if (!/^[a-z0-9]+(-[a-z0-9]+)*$/.test(endereco) || endereco.length > 120) recusar("23514");
        if (textos.some((x) => x.id !== id && x.endereco === endereco)) recusar("23505");
        t.endereco = endereco;
      }),
    salvarRascunho: (id, v0, revisao, campos, novaVersao = false, trouxe = null) =>
      responder(() => {
        const t = texto(id);
        const atual = versao(t.versao_atual);
        if (atual.id !== v0 || atual.revisao !== revisao) recusar("MB020", JSON.stringify({ versao: atual.id, numero: atual.numero, revisao: atual.revisao }));
        if (trouxe !== null && trouxe !== t.versao_no_ar) recusar("MB013");
        for (const [k, max] of Object.entries(LIMITES)) if (String(campos[k as keyof Campos] ?? "").length > max) recusar("22023");
        const nova = novaVersao || trouxe !== null || atual.congelada_em !== null || (atual.criada_por !== null && atual.criada_por !== EU);
        if (!nova) {
          Object.assign(atual, campos, { revisao: atual.revisao + 1, salva_em: quando() });
          return { versao: atual.id, numero: atual.numero, revisao: atual.revisao, nova };
        }
        atual.congelada_em ??= quando();
        const depois = { ...Object.fromEntries(CAMPOS.map((k) => [k, atual[k]])), ...campos } as Campos;
        const v = criarVersao(id, depois, EU, "editor", trouxe ?? (atual.id === t.versao_no_ar ? atual.id : atual.base_no_ar));
        t.versao_atual = v.id;
        return { versao: v.id, numero: v.numero, revisao: v.revisao, nova };
      }),
    registrarOk: (id, autor, ok_de, ok_em) => responder(() => void autorizacoes.push({ id: novoId(), texto: id, autor, ok_de, ok_em })),
    marcarPresenca: () => responder(() => []),
    sairDoTexto: () => responder(() => undefined),
    enviarImagem: (id, arquivo, dados) =>
      responder(() => {
        if (imagens.some((i) => i.texto === id && i.caminho === dados.caminho)) recusar("23505");
        const nova = { ...dados, id: novoId(), texto: id, sha256: arquivo.sha256, tipo_mime: arquivo.tipo_mime };
        imagens.push(nova);
        arquivos.set(arquivo.sha256, new Blob([arquivo.bytes], { type: arquivo.tipo_mime }));
        return nova.id;
      }),
    corrigirImagem: (id, dados) => responder(() => void Object.assign(imagens.find((i) => i.id === id) ?? recusar("P0002"), dados)),
    removerImagem: (id) => responder(() => void imagens.splice(imagens.findIndex((i) => i.id === id), 1)),
    baixarImagem: async (_texto, i) => arquivos.get(i.sha256 ?? "") ?? null,
    salvarNumero: (id, campos) =>
      responder(() => {
        const n = numeros.find((x) => x.id === id);
        if (n) return Object.assign(n, campos).id;
        numeros.push({ ...campos, id: novoId(), usos: [] });
        return serie;
      }),
    usarNumero: (id, t) => responder(() => void (numeros.find((x) => x.id === id) ?? recusar("P0002")).usos.push({ id: novoId(), texto: t, endereco: texto(t).endereco, onde: "" })),
    sugerirLink: (l) =>
      responder(() => {
        const { frase_nova: _n, por_maquina: _m, ...dados } = l;
        links.push({ ...dados, id: novoId(), situacao: "sugerido", aplicado_em: null });
        return serie;
      }),
    decidirLink: (id, aceita) =>
      responder(() => {
        const l = links.find((x) => x.id === id) ?? recusar("P0002");
        if (l.aplicado_em) recusar("MB050");
        if (aceita && l.trecho_antes && corpoNoAr(l.de_texto).split(l.trecho_antes).length !== 2) recusar("MB051");
        if (aceita && links.some((x) => x !== l && x.situacao === "aceito" && x.de_texto === l.de_texto && x.trecho_antes === l.trecho_antes)) recusar("MB052");
        l.situacao = aceita ? "aceito" : "recusado";
      }),
    registrarChecagem: (id, revisao, modo, _regras, itens) =>
      responder(() => {
        const v = versao(id);
        if (texto(v.texto).versao_atual !== id) recusar("MB001");
        if (v.revisao !== revisao) recusar("MB020");
        v.congelada_em ??= quando();
        checagens.push({ id: novoId(), versao: id, revisao, modo, barra: itens.some((i) => i.nivel === "barra"), leitura: [...new Set(itens.filter((i) => i.tipo === "leitura").map((i) => i.codigo))], assinada: false });
        return serie;
      }),
    assinarLeitura: (id, codigos, nome) =>
      responder(() => {
        const c = checagens.find((x) => x.id === id) ?? recusar("P0002");
        if (!igual([...codigos].sort(), [...c.leitura].sort()) || nome.trim().length < 2) recusar("MB060");
        c.assinada = true;
      }),
    pedirPublicacao: (id, v, modo, mudou) =>
      responder(() => {
        const t = texto(id);
        const atual = versao(v);
        const f = daFicha(t);
        const c = checagens.filter((x) => x.versao === v && x.modo === modo).at(-1);
        if (t.versao_atual !== v) recusar("MB001");
        if (pedidoAberto(id)) recusar("MB002");
        if (!t.endereco) recusar("MB003");
        if (modo === "correcao" && t.situacao !== "no_ar") recusar("MB004");
        if (!c) recusar("MB005");
        if (c!.barra) recusar("MB006");
        if (!c!.assinada) recusar("MB007");
        if (modo === "texto" && !(f && fichaInteira(f).completa)) recusar("MB008");
        if (t.situacao === "rascunho" && f?.tipo_texto !== "noticia_da_casa" && !links.some((l) => l.para_texto === id && vai(l))) recusar("MB009");
        if (atual.autor && !autorizacoes.some((a) => a.texto === id && a.autor === atual.autor)) recusar("MB010");
        if (modo === "texto" && t.situacao === "no_ar" && !mudou) recusar("MB011");
        const noAr = t.versao_no_ar ? versao(t.versao_no_ar) : null;
        if (noAr && !links.some((l) => l.para_texto === id && vai(l)) && !mudouOPost(noAr, atual)) recusar("MB012");
        if (imagens.some((i) => i.texto === id && imagemIncompleta(i))) recusar("MB015");
        if (atual.imagem && atual.imagem !== noAr?.imagem && (!atual.imagem_descricao || !imagens.some((i) => i.texto === id && i.caminho === atual.imagem))) recusar("MB015");
        pedidos.push({ id: novoId(), texto: id, versao: v, tipo: t.situacao === "no_ar" ? "atualizar" : "publicar", modo, situacao: "na_fila", pedido_por: EU, pedido_em: quando(), motivo_falha: null, iniciado_em: null, concluido_em: null, confirmado_em: null, aviso: null });
      }),
    cancelarPedido: (id) =>
      responder(() => {
        const n = pedidos.findIndex((x) => x.id === id);
        if (n < 0 || pedidos[n]!.situacao !== "na_fila") recusar("MB070");
        pedidos.splice(n, 1);
      }),
    chamarRobo: () => responder(() => undefined),
  };
  return {
    ...banco,
    // Só para os testes: o que o robô da publicação faz com o último pedido do texto.
    robo(id, mudar) {
      const p = pedidos.filter((x) => x.texto === id).at(-1);
      if (p) Object.assign(p, mudar.situacao === "no_ar" ? { concluido_em: quando() } : {}, mudar);
      const t = texto(id);
      if (mudar.situacao === "no_ar" && p) Object.assign(t, { situacao: "no_ar", versao_no_ar: p.versao, publicado: t.publicado ?? "2026-12-26" });
    },
    marcarParaConferir(id, sim) {
      texto(id).conferir_com_o_site = sim;
    },
    // Só para os testes: a gravação de outra pessoa enquanto a tela está aberta.
    outraPessoaGrava(id, campos) {
      const t = texto(id);
      const atual = versao(t.versao_atual);
      t.versao_atual = criarVersao(id, { ...(Object.fromEntries(CAMPOS.map((k) => [k, atual[k]])) as unknown as Campos), ...campos }, OUTRA, "editor", atual.base_no_ar).id;
    },
  };
}
