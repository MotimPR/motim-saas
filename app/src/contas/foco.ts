import { useEffect, useRef, type RefObject } from "react";

// O botão que some, ou que fica desligado enquanto grava, derruba o foco: quem usa o teclado volta ao topo da página.
const caiu = () => !document.activeElement || document.activeElement === document.body;

/** Devolve o foco que caiu. Quem já levou o foco para outro lugar não é puxado de volta. */
export function devolverFoco(para: HTMLElement | null | undefined) {
  if (caiu()) para?.focus();
}

/** Ao terminar de gravar, o foco volta ao botão usado. Se ele sumiu, vai para a reserva. */
export function useFocoDepoisDeGravar(gravando: boolean, reserva?: RefObject<HTMLElement | null>) {
  const usado = useRef<Element | null>(null);
  // Durante a gravação o botão já está desligado, mas o navegador só tira o foco dele na próxima pintura.
  useEffect(() => {
    if (gravando) return void (usado.current = document.activeElement);
    const botao = usado.current;
    usado.current = null;
    if (botao instanceof HTMLElement && botao !== document.body) devolverFoco(botao.isConnected ? botao : reserva?.current);
  }, [gravando, reserva]);
}
