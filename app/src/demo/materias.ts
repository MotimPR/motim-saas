// Matérias INVENTADAS para o modo de demonstração e os testes do módulo Links de PR (MOT-465). Veículos e endereços
// fictícios (domínios .example), da "Marca Exemplo": nenhum nome de cliente nem dado coletado.
import type { Audiencia, CadastroDoCliente, Materia, TierDaMateria } from "../fonte";

function materia(id: number, campos: Partial<Materia>): Materia {
  return {
    id,
    veiculo: "Jornal Exemplo",
    url_original: `https://jornal.example/marca-exemplo/${id}`,
    titulo: `Marca Exemplo na matéria ${id}`,
    publicado_em: "2026-10-01",
    tipo_conteudo: "materia",
    checada_em: null,
    resultado: null,
    status_http: null,
    url_final: null,
    ...campos,
  };
}

const CHECADA = "2026-12-17T01:30:00Z"; // 16/12 em Brasília

// Uma matéria por situação do selo, mais as sem checagem, a sem título e o conteúdo de marca.
export const MATERIAS_DEMO: Materia[] = [
  materia(1, { titulo: "Marca Exemplo lança produto novo", publicado_em: "2026-11-20", checada_em: CHECADA, resultado: "viva", status_http: 200, url_final: "https://jornal.example/marca-exemplo/1" }),
  materia(2, { veiculo: "Revista Modelo", url_original: "https://revista.example/a/2", publicado_em: "2026-11-02", checada_em: CHECADA, resultado: "redirecionada", status_http: 200, url_final: "https://revista.example/nova/2" }),
  materia(3, { veiculo: "Portal Fictício", url_original: "https://portal.example/3", publicado_em: "2026-09-15", checada_em: CHECADA, resultado: "nao_encontrada", status_http: 404 }),
  materia(4, { veiculo: "Portal Fictício", url_original: "https://portal.example/4", publicado_em: "2026-08-10", checada_em: CHECADA, resultado: "bloqueada", status_http: 403 }),
  materia(5, { veiculo: "Blog Inventado", url_original: "https://blog.example/5", publicado_em: "2026-07-01", tipo_conteudo: "conteudo_de_marca", checada_em: CHECADA, resultado: "erro_rede" }),
  materia(6, { veiculo: "Revista Modelo", url_original: "https://revista.example/a/6", publicado_em: "2026-06-20", checada_em: CHECADA, resultado: "inicio", status_http: 200, url_final: "https://revista.example/" }),
  materia(7, { url_original: "https://jornal.example/7", publicado_em: "2026-05-05", checada_em: CHECADA, resultado: "erro_http", status_http: 500 }),
  materia(8, { url_original: "https://jornal.example/8", publicado_em: "2026-04-04", checada_em: CHECADA, resultado: "robots_proibe" }),
  materia(9, { url_original: "https://jornal.example/9", publicado_em: "2026-03-03", checada_em: CHECADA, resultado: "nao_pedida" }),
  materia(10, { url_original: "https://jornal.example/10", publicado_em: "2026-02-02", checada_em: CHECADA, resultado: "redirecionamentos_demais" }),
  materia(11, { veiculo: "Gazeta Exemplar", url_original: "https://gazeta.example/11", titulo: "   ", publicado_em: "2025-12-12" }),
  materia(12, { veiculo: "Gazeta Exemplar", url_original: "https://gazeta.example/12", titulo: "Gestão de crise na Marca Exemplo", publicado_em: "2025-06-30", tipo_conteudo: "conteudo_de_marca" }),
];

// Medições INVENTADAS de audiência (MOT-514): um veículo com tráfego de busca, um só com visitantes únicos e o resto sem medição.
export const AUDIENCIAS_DEMO: Audiencia[] = [
  { veiculo: "Jornal Exemplo", metrica: "trafego_de_busca", mes_referencia: "2026-10-01", valor: 1200000, fonte: "semrush" },
  { veiculo: "Revista Modelo", metrica: "visitantes_unicos", mes_referencia: "2026-10-01", valor: 90000, fonte: "midia_kit" },
];

// Tiers INVENTADOS (MOT-519), um por camada, com e sem subtipo; a 4 e as mais antigas ficam sem tier.
export const TIERS_DEMO: TierDaMateria[] = [
  { materia_id: 1, tier: 1, subtipo_tier2: null, camada: "veiculo" },
  { materia_id: 2, tier: 2, subtipo_tier2: "especializado", camada: "cliente" },
  { materia_id: 3, tier: 2, subtipo_tier2: "regional_premium", camada: "setor" },
  { materia_id: 5, tier: 1, subtipo_tier2: null, camada: "veiculo" },
  { materia_id: 6, tier: 2, subtipo_tier2: null, camada: "materia" },
  ...[4, 7, 8, 9, 10, 11, 12].map((materia_id) => ({ materia_id, tier: null, subtipo_tier2: null, camada: null })),
];

// Participações, porta-vozes e pautas INVENTADOS (MOT-519). A 4 em diante, salvo a 5, não foram classificadas.
export const CADASTRO_DEMO: CadastroDoCliente = {
  portaVozes: [
    { id: 1, nome: "Pessoa Exemplo", cargo: "Diretora", ativo: true },
    { id: 2, nome: "Pessoa Modelo", cargo: null, ativo: false },
  ],
  pautas: [
    { id: 1, nome: "Lançamento fictício", origem: "proativa", ativa: true },
    { id: 2, nome: "Assunto do momento", origem: "oportunidade", ativa: true },
  ],
  participacoes: [
    { materia_id: 1, participacao: "entrevista", pauta_id: 1, porta_vozes: [{ id: 1, papel: "entrevistado" }, { id: 2, papel: "citado_de_material" }] },
    { materia_id: 2, participacao: "mencao", pauta_id: 1, porta_vozes: [] },
    { materia_id: 3, participacao: "citacao_de_material", pauta_id: 2, porta_vozes: [{ id: 1, papel: "citado_de_material" }] },
    { materia_id: 5, participacao: "artigo_assinado", pauta_id: null, porta_vozes: [{ id: 2, papel: "autor" }] },
    ...[4, 6, 7, 8, 9, 10, 11, 12].map((materia_id) => ({ materia_id, participacao: null, pauta_id: null, porta_vozes: [] })),
  ],
};
