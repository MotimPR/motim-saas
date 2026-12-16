import type { Session } from "@supabase/supabase-js";
import { DOMINIO_MOTIM, enderecoDeRetorno } from "./config";
import { supabase } from "./supabase";

// Quem está diante da tela. Quem decide se a conta é do time é o banco (saas.e_membro); o domínio do e-mail só escolhe
// qual das duas mensagens de "Sem acesso" aparece (design/front_saas.md, seção 1.2).
export type Estado =
  | { tipo: "carregando" }
  | { tipo: "entrar"; erro?: string }
  | { tipo: "sem-acesso"; email: string; motivo: "fora-do-dominio" | "fora-da-lista" }
  | { tipo: "membro"; nome: string; email: string }
  | { tipo: "erro"; mensagem: string };

export interface Acesso {
  observar(aoMudar: (estado: Estado) => void): () => void;
  entrar(): Promise<void>;
  sair(): Promise<void>;
}

export function eDoDominio(email: string): boolean {
  return email.toLowerCase().endsWith("@" + DOMINIO_MOTIM);
}

function nomeDaConta(sessao: Session): string {
  const meta = sessao.user.user_metadata ?? {};
  const nome = typeof meta.full_name === "string" ? meta.full_name : typeof meta.name === "string" ? meta.name : "";
  return nome.trim() || sessao.user.email || "";
}

async function estadoDaSessao(sessao: Session | null): Promise<Estado> {
  if (!sessao) return { tipo: "entrar" };
  const email = sessao.user.email ?? "";
  const { data, error } = await supabase().schema("saas").rpc("e_membro");
  if (error) return { tipo: "erro", mensagem: "Não deu para conferir o seu acesso agora. Tente de novo em instantes." };
  if (data === true) return { tipo: "membro", nome: nomeDaConta(sessao), email };
  return { tipo: "sem-acesso", email, motivo: eDoDominio(email) ? "fora-da-lista" : "fora-do-dominio" };
}

export const acessoSupabase: Acesso = {
  observar(aoMudar) {
    let vivo = true;
    let ultimoToken: string | null | undefined;
    const avaliar = (sessao: Session | null) => {
      const token = sessao?.access_token ?? null;
      if (token === ultimoToken) return;
      ultimoToken = token;
      // Fora do callback do Auth: chamar o banco dentro dele trava o cliente (documentação do supabase-js).
      setTimeout(() => {
        void estadoDaSessao(sessao).then((estado) => {
          if (vivo && token === ultimoToken) aoMudar(estado);
        });
      }, 0);
    };
    const { data } = supabase().auth.onAuthStateChange((_evento, sessao) => avaliar(sessao));
    return () => {
      vivo = false;
      data.subscription.unsubscribe();
    };
  },
  async entrar() {
    const { error } = await supabase().auth.signInWithOAuth({
      provider: "google",
      options: {
        redirectTo: enderecoDeRetorno(window.location.origin),
        queryParams: { hd: DOMINIO_MOTIM, prompt: "select_account" },
      },
    });
    if (error) throw error;
  },
  async sair() {
    await supabase().auth.signOut();
  },
};
