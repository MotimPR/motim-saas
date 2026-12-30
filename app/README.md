# App do SaaS da MOTIM

> Última atualização: 27/12/2026, módulo Coleta de notícias (MOT-533): seção "Coleta de notícias" e a linha dela em "Segurança".
> 27/12/2026, módulo Porta-vozes (MOT-586): seção "Porta-vozes: contas" e as rotas dela em "Segurança".
> 26/12/2026, metas por ciclo nos Links de PR (MOT-515): seções "Segurança" e "Links de PR".
> 26/12/2026, módulo Porta-vozes (P-MOT-28): duas pessoas corrigindo o mesmo evento.
> 26/12/2026, módulo Porta-vozes (P-MOT-28): seção "Porta-vozes" e a linha dele em "Segurança".
> 25/12/2026, módulo Blog (MOT-584): seção "Blog" e a linha dele em "Segurança".
> 24/12/2026, módulo Sinais (MOT-558): a tela lê `cockpit.ler_sinais`; seção "Segurança".
> 24/12/2026, a lista completa do que a conta logada executa no banco (MOT-512); seção "Segurança".
> 24/12/2026, chat do Cockpit (MOT-552): o histórico é lido das tabelas `saas.chat_*`; seção "Segurança".
> 17/12/2026, módulo Links de PR (MOT-465): a tela lê `clipping.listar_materias`; seções "Segurança" e "Links de PR".
> 17/12/2026, seção "Quem entra e como tirar alguém" (MOT-424, saas_geo_4 aplicada; revisão da PR 80).
> 16/12/2026, "Publicação" com as checagens da revisão e "Voltar uma versão" (MOT-421, revisão da PR 67).
> 16/12/2026, seção "Publicação" (MOT-421).
> 16/12/2026, criação (MOT-419, parte de MOT-417): casca com login do Google, menu dos módulos, seletores e a seção 1 do módulo Presença em IA.

App React (Vite) publicado no Cloudflare Pages (projeto `motim-saas`, `https://saas.motim.cc`). Não tem servidor próprio: lê o Supabase do `motim-editor` direto do navegador. Desenho em `design/front_saas.md`, protótipo em `design/front_saas_prototipo.html`.

## Segurança, em uma lista

