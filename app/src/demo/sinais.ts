// As empresas monitoradas e os sinais INVENTADOS para o modo de demonstração e os testes do módulo Sinais (MOT-558), no
// formato de cockpit.ler_sinais (migração saas_sinais_1, MOT-556). Empresas "Empresa Exemplo", pessoas "Pessoa Exemplo",
// perfis de exemplo e endereços no domínio reservado exemplo.test: nenhum dado do banco.
import type { EmpresaMonitorada, Sinal, SinaisDoDia } from "../sinais/sinais";

// Monta o JSON com as contagens que o banco devolveria para esta lista.
export function comContagens(empresas: EmpresaMonitorada[], dia = "2026-12-15"): SinaisDoDia {
  const grupos = [...new Set(empresas.map((e) => e.grupo))].sort();
  const codigos = [...new Set(empresas.flatMap((e) => e.sinais.map((s) => s.codigo)))].sort();
  return {
    versao: "sinais_1",
    dia,
    contagens: {
      por_grupo: grupos.map((grupo) => {
        const doGrupo = empresas.filter((e) => e.grupo === grupo);
        const com = doGrupo.filter((e) => e.sinais.length).length;
        return { grupo, empresas: doGrupo.length, com_sinal: com, sem_sinal: doGrupo.length - com };
      }),
      por_sinal: codigos.map((codigo) => {
        const n = empresas.map((e) => e.sinais.filter((s) => s.codigo === codigo).length);
        return { codigo, sinais: n.reduce((a, b) => a + b, 0), empresas: n.filter(Boolean).length };
      }),
    },
    empresas,
  };
}

const semSinal = (nome: string, grupo = "prospeccao", setor = "Setor de exemplo"): EmpresaMonitorada => ({ nome, setor, porte: "51-200", grupo, sinais: [] });
const comSinal = (nome: string, sinais: Sinal[], grupo?: string, setor?: string): EmpresaMonitorada => ({ ...semSinal(nome, grupo, setor), sinais });

const perfil = (n: number) => `https://www.linkedin.com/in/perfil-de-exemplo-100${n}`;

export const SINAIS_DEMO: SinaisDoDia = comContagens([
  comSinal("Empresa Exemplo Alfa", [
    {
      codigo: "S01",
      subtipo: "primeira_lideranca",
      data: "2026-12-01",
      valido_ate: "2027-03-01",
      evidencia: perfil(1),
      pessoa: { nome: "Pessoa Exemplo Um", cargo: "Diretora de marketing de exemplo", linkedin: perfil(1) },
    },
  ]),
  comSinal("Empresa Exemplo Beta", [
    { codigo: "S16", subtipo: null, data: "2026-11-28", valido_ate: "2027-01-27", evidencia: "https://vagas.exemplo.test/vaga/1", pessoa: null },
    { codigo: "S16", subtipo: null, data: "2026-11-20", valido_ate: "2027-01-19", evidencia: "https://vagas.exemplo.test/vaga/2", pessoa: null },
    {
      codigo: "S01",
      subtipo: "outro_setor",
      data: "2026-10-01",
      valido_ate: "2026-12-16", // vence amanhã e não é o último sinal: a linha avisa (MOT-578)
      evidencia: perfil(2),
      pessoa: { nome: "Pessoa Exemplo Dois", cargo: "CMO de exemplo", linkedin: perfil(2) },
    },
  ]),
  comSinal("Empresa Exemplo Gama", [
    {
      codigo: "S01",
      subtipo: "promovida_de_dentro",
      data: "2026-11-01",
      valido_ate: "2026-12-20",
      evidencia: "http://www.linkedin.com/in/perfil-de-exemplo-1003",
      pessoa: { nome: "Pessoa Exemplo Três", cargo: "Head de comunicação de exemplo", linkedin: perfil(3) },
    },
  ]),
  comSinal(
    "Empresa Exemplo Delta",
    [{ codigo: "S21", subtipo: null, data: "2026-10-20", valido_ate: "2026-12-15", evidencia: "https://premio.exemplo.test/2026", pessoa: null }],
    "negociacao",
    "Varejo de exemplo",
  ),
  comSinal("Empresa Exemplo Épsilon", [
    {
      codigo: "S01",
      subtipo: null,
      data: "2026-10-01",
      valido_ate: "2027-01-05",
      evidencia: null,
      pessoa: { nome: "Pessoa Exemplo Quatro", cargo: null, linkedin: null },
    },
  ]),
  semSinal("Água Exemplo Saneamento"),
  semSinal("Empresa Exemplo Capa"),
  semSinal("Empresa Exemplo de Nome Comprido Indústria e Comércio", "negociacao"),
  semSinal("Empresa Exemplo Delta", "prospeccao", "Educação de exemplo"), // o mesmo nome da outra: as duas mostram o setor
  semSinal("Empresa Exemplo Zeta", "negociacao"),
]);
