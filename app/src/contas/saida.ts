import { useCallback, useEffect, useRef } from "react";

/** Com mudança sem gravar, pergunta antes de sair: por um link da página (o menu dos módulos é feito deles), pelo voltar do navegador e
 * ao fechar ou recarregar a aba. Devolve a pergunta para os botões que também saem. */
export function useAvisoAoSair(sujo: boolean, pergunta: string): () => boolean {
  const agora = useRef(sujo);
  agora.current = sujo;
  const pode = useCallback(() => !agora.current || window.confirm(pergunta), [pergunta]);
  useEffect(() => {
    const aqui = window.location.pathname;
    const fechar = (e: BeforeUnloadEvent) => {
      if (agora.current) e.preventDefault();
    };
    const clicar = (e: MouseEvent) => {
      if (e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return; // abre outra aba: ninguém saiu daqui
      const link = e.target instanceof Element ? e.target.closest("a[href]") : null;
      if (!link || link.getAttribute("target") === "_blank") return;
      if (pode()) agora.current = false; // o menu avisa a troca com um popstate, e a pergunta já foi respondida
      else {
        e.preventDefault();
        e.stopPropagation();
      }
    };
    const voltar = (e: PopStateEvent) => {
      if (pode()) return;
      e.stopImmediatePropagation(); // antes do módulo e do app, que trocariam de tela
      window.history.pushState(null, "", aqui);
    };
    window.addEventListener("beforeunload", fechar);
    document.addEventListener("click", clicar, true);
    window.addEventListener("popstate", voltar, true);
    return () => {
      window.removeEventListener("beforeunload", fechar);
      document.removeEventListener("click", clicar, true);
      window.removeEventListener("popstate", voltar, true);
    };
  }, [pode]);
  return pode;
}
