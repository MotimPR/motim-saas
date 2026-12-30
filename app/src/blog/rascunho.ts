import { useCallback, useEffect, useRef, useState } from "react";
import type { Campos, FonteDoBlog, TextoAberto } from "./fonteBlog";
import { esquecer, guardar, novaChave, saidas } from "./guardadas";
import { codigoDoErro, fraseDoErro, mudaram, soCampos } from "./uteis";

// O salvamento automático. Uma gravação por vez; só os campos que mudaram; e, se outra pessoa gravou antes, ele para e deixa a
// pessoa escolher, sem jogar fora o que ela escreveu.

export type Situacao = "salvo" | "por_salvar" | "salvando" | "erro" | "conflito";
export const ESPERA = 1500;

interface Insistencia { campos?: Campos; trouxeONoAr?: number }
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
  /**
   * Grava por cima da versão mais nova, seja de quem for, como versão nova. Com `campos`, troca o texto inteiro: antes, o que
   * falta salvar vira uma versão, e até a troca terminar ninguém escreve. Se ela falha, os campos ficam como estavam.
   */
  insistir: (opcoes?: Insistencia) => Promise<boolean>;
}

const semVazio = (p: Partial<Campos>) => Object.fromEntries(Object.entries(p).map(([k, v]) => [k, v === "" ? null : v])) as Partial<Campos>;

/** `aoSair` avisa que a gravação feita na saída terminou, para a lista não mostrar o texto de antes. */
export function useRascunho(fonte: FonteDoBlog, inicial: TextoAberto, aoSair: () => void): Rascunho {
  const id = inicial.texto.id;
  const r = useRef({ campos: soCampos(inicial.versao), salvos: soCampos(inicial.versao), versao: inicial.versao.id, revisao: inicial.versao.revisao, numero: inicial.versao.numero, parado: false, travado: false });
  const fila = useRef<Promise<unknown>>(Promise.resolve());
  const espera = useRef<ReturnType<typeof setTimeout>>(undefined);
  const [chave] = useState(novaChave);
  const [tela, setTela] = useState({ campos: r.current.campos, versao: r.current.versao, numero: r.current.numero, situacao: "salvo" as Situacao, salvaEm: inicial.versao.salva_em, erro: "" });
  const porSalvar = useCallback(() => Object.keys(mudaram(r.current.salvos, r.current.campos)).length > 0, []);

  const gravar = useCallback(
    (opcoes?: Insistencia): Promise<boolean> => {
      const a = r.current;
      const enviar = async (campos: Campos, trouxeONoAr: number | null) => {
        const parte = mudaram(a.salvos, campos);
        if (Object.keys(parte).length || trouxeONoAr !== null) {
          setTela((t) => ({ ...t, situacao: "salvando", erro: "" }));
          const g = await fonte.salvarRascunho(id, a.versao, a.revisao, parte, Boolean(opcoes), trouxeONoAr);
          Object.assign(a, { versao: g.versao, revisao: g.revisao, numero: g.numero, salvos: campos });
          setTela((t) => ({ ...t, salvaEm: new Date().toISOString() }));
        }
      };
      const rodar = async () => {
        if (a.parado && !opcoes) return false;
        const falta = porSalvar();
        if (opcoes) {
          // A versão mais nova do banco passa a ser a base; a dela fica no histórico, porque esta entra como versão nova.
          const { versao } = await fonte.lerTexto(id);
          Object.assign(a, { versao: versao.id, revisao: versao.revisao, numero: versao.numero, salvos: soCampos(versao) });
        }
        if (opcoes?.campos) {
          if (falta) await enviar(a.campos, null); // o que a pessoa escreveu e não estava salvo vai para o histórico
          await enviar(opcoes.campos, opcoes.trouxeONoAr ?? null);
          a.campos = opcoes.campos;
        } else await enviar(a.campos, opcoes?.trouxeONoAr ?? null);
        a.parado = false; // só aqui: se a troca falha no meio, o conflito continua na tela
        const resta = porSalvar(); // escreveu durante a gravação
        setTela((t) => ({ ...t, campos: a.campos, versao: a.versao, numero: a.numero, situacao: resta ? "por_salvar" : "salvo", erro: "" }));
        if (resta) agendar();
        else esquecer(chave);
        return true;
      };
      const vez = fila.current.then(rodar).catch((e: unknown) => {
        const conflito = codigoDoErro(e) === "MB020";
        if (conflito) a.parado = true;
        // Com a gravação parada, só os botões do conflito resolvem: o aviso continua, e a falha aparece junto dele.
        setTela((t) => ({ ...t, situacao: a.parado ? "conflito" : "erro", erro: conflito ? "" : fraseDoErro(e) }));
        return false;
      });
      fila.current = vez;
      return vez;
    },
    [fonte, id, chave, porSalvar],
  );
  const fora = useRef(false);
  const gravarAgora = useRef(gravar);
  gravarAgora.current = gravar;
  function agendar() {
    clearTimeout(espera.current);
    if (!fora.current) espera.current = setTimeout(() => void gravarAgora.current(), ESPERA);
  }

  const mudar = useCallback((parte: Partial<Campos>) => {
    const a = r.current;
    if (a.travado) return; // a tela está trocando o texto inteiro; ela mesma já não deixa escrever
    a.campos = { ...a.campos, ...semVazio(parte) };
    setTela((t) => ({ ...t, campos: a.campos, situacao: a.parado ? "conflito" : "por_salvar" }));
    clearTimeout(espera.current);
    if (!a.parado) espera.current = setTimeout(() => void gravarAgora.current(), ESPERA);
  }, []);
  const salvar = useCallback(async () => {
    clearTimeout(espera.current);
    // Repete se a pessoa escreveu durante a gravação.
    for (let i = 0; i < 3; i++) {
      if (!(await gravar())) return null;
      if (!porSalvar()) return { versao: r.current.versao, revisao: r.current.revisao };
    }
    return null;
  }, [gravar, porSalvar]);
  const insistir = useCallback(
    async (opcoes: Insistencia = {}) => {
      if (opcoes.campos) r.current.travado = true;
      try {
        return await gravar(opcoes);
      } finally {
        if (opcoes.campos) r.current.travado = false;
      }
    },
    [gravar],
  );

  useEffect(() => {
    fora.current = false;
    const copiar = () => guardar({ chave, tipo: "texto", id, titulo: r.current.campos.titulo, quando: new Date().toISOString(), dados: r.current.campos });
    const avisar = (e: BeforeUnloadEvent) => {
      if (!porSalvar()) return;
      copiar();
      e.preventDefault();
      void gravar();
    };
    window.addEventListener("beforeunload", avisar);
    return () => {
      window.removeEventListener("beforeunload", avisar);
      clearTimeout(espera.current);
      fora.current = true;
      if (!porSalvar()) return;
      // Saiu da tela pelo botão, pelo menu ou pelo navegador. A cópia só some se a gravação der certo.
      copiar();
      const saida: Promise<void> = gravar().then(() => {
        if (saidas.get(id) === saida) saidas.delete(id);
        aoSair();
      });
      saidas.set(id, saida);
    };
  }, [gravar, aoSair, chave, id, porSalvar]);

  return { ...tela, mudar, salvar, insistir };
}
