// O robô da publicação do blog (MOT-584). Roda no workflow publicar-blog.yml, um por vez.
//
//   1. baixa a main do site e acerta o banco com ela: fecha o pedido que outra execução largou e traz o texto que mudou no
//      repositório. A main manda;
//   2. para cada pedido da fila: escreve o arquivo, roda a checagem do site, gera o site, compara a página com o texto
//      aprovado e grava na main. Falhou antes de gravar: o pedido fecha com o motivo, e nada mudou no site;
//   3. publica a prévia uma vez só, abre as páginas e confirma cada pedido. Também publica quando o blog da main mudou
//      depois da última prévia;
//   4. guarda o índice do site, que a tela usa na checagem.
//
// O log é público: só números de texto e de pedido, etapas e códigos. Nunca título, endereço, texto nem nome de pessoa.
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { banco as conectar } from "./banco.mjs";
import { Falha, semConteudo } from "./falha.mjs";
import { baixarImagem, conferirNoAr } from "./no-ar.mjs";
import { aplicarLink, caminhoDoPost, camposDoArquivo, checarOrigem, checarPost, faltaNaPagina, imagensDoPost, montarArquivo } from "./post.mjs";
import { site as abrirSite } from "./site.mjs";

const SEMPRE_CONFERIR = ["blog/index.html", "rss.xml", "sitemap-0.xml"];
const hojeEmSaoPaulo = (agora = new Date()) => new Intl.DateTimeFormat("sv-SE", { timeZone: "America/Sao_Paulo" }).format(agora);

