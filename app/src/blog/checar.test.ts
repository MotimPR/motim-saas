import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { bancoDoBlog, INDICE_DEMO } from "../demo/blog";
import { checarTexto, itensParaGravar, mudanca, semFonte, type Contexto } from "./checar";
import type { Campos } from "./fonteBlog";

const ler = (nome: string) => readFileSync(join(process.cwd(), "src/blog/checagem", nome), "utf8").replace(/\r\n/g, "\n");

async function contexto(titulo: string, banco = bancoDoBlog()) {
  const textos = await banco.listarTextos();
  const aberto = await banco.lerTexto(textos.find((t) => t.titulo === titulo)!.id);
  const x: Contexto = {
    aberto, noAr: aberto.no_ar && (await banco.lerVersao(aberto.no_ar.id)), links: await banco.listarLinks(aberto.texto.id), numeros: await banco.listarNumeros(aberto.texto.id), indice: INDICE_DEMO, hoje: "2026-12-25",
    enderecos: new Map(textos.map((t) => [t.id, t.endereco ?? ""])),
  };
  return { x, campos: aberto.versao as Campos };
}
const barra = (itens: { nivel: string; regra: string }[]) => itens.filter((i) => i.nivel === "barra").map((i) => i.regra);

describe("as regras vêm do site", () => {
  // As três cópias são iguais às do motim-site (commit 12a1979). Mudou a regra lá: copie o arquivo e troque o resumo aqui.
  it.each([
    ["regras.mjs", "f4b7d5aacba316f834bb97fdb3a8c6254dfb83f27c1d24ce600728d86acf3605"],
    ["html.mjs", "64830010041bf69327a19cca585c37efb146e38edb771098d1eb3b6913467861"],
    ["campos.mjs", "040817cc7dc3388318c36db7790e35db3dbb5cc919285a6bd397275a52b375d8"],
  ])("%s", (nome, resumo) => {
    expect(createHash("sha256").update(ler(nome)).digest("hex")).toBe(resumo);
  });
});

describe("a checagem dentro do SaaS", () => {
  it("texto novo: número sem fonte e falta de link de entrada barram", async () => {
    const { x, campos } = await contexto("Como medir o resultado da assessoria de imprensa");
    const itens = checarTexto(campos, "texto", x);
    expect(barra(itens)).toContain("numero-sem-fonte");
    // A fonte registrada resolve.
    const numeros = [{ id: 1, valor: "62%", exemplo_de_conta: false, fonte_tipo: "propria" as const, fonte_nome: "Acompanhamento próprio", fonte_url: null, periodo: "2026", autorizado_por: "x", autorizado_em: "2026-12-01", falta: [], usos: [] }];
    expect(barra(checarTexto(campos, "texto", { ...x, numeros }))).not.toContain("numero-sem-fonte");
    // Fonte incompleta não conta.
    expect(barra(checarTexto(campos, "texto", { ...x, numeros: [{ ...numeros[0]!, falta: ["periodo"] }] }))).toContain("numero-sem-fonte");
  });

  it("sem endereço, a frase é a da tela", async () => {
    const { x, campos } = await contexto("Como medir o resultado da assessoria de imprensa");
    const itens = checarTexto(campos, "texto", { ...x, aberto: { ...x.aberto, texto: { ...x.aberto.texto, endereco: null } } });
    expect(itens.filter((i) => i.regra === "endereco" && i.nivel === "barra")).toHaveLength(1);
    expect(itens.some((i) => i.mensagem.includes('""'))).toBe(false);
  });

  it("correção pequena: o defeito antigo não barra, o que a edição criou barra", async () => {
    const { x, campos } = await contexto("Press release que o jornalista lê");
    const mexido = { ...campos, corpo: campos.corpo!.replace("O release bom", "Um release bom") };
    const itens = checarTexto(mexido, "correcao", x);
    expect(barra(itens)).toEqual([]);
    expect(semFonte(itens).length).toBeGreaterThan(0);
    expect(barra(checarTexto({ ...mexido, corpo: `${mexido.corpo}\n<p>Outros 83% abrem o e-mail.</p>` }, "correcao", x))).toContain("numero-sem-fonte");
  });

  it("link pago pede a declaração ao leitor", async () => {
    const { x, campos } = await contexto("Como escolher um porta-voz");
    const pago = { ...campos, corpo: `${campos.corpo}\n<p>Veja a <a href="https://exemplo.test/" rel="sponsored">ferramenta</a>.</p>` };
    expect(barra(checarTexto(pago, "correcao", x))).toContain("comercial");
    expect(barra(checarTexto(pago, "texto", x))).toContain("comercial");
    expect(barra(checarTexto({ ...campos, relacao_comercial: "Troca de serviço" }, "correcao", x))).toContain("comercial");
    // Dita ao leitor, passa. E a relação que já estava no texto no ar só avisa na correção.
    expect(barra(checarTexto({ ...pago, corpo: `${pago.corpo}\n<p>Conteúdo patrocinado por Marca Exemplo.</p>` }, "correcao", x))).not.toContain("comercial");
    expect(barra(checarTexto({ ...pago, titulo: "Outro" }, "correcao", { ...x, noAr: pago }))).not.toContain("comercial");
  });
});

describe("o que vai ao banco", () => {
  it("cabe nos limites, com o que barra e a leitura primeiro", () => {
    const item = (nivel: "barra" | "avisa" | "leitura", n: number) => ({ nivel, regra: "numero-sem-fonte", chave: "k".repeat(400), mensagem: "m".repeat(1200), trecho: String(n) });
    const g = itensParaGravar([...Array.from({ length: 600 }, (_, n) => item("avisa", n)), item("leitura", 1), item("barra", 1)]);
    expect(g).toHaveLength(500);
    expect(g[0]).toMatchObject({ tipo: "maquina", nivel: "barra", codigo: "numero_sem_fonte" });
    expect(g[1]).toMatchObject({ tipo: "leitura", nivel: null });
    expect(g.every((i) => i.onde.length <= 300 && i.detalhe.length <= 1000 && /^[a-z0-9_]{1,60}$/.test(i.codigo))).toBe(true);
  });

  it("mede o tamanho da mudança em palavras", () => {
    const c = (corpo: string) => ({ titulo: "t", resumo: null, faq: null, corpo }) as unknown as Campos;
    const longo = "palavra ".repeat(500);
    expect(mudanca(c(`<p>${longo}</p>`), c(`<p>${longo}</p>`))).toEqual({ palavras: 0, grande: false });
    expect(mudanca(c(`<p>${longo}</p>`), c(`<h2>${longo} mais</h2>`))).toEqual({ palavras: 1, grande: false });
    expect(mudanca(c(`<p>${longo}</p>`), c(`<p>${longo} ${"nova ".repeat(90)}</p>`)).grande).toBe(true);
  });
});
