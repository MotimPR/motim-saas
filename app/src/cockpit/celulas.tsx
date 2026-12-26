// O que as listas dos Relacionamentos têm em comum.

export function rotuloDe(lista: string[][], chave: string | null): string | null {
  if (chave === null) return null;
  return lista.find((par) => par[0] === chave)?.[1] ?? chave;
}

export function Campo({ valor, falta, forte, pequeno }: { valor: string | null; falta: string; forte?: boolean; pequeno?: boolean }) {
  const classe = [valor === null ? "sem-dado-celula" : "", pequeno ? "pequeno" : ""].filter(Boolean).join(" ") || undefined;
  if (valor !== null && forte) return <strong className={classe}>{valor}</strong>;
  return <span className={classe}>{valor ?? falta}</span>;
}
