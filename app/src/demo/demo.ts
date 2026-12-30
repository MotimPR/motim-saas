// Modo de demonstração (npm run dev:demo): a casca e os módulos Presença em IA, Links de PR, Cockpit, Sinais, Porta-vozes e Blog sem Supabase,
// com dados inventados.
// Mostra também as telas de fora da casca: ?tela=entrar ou ?tela=sem-acesso (e &motivo=fora-do-dominio).
import type { Acesso, Estado } from "../acesso";
import type { Fonte } from "../fonte";
import { bancoDoBlog } from "./blog";
import { bancoDeContas } from "./contas";
import { bancoDeEventos } from "./eventos";
import { CHAT_DEMO, COCKPIT_DEMO, FILA_DEMO, TAXAS_DEMO } from "./cockpit";
import { AUDIENCIAS_DEMO, CADASTRO_DEMO, MATERIAS_DEMO, TIERS_DEMO } from "./materias";
import { metasEmMemoria } from "./metas";
import { relacionamentosEmMemoria } from "./relacionamentos";
import { PAINEL_DEMO } from "./secoes";
import { SINAIS_DEMO } from "./sinais";

function estadoPedido(): Estado {
  const p = new URLSearchParams(window.location.search);
  const tela = p.get("tela");
  if (tela === "entrar") return { tipo: "entrar" };
  if (tela === "sem-acesso") {
    return p.get("motivo") === "fora-do-dominio"
      ? { tipo: "sem-acesso", email: "pessoa@exemplo.invalid", motivo: "fora-do-dominio" }
      : { tipo: "sem-acesso", email: "pessoa@motim.cc", motivo: "fora-da-lista" };
  }
  return { tipo: "membro", nome: "Pessoa de demonstração", email: "pessoa@motim.cc" };
}

export const acessoDemo: Acesso = {
  observar(aoMudar) {
    const t = setTimeout(() => aoMudar(estadoPedido()), 0);
    return () => clearTimeout(t);
  },
  async entrar() {
    window.location.search = "";
  },
  async sair() {
    window.location.search = "?tela=entrar";
  },
};

// A demonstração não grava; a tela mostra esta frase em vez do "tente de novo em instantes".
const NAO_GRAVA = () =>
  Object.assign(new Error("a demonstração não grava"), { textoDaTela: "A demonstração não grava: os dados são de exemplo." });

// Relacionamentos grava em memória, e quem volta por causa da reunião aparece na Fila de exemplo (MOT-569).
const { voltas: voltasAFila, ...relacionamentos } = relacionamentosEmMemoria();

export const fonteDemo: Fonte = {
  async listarRodadas() {
    return [
      { marca: "marca-exemplo", rodada: "2026-12-11", gravada_em: "2026-12-11T12:00:00+00:00", painel_gerado_em: "2026-12-11T12:30:00+00:00" },
      { marca: "marca-exemplo", rodada: "2026-12-10", gravada_em: "2026-12-10T12:00:00+00:00", painel_gerado_em: "2026-12-10T12:30:00+00:00" },
    ];
  },
  async lerPainel(marca, rodada) {
    return { marca, rodada, versao_calculo: "demonstracao", gerado_em: PAINEL_DEMO.gerado_em, leitura: PAINEL_DEMO };
  },
  async listarMaterias() {
    return MATERIAS_DEMO;
  },
  async listarAudiencias() {
    return AUDIENCIAS_DEMO;
  },
  async listarTiers() {
    return TIERS_DEMO;
  },
  async lerCadastro() {
    return CADASTRO_DEMO;
  },
  async listarClientes() {
    return [
      { marca: "motim", nome: "Marca Exemplo", materias: MATERIAS_DEMO.length },
      { marca: "sem-meta", nome: "Marca Exemplo sem meta", materias: MATERIAS_DEMO.length },
    ];
  },
  // As metas gravam em memória, como os Relacionamentos: recarregar a página volta aos dados de exemplo.
  ...metasEmMemoria(),
  // A demonstração não grava matéria: o formulário mostra o erro de sempre.
  async incluirMateria() {
    throw NAO_GRAVA();
  },
  async corrigirMateria() {
    throw NAO_GRAVA();
  },
  async lerCockpit(dia) {
    return dia ? { ...COCKPIT_DEMO, dia } : COCKPIT_DEMO;
  },
  async lerFila(dia) {
    const fila = dia ? { ...FILA_DEMO, dia } : FILA_DEMO;
    const voltas = voltasAFila(fila.dia);
    const { ativas, vence_hoje } = fila.contagens;
    const contagens = { ...fila.contagens, ativas: ativas + voltas.length, vence_hoje: vence_hoje + voltas.length };
    return { ...fila, contagens, vence_hoje: [...voltas, ...fila.vence_hoje] };
  },
  // Relacionamentos grava em memória: recarregar a página volta aos dados de exemplo.
  ...relacionamentos,
  async lerTaxas(dia) {
    if (!dia) return TAXAS_DEMO;
    const de = new Date(Date.parse(dia + "T12:00:00Z") - 29 * 86_400_000).toISOString().slice(0, 10);
    return { ...TAXAS_DEMO, dia, de };
  },
  async lerSinais() {
    return SINAIS_DEMO;
  },
  chat: CHAT_DEMO,
  blog: bancoDoBlog(),
  eventos: bancoDeEventos(),
  contas: bancoDeContas(),
};
