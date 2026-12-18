import { cleanup, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it } from "vitest";
import { LEITURA_DEMO } from "./demo/dados";
import { MATERIAS_DEMO } from "./demo/materias";
import { ErroDeGravacao, type DadosDaMateria, type Fonte, type Materia } from "./fonte";
import { clienteInicial, LinksDePr, MARCA_LINKS_DE_PR } from "./links/LinksDePr";
import { conferir, erroDaTela, hojeEmSaoPaulo, RASCUNHO_VAZIO, rascunhoDe, type Rascunho } from "./links/lancamento";
import { TEXTOS_PADRAO } from "./links/materias";
import { CLIENTES, fonteCom } from "./testes_apoio";

// Escolher o cliente e lançar ou corrigir uma matéria pela tela (MOT-481). Clientes e matérias inventados: nenhum nome de
// cliente neste repositório, que é público.

const T = TEXTOS_PADRAO;
const F = T.formulario;
afterEach(cleanup);

const OUTRAS: Materia[] = [{ ...MATERIAS_DEMO[0]!, id: 501, veiculo: "Revista Modelo", titulo: "Matéria do outro cliente" }];

// Uma fonte com matérias por marca, que guarda o que foi gravado e, se pedido, falha na gravação.
function fonteDeClientes(falha?: unknown) {
  const base = fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO);
  const porMarca: Record<string, Materia[]> = { motim: MATERIAS_DEMO, "marca-exemplo": OUTRAS };
  const f = {
    ...base,
    lidas: [] as string[],
    async listarMaterias(marca: string) {
      f.lidas.push(marca);
      return porMarca[marca] ?? [];
    },
    async incluirMateria(marca: string, dados: DadosDaMateria) {
      if (falha) throw falha;
      return base.incluirMateria(marca, dados);
    },
    async corrigirMateria(id: number, dados: DadosDaMateria) {
      if (falha) throw falha;
      return base.corrigirMateria(id, dados);
    },
  };
  return f;
}

async function abrir(fonte: Fonte) {
  render(<LinksDePr fonte={fonte} />);
  await screen.findByRole("button", { name: T.lancar });
}

function form() {
  return screen.getByRole("form");
}

async function preencher(campos: Partial<Record<keyof typeof F, string>>) {
  for (const [rotulo, valor] of Object.entries(campos)) {
    const el = within(form()).getByLabelText(F[rotulo as keyof typeof F] as string);
    if (el.tagName === "SELECT") await userEvent.selectOptions(el, valor!);
    else {
      await userEvent.clear(el);
      await userEvent.type(el, valor!);
    }
  }
}

const VALIDO = { data: "2026-12-01", veiculo: "  Jornal Exemplo ", titulo: " Matéria nova ", url: " https://jornal.example/nova " };

describe("escolher o cliente", () => {
  it("os clientes vêm do banco; a tela abre a MOTIM e, ao trocar, lê as matérias do outro e zera os filtros", async () => {
    const fonte = fonteDeClientes();
    await abrir(fonte);
    const escolha = screen.getByLabelText(T.cliente) as HTMLSelectElement;
    expect(escolha.value).toBe(MARCA_LINKS_DE_PR);
    expect([...escolha.options].map((o) => o.textContent)).toEqual(["Marca Exemplo (12)", "MOTIM (12)"]);
    expect(fonte.lidas).toEqual(["motim"]);
    await userEvent.type(screen.getByLabelText(T.filtros.busca), "nada disso");
    await userEvent.selectOptions(escolha, "marca-exemplo");
    await screen.findByText("Matéria do outro cliente");
    expect(fonte.lidas).toEqual(["motim", "marca-exemplo"]);
    expect((screen.getByLabelText(T.filtros.busca) as HTMLInputElement).value).toBe("");
    expect(document.querySelectorAll("table.tabela-links tbody tr")).toHaveLength(1);
  });

  it("sem a MOTIM na lista, abre o primeiro; sem cliente nenhum (quem não é membro), avisa e não lê matérias", async () => {
    expect(clienteInicial([CLIENTES[0]!])).toBe("marca-exemplo");
    expect(clienteInicial([])).toBeNull();
    const fonte = { ...fonteDeClientes(), listarClientes: async () => [] };
    render(<LinksDePr fonte={fonte} />);
    expect(await screen.findByText(T.sem_clientes)).toBeTruthy();
    expect(fonte.lidas).toEqual([]);
    expect(screen.queryByRole("button", { name: T.lancar })).toBeNull();
  });

  it("erro ao ler os clientes: aviso, sem lista", async () => {
    const fonte = { ...fonteDeClientes(), listarClientes: () => Promise.reject(new Error("falhou")) };
    render(<LinksDePr fonte={fonte} />);
    expect((await screen.findByRole("alert")).textContent).toBe(T.erro_clientes);
    expect(screen.queryByRole("table")).toBeNull();
  });
});