export async function rodar({ banco, site, execucao, storage, buscar = fetch, dizer = console.log, hoje = hojeEmSaoPaulo, conferencia = {}, tempo = 30 * 60_000 }) {
  const comeco = Date.now();
  let vermelho = false;
  let gerado = null; // { commit, dist, indice } do último site gerado
  const avisar = (frase) => { vermelho = true; dizer(`::warning::${frase}`); };
  let cancelado = false; // alguém cancelou um pedido que já estava no site: o banco precisa ser acertado de novo
  const concluir = (pedido, ...resto) => {
    try {
      banco.concluir(pedido, ...resto);
      return true;
    } catch (e) {
      if (e.code !== "MB072") throw e;
      cancelado = true;
      return false;
    }
  };
  const construir = () => (gerado?.commit === site.topo() ? gerado : (gerado = { ...site.construir(), commit: site.topo() }));

  // 1. a main manda
  site.baixar();
  let estado = banco.estado();
  if (estado.publicando.length) {
    const gravados = site.pedidosGravados();
    for (const p of estado.publicando) {
      const g = gravados.get(p.pedido);
      if (g) concluir(p.pedido, g.commit, site.shaDe(g.commit, p.endereco), g.links.map((l) => ({ id: l.id, arquivo_sha: site.shaDe(g.commit, l.de) })));
      else banco.falhar(p.pedido, "interrompida", "A publicação parou no meio, antes de gravar no site. Peça de novo.");
      dizer(`pedido ${p.pedido}: largado por outra execução, ${g ? "já estava no site e foi concluído" : "fechado como falha"}`);
    }
    estado = banco.estado();
  }
  acertar();

  function acertar() {
    const conhecidos = new Map(estado.textos.map((t) => [t.endereco, t]));
    const noSite = site.posts();
    if (!noSite.size) throw Object.assign(new Error("site"), { code: "site_sem_textos" });
    let acertados = 0, problemas = 0;
    // marcado, nunca foi ao ar e não está no site: a publicação foi cancelada antes de gravar
    for (const t of estado.textos) if (t.conferir && t.situacao === "rascunho" && !noSite.has(t.endereco)) (banco.acertar(t.endereco, null, null), acertados++);
    for (const [endereco, sha] of noSite) {
      const t = conhecidos.get(endereco);
      if (t && t.arquivo_sha === sha && !t.conferir) continue;
      try {
        const r = banco.acertar(endereco, camposDoArquivo(site.ler(caminhoDoPost(endereco))), sha);
        if (r.acao !== "endereco_ocupado") acertados++;
        else { problemas++; dizer(`  texto ${t?.texto ?? "novo"}: o site tem outro arquivo no endereço deste rascunho`); }
      } catch (e) {
        if (e.code === "sem_conexao") throw e;
        problemas++;
        dizer(`  texto ${t?.texto ?? "novo"}: não acertado, ${semConteudo(e)}`);
      }
    }
    if (acertados) dizer(`banco acertado com o site: ${acertados} textos`);
    if (problemas) avisar(`${problemas} arquivos do site o banco não conseguiu acertar.`);
  }

  // 2. a fila
  for (;;) {
    if (Date.now() - comeco > tempo) { avisar("O tempo desta execução acabou com pedido na fila."); break; }
    const pedido = banco.pegarProximo(execucao);
    if (!pedido) break;
    if (pedido.situacao !== "publicando") { dizer(`pedido ${pedido.pedido}: fechado pelo banco, ${pedido.etapa}`); continue; }
    dizer(`pedido ${pedido.pedido}, texto ${pedido.texto}: ${pedido.tipo}, ${pedido.modo}`);
    let gravado;
    try {
      gravado = await levarAoSite(pedido);
    } catch (e) {
      if (e.incerto) {
        // Pode estar no site: fechar como falha diria à pessoa o que não se sabe. O pedido fica em "publicando".
        avisar(`O pedido ${pedido.pedido} pode ter chegado ao site. A próxima execução confere na main e o conclui ou fecha.`);
        throw e;
      }
      const f = e instanceof Falha ? e : new Falha("robo", "O robô parou por um problema dele, e não do texto. Nada foi gravado no site. Peça de novo e, se repetir, avise quem cuida do SaaS.");
      if (!(e instanceof Falha)) vermelho = true;
      dizer(`pedido ${pedido.pedido}: falhou em ${semConteudo(e)}`);
      banco.falhar(pedido.pedido, f.etapa, f.motivo);
      continue;
    }
    // Daqui em diante o site já mudou: se o banco não responder, a próxima execução conclui pelo commit.
    const certo = concluir(pedido.pedido, gravado.commit, gravado.sha, gravado.links);
    dizer(`pedido ${pedido.pedido}: gravado no site${certo ? "" : ", e cancelado por uma pessoa ao mesmo tempo"}`);
  }

  async function levarAoSite(pedido) {
    const caminho = caminhoDoPost(pedido.endereco);
    const baixadas = new Map();
    // Gerar demora, e depois de 30 minutos uma pessoa pode cancelar.
    const seguePedido = () => {
      if (!banco.estado().publicando.some((p) => p.pedido === pedido.pedido)) throw new Falha("cancelado", "O pedido foi cancelado antes de ir ao site.");
    };
    for (let vez = 1; vez <= 3; vez++) {
      seguePedido();
      site.atualizar();
      const shas = site.posts();
      if (pedido.arquivo_sha_conhecido && !shas.has(pedido.endereco)) throw new Falha("fora_do_site", "O arquivo deste texto não está mais no site. Fale com quem cuida do site antes de publicar.");
      if ((shas.get(pedido.endereco) ?? null) !== pedido.arquivo_sha_conhecido || pedido.links_de_entrada.some((l) => shas.get(l.de_endereco) !== l.de_arquivo_sha))
        throw new Falha("site_mudou", "O texto, ou um texto que recebe link, mudou no site agora há pouco. Peça de novo: o robô traz a mudança antes.");
      const indice = site.indiceDosArquivos();
      const atual = shas.has(pedido.endereco) ? site.ler(caminho) : null;
      const arquivo = montarArquivo(pedido.post, atual);
      checarPost(pedido, atual, indice, hoje());

      const novos = new Map(arquivo === atual ? [] : [[caminho, arquivo]]);
      for (const l of pedido.links_de_entrada) {
        const de = caminhoDoPost(l.de_endereco);
        novos.set(de, aplicarLink(novos.get(de) ?? site.ler(de), l, pedido.endereco));
      }
      for (const l of pedido.links_de_entrada) checarOrigem(l.de_endereco, site.ler(caminhoDoPost(l.de_endereco)), novos.get(caminhoDoPost(l.de_endereco)), indice, { ...pedido.post, endereco: pedido.endereco }, hoje());
      for (const i of imagensDoPost(pedido)) if (!baixadas.has(i.caminho) && !site.existe(`public${i.caminho}`)) baixadas.set(i.caminho, await baixarImagem(i, storage, buscar));
      const bytes = [...baixadas].map(([c, b]) => [`public${c}`, b]);
      if (!novos.size) throw new Falha("nada_a_publicar", "O site já tem este texto igual. Não havia o que publicar.");
      for (const [c, conteudo] of [...novos, ...bytes]) site.escrever(c, conteudo);

      gerado = null;
      const obra = site.construir();
      for (const [c, conteudo] of new Map([[caminho, arquivo], ...novos])) {
        const pagina = `blog/${c.split("/").pop().slice(0, -5)}/index.html`;
        const falta = faltaNaPagina(site.lerGerado(obra.dist, pagina), conteudo);
        if (falta.length) throw new Falha("pagina", `A página gerada não ficou igual ao texto aprovado: ${falta.join(", ")}.`);
      }
      seguePedido();
      const nomes = { publicar: "texto novo", atualizar: pedido.modo === "correcao" ? "correção pequena" : "atualização" };
      const commit = site.gravar([...novos.keys(), ...bytes.map(([c]) => c)], [
        `Blog: ${nomes[pedido.tipo]} pelo SaaS, ${pedido.endereco}`, "",
        "Escrito, checado e assinado no módulo Blog do SaaS, e gravado pelo robô da publicação.", "",
        `Blog-Pedido: ${pedido.pedido}`, ...pedido.links_de_entrada.map((l) => `Blog-Link: ${l.id} ${l.de_endereco}`),
      ].join("\n"));
      if (commit) {
        gerado = { ...obra, commit };
        try {
          return { commit, sha: site.shaDe(commit, pedido.endereco), links: pedido.links_de_entrada.map((l) => ({ id: l.id, arquivo_sha: site.shaDe(commit, l.de_endereco) })) };
        } catch (e) {
          throw Object.assign(e, { incerto: true });
        }
      }
      dizer(`pedido ${pedido.pedido}: a main do site andou no meio, recomeçando`);
    }
    throw new Falha("site_mudou", "O site mudou várias vezes enquanto o robô publicava. Peça de novo em alguns minutos.");
  }

  // 3. a prévia
  site.atualizar();
  estado = banco.estado();
  if (cancelado) (acertar(), (estado = banco.estado()));
  if (estado.sem_confirmar.length || site.previaAtrasada()) {
    const paginaDe = (e) => `blog/${e}/index.html`;
    let faltam = null;
    try {
      const { dist, commit } = construir();
      const mudou = site.publicarPrevia(dist, commit).filter((a) => /\.(html|xml|txt)$/.test(a) && a !== "404.html" && a !== "robots.txt");
      const alvos = [...new Set([...estado.sem_confirmar.flatMap((p) => [p.endereco, ...p.origens].map(paginaDe)), ...SEMPRE_CONFERIR, ...mudou])];
      faltam = await conferirNoAr(site.enderecoDaPrevia(), dist, alvos, { buscar, ...conferencia });
      dizer(`no ar: ${alvos.length - faltam.length} de ${alvos.length} arquivos iguais aos gerados`);
    } catch (e) {
      avisar(`A prévia não foi publicada: ${semConteudo(e)}.`);
    }
    for (const p of estado.sem_confirmar) {
      const certo = faltam && ![p.endereco, ...p.origens].some((e) => faltam.includes(paginaDe(e)));
      banco.confirmar(p.pedido, certo ? null : faltam ? "O texto está gravado no site, mas a página ainda não apareceu na prévia. Chame o robô de novo em alguns minutos." : "O texto está gravado no site, mas o robô não conseguiu atualizar a prévia. Chame o robô de novo.");
      dizer(`pedido ${p.pedido}: ${certo ? "página confirmada" : "página ainda não confirmada"}`);
      if (!certo) vermelho = true;
    }
    if (faltam?.length) avisar(`${faltam.length} arquivos da prévia ainda diferem dos gerados.`);
  }

  // 4. o índice da checagem
  if (site.topo() !== estado.commit_do_indice) {
    const { indice, commit } = construir();
    banco.gravarIndice(indice, commit);
    dizer(`índice guardado: ${indice.rotas.length} endereços, ${indice.posts.length} textos`);
  }
  return !vermelho;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const exigir = (nome) => process.env[nome] || (console.error(`Falta ${nome}.`), process.exit(2));
  const trabalho = mkdtempSync(join(process.env.RUNNER_TEMP ?? tmpdir(), "publicador-"));
  const url = exigir("BLOG_PUBLICADOR_DB_URL"), token = exigir("SITE_TOKEN"), storage = `${exigir("SUPABASE_URL")}/storage/v1`;
  // Nenhum programa que o robô chama herda os segredos: cada um recebe só o seu.
  delete process.env.BLOG_PUBLICADOR_DB_URL;
  delete process.env.SITE_TOKEN;
  try {
    const certo = await rodar({
      banco: conectar(url), storage, execucao: `${process.env.GITHUB_RUN_ID ?? "local"}/${process.env.GITHUB_RUN_ATTEMPT ?? "1"}`,
      site: abrirSite({ origem: "https://github.com/MotimPR/motim-site.git", token, trabalho }),
    });
    if (!certo) process.exitCode = 1;
  } catch (e) {
    console.error(`::error::O robô parou: ${semConteudo(e)}.`);
    process.exitCode = 1;
  } finally {
    rmSync(trabalho, { recursive: true, force: true, maxRetries: 3 });
  }
}
