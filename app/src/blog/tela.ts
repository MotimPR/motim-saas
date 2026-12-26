import type { Editor } from "@tiptap/react";
import { useCallback, useState } from "react";
import type { IndiceDoSite, Item } from "./checagem/regras.mjs";
import type { Galeria } from "./editor";
import type { Campos, FonteDoBlog, LinkDoTexto, Modo, Numero, TextoAberto, TextoDaLista, VersaoInteira } from "./fonteBlog";
import { fraseDoErro } from "./uteis";

// O que os painéis ao lado do editor recebem da tela de escrever.
export interface Tela {
  fonte: FonteDoBlog;
  aberto: TextoAberto;
  noAr: VersaoInteira | null;
  campos: Campos;
  mudar: (parte: Partial<Campos>) => void;
  textos: TextoDaLista[];
  indice: IndiceDoSite | null;
  links: LinkDoTexto[];
  numeros: Numero[];
  itens: Item[] | null; // nulo sem o índice do site
  modo: Modo;
  setModo: (m: Modo) => void;
  galeria: Galeria;
  editor: Editor;
  hoje: string;
  recarregar: () => Promise<void>;
}

/** Roda uma gravação por vez, guarda a frase do erro e diz se deu certo. */
export function useAcao() {
  const [ocupado, setOcupado] = useState(false);
  const [erro, setErro] = useState("");
  const rodar = useCallback(async (fazer: () => Promise<unknown>): Promise<boolean> => {
    setErro("");
    setOcupado(true);
    try {
      await fazer();
      return true;
    } catch (e) {
      setErro(fraseDoErro(e));
      return false;
    } finally {
      setOcupado(false);
    }
  }, []);
  return { ocupado, erro, setErro, rodar };
}