- A única configuração no navegador é o endereço do Supabase e a **chave pública** (`src/config.ts`). Nenhuma chave secreta entra aqui.
- Quem protege o dado é o banco. O `anon` não lê nada; a conta logada só executa `saas.e_membro()`, as funções do Cockpit (`cockpit.ler_*` e `saas.chat_abrir_pergunta()`) e estas, por módulo (quem é membro: `saas_geo_4`, MOT-424, na seção abaixo):
  - **Presença em IA**, só leitura: `geo.listar_rodadas()` e `geo.ler_painel()` (`saas_geo_1` e `saas_geo_3`, MOT-422).
  - **Links de PR, leitura:** `clipping.listar_materias()` (`saas_clipping_1`, MOT-430), `listar_clientes()` (`saas_clipping_2`, MOT-479), `listar_audiencias()` (`saas_clipping_6`, MOT-514), `listar_tiers()` (`saas_clipping_8`, MOT-519), `listar_porta_vozes()`, `listar_pautas()` e `listar_participacoes()` (`saas_clipping_5`, MOT-512), `listar_metas()` e `listar_historico_de_metas()` (`saas_clipping_9`, MOT-515; trazem o e-mail de trabalho de quem cadastrou e corrigiu, só para membro) e, ainda sem tela, `tier_efetivo()` (`saas_clipping_4`, MOT-511).
  - **Links de PR, escrita do membro:** `clipping.incluir_materia()` e `corrigir_materia()` (`saas_clipping_2`, recriadas na `saas_clipping_5`), `definir_ciclo()`, `corrigir_ciclo()` e `definir_meta()` (`saas_clipping_9`, MOT-515) e, ainda sem tela, `excluir_ciclo()` (`saas_clipping_9`), `corrigir_site_do_veiculo()` (`saas_clipping_7`, MOT-541), `corrigir_porta_voz()`, `incluir_pauta()` e `corrigir_pauta()` (`saas_clipping_5`).
  - **Links de PR, escrita só do curador**, ainda sem tela: `clipping.definir_setor()`, `definir_setor_do_cliente()`, `definir_tier_veiculo()`, `definir_tier_setor()` e `definir_tier_cliente()` (`saas_clipping_4`).
  - **Blog**, leitura e escrita do membro: só as funções do esquema `blog` (`saas_blog_1`, `saas_blog_2` e `saas_blog_3`, MOT-584), o balde privado `blog-imagens`, em que o membro lê e inclui, e a function `blog-publicar`. Nenhuma delas publica: a tela deixa um pedido na fila, e a function chama o robô.
  - **Coleta de notícias**, leitura e escrita por nível: só as funções do esquema `coleta` (`saas_coleta_1` em diante, MOT-533). O acesso é uma lista própria, porque o módulo guarda nome de prospect: nível 1 lê, 2 pede e para, 3 autoriza gasto. Ser membro do SaaS não basta.
  - **Porta-vozes**, leitura e escrita do membro: as sete funções do esquema `eventos` (`saas_eventos_1`, P-MOT-28). Quem não é membro recebe 42501 também na leitura, e não uma lista vazia.
  - **Porta-vozes, contas**, leitura e escrita do membro: as cinco funções do perfil no esquema `eventos` (`saas_eventos_3`, MOT-587) e, no esquema `clipping`, `listar_porta_vozes` e `incluir_porta_voz` (`saas_clipping_5`, MOT-512). A tela não pede nem mostra e-mail, telefone ou data de nascimento de porta-voz.
  - Para quem não é membro, as leituras de `geo` e `clipping` e a `cockpit.ler_sinais()` (`saas_sinais_1`, MOT-556) devolvem zero linhas e as escritas recusam com 42501.
- A exceção é o chat do Cockpit (MOT-552): a pergunta vai para a Edge Function `cockpit-chat` com o login do membro, e o histórico é lido direto de `saas.chat_conversas`, `saas.chat_mensagens` e `saas.chat_uso`, que o membro só pode ler (migração `saas_chat_1`, MOT-539). A resposta do modelo aparece como texto puro, sem link nem imagem, e nada do chat vai para o console, o endereço ou o armazenamento do navegador.
- Login só pelo Google, com retorno em `https://saas.motim.cc/` (com a barra). O `hd=motim.cc` só filtra a escolha da conta.
- Texto e número do banco entram só como texto do React (`textContent`). O teste `src/App.test.tsx` falha se aparecer `innerHTML`, `dangerouslySetInnerHTML`, `eval` ou `fetch` direto no código.
- `public/_headers` fecha as requisições do navegador no próprio site e no Supabase (`connect-src`). O `npm run build` termina com `scripts/conferir_build.mjs`, que falha se o build tiver outro host, dados de demonstração ou chave secreta.

## Quem entra e como tirar alguém (MOT-424)

A regra está em `saas.e_membro()`, migração `banco_central/migracoes/20261217025126_saas_geo_4_acesso_por_dominio.sql`, aplicada em 17/12/2026.

**Quem entra.** Toda conta @motim.cc do Google Workspace da MOTIM, pelo Google, ao mesmo tempo:
- com uma identidade do Google de mesmo e-mail, `email_verified` e `hd = motim.cc`;
- em que toda outra identidade é um Google assim ou a identidade de e-mail da própria conta criada antes de 17/12/2026 (as 4 contas de setembro do PR Copilot antigo);
- sem linha `ativo = false` em `saas.membros`.

