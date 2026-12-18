import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it } from "vitest";
import { LEITURA_DEMO } from "./demo/dados";
import { MATERIAS_DEMO } from "./demo/materias";
import { leituraConferida, type DadosDaMateria, type LeituraDaPagina, type Materia } from "./fonte";
import { LinksDePr } from "./links/LinksDePr";
import { RASCUNHO_VAZIO } from "./links/lancamento";
import { dominio, motivoDaLeitura, preencherComLeitura, veiculoDoDominio } from "./links/leitura";
import { TEXTOS_PADRAO } from "./links/materias";
import { fonteCom } from "./testes_apoio";

// Colar o link e preencher a matéria (MOT-482). Clientes, veículos e links inventados: nenhum nome de cliente neste
// repositório, que é público.

const T = TEXTOS_PADRAO;
const F = T.formulario;
afterEach(cleanup);

// O veículo "Revista Modelo" só aparece no outro cliente, com o domínio revista-do-outro.example.
const OUTRAS: Materia[] = [
  { ...MATERIAS_DEMO[0]!, id: 501, veiculo: "Revista do Outro", url_original: "https://www.revista-do-outro.example/a/1" },
  { ...MATERIAS_DEMO[0]!, id: 502, veiculo: "Revista do Outro", url_original: "https://revista-do-outro.example/a/2" },
  { ...MATERIAS_DEMO[0]!, id: 503, veiculo: "Grafia Antiga", url_original: "https://revista-do-outro.example/a/3" },
];

function fonteComLeitura(ler: (url: string) => Promise<LeituraDaPagina>) {
  const base = fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO);
  const porMarca: Record<string, Materia[]> = { motim: MATERIAS_DEMO, "marca-exemplo": OUTRAS };
  const f = {
    ...base,
    pedidas: [] as string[],
    gravados: [] as DadosDaMateria[],
    async listarMaterias(marca: string) {
      return porMarca[marca] ?? [];
    },
    async incluirMateria(_marca: string, dados: DadosDaMateria) {
      f.gravados.push(dados);
      return 99;
    },
    async lerPaginaDaMateria(url: string) {
      f.pedidas.push(url);
      return ler(url);
    },
  };
  return f;
}

async function abrirFormulario(fonte: ReturnType<typeof fonteComLeitura>) {
  render(<LinksDePr fonte={fonte} />);
  await userEvent.click(await screen.findByRole("button", { name: T.lancar }));
  return screen.getByRole("form");
}

const campo = (rotulo: string) => within(screen.getByRole("form")).getByLabelText(rotulo) as HTMLInputElement;

