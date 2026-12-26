export function texto(html: string): string;
export function conferirHtml(corpo: string): { chave: string; mensagem: string; trecho: string }[];
export function blocos(corpo: string): { tipo: string; html: string; texto: string }[];
export function links(html: string): { href: string; rel: string; texto: string; temImagem: boolean }[];
export function imagens(html: string): { src: string; alt: string }[];
export const TAMANHO_MAXIMO: number;