**O provedor Email ficou ligado.** O Felipe decidiu em 17/12/2026 manter o login por e-mail, a recuperação de senha e o link mágico no `motim-editor`, para outros usos. O cabeçalho da migração aplicada diz "provedor Email desligado"; ele não foi reescrito para o md5 continuar batendo com o banco, e vale este texto. O que isso muda:
- **Recuperação de senha e link mágico dão sessão a quem lê a caixa** de uma conta que já tem Google (achado 45 da revisão). A sessão é da própria conta e passa na regra. Na prática é o dono; vira risco se a caixa estiver encaminhada ou delegada a outra pessoa.
- **As 4 contas de setembro** tiveram as sessões encerradas e a senha removida em 17/12/2026, antes da aplicação. O dono pode criar senha nova pela recuperação, como qualquer outro dono de caixa.
- **Conta nova por e-mail não entra nunca:** uma identidade de e-mail criada depois do corte tira a conta inteira, mesmo ao lado de um Google.

**Não criar nem convidar ninguém pelo painel do Supabase** (achado 55). O painel e o convite criam uma identidade de e-mail mesmo para quem vai entrar pelo Google. Ela nasce depois do corte, e a pessoa fica de fora para sempre. A pessoa entra sozinha, pelo botão do Google em https://saas.motim.cc.

**Conta presa por uma identidade de e-mail nova** (achado 30, ou criada pelo painel). Alguém cria x@motim.cc com senha antes do dono; se o dono clicar no "Confirm your signup", a identidade de e-mail fica confirmada, e, quando ele entra pelo Google, a conta fica de fora. Para soltar, com o OK do Felipe:
1. Conferir que a conta tem uma identidade do Google válida: `select provider, created_at, identity_data -> 'custom_claims' ->> 'hd' from auth.identities where user_id = '<id>';`
2. Encerrar as sessões dela: `delete from auth.sessions where user_id = '<id>';` (os refresh tokens vão junto).
3. Tirar a senha que o outro criou: `update auth.users set encrypted_password = '' where id = '<id>';`
4. Apagar só a identidade de e-mail: `delete from auth.identities where user_id = '<id>' and provider = 'email';`
5. Pedir ao dono para entrar de novo pelo Google e conferir que `saas.e_membro()` dá verdadeiro para ele.

**Troca do e-mail principal no Workspace** (achado 40). O Google mantém o mesmo `sub`, e o Auth atualiza o e-mail da identidade, mas não o `auth.users.email`. A regra exige os dois iguais, e a pessoa perde o acesso. Conserto: atualizar o e-mail da conta no Auth (Authentication → Users → a conta → e-mail novo) e pedir um login novo pelo Google.

**Como tirar alguém** (quem sai da MOTIM). Suspender só no Workspace não basta: o refresh token do Supabase não consulta o Google, e a caixa pode ficar com outra pessoa lendo (recuperação de senha). Fazer as três coisas:
1. Linha `ativo = false` em `saas.membros` com o e-mail da pessoa (tira na hora, em toda consulta).
2. Banir a conta no Auth (Authentication → Users → a conta → Ban user).
3. Encerrar as sessões: `delete from auth.sessions where user_id = '<id>';`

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

## Links de PR (MOT-465)

A tela `/links-de-pr` lista as matérias da MOTIM (slug `motim`, constante `MARCA_LINKS_DE_PR` em `src/links/LinksDePr.tsx`), lidas só por `clipping.listar_materias`, que já traz a última checagem de link vivo de cada uma. Mostra o selo da situação do link (cada valor de `clipping.checagens.resultado`, mais "nunca checado" e um selo neutro para valor desconhecido), o título como texto do link (título vazio ou só de espaços cai para "veículo, data"), filtros por veículo, tipo, situação e período, busca no título e no veículo, e o resumo do topo, que segue os filtros. Só lê: gravar pelo app é outro card. As frases da tela estão em `src/links/textos.json`; o teste `src/LinksDePr.test.tsx` marca todas e confere que nenhuma frase está escrita no código.

**Metas por ciclo (MOT-515).** O mês pronto abre com o alcançado ao lado do ritmo da meta, e abaixo dele ficam os ciclos do cliente, com cadastro, correção com motivo, retirada de meta e o histórico. As regras estão em `src/links/metas.ts`:
- O alcançado sai das matérias, com as contas de `mes.ts`; nunca é gravado.
- O ritmo e a escolha entre percentual e contagem vêm de `listar_metas()`.
- Sem meta, a tela diz "meta não cadastrada". Leitura que falhou ou não terminou tem outro texto.
- No banco, valor nulo tira a meta: por isso só o botão Retirar manda nulo, e campo vazio é recusado na tela.

