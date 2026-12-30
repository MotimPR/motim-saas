import { lazy, Suspense, useCallback, useEffect, useState } from "react";
import type { Acesso, Estado } from "./acesso";
import { Casca, ModuloSemTela } from "./Casca";
import { Cockpit } from "./cockpit/Cockpit";
import { Coleta } from "./coleta/Coleta";
import { ModuloPortaVozes } from "./contas/ModuloPortaVozes";
import type { Fonte } from "./fonte";
import { moduloDoCaminho, type Modulo } from "./modulos";
import { LimiteDeErro } from "./LimiteDeErro";
import { LinksDePr } from "./links/LinksDePr";
import { PresencaEmIa } from "./painel/PresencaEmIa";
import { Aviso, Entrar, SemAcesso } from "./Portas";
import { Sinais } from "./sinais/ModuloSinais";

// O editor de texto pesa mais que o resto do app: só baixa quem abre o Blog.
const Blog = lazy(() => import("./blog/Blog"));

export function App({ acesso, fonte }: { acesso: Acesso; fonte: Fonte }) {
  const [estado, setEstado] = useState<Estado>({ tipo: "carregando" });
  const [modulo, setModulo] = useState<Modulo>(() => moduloDoCaminho(window.location.pathname));

  useEffect(() => acesso.observar(setEstado), [acesso]);

  useEffect(() => {
    const voltar = () => setModulo(moduloDoCaminho(window.location.pathname));
    window.addEventListener("popstate", voltar);
    return () => window.removeEventListener("popstate", voltar);
  }, []);

  // O endereço muda com o módulo (seção 1.3), para dar para mandar o link. O retorno do login chega na raiz e troca
  // para o endereço do módulo sem criar entrada nova no histórico.
  useEffect(() => {
    if (estado.tipo !== "membro") return;
    const { pathname } = window.location;
    if (pathname !== modulo.caminho && !(modulo.subenderecos && pathname.startsWith(`${modulo.caminho}/`))) {
      window.history.replaceState(null, "", modulo.caminho + window.location.search);
    }
    document.title = `${modulo.nome} · SaaS da MOTIM`;
  }, [estado.tipo, modulo]);

  const trocarModulo = useCallback((m: Modulo) => {
    if (m.caminho !== window.location.pathname) window.history.pushState(null, "", m.caminho);
    setModulo(m);
    // O módulo com endereços próprios volta ao começo dele quando a pessoa clica no nome no menu.
    window.dispatchEvent(new PopStateEvent("popstate"));
    document.getElementById("area-modulo")?.focus();
  }, []);

  switch (estado.tipo) {
    case "carregando":
      return <Aviso titulo="SaaS da MOTIM" texto="Carregando…" />;
    case "erro":
      return (
        <Aviso titulo="Algo deu errado" texto={estado.mensagem}>
          <button type="button" className="botao" onClick={() => window.location.reload()}>
            Tentar de novo
          </button>
          <button type="button" className="botao secundario" onClick={() => void acesso.sair()}>
            Sair
          </button>
        </Aviso>
      );
    case "entrar":
      return <Entrar aoEntrar={() => acesso.entrar()} erro={estado.erro} />;
    case "sem-acesso":
      return <SemAcesso email={estado.email} motivo={estado.motivo} aoSair={() => acesso.sair()} />;
    case "membro":
      return (
        <Casca nome={estado.nome} modulo={modulo} aoTrocarModulo={trocarModulo} aoSair={() => acesso.sair()}>
          <LimiteDeErro key={modulo.caminho} aviso="Este módulo não abriu. Troque de módulo ou recarregue a página.">
            {modulo.emBreve ? (
              <ModuloSemTela modulo={modulo} />
            ) : modulo.caminho === "/links-de-pr" ? (
              <LinksDePr fonte={fonte} />
            ) : modulo.caminho === "/cockpit" ? (
              <Cockpit fonte={fonte} />
            ) : modulo.caminho === "/sinais" ? (
              <Sinais fonte={fonte} />
            ) : modulo.caminho === "/coleta" && fonte.coleta ? (
              <Coleta fonte={fonte.coleta} />
            ) : modulo.caminho === "/porta-vozes" && fonte.eventos ? (
              <ModuloPortaVozes eventos={fonte.eventos} contas={fonte.contas} eu={estado.nome} />
            ) : modulo.caminho === "/blog" && fonte.blog ? (
              <Suspense fallback={<p className="painel-estado">Carregando…</p>}>
                <Blog fonte={fonte.blog} />
              </Suspense>
            ) : (
              <PresencaEmIa fonte={fonte} />
            )}
          </LimiteDeErro>
        </Casca>
      );
  }
}
