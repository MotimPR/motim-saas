import { useCallback, useEffect, useRef, useState } from "react";
import type { Campos, FonteDoBlog, TextoAberto } from "./fonteBlog";
import { codigoDoErro, fraseDoErro, mudaram, soCampos } from "./uteis";

// O salvamento automático. Uma gravação por vez; só os campos que mudaram; e, se outra pessoa gravou antes, ele para e deixa a
// pessoa escolher, sem jogar fora o que ela escreveu.

export type Situacao = "salvo" | "por_salvar" | "salvando" | "erro" | "conflito";
export const ESPERA = 1500;

export interface Rascunho {
  campos: Campos;
  versao: number;
  numero: number;
  situacao: Situacao;
  salvaEm: string;
  erro: string;
  mudar: (parte: Partial<Campos>) => void;
  /** Grava já o que falta e devolve a versão e a revisão que estão no banco; nulo se não gravou. */
  salvar: () => Promise<{ versao: number; revisao: number } | null>;
  /** Grava por cima da versão mais nova, seja de quem for, como versão nova. */
  insistir: (opcoes?: { campos?: Campos; trouxeONoAr?: number }) => Promise<boolean>;
}

const semVazio = (p: Partial<Campos>) => Object.fromEntries(Object.entries(p).map(([k, v]) => [k, v === "" ? null : v])) as Partial<Campos>;

/** `aoSair` avisa que a gravação feita na saída terminou, para a lista não mostrar o texto de antes. */
export function useRascunho(fonte: FonteDoBlog, inicial: TextoAberto, aoSair: () => void): Rascunho {
  const id = inicial.texto.id;
  const r = useRef({ campos: soCampos(inicial.versao), salvos: soCampos(inicial.versao), versao: inicial.versao.id, revisao: inicial.versao.revisao, numero: inicial.versao.numero, parado: false });
  const fila = useRef<Promise<unknown>>(Promise.resolve());
  const espera = useRef<ReturnType<typeof setTimeout>>(undefined);
  const [tela, setTela] = useState({ campos: r.current.campos, versao: r.current.versao, numero: r.current.numero, situacao: "salvo" as Situacao, salvaEm: inicial.versao.salva_em, erro: "" });

  const gravar = useCallback(
    (opcoes?: { campos?: Campos; trouxeONoAr?: number }): Promise<boolean> => {
      const rodar = async () => {
        const a = r.current;
        if (opcoes) {
          // A versão mais nova do banco passa a ser a base; a dela fica no histórico, porque esta entra como versão nova.
          const agora = await fonte.lerTexto(id);
          Object.assign(a, { versao: agora.versao.id, revisao: agora.versao.revisao, salvos: soCampos(agora.versao), campos: opcoes.campos ?? a.campos, parado: false });
        }
        if (a.parado) return false;
        const enviados = a.campos;
        const parte = mudaram(a.salvos, enviados);
        if (!Object.keys(parte).length && opcoes?.trouxeONoAr === undefined) {
          setTela((t) => ({ ...t, campos: a.campos, versao: a.versao, situacao: "salvo", erro: "" }));
          return true;
        }
        setTela((t) => ({ ...t, campos: a.campos, situacao: "salvando", erro: "" }));
        const g = await fonte.salvarRascunho(id, a.versao, a.revisao, parte, Boolean(opcoes), opcoes?.trouxeONoAr ?? null);
        Object.assign(a, { versao: g.versao, revisao: g.revisao, numero: g.numero, salvos: enviados });
        setTela((t) => ({ ...t, versao: g.versao, numero: g.numero, salvaEm: new Date().toISOString(), situacao: a.campos === enviados ? "salvo" : "por_salvar" }));
        return true;
      };
      const vez = fila.current.then(rodar).catch((e: unknown) => {
        const conflito = codigoDoErro(e) === "MB020";
        if (conflito) r.current.parado = true;
        setTela((t) => ({ ...t, situacao: conflito ? "conflito" : "erro", erro: fraseDoErro(e) }));
        return false;
      });
      fila.current = vez;
      return vez;
    },
    [fonte, id],
  );

  const mudar = useCallback(
    (parte: Partial<Campos>) => {
      const a = r.current;
      a.campos = { ...a.campos, ...semVazio(parte) };
      setTela((t) => ({ ...t, campos: a.campos, situacao: a.parado ? "conflito" : "por_salvar" }));
      clearTimeout(espera.current);
      if (!a.parado) espera.current = setTimeout(() => void gravar(), ESPERA);
    },
    [gravar],
  );
  const salvar = useCallback(async () => {
    clearTimeout(espera.current);
    // Repete se a pessoa escreveu durante a gravação.
    for (let i = 0; i < 3; i++) {
      if (!(await gravar())) return null;
      if (!Object.keys(mudaram(r.current.salvos, r.current.campos)).length) return { versao: r.current.versao, revisao: r.current.revisao };
    }
    return null;
  }, [gravar]);

  useEffect(() => {
    const porSalvar = () => Object.keys(mudaram(r.current.salvos, r.current.campos)).length > 0;
    const avisar = (e: BeforeUnloadEvent) => {
      if (!porSalvar()) return;
      e.preventDefault();
      void gravar();
    };
    window.addEventListener("beforeunload", avisar);
    return () => {
      window.removeEventListener("beforeunload", avisar);
      clearTimeout(espera.current);
      if (porSalvar()) void gravar().then(aoSair); // saiu da tela pelo menu ou pelo navegador
    };
  }, [gravar, aoSair]);

  return { ...tela, mudar, salvar, insistir: (o = {}) => gravar(o) };
}