## Blog (MOT-584)

O time escreve, confere e pede a publicação dos textos do blog. Código em `src/blog/`; frases em `src/blog/textos.json`.

- **Precisa do banco.** O módulo só funciona com a `saas_blog_1` e a `saas_blog_2` aplicadas e o esquema `blog` em "Exposed schemas" no Supabase. Publicar pede também a `saas_blog_3`, a function `blog-publicar` e as credenciais do robô. Antes disso, a tela diz que o módulo ainda não está ligado, e o resto do app segue igual.
- **Publicar é um pedido.** A tela registra a checagem, a leitura assinada e o pedido, e chama o robô, que grava no site e atualiza a prévia (`publicador/README.md`). A tela acompanha o pedido até a página aparecer. O motim.cc não muda.
- **A checagem é a do site.** `src/blog/checagem/regras.mjs`, `html.mjs` e `campos.mjs` são cópias dos arquivos de `scripts/checagem/` do `motim-site` (commit `12a1979`). O teste `checar.test.ts` guarda o resumo de cada um: mudou a regra lá, copie o arquivo e troque o resumo.
- **O HTML passa por uma lista de permitidos** (`html.ts`) na abertura, na colagem e na gravação. A prévia monta elemento por elemento com o React, sem `innerHTML`. O editor é o Tiptap, versão gratuita, só com subtítulo, negrito, itálico, link, lista, tabela, imagem e citação.
- **Abrir um texto não muda nada.** Só vai ao banco o campo que a pessoa mexeu. Num texto antigo, a primeira edição do corpo também acerta o formato do HTML (espaço dobrado, ordem das etiquetas), sem mudar palavra.
- **Duas pessoas no mesmo texto:** a segunda gravação não passa por cima da primeira. A tela para, mostra o conflito e a pessoa escolhe.
- **Endereços:** `/blog`, `/blog/12` (texto), `/blog/ficha/nova` e `/blog/ficha/7`.

## Coleta de notícias (MOT-533)

O time pede um estudo de marca, vê o custo, autoriza o gasto, acompanha a busca e lê as matérias. Código em `src/coleta/`; frases em `src/coleta/textos.json`.

- **Precisa do banco.** O módulo só funciona com o esquema `coleta` em "Exposed schemas" no Supabase e com as leituras da tela, da `saas_coleta_3`: `prontidao()`, `resumo_dos_estudos()`, `ler_pedido()`, `resultado()`, `listar_achados()` e `listar_tarefas()`. Sem as leituras, a tela diz que a Coleta ainda não está ligada, e o resto do app segue igual.
- **Quem decide é o banco.** O nível de acesso, o limite do mês, o teto e o preço são conferidos lá. A tela esconde o que ele recusaria e mostra o motivo quando ele recusa.
- **O que é completo, quem diz é o banco** (Felipe, 27/12/2026). Só as notícias por nome e por variação do nome, lidas até o fim. A busca geral é complementar e os porta-vozes vêm à parte: cortados, não mudam o completo, e a tela mostra até que página foram lidos e o que só eles acharam. A tela usa `completo`, `problema` e os três grupos (`nome`, `geral`, `porta_voz`) como vêm, sem refazer a regra.
- **Falha nunca vira zero.** Campo que falta ou veio com outro tipo é erro de leitura. Marca incompleta, ou sem busca por nome, aparece como "Incompleto". Falha aparece em qualquer grupo, também no estudo completo, e com ela a tela não diz "zero confirmado" nem "nenhuma matéria", na lista de estudos, na tabela ou no filtro por marca. Sem o gasto do mês lido, a tela não deixa autorizar.
- **Autorizar e começar são duas chamadas.** Se a segunda falhar, a tela diz que o gasto foi autorizado e que o começo não foi confirmado.
- **Mês no limite, duas saídas:** esperar o mês virar ou refazer a conta com um valor que caiba no que resta, já sem o reservado para outros estudos. O valor menor só aparece se pagar ao menos uma página da próxima busca (`proxima_reserva_usd`, em `resumo_dos_estudos()`). Refazer a conta cancela o OK, e a tela avisa antes do clique.
- **Refazer a conta relê o estudo antes**, porque isso para o estudo e cancela o OK: se ele mudou desde que a tela o leu, nada é feito. Isso encurta a janela entre duas pessoas, mas não a fecha; só o banco pode fechar.
- **O recibo sai do que o banco respondeu ou do estudo relido.** Parar um estudo que já terminou não faz nada no banco e não dá erro, e retomar um que não tem mais nada por buscar só o conclui.
- **Corrigir um pedido** cria um estudo novo e cancela o antigo, só se ele ainda não começou.
- **Nome de marca é sigilo:** não vai para o endereço, o título da aba, o console nem o armazenamento do navegador.
- **Endereços:** `/coleta`, `/coleta/31` (estudo), `/coleta/novo`, `/coleta/novo/31` (um igual) e `/coleta/corrigir/31`.

