import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import "@motim/design-system/tokens.css";
import "./estilo.css";
import { App } from "./App";
import { acessoSupabase, type Acesso } from "./acesso";
import { fonteSupabase, type Fonte } from "./fonte";

async function iniciar() {
  let acesso: Acesso;
  let fonte: Fonte;
  // O modo de demonstração (npm run dev:demo) não fala com o Supabase e mostra dados inventados. Fora dele, o
  // build de produção nem leva o arquivo de demonstração (scripts/conferir_build.mjs confere).
  if (import.meta.env.MODE === "demo") {
    const demo = await import("./demo/demo");
    acesso = demo.acessoDemo;
    fonte = demo.fonteDemo;
  } else {
    acesso = acessoSupabase;
    fonte = fonteSupabase;
  }
  createRoot(document.getElementById("raiz")!).render(
    <StrictMode>
      <App acesso={acesso} fonte={fonte} />
    </StrictMode>,
  );
}

void iniciar();