describe("colar o link preenche a matéria", () => {
  it("colar no campo vazio lê a página e preenche título, data e o veículo achado pelo domínio em outro cliente", async () => {
    const fonte = fonteComLeitura(async () => ({
      ok: true,
      url_final: "https://revista-do-outro.example/a/9",
      titulo: "Empresa cresce",
      site: "Nome do Site",
      publicado_em: "2026-12-01",
    }));
    await abrirFormulario(fonte);
    const url = campo(F.url);
    await userEvent.click(url);
    await userEvent.paste("https://revista-do-outro.example/a/9");
    await screen.findByText("Preenchido pela página: título, veículo, data. Confira antes de lançar.");
    expect(fonte.pedidas).toEqual(["https://revista-do-outro.example/a/9"]);
    expect(campo(F.titulo).value).toBe("Empresa cresce");
    expect(campo(F.veiculo).value).toBe("Revista do Outro"); // o mais usado no domínio, não o nome do site
    expect(campo(F.data).value).toBe("2026-12-01");
    // A pessoa confere e lança: o que vai ao banco é o que está nos campos.
    await userEvent.click(within(screen.getByRole("form")).getByRole("button", { name: F.gravar }));
    await waitFor(() => expect(fonte.gravados).toHaveLength(1));
    expect(fonte.gravados[0]).toMatchObject({ titulo: "Empresa cresce", veiculo: "Revista do Outro", publicado_em: "2026-12-01" });
  });

  it("domínio nunca visto: o veículo é o nome do site, e a tela avisa que pode ser veículo novo", async () => {
    const fonte = fonteComLeitura(async (u) => ({ ok: true, url_final: u, titulo: "T", site: "Site Novo", publicado_em: null }));
    await abrirFormulario(fonte);
    await userEvent.type(campo(F.url), "https://novo.example/x");
    await userEvent.click(screen.getByRole("button", { name: F.ler }));
    await screen.findByText("Preenchido pela página: título, veículo. Confira antes de lançar.");
    expect(campo(F.veiculo).value).toBe("Site Novo");
    expect(screen.getByText(`${F.veiculo_ajuda} ${F.veiculo_novo}`)).toBeTruthy();
    expect(campo(F.data).value).toBe("");
  });

  it("não apaga o que a pessoa já escreveu", async () => {
    const fonte = fonteComLeitura(async (u) => ({ ok: true, url_final: u, titulo: "Da página", site: "S", publicado_em: "2026-12-01" }));
    await abrirFormulario(fonte);
    await userEvent.type(campo(F.titulo), "Meu título");
    await userEvent.type(campo(F.url), "https://novo.example/x");
    await userEvent.click(screen.getByRole("button", { name: F.ler }));
    await screen.findByText("Preenchido pela página: veículo, data. Confira antes de lançar.");
    expect(campo(F.titulo).value).toBe("Meu título");
  });

  it("quando não dá para ler, diz o motivo e deixa preencher à mão", async () => {
    const fonte = fonteComLeitura(async () => ({ ok: false, motivo: "robots_proibe" }));
    await abrirFormulario(fonte);
    await userEvent.type(campo(F.url), "https://novo.example/x");
    await userEvent.click(screen.getByRole("button", { name: F.ler }));
    await screen.findByText(F.leitura.robots_proibe);
    expect(campo(F.titulo).value).toBe("");
  });

  it("página bloqueada: o veículo ainda sai do domínio, e a tela diz as duas coisas", async () => {
    const fonte = fonteComLeitura(async () => ({ ok: false, motivo: "bloqueada", status: 403 }));
    await abrirFormulario(fonte);
    await userEvent.type(campo(F.url), "https://revista-do-outro.example/z");
    await userEvent.click(screen.getByRole("button", { name: F.ler }));
    await screen.findByText(`${F.leitura.bloqueada} ${F.veiculo_pelo_dominio}`);
    expect(campo(F.veiculo).value).toBe("Revista do Outro");
    expect(campo(F.titulo).value).toBe("");
  });

  it("link de Drive ou encurtado nem é lido: a regra do MOT-483 aparece no campo", async () => {
    const fonte = fonteComLeitura(async () => ({ ok: false, motivo: "erro_rede" }));
    await abrirFormulario(fonte);
    await userEvent.type(campo(F.url), "https://bit.ly/abc");
    await userEvent.click(screen.getByRole("button", { name: F.ler }));
    await screen.findByText(F.problemas.url_encurtador);
    expect(fonte.pedidas).toEqual([]);
  });

  it("o link mudou enquanto lia: a leitura antiga não preenche nada", async () => {
    let soltar: (l: LeituraDaPagina) => void = () => {};
    const fonte = fonteComLeitura(() => new Promise((r) => (soltar = r)));
    await abrirFormulario(fonte);
    await userEvent.type(campo(F.url), "https://novo.example/x");
    await userEvent.click(screen.getByRole("button", { name: F.ler }));
    fireEvent.change(campo(F.url), { target: { value: "https://outro.example/y" } });
    soltar({ ok: true, url_final: "https://novo.example/x", titulo: "Velho", site: "S", publicado_em: null });
    await new Promise((r) => setTimeout(r, 20));
    expect(campo(F.titulo).value).toBe("");
    // A leitura velha não pode deixar o botão preso em "Lendo a página…" (revisão N3 da #150).
    const botao = screen.getByRole("button", { name: F.ler });
    expect((botao as HTMLButtonElement).disabled).toBe(false);
    expect(screen.queryByText(F.lendo)).toBeNull();
  });

  it("leitura que lança erro não deixa o botão preso", async () => {
    const fonte = fonteComLeitura(() => Promise.reject(new Error("rede")));
    await abrirFormulario(fonte);
    await userEvent.type(campo(F.url), "https://novo.example/x");
    await userEvent.click(screen.getByRole("button", { name: F.ler }));
    const botao = await screen.findByRole("button", { name: F.ler });
    expect((botao as HTMLButtonElement).disabled).toBe(false);
    expect(screen.queryByText(F.lendo)).toBeNull();
  });

  it("sem a leitura na fonte, o formulário não oferece o botão", async () => {
    const base = fonteCom(LEITURA_DEMO, undefined, MATERIAS_DEMO);
    render(<LinksDePr fonte={base} />);
    await userEvent.click(await screen.findByRole("button", { name: T.lancar }));
    expect(screen.queryByRole("button", { name: F.ler })).toBeNull();
  });
});

