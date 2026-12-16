import logo from "@motim/design-system/marca/logo-motim-preto.png";

// Logo da MOTIM em preto, do design system (arquivo de 1424 x 256 px).
export function Logo({ altura = 28 }: { altura?: number }) {
  return <img className="logo" src={logo} alt="MOTIM" height={altura} width={Math.round((altura * 1424) / 256)} />;
}