describe("lançar uma matéria", () => {
  it("grava no cliente escolhido, com os campos limpos, e relê a lista", async () => {
    const fonte = fonteDeClientes();
    await abrir(fonte);
    await userEvent.selectOptions(screen.getByLabelText(T.cliente), "marca-exemplo");
    await screen.findByText("Matéria do outro cliente");
    await userEvent.click(screen.getByRole("button", { name: T.lancar }));
    expect(screen.getByRole("heading", { name: "Lançar matéria em Marca Exemplo" })).toBeTruthy();
    await preencher({ ...VALIDO, tipo: "release", alcance: "12.500", alcance_fonte: " Planilha ", backlink: "sim" });
    await userEvent.click(screen.getByRole("button", { name: F.gravar }));
    expect(await screen.findByText(T.gravada)).toBeTruthy();
    expect(fonte.gravacoes).toEqual([
      [
        "incluir marca-exemplo",
        {
          veiculo: "Jornal Exemplo",
          url: "https://jornal.example/nova",
          titulo: "Matéria nova",
          publicado_em: "2026-12-01",
          tipo_conteudo: "release",
          midia: null,
          tier: null,
          alcance: 12500,
          alcance_fonte: "Planilha",
          backlink: true,
        },
      ],
    ]);
    expect(fonte.lidas).toEqual(["motim", "marca-exemplo", "marca-exemplo"]);
    expect(screen.queryByRole("form")).toBeNull();
  });

  it("o veículo sugere os que o cliente já tem", async () => {
    await abrir(fonteDeClientes());
    await userEvent.click(screen.getByRole("button", { name: T.lancar }));
    const lista = document.getElementById(within(form()).getByLabelText(F.veiculo).getAttribute("list")!)!;
    const nomes = [...lista.querySelectorAll("option")].map((o) => o.getAttribute("value"));
    expect(nomes).toEqual([...new Set(MATERIAS_DEMO.map((m) => m.veiculo))].sort((a, b) => a.localeCompare(b, "pt-BR")));
  });

  it("vazio: cada campo obrigatório diz o que falta e nada vai ao banco", async () => {
    const fonte = fonteDeClientes();
    await abrir(fonte);
    await userEvent.click(screen.getByRole("button", { name: T.lancar }));
    await userEvent.click(screen.getByRole("button", { name: F.gravar }));
    for (const p of [F.problemas.data, F.problemas.veiculo, F.problemas.titulo, F.problemas.url]) expect(screen.getByText(p)).toBeTruthy();
    expect(within(form()).getByLabelText(F.titulo).getAttribute("aria-invalid")).toBe("true");
    expect(fonte.gravacoes).toEqual([]);
  });

  it("link de Drive e encurtado são recusados antes do banco, com a regra do MOT-483", async () => {
    const fonte = fonteDeClientes();
    await abrir(fonte);
    await userEvent.click(screen.getByRole("button", { name: T.lancar }));
    await preencher({ ...VALIDO, url: "https://drive.google.com/file/d/x/view" });
    await userEvent.click(screen.getByRole("button", { name: F.gravar }));
    expect(screen.getByText(F.problemas.url_drive)).toBeTruthy();
    await preencher({ url: "https://bit.ly/abc" });
    await userEvent.click(screen.getByRole("button", { name: F.gravar }));
    expect(screen.getByText(F.problemas.url_encurtador)).toBeTruthy();
    expect(fonte.gravacoes).toEqual([]);
  });

  it("o link que já está no cliente: o banco recusa e a tela diz qual matéria já tem o link", async () => {
    const fonte = fonteDeClientes(new ErroDeGravacao("repetido", "23505", "id 1"));
    await abrir(fonte);
    await userEvent.click(screen.getByRole("button", { name: T.lancar }));
    await preencher(VALIDO);
    await userEvent.click(screen.getByRole("button", { name: F.gravar }));
    const alerta = await screen.findByRole("alert");
    expect(alerta.textContent).toBe(F.erros.duplicado_com.replace("{titulo}", MATERIAS_DEMO[0]!.titulo!));
    expect(screen.getByRole("form")).toBeTruthy();
  });

  it("quem não é membro: a tela diz que a conta não pode lançar", async () => {
    await abrir(fonteDeClientes(new ErroDeGravacao("não", "42501")));
    await userEvent.click(screen.getByRole("button", { name: T.lancar }));
    await preencher(VALIDO);
    await userEvent.click(screen.getByRole("button", { name: F.gravar }));
    expect((await screen.findByRole("alert")).textContent).toBe(F.erros.sem_permissao);
  });

  it("cancelar fecha o formulário sem gravar", async () => {
    const fonte = fonteDeClientes();
    await abrir(fonte);
    await userEvent.click(screen.getByRole("button", { name: T.lancar }));
    await preencher(VALIDO);
    await userEvent.click(screen.getByRole("button", { name: F.cancelar }));
    expect(screen.queryByRole("form")).toBeNull();
    expect(fonte.gravacoes).toEqual([]);
  });
});

