// A única configuração que vai para o navegador: o endereço do Supabase do motim-editor e a chave PÚBLICA dele.
// A chave pública é de todo mundo que abre a página; quem protege o dado é o banco (saas.e_membro e as funções de
// leitura do geo, migrações saas_geo_1 e saas_geo_3). Nenhuma chave secreta entra no app.
export const SUPABASE_URL = "https://ouljcwujlcbjfbcguesa.supabase.co";
export const SUPABASE_CHAVE_PUBLICA = "sb_publishable_0GKoFWlam8rxSU8Qfo4HRg_SirCO7OB";

// O login pede ao Google uma conta do domínio da MOTIM. Isso só filtra a escolha da conta; quem decide o acesso é o
// banco (front_saas.md, no vault-motim, seção 1.1).
export const DOMINIO_MOTIM = "motim.cc";

// O retorno do login é a raiz do site com a barra no fim (https://saas.motim.cc/ em produção). Sem a barra, o
// endereço não casa com a regra das Redirect URLs do Auth, e o login cai no Site URL.
export function enderecoDeRetorno(origem: string): string {
  return origem.replace(/\/+$/, "") + "/";
}
