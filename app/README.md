# App do SaaS da MOTIM

> Última atualização: 16/12/2026, seção "Publicação" (MOT-421).
> 16/12/2026, criação (MOT-419, parte de MOT-417): casca com login do Google, menu dos módulos, seletores e a seção 1 do módulo Presença em IA.

App React (Vite) publicado no Cloudflare Pages (projeto `motim-saas`, `https://saas.motim.cc`). Não tem servidor próprio: lê o Supabase do `motim-editor` direto do navegador. Desenho em `design/front_saas.md`, protótipo em `design/front_saas_prototipo.html`.

## Segurança, em uma lista

- A única configuração no navegador é o endereço do Supabase e a **chave pública** (`src/config.ts`). Nenhuma chave secreta entra aqui.
- Quem protege o dado é o banco. O `anon` não lê nada; a conta logada só executa `saas.e_membro()`, `geo.listar_rodadas()` e `geo.ler_painel()`, e as duas últimas devolvem zero linhas para quem não é membro (migrações `saas_geo_1` e `saas_geo_3`, MOT-422).
- Login só pelo Google, com retorno em `https://saas.motim.cc/` (com a barra). O `hd=motim.cc` só filtra a escolha da conta.
- Texto e número do banco entram só como texto do React (`textContent`). O teste `src/App.test.tsx` falha se aparecer `innerHTML`, `dangerouslySetInnerHTML`, `eval` ou `fetch` direto no código.
- `public/_headers` fecha as requisições do navegador no próprio site e no Supabase (`connect-src`). O `npm run build` termina com `scripts/conferir_build.mjs`, que falha se o build tiver outro host, dados de demonstração ou chave secreta.

## Como rodar

Da pasta `app/` (na máquina do Felipe, pela fila de carga: `C:/Users/felip/painel-da-maquina/bin/carga rodar --classe=<instalacao|teste> -- <comando>`):

```bash
npm ci            # instala do lockfile
npm test          # vitest
npm run build     # tipos, build de produção e conferência do build
npm run dev:demo  # http://localhost:5173 com dados INVENTADOS, sem Supabase
npm run dev       # http://localhost:5173 contra o Supabase de verdade
```

No modo de demonstração, `?tela=entrar` e `?tela=sem-acesso` (com `&motivo=fora-do-dominio`) mostram as telas de fora da casca. O login de verdade no `npm run dev` só volta para o `localhost` se `http://localhost:5173/**` estiver nas Redirect URLs do Auth (o Felipe inclui e tira).

## De onde vem o painel

A rodada do monitor de GEO calcula a leitura em Python e grava em `geo.paineis` (MOT-418). O app pega a rodada mais nova da marca que tem painel e, nela, o painel de `gerado_em` mais novo, e desenha sem refazer conta nem frase: as frases vêm prontas no JSON (`leitura.secoes` e `textos.pagina`), e o app só formata número igual ao painel estático (`src/painel/numeros.ts`). Uma `versao` do JSON que o app não conhece aparece como aviso, sem desenhar. O contrato do JSON está no corpo da PR do MOT-419.

Os dados de `src/demo/` são inventados (marca fictícia "Marca Exemplo") e só servem ao modo de demonstração e aos testes. Resposta coletada de verdade é dado de cliente e não entra no git.

## Publicação (MOT-421)

O workflow `.github/workflows/publicar-saas.yml` publica no projeto Pages `motim-saas` (branch de produção `main`, domínio `saas.motim.cc`) a cada merge no `main` que mexe em `app/`, e também por disparo manual a partir do `main`. PR nenhuma publica.

- O job `construir` roda `npm ci`, os testes e o build, sem segredo nenhum, e guarda o `dist`.
- O job `publicar` instala só o wrangler, com a versão e o lockfile de `app/publicar/` e sem scripts de instalação. Ele publica o `dist` com o segredo `CLOUDFLARE_API_TOKEN` (um token só com "Cloudflare Pages: Edit" na conta da MOTIM, criado pelo Felipe). No fim, confere que `saas.motim.cc` serve o bundle deste commit.

Para subir a versão do wrangler, troque a versão em `app/publicar/package.json` e regenere o lockfile com `npm install --package-lock-only`.
