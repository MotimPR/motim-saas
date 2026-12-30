import { useEffect, useState } from "react";
import type { FonteDeEventos } from "../eventos/fonteEventos";
import { PortaVozes } from "../eventos/PortaVozes";
import { Contas } from "./Contas";
import type { FonteDeContas } from "./fonteContas";
import { ENDERECO } from "./regras";
import T from "./textos.json";

// As duas partes do módulo Porta-vozes, cada uma com os seus endereços: a agenda de eventos (P-MOT-28) e as contas (MOT-586). Sem a fonte
// das contas, só a agenda.
const eDasContas = () => (window.location.pathname + "/").startsWith(`${ENDERECO}/`);

export function ModuloPortaVozes({ eventos, contas, eu }: { eventos: FonteDeEventos; contas?: FonteDeContas; eu: string }) {
  const [emContas, setEmContas] = useState(eDasContas);
  useEffect(() => {
    const voltar = () => setEmContas(eDasContas());
    window.addEventListener("popstate", voltar);
    return () => window.removeEventListener("popstate", voltar);
  }, []);
  if (!contas) return <PortaVozes fonte={eventos} />;
  const ir = (para: string) => {
    window.history.pushState(null, "", para);
    window.dispatchEvent(new PopStateEvent("popstate")); // cada parte lê o endereço quando ele muda
    document.getElementById("area-modulo")?.focus();
  };
  const parte = (para: string, nome: string, aqui: boolean) => (
    <a
      href={para}
      aria-current={aqui ? "page" : undefined}
      onClick={(e) => {
        if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
        e.preventDefault();
        ir(para);
      }}
    >
      {nome}
    </a>
  );
  return (
    <>
      <nav className="contas-partes" aria-label={T.partes.rotulo}>
        {parte("/porta-vozes", T.partes.agenda, !emContas)}
        {parte(ENDERECO, T.partes.contas, emContas)}
      </nav>
      {emContas ? <Contas fonte={contas} eu={eu} /> : <PortaVozes fonte={eventos} />}
    </>
  );
}
