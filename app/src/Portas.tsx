import { useState, type ReactNode } from "react";
import { Logo } from "./Logo";

// As duas telas de fora da casca: Entrar e Sem acesso (front_saas.md, no vault-motim, seções 1.1 e 1.2).

export function Entrar({ aoEntrar, erro }: { aoEntrar: () => Promise<void>; erro?: string }) {
  const [indo, setIndo] = useState(false);
  const [falha, setFalha] = useState<string | undefined>(erro);
  return (
    <main className="porta" aria-labelledby="t-entrar">
      <div className="cartao">
        <Logo />
        <h1 id="t-entrar">SaaS da MOTIM</h1>
        <p>Os dados de PR, GEO e pré-vendas do time, num lugar só.</p>
        {falha ? (
          <p className="alerta" role="alert">
            {falha}
          </p>
        ) : null}
        <button
          type="button"
          className="botao"
          disabled={indo}
          onClick={() => {
            setIndo(true);
            setFalha(undefined);
            aoEntrar().catch(() => {
              setIndo(false);
              setFalha("Não deu para abrir o login do Google. Tente de novo.");
            });
          }}
        >
          Entrar com o Google
        </button>
        <p className="apoio">Só para contas @motim.cc.</p>
      </div>
    </main>
  );
}

export function SemAcesso({
  email,
  motivo,
  aoSair,
}: {
  email: string;
  motivo: "fora-do-dominio" | "fora-da-lista";
  aoSair: () => Promise<void>;
}) {
  return (
    <main className="porta" aria-labelledby="t-sem">
      <div className="cartao">
        <Logo />
        {motivo === "fora-do-dominio" ? (
          <>
            <h1 id="t-sem">Esta conta não é da MOTIM</h1>
            <div className="alerta">
              Esta conta (<strong>{email}</strong>) não é da MOTIM. Entre com o seu e-mail @motim.cc.
            </div>
          </>
        ) : (
          <>
            <h1 id="t-sem">Sua conta ainda não está liberada</h1>
            <div className="alerta">
              Você entrou como <strong>{email}</strong>. Peça acesso ao Felipe; depois, é só entrar de novo.
            </div>
          </>
        )}
        <button type="button" className="botao secundario" onClick={() => void aoSair()}>
          Sair
        </button>
      </div>
    </main>
  );
}

export function Aviso({ titulo, texto, children }: { titulo: string; texto: string; children?: ReactNode }) {
  return (
    <main className="porta" aria-labelledby="t-aviso">
      <div className="cartao">
        <Logo />
        <h1 id="t-aviso">{titulo}</h1>
        <p>{texto}</p>
        {children ? <div className="acoes">{children}</div> : null}
      </div>
    </main>
  );
}
