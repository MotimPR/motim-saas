import type { Session } from "@supabase/supabase-js";
import { DOMINIO_MOTIM, enderecoDeRetorno } from "./config";
import { supabase } from "./supabase";

// Quem está diante da tela. Quem decide se a conta é do time é o banco (saas.e_membro); o domínio do e-mail só escolhe
// qual das duas mensagens de "Sem acesso" aparece (front_saas.md, no vault-motim, seção 1.2).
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

// O Auth devolve o motivo de um login que não terminou em ?error_description= (ou no #). Só texto, e curto.
function erroDoRetorno(): string | undefined {
  const busca = new URLSearchParams(window.location.search);
  const hash = new URLSearchParams(window.location.hash.replace(/^#/, ""));
  const descricao = busca.get("error_description") ?? hash.get("error_description");
  return descricao ? `O login não terminou: ${descricao.slice(0, 200)}` : undefined;
}

async function estadoDaSessao(sessao: Session | null): Promise<Estado> {
  if (!sessao) {
    const erro = erroDoRetorno();
    return erro ? { tipo: "entrar", erro } : { tipo: "entrar" };
  }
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
    let atual: Estado | undefined;
    let espera: ReturnType<typeof setTimeout> | undefined;
    // Fora do callback do Auth: chamar o banco dentro dele trava o cliente (documentação do supabase-js).
    const conferir = (sessao: Session | null, token: string | null, tentativa: number) => {
      espera = setTimeout(
        () => {
          void estadoDaSessao(sessao).then((estado) => {
            if (!vivo || token !== ultimoToken) return;
            // A conta é reavaliada a cada token novo (renovação de hora em hora, volta para a aba). Para quem já era
            // membro, um erro de rede nessa hora não derruba a casca: segue membro e tenta de novo em silêncio. Se o
            // acesso foi tirado, o banco responde "não é membro" (não um erro) e a tela muda (revisão da #66, achado 4).
            if (estado.tipo === "erro" && atual?.tipo === "membro" && atual.email === (sessao?.user.email ?? "")) {
              if (tentativa < 5) conferir(sessao, token, tentativa + 1);
              return;
            }
            atual = estado;
            aoMudar(estado);
          });
        },
        tentativa === 0 ? 0 : 15000 * tentativa,
      );
    };
    const avaliar = (sessao: Session | null) => {
      const token = sessao?.access_token ?? null;
      if (token === ultimoToken) return;
      ultimoToken = token;
      clearTimeout(espera);
      conferir(sessao, token, 0);
    };
    const { data } = supabase().auth.onAuthStateChange((_evento, sessao) => avaliar(sessao));
    return () => {
      vivo = false;
      clearTimeout(espera);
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
  // Sai desta aba sem depender da rede: o signOut global, que é o padrão, deixa a sessão guardada se a chamada ao
  // servidor falhar (auth-js 2.120.1; revisão da #66, achado 2). O local apaga a sessão do navegador e avisa SIGNED_OUT.
  async sair() {
    await supabase().auth.signOut({ scope: "local" });
  },
};