## Porta-vozes: agenda de eventos (P-MOT-28)

O atendimento procura eventos no Brasil em que os executivos dos clientes possam palestrar e vê por onde se entra em cada um. Código em `src/eventos/`; frases em `src/eventos/textos.json`; as regras, sem React, em `regras.ts`.

- **Precisa do banco.** O módulo só funciona com a `saas_eventos_1` aplicada e o esquema `eventos` em "Exposed schemas" no Supabase. Antes disso, a tela diz que a agenda ainda não está ligada, e o resto do app segue igual. Os eventos entram pela carga, que não fica neste repositório.
- **Nulo é "não encontrado".** Nunca aparece como zero nem como campo em branco. Coluna que não veio, ou veio com outro tipo, é erro de formato: a tela avisa e não mostra nada.
- **Erro de leitura é erro.** A agenda vazia só aparece quando o banco respondeu com nenhuma linha.
- **A correção manda só o campo que mudou.** Duas pessoas corrigem campos diferentes do mesmo evento sem uma apagar o que a outra escreveu. Se as duas mudanças não combinam (uma tirou a porta, a outra mudou o prazo), o banco recusa a segunda, e a tela relê a base e pede para corrigir de novo.
- **Repetido.** O banco recusa o mesmo nome na mesma data e cidade, e a tela leva até o que já existe. Antes disso, ao escrever o nome, a tela mostra os eventos de nome parecido, sem impedir de gravar.
- **Acompanhados.** Até 30, o teto do banco. A releitura semanal deles é outra parte do projeto e ainda não está ligada.
- **Tamanho.** A base tem perto de 1.850 eventos: a leitura vai em páginas, e a tabela mostra 100 por vez.
- **Endereços:** `/porta-vozes`, `/porta-vozes/novo`, `/porta-vozes/excluidos`, `/porta-vozes/12` (ficha) e `/porta-vozes/12/corrigir`.

## Porta-vozes: contas (MOT-588 e MOT-589)

O assessor confere e corrige o perfil de cada conta e mantém a lista de quem pode falar por ela. Código em `src/contas/`; frases em `src/contas/textos.json`; as regras, sem React, em `regras.ts`. O `ModuloPortaVozes.tsx` escolhe entre a agenda e as contas pelo endereço, sem mexer no código da agenda.

