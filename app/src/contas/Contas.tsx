import { useCallback, useEffect, useRef, useState } from "react";
import "../eventos/eventos.css";
import "./contas.css";
import { Falha, LinkInterno } from "../eventos/pecas";
import { erroDeLeitura } from "../eventos/regras";
import { Correcao } from "./Correcao";
import type { DadosDoPerfil, FonteDeContas } from "./fonteContas";
import { ListaDeContas } from "./ListaDeContas";
import { Perfil } from "./Perfil";
import { Conflito, conferirContas, conferirHistorico, eConflito, ENDERECO, enderecoDa, rotaDo, SEM_FILTRO, sumiu, type Conta } from "./regras";
import T from "./textos.json";

// As contas do Porta-vozes (MOT-588 e MOT-589): a lista, o perfil de cada uma, a correção dele e os porta-vozes.
//   /porta-vozes/contas · /porta-vozes/contas/<marca> · /porta-vozes/contas/<marca>/corrigir
export function Contas({ fonte, eu }: { fonte: FonteDeContas; eu: string }) {
  const [caminho, setCaminho] = useState(() => window.location.pathname);
  const [contas, setContas] = useState<Conta[] | null>(null);
  const [falha, setFalha] = useState<keyof typeof T.leitura | null>(null);
  const [aviso, setAviso] = useState("");
  const [filtros, setFiltros] = useState(SEM_FILTRO); // aqui, para a lista voltar como estava depois de abrir uma conta
  const ultima = useRef<string | null>(null); // a conta aberta por último: na volta, o foco cai nela

  const vez = useRef(0);
  const recarregar = useCallback(async (): Promise<Conta[] | null> => {
    const esta = ++vez.current; // só a leitura mais nova vale
    try {
      const lidas = conferirContas(await fonte.listar());
      if (esta === vez.current) (setContas(lidas), setFalha(null));
      return lidas;
    } catch (e) {
      if (esta === vez.current) setFalha(erroDeLeitura(e));
      return null;
    }
  }, [fonte]);
  useEffect(() => void recarregar(), [recarregar]);

  useEffect(() => {
    const voltar = () => (setCaminho(window.location.pathname), setAviso(""));
    window.addEventListener("popstate", voltar);
    return () => window.removeEventListener("popstate", voltar);
  }, []);
  const ir = useCallback((novo: string) => {
    window.history.pushState(null, "", novo);
    setCaminho(novo);
    setAviso("");
    const area = document.getElementById("area-modulo");
    area?.focus();
    area?.scrollIntoView?.();
  }, []);

  // Muda a cada troca de tela e ao sair do módulo: quem já saiu não é puxado de volta, nem lê o aviso na conta errada.
  const visita = useRef(0);
  useEffect(() => () => void visita.current++, [caminho]);

  /** A conta como está agora e o que mudou nela. Se uma das duas leituras falha, a tela fica na versão que a pessoa leu: gravar de novo
   * continua dando conflito, em vez de passar por cima de uma mudança que ninguém mostrou. */
  const oQueHouve = async (conta: Conta): Promise<Conflito | null> => {
    try {
      // primeiro a conta, depois a história: uma gravação entre as duas aparece na história e volta a dar conflito
      const lidas = conferirContas(await fonte.listar());
      const mudancas = conferirHistorico(await fonte.historico(conta.marca, conta.versao));
      const agora = lidas.find((c) => c.marca === conta.marca);
      vez.current++; // a leitura mais nova é esta
      setContas(lidas);
      setFalha(null);
      return agora ? new Conflito(agora, mudancas) : null;
    } catch {
      return null;
    }
  };

  /** Grava, relê e avisa. No conflito, lê o que mudou e entrega a quem pediu, que decide se grava de novo. */
  const gravar = async (conta: Conta, acao: () => Promise<number>, frase: string, para?: string) => {
    const esta = visita.current;
    setAviso("");
    try {
      await acao();
    } catch (e) {
      if (!eConflito(e)) {
        if (sumiu(e)) void recarregar();
        throw e;
      }
      throw (await oQueHouve(conta)) ?? e;
    }
    await recarregar();
    if (esta !== visita.current) return;
    if (para) ir(para);
    setAviso(frase);
  };

  const rota = rotaDo(caminho);
  if ("marca" in rota) ultima.current = rota.marca;
  const conta = "marca" in rota ? contas?.find((c) => c.marca === rota.marca) : undefined;
  // A correção fica com a conta como estava ao abrir: uma releitura no meio não pode apagar o que a pessoa já escreveu.
  const aberta = useRef<Conta | null>(null);
  if (rota.tela !== "corrigir") aberta.current = null;
  else if (aberta.current?.marca !== rota.marca) aberta.current = conta ?? null;
  const emCorrecao = aberta.current;

  return (
    <div className="eventos contas">
      <div className="linha-modulo">
        <h1>{T.titulo}</h1>
        <p className="dado">{T.subtitulo}</p>
      </div>
      <div className="eventos-corpo">
        <p className={aviso ? "eventos-aviso" : "so-leitor"} role="status">
          {aviso}
        </p>
        {falha ? <Falha frase={T.leitura[contas && falha === "falhou" ? "desatualizada" : falha]} aoTentar={() => void recarregar()} /> : null}
        {!contas ? (
          falha ? null : <p className="eventos-espera">{T.carregando}</p>
        ) : rota.tela === "lista" ? (
          <ListaDeContas contas={contas} filtros={filtros} setFiltros={setFiltros} ultima={ultima.current} ir={ir} />
        ) : emCorrecao ? (
          <Correcao
            key={emCorrecao.marca}
            conta={emCorrecao}
            eu={eu}
            ir={ir}
            gravar={(lida: Conta, dados: Partial<DadosDoPerfil>) =>
              gravar(lida, () => fonte.corrigir(lida.marca, lida.versao, dados), T.conta.foi_corrigido, enderecoDa(lida.marca))
            }
          />
        ) : conta ? (
          <Perfil
            key={conta.marca}
            conta={conta}
            fonte={fonte}
            ir={ir}
            avisar={setAviso}
            conferir={() => gravar(conta, () => fonte.conferir(conta.marca, conta.versao), T.conta.foi_conferido)}
            atender={() => gravar(conta, () => fonte.corrigir(conta.marca, conta.versao, { quem_atende: eu }), T.conta.foi_indicado)}
          />
        ) : (
          <>
            <p className="eventos-voltar">
              <LinkInterno para={ENDERECO} ir={ir}>
                {T.conta.voltar}
              </LinkInterno>
            </p>
            <p role="status">{T.conta.nao_existe}</p>
          </>
        )}
      </div>
    </div>
  );
}
