// A página no ar: baixar a imagem que a pessoa enviou e comparar o que a prévia mostra com o que foi gerado.
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { Falha } from "./falha.mjs";
import { eDoTipo } from "./post.mjs";

const TETO = 5_242_880;
const espera = (ms) => new Promise((ok) => setTimeout(ok, ms));

/** A imagem do Storage, pelo link assinado que veio do banco. Os bytes têm de ser os que o banco registrou. */
export async function baixarImagem(imagem, storage, buscar = fetch) {
  if (!imagem.baixar) throw new Falha("imagem", "O acesso do robô a uma imagem deste texto venceu, ou ainda não tinha sido criado. Peça a publicação de novo.");
  if (!/^\/object\/sign\/blog-imagens\/[0-9]+\/[0-9a-f]{64}\.[a-z]+\?token=[\w.-]+$/.test(imagem.baixar)) throw new Falha("imagem", "O link de uma imagem está fora do formato.");
  for (let vez = 1; ; vez++) {
    try {
      const r = await buscar(`${storage}${imagem.baixar}`, { redirect: "error", signal: AbortSignal.timeout(30_000) });
      if (!r.ok) throw Object.assign(new Error("imagem"), { code: `http_${r.status}` });
      const bytes = Buffer.from(await r.arrayBuffer());
      if (bytes.length > TETO || createHash("sha256").update(bytes).digest("hex") !== imagem.sha256 || !eDoTipo(bytes, imagem.tipo_mime))
        throw new Falha("imagem", "Uma imagem do texto não é a que foi registrada. Envie a imagem de novo.");
      return bytes;
    } catch (e) {
      if (e instanceof Falha) throw e;
      if (vez === 3) throw new Falha("imagem", "O robô não conseguiu baixar uma imagem do texto. Peça a publicação de novo.");
      await espera(2_000 * vez);
    }
  }
}

export const paraEndereco = (arquivo) => `/${arquivo.replace(/(^|\/)index\.html$/, "$1")}`;

/** Compara cada arquivo no ar com o gerado, até todos baterem ou o tempo acabar. Devolve os que ainda diferem. */
export async function conferirNoAr(endereco, dist, arquivos, { minutos = 12, pausa = 10_000, buscar = fetch, agora = Date.now } = {}) {
  const limite = agora() + minutos * 60_000;
  let faltam = [...arquivos];
  for (;;) {
    const fila = [...faltam], diferentes = [];
    await Promise.all(Array.from({ length: 6 }, async () => {
      for (let a = fila.shift(); a !== undefined; a = fila.shift()) {
        try {
          const r = await buscar(`${endereco}${paraEndereco(a)}`, { signal: AbortSignal.timeout(20_000), headers: { "cache-control": "no-cache" } });
          const igual = Buffer.from(await r.arrayBuffer()).equals(readFileSync(join(dist, a)));
          if (!r.ok || !igual || !/noindex/.test(r.headers.get("x-robots-tag") ?? "")) diferentes.push(a);
        } catch {
          diferentes.push(a);
        }
      }
    }));
    faltam = arquivos.filter((a) => diferentes.includes(a));
    if (!faltam.length || agora() >= limite) return faltam;
    await espera(pausa);
  }
}