describe("corrigir uma matéria", () => {
  it("o Corrigir da linha abre o formulário com a matéria, grava pelo id e devolve mídia e tier como estavam", async () => {
    const original = { ...MATERIAS_DEMO[0]!, midia: "online", tier: 1, alcance: "3000", alcance_fonte: "Fonte A", backlink: false };
    const fonte = fonteDeClientes();
    fonte.listarMaterias = async (marca: string) => (fonte.lidas.push(marca), [original]);
    await abrir(fonte);
    await userEvent.click(screen.getByRole("button", { name: T.corrigir_rotulo.replace("{titulo}", original.titulo!) }));
    expect(screen.getByRole("heading", { name: "Corrigir matéria em MOTIM" })).toBeTruthy();
    const valor = (r: string) => (within(form()).getByLabelText(r) as HTMLInputElement).value;
    expect([valor(F.data), valor(F.veiculo), valor(F.titulo), valor(F.url), valor(F.alcance), valor(F.alcance_fonte), valor(F.backlink)]).toEqual([
      original.publicado_em,
      original.veiculo,
      original.titulo,
      original.url_original,
      "3000",
      "Fonte A",
      "nao",
    ]);
    await preencher({ titulo: "Título corrigido" });
    await userEvent.click(screen.getByRole("button", { name: F.gravar_correcao }));
    expect(await screen.findByText(T.corrigida)).toBeTruthy();
    expect(fonte.gravacoes).toEqual([
      [
        `corrigir ${original.id}`,
        {
          veiculo: original.veiculo,
          url: original.url_original,
          titulo: "Título corrigido",
          publicado_em: original.publicado_em,
          tipo_conteudo: "materia",
          midia: "online",
          tier: 1,
          alcance: 3000,
          alcance_fonte: "Fonte A",
          backlink: false,
        },
      ],
    ]);
    expect(fonte.lidas).toEqual(["motim", "motim"]);
  });

  it("matéria excluída por outra pessoa: a tela pede para recarregar", async () => {
    await abrir(fonteDeClientes(new ErroDeGravacao("sumiu", "P0002")));
    await userEvent.click(screen.getAllByRole("button", { name: /^Corrigir a matéria/ })[0]!);
    await userEvent.click(screen.getByRole("button", { name: F.gravar_correcao }));
    expect((await screen.findByRole("alert")).textContent).toBe(F.erros.sumiu);
  });
});