- **Precisa do banco.** A `saas_eventos_3` aplicada e o esquema `eventos` em "Exposed schemas". Antes disso, a tela diz que o cadastro ainda não está ligado, e a agenda segue igual. As contas entram pela carga (`python -m motim_crawler.contas`), de arquivos fora do repositório.
- **Rascunho.** O perfil nasce não conferido, com o aviso à vista na lista e na conta. Confirmar ou corrigir troca o aviso pelo nome da pessoa e a data. Trocar só quem atende não confere o resto.
- **Nulo é "não encontrado".** Em "Setores de quem compra dela", a lista vazia é outra coisa: "nenhum".
- **Duas pessoas na mesma conta.** Toda gravação do perfil leva a versão que a pessoa leu, e o banco recusa se ela mudou. A tela mostra o que mudou, guarda o que foi escrito, atualiza os campos em que a pessoa não mexeu e só grava de novo se ela pedir.
- **Porta-voz.** Só nome e cargo, no mesmo cadastro que os Links de PR usam. Quem sai da empresa fica na lista, marcado. Antes de corrigir, a tela relê a lista e muda só o campo que a pessoa mudou.
- **Sair sem gravar.** A correção do perfil pergunta antes de sair pelo menu, por um link, pelo voltar do navegador ou ao fechar a aba.
- **Analytics.** O app não tem ferramenta de medição. Os quatro eventos das stories saem do histórico do banco; o cabeçalho da `saas_eventos_3` diz de onde vem cada um.
- **Endereços:** `/porta-vozes/contas`, `/porta-vozes/contas/<marca>` e `/porta-vozes/contas/<marca>/corrigir`.

## Publicação (MOT-421)

O workflow `.github/workflows/publicar-saas.yml` publica no projeto Pages `motim-saas` (branch de produção `main`, domínio `saas.motim.cc`) a cada merge no `main` que mexe em `app/`, e também por disparo manual a partir do `main`. PR nenhuma publica.

- O job `construir` roda `npm ci`, os testes e o build, sem segredo nenhum, e guarda o `dist`.
- O job `publicar` só segue se a árvore `app/` e o arquivo do workflow deste commit forem iguais aos do topo do `main`: um "Re-run" de um run antigo não publica um `dist` velho, e um merge sem `app/` logo depois não faz a publicação se perder. Ele instala só o wrangler, com a versão e o lockfile de `app/publicar/` e sem scripts de instalação, e recusa o `dist` com código do lado do servidor (`_worker.js`, `_routes.json`, `functions/`) ou com linha `!` no `_headers`. Publica de um diretório vazio, com o segredo `CLOUDFLARE_API_TOKEN`. Antes de publicar, grava o sha do commit em `versao.txt`. No fim, confere que `saas.motim.cc` serve esse `versao.txt`, o `index.html` deste commit (sha256) e a mesma `Content-Security-Policy` do `_headers`; isso leva de 2 a 5 minutos. Para saber o que está no ar: `https://saas.motim.cc/versao.txt`.
- O token: de preferência um **Account API token** da conta da MOTIM, só com "Cloudflare Pages: Edit" e com data de validade (anote quando vence), criado pelo Felipe. "Pages: Edit" vale para todos os projetos Pages da conta.
- O `if: main` do workflow evita engano, mas não é barreira de segurança: no plano do GitHub deste repositório não há proteção de branch nem environment, e qualquer conta com push pode escrever outro workflow que leia o segredo. A proteção é o token restrito e poucas contas com push.

Para subir a versão do wrangler, troque a versão em `app/publicar/package.json` e regenere o lockfile com `npm install --package-lock-only`. A pasta `app/publicar/` só pode ter esses dois arquivos: o workflow falha se aparecer outro.

### Voltar uma versão

Se a conferência do fim do workflow ficar vermelha, o deploy pode já ter saído. Para voltar ao que estava no ar, nesta ordem de preferência:

1. **Revert no git:** reverter o merge no `main` por PR. O merge do revert publica a versão anterior pelo mesmo workflow, com testes e conferência.
2. **Rodar de novo o workflow de um commit bom:** só publica se o `app/` e o workflow desse commit forem iguais aos do topo do `main`. Para voltar a um `app/` antigo, use o revert.
3. **Rollback no painel da Cloudflare** (Workers & Pages, `motim-saas`, Deployments, "Rollback to this deployment"): mais rápido, mas não conferido neste projeto de Direct Upload. Depois dele, o `main` e o site ficam diferentes até o próximo merge.
