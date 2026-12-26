import { cleanup, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { Estado } from "./acesso";
import { App } from "./App";
import { LEITURA_DEMO } from "./demo/dados";
import { comContagens, SINAIS_DEMO } from "./demo/sinais";
import { ErroDeLeitura, type Fonte } from "./fonte";
import { MODULOS } from "./modulos";
import { Sinais } from "./sinais/ModuloSinais";
import {
  lerSinaisDoDia,
  linkDoPerfil,
  linkHttps,
  resumir,
  SinaisInvalidos,
  TEXTOS_PADRAO,
  type EmpresaMonitorada,
  type Sinal,
} from "./sinais/sinais";
import { acessoFixo, fonteCom, marcarTodos } from "./testes_apoio";

// O módulo Sinais (MOT-558). Empresas, pessoas e endereços INVENTADOS (src/demo/sinais.ts).

const membro: Estado = { tipo: "membro", nome: "Pessoa do time", email: "pessoa@motim.cc" };
const T = TEXTOS_PADRAO;

beforeEach(() => window.history.replaceState(null, "", "/sinais"));
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

// Cópia solta, sem tipo, para os testes estragarem o formato.
const copia = (): any => structuredClone(SINAIS_DEMO);

function fonteDe(lerSinais: () => Promise<unknown>): Fonte {
  return { ...fonteCom(LEITURA_DEMO), lerSinais };
}

async function abrir(json: unknown = copia()) {
  render(<Sinais fonte={fonteDe(async () => json)} />);
  await screen.findByRole("group", { name: T.lista });
}

const linhas = () => [...document.querySelectorAll("tbody tr")].map((tr) => [...tr.children].map((td) => td.textContent ?? ""));
const nomes = () => [...document.querySelectorAll("tbody td.empresa strong")].map((x) => x.textContent);
const mostrando = () => document.querySelector(".mostrando-sinais")!.textContent;
const cifras = () => [...document.querySelectorAll(".cifra")].map((x) => x.textContent);
const opcoesDe = (rotulo: string) => [...screen.getByLabelText<HTMLSelectElement>(rotulo).options].map((o) => o.textContent);

// Vigia as saídas do navegador por onde um dado de pessoa poderia escapar.
function vigiar() {
  const espias = [
    ...(["log", "info", "warn", "error", "debug"] as const).map((k) => vi.spyOn(console, k)),
    vi.spyOn(Storage.prototype, "setItem"),
    vi.spyOn(window.history, "pushState"),
    vi.spyOn(window.history, "replaceState"),
  ];
  return () => {
    for (const espia of espias) expect(espia).not.toHaveBeenCalled();
    expect(window.location.pathname + window.location.search + window.location.hash).toBe("/sinais");
    expect(document.cookie).toBe("");
  };
}

const sinal = (x: Partial<Sinal> = {}): Sinal => ({
  codigo: "S16",
  subtipo: null,
  data: "2026-12-10",
  valido_ate: "2027-02-01",
  evidencia: "https://noticia.exemplo.test/1",
  pessoa: null,
  ...x,
});
const empresa = (x: Partial<EmpresaMonitorada> = {}): EmpresaMonitorada => ({
  nome: "Empresa Exemplo",
  setor: null,
  porte: null,
  grupo: "prospeccao",
  sinais: [],
  ...x,
});

describe("Sinais na casca", () => {
  it("o menu tem Links de PR, Coleta de notícias e Sinais, nessa ordem, e /sinais abre a tela", async () => {
    const caminhos = MODULOS.map((m) => m.caminho);
    const links = caminhos.indexOf("/links-de-pr");
    expect(caminhos.slice(links, links + 3)).toEqual(["/links-de-pr", "/coleta", "/sinais"]);
    render(<App acesso={acessoFixo(membro)} fonte={fonteDe(async () => copia())} />);
    expect(await screen.findByRole("heading", { name: "Sinais", level: 1 })).toBeTruthy();
    expect(screen.getByRole("link", { name: "Sinais" }).getAttribute("aria-current")).toBe("page");
    await screen.findByRole("group", { name: T.lista });
    expect(document.title).toBe("Sinais · SaaS da MOTIM");
  });

  it("chega na tela pelo teclado, a partir do menu", async () => {
    window.history.replaceState(null, "", "/links-de-pr");
    render(<App acesso={acessoFixo(membro)} fonte={fonteDe(async () => copia())} />);
    (await screen.findByRole("link", { name: "Sinais" })).focus();
    await userEvent.keyboard("{Enter}");
    await screen.findByRole("group", { name: T.lista });
    expect(window.location.pathname).toBe("/sinais");
    // Do primeiro campo, o Tab passa pelos filtros e chega à lista.
    screen.getByLabelText(T.filtros.busca).focus();
    for (const rotulo of [T.filtros.grupo, T.filtros.tipo, T.filtros.sinal]) {
      await userEvent.tab();
      expect(document.activeElement).toBe(screen.getByLabelText(rotulo));
    }
    await userEvent.tab();
    expect(document.activeElement).toBe(screen.getByRole("group", { name: T.lista }));
  });
});

describe("o que a tela mostra", () => {
  it("no topo: monitoradas, com sinal e os sinais que vencem em 7 dias", async () => {
    await abrir();
    expect(cifras()).toEqual(["10 empresas monitoradas", "5 com sinal válido", "3 sinais vencem nos próximos 7 dias"]);
    expect(screen.getByText("Sinais válidos em 15/12/2026")).toBeTruthy();
    expect(mostrando()).toBe("Todas as 10 empresas");
  });

  it("uma linha por empresa, na ordem do banco: último sinal, pessoa, quando, validade e prova", async () => {
    await abrir();
    expect(linhas()).toEqual([
      [
        "Empresa Exemplo AlfaProspecção",
        "Nova liderança de marketingprimeira liderança da área",
        "Pessoa Exemplo UmDiretora de marketing de exemploLinkedIn",
        "dez/2026início no cargo",
        "01/03/2027",
        "Ver prova",
      ],
      [
        "Empresa Exemplo BetaProspecção",
        "Vaga de marketing ou comunicaçãoe mais 1 sinal válido, vence amanhã",
        "sinal da empresa",
        "28/11/2026",
        "27/01/2027",
        "Ver prova",
      ],
      [
        "Empresa Exemplo GamaProspecção",
        "Nova liderança de marketingpromoção interna",
        "Pessoa Exemplo TrêsHead de comunicação de exemploLinkedIn",
        "nov/2026início no cargo",
        "20/12/2026vence em 5 dias",
        "Ver prova",
      ],
      [
        "Empresa Exemplo DeltaVarejo de exemploNegociação aberta",
        "Prêmio ou ranking",
        "sinal da empresa",
        "20/10/2026",
        "15/12/2026vence hoje",
        "Ver prova",
      ],
      [
        "Empresa Exemplo ÉpsilonProspecção",
        "Nova liderança de marketing",
        "Pessoa Exemplo Quatrofalta: cargofalta: LinkedIn",
        "out/2026início no cargo",
        "05/01/2027",
        "falta: link da prova",
      ],
      ["Água Exemplo SaneamentoProspecção", "sem sinal válido"],
      ["Empresa Exemplo CapaProspecção", "sem sinal válido"],
      ["Empresa Exemplo de Nome Comprido Indústria e ComércioNegociação aberta", "sem sinal válido"],
      ["Empresa Exemplo DeltaEducação de exemploProspecção", "sem sinal válido"],
      ["Empresa Exemplo ZetaNegociação aberta", "sem sinal válido"],
    ]);
  });

  it("nenhum código interno aparece, nem no HTML; sinal, subtipo e grupo que a tela não conhece ganham nome neutro", async () => {
    const e = [
      empresa({ nome: "Um", sinais: [sinal({ codigo: "S99", subtipo: "algo_interno" })] }),
      empresa({ nome: "Dois", sinais: [sinal({ codigo: "S01", subtipo: "__proto__" })] }),
      empresa({ nome: "Três", grupo: "grupo_novo" }),
      empresa({ nome: "Quatro", sinais: [sinal({ codigo: "constructor" })] }),
    ];
    await abrir(comContagens(e));
    expect(linhas().map((l) => l.slice(0, 2))).toEqual([
      ["UmProspecção", "Outro sinal"],
      ["DoisProspecção", "Nova liderança de marketing"],
      ["TrêsOutro grupo", "sem sinal válido"],
      ["QuatroProspecção", "Outro sinal"],
    ]);
    expect(document.body.innerHTML).not.toMatch(/S99|S01|algo_interno|grupo_novo|constructor|__proto__/);
    expect(opcoesDe(T.filtros.tipo)).toEqual(["Todos", "Nova liderança de marketing (1)", "Outro sinal (2)"]);
  });

  it("singulares: 1 empresa, 1 sinal que vence amanhã", async () => {
    await abrir(comContagens([empresa({ sinais: [sinal({ valido_ate: "2026-12-16" })] })]));
    expect(cifras()).toEqual(["1 empresa monitorada", "1 com sinal válido", "1 sinal vence nos próximos 7 dias"]);
    expect(mostrando()).toBe("1 empresa");
    expect(linhas()[0]![4]).toBe("16/12/2026vence amanhã");
  });

  it("vence em 7 dias: conta de hoje até daqui a 7 dias, sinal por sinal", () => {
    const com = (...datas: string[]) => resumir(comContagens([empresa({ sinais: datas.map((valido_ate) => sinal({ valido_ate })) })])).vencem;
    expect(com("2026-12-14")).toBe(0);
    expect(com("2026-12-15")).toBe(1);
    expect(com("2026-12-22")).toBe(1);
    expect(com("2026-12-23")).toBe(0);
    expect(com("2026-12-15", "2026-12-22")).toBe(2);
  });

  it("mais de um sinal: a linha mostra o último e avisa os outros, com cada vencimento próximo", async () => {
    // O último sinal vale até fevereiro; cada caso diz a validade dos outros.
    const com = (...validades: string[]) => empresa({ sinais: [sinal(), ...validades.map((valido_ate) => sinal({ codigo: "S01", valido_ate }))] });
    const casos: Array<[EmpresaMonitorada, string]> = [
      [com("2026-12-15"), "e mais 1 sinal válido, vence hoje"],
      [com("2026-12-16"), "e mais 1 sinal válido, vence amanhã"],
      [com("2026-12-22"), "e mais 1 sinal válido, vence em 7 dias"],
      [com("2026-12-23"), "e mais 1 sinal válido"],
      [com("2026-12-20", "2026-12-16"), "e mais 2 sinais válidos: 1 vence amanhã, 1 vence em 5 dias"],
      [com("2027-01-10", "2026-12-15"), "e mais 2 sinais válidos: 1 vence hoje"],
      [com("2027-01-10", "2027-01-11"), "e mais 2 sinais válidos"],
      [com("2026-12-15", "2026-12-15"), "e mais 2 sinais válidos: 2 vencem hoje"],
      [com("2026-12-18", "2026-12-16", "2026-12-18", "2026-12-16"), "e mais 4 sinais válidos: 2 vencem amanhã, 2 vencem em 3 dias"],
    ];
    await abrir(comContagens(casos.map(([e], i) => ({ ...e, nome: `Empresa Exemplo ${i}` }))));
    expect(linhas().map((l) => l[1])).toEqual(casos.map(([, aviso]) => "Vaga de marketing ou comunicação" + aviso));
    // O aviso com vencimento próximo tem o mesmo destaque do vencimento do sinal da linha.
    expect(document.querySelectorAll("td:nth-child(2) .vence-logo")).toHaveLength(casos.filter(([, aviso]) => /vencem? /.test(aviso)).length);
  });

  it("todo vencimento contado no topo aparece em alguma linha", async () => {
    const validades = ["2026-12-14", "2026-12-15", "2026-12-16", "2026-12-19", "2026-12-22", "2026-12-23"];
    // Todas as combinações de três sinais, em qualquer ordem: o que vence pode ser o da linha ou qualquer um dos outros.
    const e = validades.flatMap((a) =>
      validades.flatMap((b) =>
        validades.map((c) => empresa({ nome: `Empresa Exemplo ${a} ${b} ${c}`, sinais: [a, b, c].map((valido_ate) => sinal({ valido_ate })) })),
      ),
    );
    await abrir(comContagens(e));
    const naLinha = linhas().map(([, sinais, , , vale]) => {
      const outros = [...sinais!.matchAll(/(\d+) vencem? /g)].map((m) => Number(m[1]));
      return outros.reduce((x, y) => x + y, 0) + (vale!.includes("vence") ? 1 : 0);
    });
    const total = naLinha.reduce((x, y) => x + y, 0);
    expect(total).toBe(6 * 6 * 4 * 3); // 4 das 6 validades caem de hoje até daqui a 7 dias
    expect(cifras()[2]).toBe(`${total} sinais vencem nos próximos 7 dias`);
  });

  it("empresas de mesmo nome mostram o setor, na linha e no nome do link; as outras, não", async () => {
    const s = [sinal()];
    await abrir(
      comContagens([
        empresa({ nome: "Empresa Exemplo Ômega", setor: "Varejo de exemplo", sinais: s }),
        empresa({ nome: " empresa  exemplo OMEGA ", setor: "Educação de exemplo", grupo: "negociacao", sinais: s }),
        empresa({ nome: "Empresa Exemplo Sigma", setor: "Setor que não aparece", sinais: s }),
        empresa({ nome: "Empresa Exemplo Teto", setor: null }),
        empresa({ nome: "Empresa Exemplo Teto", setor: "Saúde de exemplo" }),
      ]),
    );
    expect(linhas().map((l) => l[0])).toEqual([
      "Empresa Exemplo ÔmegaVarejo de exemploProspecção",
      "empresa  exemplo OMEGAEducação de exemploNegociação aberta",
      "Empresa Exemplo SigmaProspecção",
      "Empresa Exemplo Tetofalta: setorProspecção",
      "Empresa Exemplo TetoSaúde de exemploProspecção",
    ]);
    expect([...document.querySelectorAll("tbody a")].map((a) => a.getAttribute("aria-label"))).toEqual([
      "Ver prova: Vaga de marketing ou comunicação, Empresa Exemplo Ômega, Varejo de exemplo (abre em outra aba)",
      "Ver prova: Vaga de marketing ou comunicação, empresa  exemplo OMEGA, Educação de exemplo (abre em outra aba)",
      "Ver prova: Vaga de marketing ou comunicação, Empresa Exemplo Sigma (abre em outra aba)",
    ]);
  });

  it("nenhum texto da tela está escrito no código: com os textos marcados, só aparecem as marcas", async () => {
    const marcados = structuredClone(T);
    const originais = marcarTodos(marcados);
    render(<Sinais fonte={fonteDe(async () => copia())} textos={marcados} />);
    await screen.findByRole("group", { name: marcados.lista });
    // Os nomes da demonstração ("Empresa Exemplo", "Pessoa Exemplo") são dado, não texto da tela.
    const tela = document.body.textContent!.replaceAll(/(Empresa|Pessoa) Exemplo/g, "");
    expect(tela).toContain("⟦sem_sinal⟧");
    expect(originais.filter((p) => tela.includes(p))).toEqual([]);
  });
});

describe("filtros e busca", () => {
  it("grupo, tipo e com ou sem sinal, com a contagem de empresas em cada opção", async () => {
    await abrir();
    expect(opcoesDe(T.filtros.grupo)).toEqual(["Todos", "Negociação aberta (3)", "Prospecção (7)"]);
    expect(opcoesDe(T.filtros.tipo)).toEqual([
      "Todos",
      "Nova liderança de marketing (4)",
      "Prêmio ou ranking (1)",
      "Vaga de marketing ou comunicação (1)",
    ]);
    expect(opcoesDe(T.filtros.sinal)).toEqual(["Todas", "Com sinal válido (5)", "Sem sinal válido (5)"]);

    await userEvent.selectOptions(screen.getByLabelText(T.filtros.grupo), "Negociação aberta");
    expect(nomes()).toEqual(["Empresa Exemplo Delta", "Empresa Exemplo de Nome Comprido Indústria e Comércio", "Empresa Exemplo Zeta"]);
    expect(mostrando()).toBe("3 de 10 empresas");
    // Os filtros somam, e o topo segue com o total.
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.sinal), "com");
    expect(nomes()).toEqual(["Empresa Exemplo Delta"]);
    expect(cifras()[0]).toBe("10 empresas monitoradas");
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.sinal), "sem");
    expect(nomes()).toEqual(["Empresa Exemplo de Nome Comprido Indústria e Comércio", "Empresa Exemplo Zeta"]);
  });

  it("o setor do nome repetido fica, mesmo quando o filtro esconde a outra empresa", async () => {
    await abrir();
    await userEvent.type(screen.getByLabelText(T.filtros.busca), "delta");
    expect(linhas().map((l) => l[0])).toEqual([
      "Empresa Exemplo DeltaVarejo de exemploNegociação aberta",
      "Empresa Exemplo DeltaEducação de exemploProspecção",
    ]);
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.sinal), "com");
    expect(linhas().map((l) => l[0])).toEqual(["Empresa Exemplo DeltaVarejo de exemploNegociação aberta"]);
  });

  it("com o filtro de tipo, o aviso fala do sinal que a linha deixou de mostrar", async () => {
    await abrir(comContagens([empresa({ sinais: [sinal({ valido_ate: "2026-12-17" }), sinal({ codigo: "S01", valido_ate: "2027-01-10" })] })]));
    const linha = () => [linhas()[0]![1], linhas()[0]![4]];
    expect(linha()).toEqual(["Vaga de marketing ou comunicaçãoe mais 1 sinal válido", "17/12/2026vence em 2 dias"]);
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.tipo), T.sinais.S01);
    expect(linha()).toEqual(["Nova liderança de marketinge mais 1 sinal válido, vence em 2 dias", "10/01/2027"]);
  });

  it("pelo tipo, a linha mostra o último sinal daquele tipo, mesmo que haja um mais novo de outro", async () => {
    await abrir();
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.tipo), T.sinais.S01);
    expect(nomes()).toEqual(["Empresa Exemplo Alfa", "Empresa Exemplo Beta", "Empresa Exemplo Gama", "Empresa Exemplo Épsilon"]);
    expect(linhas()[1]!.slice(1, 4)).toEqual([
      "Nova liderança de marketingveio de outro setore mais 1 sinal válido",
      "Pessoa Exemplo DoisCMO de exemploLinkedIn",
      "out/2026início no cargo",
    ]);
  });

  it("busca pelo nome da empresa, sem ligar para acento, caixa ou espaço nas pontas; não busca pessoa", async () => {
    await abrir();
    const busca = screen.getByLabelText(T.filtros.busca);
    await userEvent.type(busca, "  AGUA ");
    expect(nomes()).toEqual(["Água Exemplo Saneamento"]);
    await userEvent.clear(busca);
    await userEvent.type(busca, "épsilon");
    expect(nomes()).toEqual(["Empresa Exemplo Épsilon"]);
    await userEvent.clear(busca);
    await userEvent.type(busca, "Pessoa Exemplo");
    expect(nomes()).toEqual([]);
  });

  it("nada encontrado: diz isso, e Limpar filtros volta tudo", async () => {
    await abrir();
    expect(screen.queryByRole("button", { name: T.filtros.limpar })).toBeNull();
    await userEvent.type(screen.getByLabelText(T.filtros.busca), "não existe");
    expect(screen.getByText(T.sem_resultado)).toBeTruthy();
    expect(document.querySelector("table")).toBeNull();
    expect(mostrando()).toBe("0 de 10 empresas");
    await userEvent.click(screen.getByRole("button", { name: T.filtros.limpar }));
    expect(nomes()).toHaveLength(10);
    expect(screen.getByLabelText<HTMLInputElement>(T.filtros.busca).value).toBe("");
    // O botão some; o foco vai para a busca, e não para o começo da página.
    expect(document.activeElement).toBe(screen.getByLabelText(T.filtros.busca));
  });
});

