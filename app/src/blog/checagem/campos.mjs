// Formato dos campos de um post. Um campo errado aqui mudaria a ordem do blog ou a data da página sem ninguém perceber.
// Código puro. Usado pelo build (src/lib/blog.ts), pelos scripts (scripts/posts.mjs) e pela checagem.

export const ENDERECO = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
/** Dia que existe no calendário, em AAAA-MM-DD. */
export const dataValida = (d) => /^\d{4}-\d{2}-\d{2}$/.test(d ?? "") && !Number.isNaN(Date.parse(d)) && new Date(d).toISOString().slice(0, 10) === d;
export const horaValida = (h) => /^([01]\d|2[0-3]):[0-5]\d$/.test(h ?? "");

/** Problemas de formato, em frases. Vazio quando está tudo certo. */
export function problemasDeFormato(slug, post) {
  const p = [];
  if (!ENDERECO.test(slug)) p.push(`o endereço "${slug}" só pode ter letra minúscula sem acento, número e hífen`);
  if (!dataValida(post.publicado)) p.push(`publicado precisa ser uma data AAAA-MM-DD (está "${post.publicado ?? ""}")`);
  if (post.atualizado && !dataValida(post.atualizado)) p.push(`atualizado precisa ser uma data AAAA-MM-DD (está "${post.atualizado}")`);
  if (post.hora !== undefined && !horaValida(post.hora)) p.push(`hora precisa ser HH:MM, com dois dígitos (está "${post.hora}")`);
  return p;
}
/** Para o build com o nome do arquivo, em vez de publicar um post fora de ordem. */
export function exigirFormato(slug, post) {
  const p = problemasDeFormato(slug, post);
  if (p.length) throw new Error(`src/data/posts/${slug}.json: ${p.join("; ")}`);
  return post;
}