describe("funções puras do formulário", () => {
  const r = (campos: Partial<Rascunho>): Rascunho => ({ ...RASCUNHO_VAZIO, publicado_em: "2026-12-01", veiculo: "V", titulo: "T", url: "https://v.example/a", ...campos });

  it("data no futuro, antes de 1990 ou malformada", () => {
    expect(conferir(r({ publicado_em: "2026-12-02" }), "2026-12-01")).toEqual({ ok: false, problemas: { publicado_em: "data_futura" } });
    expect(conferir(r({ publicado_em: "1989-12-31" }), "2026-12-01")).toEqual({ ok: false, problemas: { publicado_em: "data" } });
    expect(conferir(r({ publicado_em: "01/12/2026" }), "2026-12-01")).toEqual({ ok: false, problemas: { publicado_em: "data" } });
    expect(conferir(r({}), "2026-12-01").ok).toBe(true);
  });

  it("alcance: inteiro com ponto de milhar; com vírgula ou negativo não; com alcance, a fonte é obrigatória; fonte sem alcance não", () => {
    const ok = conferir(r({ alcance: "1.234.567", alcance_fonte: "F" }), "2026-12-01");
    expect(ok.ok && ok.dados.alcance).toBe(1234567);
    expect(conferir(r({ alcance: "12,5", alcance_fonte: "F" }), "2026-12-01")).toEqual({ ok: false, problemas: { alcance: "alcance" } });
    expect(conferir(r({ alcance: "-3", alcance_fonte: "F" }), "2026-12-01")).toEqual({ ok: false, problemas: { alcance: "alcance" } });
    expect(conferir(r({ alcance: "10" }), "2026-12-01")).toEqual({ ok: false, problemas: { alcance_fonte: "alcance_fonte" } });
    expect(conferir(r({ alcance_fonte: "F" }), "2026-12-01")).toEqual({ ok: false, problemas: { alcance_fonte: "fonte_sem_alcance" } });
  });

  it("link: só http(s) com host; tipo fora da lista do banco é recusado", () => {
    expect(conferir(r({ url: "jornal.example/a" }), "2026-12-01")).toEqual({ ok: false, problemas: { url: "url" } });
    expect(conferir(r({ url: "javascript:alert(1)" }), "2026-12-01")).toEqual({ ok: false, problemas: { url: "url" } });
    expect(conferir(r({ url: "https://www.instagram.com/p/x/" }), "2026-12-01").ok).toBe(true);
    expect(conferir(r({ tipo_conteudo: "entrevista" }), "2026-12-01")).toEqual({ ok: false, problemas: { tipo_conteudo: "tipo" } });
  });

  it("rascunhoDe aceita o alcance em texto (bigint) e o backlink nos três estados", () => {
    const m = MATERIAS_DEMO[0]!;
    expect(rascunhoDe({ ...m, alcance: "2500", backlink: true })).toMatchObject({ alcance: "2500", backlink: "sim" });
    expect(rascunhoDe({ ...m, backlink: null })).toMatchObject({ alcance: "", backlink: "" });
  });

  it("erroDaTela traduz os códigos do banco; o que não é do banco vira 'outro'", () => {
    expect(erroDaTela(new ErroDeGravacao("x", "23505", "id 42"))).toEqual({ chave: "duplicado", id: 42 });
    expect(erroDaTela(new ErroDeGravacao("x", "23505"))).toEqual({ chave: "duplicado" });
    expect(erroDaTela(new ErroDeGravacao("x", "22023"))).toEqual({ chave: "url" });
    expect(erroDaTela(new ErroDeGravacao("x", "23503"))).toEqual({ chave: "sem_cliente" });
    expect(erroDaTela(new ErroDeGravacao("x", "23514"))).toEqual({ chave: "dados" });
    expect(erroDaTela(new Error("rede"))).toEqual({ chave: "outro" });
  });

  it("hoje em São Paulo: 02h UTC ainda é o dia anterior", () => {
    expect(hojeEmSaoPaulo(new Date("2026-12-18T02:00:00Z"))).toBe("2026-12-17");
    expect(hojeEmSaoPaulo(new Date("2026-12-18T04:00:00Z"))).toBe("2026-12-18");
  });
});