describe("funções puras da leitura", () => {
  it("domínio sem www e em minúscula; não http(s) é null", () => {
    expect(dominio(" https://WWW.Exemplo.example/a ")).toBe("exemplo.example");
    expect(dominio("ftp://x.example/")).toBeNull();
    expect(dominio("nada")).toBeNull();
  });

  it("veículo mais usado no domínio; empate em ordem alfabética; domínio sem matéria, null", () => {
    expect(veiculoDoDominio(OUTRAS, "revista-do-outro.example")).toBe("Revista do Outro");
    const empate = [
      { url_original: "https://d.example/1", veiculo: "Zeta" },
      { url_original: "https://d.example/2", veiculo: "Alfa" },
    ];
    expect(veiculoDoDominio(empate, "d.example")).toBe("Alfa");
    expect(veiculoDoDominio([...empate].reverse(), "d.example")).toBe("Alfa");
    expect(veiculoDoDominio(OUTRAS, "nenhum.example")).toBeNull();
  });

  it("o veículo vem do endereço final e, sem achar, do original", () => {
    const r = { ...RASCUNHO_VAZIO, url: "https://encurtado-proprio.example/x" };
    const l = { ok: true as const, url_final: "https://revista-do-outro.example/a/9", titulo: null, site: "S", publicado_em: null };
    expect(preencherComLeitura(r, l, OUTRAS).rascunho.veiculo).toBe("Revista do Outro");
    const r2 = { ...RASCUNHO_VAZIO, url: "https://revista-do-outro.example/a/9" };
    const l2 = { ...l, url_final: "https://cdn.example/a/9" };
    expect(preencherComLeitura(r2, l2, OUTRAS).rascunho.veiculo).toBe("Revista do Outro");
  });

  it("motivo desconhecido vira 'indisponivel'; resposta fora do formato também", () => {
    expect(motivoDaLeitura("robots_proibe")).toBe("robots_proibe");
    expect(motivoDaLeitura("<script>")).toBe("indisponivel");
    expect(leituraConferida(null)).toEqual({ ok: false, motivo: "indisponivel" });
    expect(leituraConferida({ ok: true })).toEqual({ ok: false, motivo: "indisponivel" });
    expect(leituraConferida({ ok: true, url_final: "https://x.example/", titulo: 5, site: " S ", publicado_em: "01/12/2026" })).toEqual({
      ok: true,
      url_final: "https://x.example/",
      titulo: null,
      site: "S",
      publicado_em: null,
    });
    // Data que não existe no calendário, ou com hora junto, não passa (a função já filtra; esta é a segunda defesa).
    for (const data of ["2026-13-45T00:00", "2026-02-30", "2026-13-01", "2026-12-01T10:00", "aaaa-bb-cc"]) {
      expect(leituraConferida({ ok: true, url_final: "https://x.example/", titulo: "T", site: "S", publicado_em: data })).toMatchObject({
        publicado_em: null,
      });
    }
    expect(leituraConferida({ ok: true, url_final: "https://x.example/", titulo: "T", site: "S", publicado_em: "2024-02-29" })).toMatchObject({
      publicado_em: "2024-02-29",
    });
  });
});