describe("dado de pessoa não sai da tela", () => {
  it("busca e filtros não mudam o endereço, o console nem o armazenamento do navegador", async () => {
    const nadaSaiu = vigiar();
    await abrir();
    await userEvent.type(screen.getByLabelText(T.filtros.busca), "gama");
    await userEvent.selectOptions(screen.getByLabelText(T.filtros.tipo), T.sinais.S01);
    expect(nomes()).toEqual(["Empresa Exemplo Gama"]);
    nadaSaiu();
    const busca = screen.getByLabelText(T.filtros.busca);
    expect([busca.getAttribute("autocomplete"), busca.getAttribute("spellcheck"), busca.getAttribute("name")]).toEqual(["off", "false", null]);
  });

  it("o erro de formato não leva o valor na mensagem", () => {
    const j = copia();
    j.empresas[0].sinais[0].pessoa.nome = { v: "SENTINELA" };
    let erro: unknown;
    try {
      lerSinaisDoDia(j);
    } catch (e) {
      erro = e;
    }
    expect(erro).toBeInstanceOf(SinaisInvalidos);
    expect(String(erro)).toContain("empresas[0].sinais[0]: pessoa");
    expect(String(erro)).not.toContain("SENTINELA");
  });
});

describe("links", () => {
  it("abrem em aba nova sem passar a origem, só em https; o LinkedIn em http sobe para https", async () => {
    await abrir();
    const links = [...document.querySelectorAll<HTMLAnchorElement>("tbody a")];
    expect(links).toHaveLength(6);
    for (const a of links) {
      expect(a.target).toBe("_blank");
      expect(a.rel.split(" ").sort()).toEqual(["noopener", "noreferrer"]);
      expect(a.protocol).toBe("https:");
    }
    const gama = screen.getByRole("link", { name: "Ver prova: Nova liderança de marketing, Empresa Exemplo Gama (abre em outra aba)" });
    expect(gama.getAttribute("href")).toBe("https://www.linkedin.com/in/perfil-de-exemplo-1003");
    expect(screen.getByRole("link", { name: "LinkedIn de Pessoa Exemplo Um (abre em outra aba)" })).toBeTruthy();
  });

  it("endereço que não é https vira texto, nunca link", async () => {
    const pessoa = { nome: null, cargo: null, linkedin: "https://linkedin.com.exemplo.test/in/x" };
    await abrir(
      comContagens([
        empresa({ nome: "Um", sinais: [sinal({ evidencia: "javascript:alert(1)", pessoa })] }),
        empresa({ nome: "Dois", sinais: [sinal({ evidencia: "http://noticia.exemplo.test/1" })] }),
        empresa({ nome: "Três", sinais: [sinal({ evidencia: "  " })] }),
      ]),
    );
    expect(document.querySelectorAll("tbody a")).toHaveLength(0);
    expect(linhas().map((l) => l[5])).toEqual([T.link_recusado, T.link_recusado, T.falta_prova]);
    expect(linhas()[0]![2]).toBe(`${T.falta_nome}${T.falta_cargo}${T.link_recusado}`);
  });

  it("linkHttps e linkDoPerfil", () => {
    expect(linkHttps(" https://noticia.exemplo.test/a?b=1 ")).toBe("https://noticia.exemplo.test/a?b=1");
    expect(linkHttps("http://br.linkedin.com/in/x")).toBe("https://br.linkedin.com/in/x");
    for (const ruim of [
      "http://noticia.exemplo.test/",
      "http://linkedin.com.exemplo.test/in/x",
      "http://naolinkedin.com/in/x",
      "https://usuario@noticia.exemplo.test/",
      "https://:senha@noticia.exemplo.test/",
      "data:text/html,x",
      "//noticia.exemplo.test/",
      "sem endereço",
      "",
    ])
      expect(linkHttps(ruim), ruim).toBeNull();
    expect(linkDoPerfil("http://www.linkedin.com/in/x")).toBe("https://www.linkedin.com/in/x");
    expect(linkDoPerfil("https://noticia.exemplo.test/in/x")).toBeNull();
  });
});

