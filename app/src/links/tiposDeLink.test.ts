import { describe, expect, it } from "vitest";
import EXEMPLOS from "../../../tests/tipos_de_link_exemplos.json";
import { recusado, tipoDeLink } from "./tiposDeLink";

// Os exemplos da regra (MOT-483) são os mesmos que o pytest roda (tests/test_clipping_tipos_de_link.py): a
// carga e a tela dão o mesmo tipo para o mesmo link.
describe("tipo de link (MOT-483)", () => {
  it.each(Object.entries(EXEMPLOS.exemplos))("%s é %s", (url, esperado) => {
    expect(tipoDeLink(url)).toBe(esperado);
  });

  it("Drive e encurtador são recusados como matéria; post de rede social e matéria, não", () => {
    expect(recusado("https://drive.google.com/file/d/x/view")).toBe(true);
    expect(recusado("https://bit.ly/abc")).toBe(true);
    expect(recusado("https://www.instagram.com/p/abc/")).toBe(false);
    expect(recusado("https://veiculo.example/materia")).toBe(false);
  });
});
