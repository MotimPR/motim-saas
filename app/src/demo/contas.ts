// As contas do modo de demonstração e dos testes (MOT-588 e MOT-589): empresas e pessoas INVENTADAS, com a gravação em memória. Imita do
// banco (saas_eventos_3 e saas_clipping_5) só o que a tela percebe: a versão, quem conferiu, o perfil sem setor, a história e o nome
// repetido de porta-voz.
import type { DadosDoPerfil, FonteDeContas } from "../contas/fonteContas";
import type { Conta, PortaVoz } from "../contas/regras";
import type { Mudanca } from "../eventos/regras";
import { ErroDeGravacao } from "../fonte";

export function contaDe(marca: string, nome: string, x: Partial<Conta> = {}): Conta {
  return {
    marca, nome, setores: null, setor_na_ficha: null, setores_de_quem_compra: null, cidades: null, concorrentes: null, escopo: null, renovacao: null,
    quem_atende: null, conferido_em: null, conferido_por_nome: null, versao: 0, ...x,
  };
}

const CONTAS: Conta[] = [
  contaDe("exemplo-alfa", "Empresa Alfa", {
    setores: ["Finanças e fintech", "Tecnologia e software"], setor_na_ficha: "Fintech B2B / meios de pagamento", setores_de_quem_compra: ["Varejo e e-commerce"],
    cidades: ["São Paulo/SP"], concorrentes: ["Concorrente Um", "Concorrente Dois"], escopo: "Assessoria de imprensa e conteúdo para o LinkedIn dos executivos", renovacao: "2027-06-30",
  }),
  contaDe("exemplo-beta", "Empresa Beta", {
    setores: ["Saúde"], setor_na_ficha: "Healthtech", setores_de_quem_compra: ["Saúde", "RH e liderança"], cidades: ["Recife/PE", "Curitiba/PR"], escopo: "Assessoria de imprensa",
    quem_atende: "Pessoa Exemplo", conferido_em: "2026-12-20T14:30:00Z", conferido_por_nome: "Pessoa Exemplo",
  }),
  contaDe("exemplo-delta", "Empresa Delta", { setor_na_ficha: "Deep tech", concorrentes: ["Concorrente Três"] }),
  contaDe("exemplo-gama", "Empresa Gama", { setores: ["IA e dados"], setor_na_ficha: "Inteligência artificial", setores_de_quem_compra: [], cidades: ["Campinas/SP"], quem_atende: "Outra Pessoa Exemplo", renovacao: "2027-03-15" }),
];
const PESSOAS: Record<string, PortaVoz[]> = {
  "exemplo-beta": [
    { id: 1, nome: "Executiva Exemplo", cargo: "CEO", ativo: true },
    { id: 2, nome: "Executivo Exemplo", cargo: null, ativo: true },
    { id: 3, nome: "Pessoa que Saiu", cargo: "Diretora de produto", ativo: false },
  ],
};

/** "outraPessoa" grava como quem não é a pessoa da tela: serve para os testes de duas pessoas na mesma conta. */
export function bancoDeContas(
  contas: Conta[] = CONTAS,
  pessoas: Record<string, PortaVoz[]> = PESSOAS,
  eu = { nome: "Pessoa de demonstração", email: "pessoa@motim.cc" },
): FonteDeContas & { outraPessoa(marca: string, dados: Partial<DadosDoPerfil>): void } {
  const linhas = structuredClone(contas);
  const cadastro = new Map(Object.entries(structuredClone(pessoas)));
  const historia = new Map<string, Array<Mudanca & { id: number }>>();
  let ultimo = 0;
  const contar = (c: Conta, tipo: string, campos: Mudanca["campos"], por_email: string | null) => {
    c.versao = ++ultimo;
    historia.set(c.marca, [...(historia.get(c.marca) ?? []), { id: ultimo, quando: new Date().toISOString(), tipo, campos, por_email }]);
  };
  for (const c of linhas) contar(c, "inclusao", {}, null);

  const travar = (marca: string, versao: number): Conta => {
    const c = linhas.find((l) => l.marca === marca);
    if (!c) throw new ErroDeGravacao("eventos: conta inexistente", "P0002");
    if (c.versao !== versao) throw new ErroDeGravacao("eventos: o perfil mudou depois que você abriu", "PT409");
    return c;
  };
  const gravar = (c: Conta, dados: Partial<DadosDoPerfil>, quem: { nome: string; email: string }, confere: boolean): number => {
    const x: Partial<Conta> = { ...dados, ...(confere ? { conferido_em: new Date().toISOString(), conferido_por_nome: quem.nome } : {}) };
    if (confere && !{ ...c, ...x }.setores?.length) throw new ErroDeGravacao("eventos: a conta precisa de pelo menos um setor", "23514");
    const campos = Object.fromEntries((Object.keys(x) as Array<keyof Conta>).filter((k) => JSON.stringify(c[k]) !== JSON.stringify(x[k])).map((k) => [k, { de: c[k], para: x[k] }]));
    Object.assign(c, x);
    if (Object.keys(campos).length) contar(c, "mudanca", campos, quem.email);
    return c.versao;
  };
  const soQuemAtende = (d: Partial<DadosDoPerfil>) => Object.keys(d).every((k) => k === "quem_atende");
  const repetida = (marca: string, nome: string, menos?: number) => cadastro.get(marca)?.find((p) => p.id !== menos && p.nome.toLowerCase() === nome.toLowerCase());
  return {
    listar: async () => structuredClone(linhas),
    historico: async (marca, depoisDe = 0) => structuredClone((historia.get(marca) ?? []).filter((m) => m.id > depoisDe)),
    conferir: async (marca, versao) => gravar(travar(marca, versao), {}, eu, true),
    corrigir: async (marca, versao, dados) => gravar(travar(marca, versao), dados, eu, !soQuemAtende(dados)),
    portaVozes: async (marca) => structuredClone(cadastro.get(marca) ?? []),
    async incluirPortaVoz(marca, nome, cargo) {
      const ja = repetida(marca, nome);
      if (ja) throw new ErroDeGravacao("este porta-voz já está cadastrado neste cliente", "23505", `id ${ja.id}`);
      const id = Math.max(0, ...[...cadastro.values()].flat().map((p) => p.id)) + 1;
      cadastro.set(marca, [...(cadastro.get(marca) ?? []), { id, nome, cargo, ativo: true }]);
      return id;
    },
    async corrigirPortaVoz(id, nome, cargo, ativo) {
      for (const [marca, lista] of cadastro) {
        const p = lista.find((x) => x.id === id);
        if (!p) continue;
        if (repetida(marca, nome, id)) throw new ErroDeGravacao("duplicate key value violates unique constraint", "23505", "Key (marca, lower(nome)) already exists.");
        Object.assign(p, { nome, cargo, ativo });
        return id;
      }
      throw new ErroDeGravacao("porta-voz inexistente", "P0002");
    },
    outraPessoa: (marca, dados) => void gravar(linhas.find((l) => l.marca === marca)!, dados, { nome: "Colega Exemplo", email: "colega@motim.cc" }, !soQuemAtende(dados)),
  };
}