describe("quando não há o que mostrar", () => {
  const abrirCom = (lerSinais: () => Promise<unknown>) => render(<Sinais fonte={fonteDe(lerSinais)} />);

  it("carregando", () => {
    abrirCom(() => new Promise(() => {}));
    expect(screen.getByText(T.carregando)).toBeTruthy();
  });

  it("lista vazia: diz que não há empresa, sem filtros", async () => {
    abrirCom(async () => comContagens([]));
    expect(await screen.findByText(T.sem_empresas)).toBeTruthy();
    expect(document.querySelector("fieldset, table, .cifras")).toBeNull();
  });

  it("função fora do banco ou esquema fora da API: ainda não liberado", async () => {
    for (const codigo of ["PGRST202", "PGRST106"]) {
      abrirCom(async () => {
        throw new ErroDeLeitura("SENTINELA", codigo);
      });
      expect((await screen.findByRole("alert")).textContent).toBe(T.nao_liberado);
      expect(T.nao_liberado).toContain("ainda não está liberado");
      cleanup();
    }
  });

  it("outro erro: o aviso genérico, sem a mensagem do banco nem no console", async () => {
    const nadaSaiu = vigiar();
    for (const e of [new ErroDeLeitura("SENTINELA", "42501"), new ErroDeLeitura("SENTINELA"), new TypeError("SENTINELA")]) {
      abrirCom(async () => {
        throw e;
      });
      expect((await screen.findByRole("alert")).textContent).toBe(T.erro);
      expect(document.body.textContent).not.toContain("SENTINELA");
      cleanup();
    }
    nadaSaiu();
  });

  it("sem linha (quem não é membro): avisa, sem número nenhum, e o leitor de tela anuncia", async () => {
    let responder!: (v: unknown) => void;
    abrirCom(() => new Promise((ok) => (responder = ok)));
    const carregando = screen.getByText(T.carregando);
    expect(carregando.getAttribute("role")).toBeNull();
    responder(null);
    const aviso = await screen.findByRole("alert");
    expect(aviso.textContent).toBe(T.sem_resposta);
    // O alerta entra na página como elemento novo: é isso que faz o leitor de tela falar.
    expect(aviso).not.toBe(carregando);
    expect(document.querySelector(".cifras")).toBeNull();
  });

  it("formato inválido: aviso, nunca um zero, e o JSON não vai para o console nem para o navegador", async () => {
    const nadaSaiu = vigiar();
    const j = copia();
    delete j.contagens.por_grupo[0].empresas;
    abrirCom(async () => j);
    expect((await screen.findByRole("alert")).textContent).toBe(T.formato_invalido);
    expect(document.querySelector(".cifras, table")).toBeNull();
    nadaSaiu();
  });

  // Cada campo do contrato, faltando e com o tipo trocado: no primeiro item de cada lista e num que não é o primeiro (a
  // última empresa, o segundo sinal da Beta), para a conferência não poder olhar só o começo.
  type Dono = (j: any) => any;
  const beta: Dono = (j) => j.empresas[1].sinais[1];
  const donos: Array<[string, Dono, string[]]> = [
    ["raiz", (j) => j, ["versao", "dia", "contagens", "empresas"]],
    ["contagens", (j) => j.contagens, ["por_grupo", "por_sinal"]],
    ...[0, -1].flatMap((n): Array<[string, Dono, string[]]> => [
      [`por_grupo.at(${n})`, (j) => j.contagens.por_grupo.at(n), ["grupo", "empresas", "com_sinal", "sem_sinal"]],
      [`por_sinal.at(${n})`, (j) => j.contagens.por_sinal.at(n), ["codigo", "sinais", "empresas"]],
      [`empresas.at(${n})`, (j) => j.empresas.at(n), ["nome", "setor", "porte", "grupo", "sinais"]],
    ]),
    ...([["Alfa, 1º sinal", (j) => j.empresas[0].sinais[0]], ["Beta, 2º sinal", beta]] as Array<[string, Dono]>).flatMap(
      ([nome, dono]): Array<[string, Dono, string[]]> => [
        [nome, dono, ["codigo", "subtipo", "data", "valido_ate", "evidencia", "pessoa"]],
        [`${nome}, pessoa`, (j) => dono(j).pessoa, ["nome", "cargo", "linkedin"]],
      ],
    ),
  ];
  const campos = donos.flatMap(([nome, dono, ks]) => ks.map((k): [string, Dono, string] => [`${nome}: ${k}`, dono, k]));

  it("os itens que não são o primeiro existem nos dados de exemplo", () => {
    const j = copia();
    expect([j.contagens.por_grupo.length, j.contagens.por_sinal.length, j.empresas.length].every((n) => n > 1)).toBe(true);
    expect([j.empresas[1].nome, beta(j).pessoa.nome]).toEqual(["Empresa Exemplo Beta", "Pessoa Exemplo Dois"]);
  });

  it.each(campos)("%s: faltar ou mudar de tipo é formato inválido", (_nome, dono, campo) => {
    expect(() => lerSinaisDoDia(copia())).not.toThrow();
    const sem = copia();
    delete dono(sem)[campo];
    expect(() => lerSinaisDoDia(sem)).toThrow(SinaisInvalidos);
    const trocado = copia();
    dono(trocado)[campo] = true;
    expect(() => lerSinaisDoDia(trocado)).toThrow(SinaisInvalidos);
  });

  it("versão nova, data que não existe, contagem quebrada ou negativa, e contagem que não bate com a lista", () => {
    const estragos: Array<(j: any) => void> = [
      (j) => (j.versao = "sinais_2"),
      (j) => (j.dia = "2026-02-30"),
      (j) => (j.empresas[0].sinais[0].valido_ate = "2026-13-01"),
      (j) => (j.empresas[0].sinais[0].data = "2026-12-01T00:00:00Z"),
      (j) => (j.contagens.por_grupo[0].empresas = 1.5),
      (j) => (j.contagens.por_grupo[0].sem_sinal = -1),
      (j) => j.empresas.pop(), // a lista veio cortada
      (j) => (j.contagens.por_grupo[0].com_sinal += 1),
      (j) => (j.contagens.por_sinal[0].sinais += 1),
      (j) => (j.empresas[0].grupo = " "),
    ];
    for (const estragar of estragos) {
      const j = copia();
      estragar(j);
      expect(() => lerSinaisDoDia(j), String(estragar)).toThrow(SinaisInvalidos);
    }
    for (const j of [undefined, [], "texto", 0]) expect(() => lerSinaisDoDia(j)).toThrow(SinaisInvalidos);
  });
});

it("a tela mostra só o que o contrato traz: campo a mais no JSON não aparece", async () => {
  const j = copia();
  j.empresas[0].email = "SENTINELA";
  j.empresas[0].sinais[0].trecho = "SENTINELA";
  j.empresas[0].sinais[0].pessoa.telefone = "SENTINELA";
  await abrir(j);
  expect(document.body.innerHTML).not.toContain("SENTINELA");
  expect(within(document.body).getAllByRole("row")).toHaveLength(11);
});
