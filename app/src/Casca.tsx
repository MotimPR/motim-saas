import { useEffect, useId, useRef, useState, type ReactNode } from "react";
import { Logo } from "./Logo";
import { MODULOS, type Modulo } from "./modulos";

// A casca (front_saas.md, no vault-motim, seção 1.3): barra do topo, menu dos módulos e a área do módulo aberto.
export function Casca({
  nome,
  modulo,
  aoTrocarModulo,
  aoSair,
  children,
}: {
  nome: string;
  modulo: Modulo;
  aoTrocarModulo: (m: Modulo) => void;
  aoSair: () => Promise<void>;
  children: ReactNode;
}) {
  const [menuAberto, setMenuAberto] = useState(false);
  const [contaAberta, setContaAberta] = useState(false);
  const idMenu = useId();
  const idConta = useId();
  const conta = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!contaAberta) return;
    const fechar = (e: MouseEvent | KeyboardEvent) => {
      if (e instanceof KeyboardEvent ? e.key === "Escape" : !conta.current?.contains(e.target as Node)) {
        setContaAberta(false);
      }
    };
    document.addEventListener("mousedown", fechar);
    document.addEventListener("keydown", fechar);
    return () => {
      document.removeEventListener("mousedown", fechar);
      document.removeEventListener("keydown", fechar);
    };
  }, [contaAberta]);

  return (
    <div className="casca">
      <header className="topo">
        <button
          type="button"
          className="botao-modulos"
          aria-expanded={menuAberto}
          aria-controls={idMenu}
          onClick={() => setMenuAberto((v) => !v)}
        >
          Módulos
        </button>
        <Logo />
        <div className="espaco" />
        <div className="pessoa" ref={conta}>
          <button
            type="button"
            aria-expanded={contaAberta}
            aria-controls={idConta}
            aria-label={`Conta de ${nome}`}
            onClick={() => setContaAberta((v) => !v)}
          >
            <span className="nome-pessoa">{nome}</span> <span aria-hidden="true">▾</span>
          </button>
          <ul id={idConta} hidden={!contaAberta}>
            <li>
              <button type="button" onClick={() => void aoSair()}>
                Sair
              </button>
            </li>
          </ul>
        </div>
      </header>
      <div className="casca-corpo">
        <nav className={menuAberto ? "menu aberto" : "menu"} id={idMenu} aria-label="Módulos">
          <h2>Módulos</h2>
          <ul>
            {MODULOS.map((m) => (
              <li key={m.caminho}>
                <a
                  href={m.caminho}
                  aria-current={m.caminho === modulo.caminho ? "page" : undefined}
                  onClick={(e) => {
                    if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey || e.button !== 0) return;
                    e.preventDefault();
                    setMenuAberto(false);
                    aoTrocarModulo(m);
                  }}
                >
                  {m.nome}
                  {m.emBreve ? <span className="selo">em breve</span> : null}
                </a>
              </li>
            ))}
          </ul>
        </nav>
        <main className="modulo" id="area-modulo" tabIndex={-1}>
          {children}
        </main>
      </div>
    </div>
  );
}

export function ModuloSemTela({ modulo }: { modulo: Modulo }) {
  return (
    <div className="vazio">
      <h1>{modulo.nome}</h1>
      <p>
        <span className="selo">em breve</span>
      </p>
      <p>{modulo.emBreve?.oQue}</p>
      <p>{modulo.emBreve?.onde}</p>
    </div>
  );
}
