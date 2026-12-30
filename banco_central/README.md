# Banco central

O esquema `banco_central` é a base única de pessoas, empresas e listas da Motim, no Supabase (projeto do banco central). Ele junta as fontes (Apollo, HubSpot, Sales Navigator pelo Cowork, export do LinkedIn do CEO, warm leads e planilhas) numa só base, com as listas de venda (Direito USP, warm leads) como atributos de pessoa e de empresa.

Desde 24/11/2026 ele é também o repositório do outbound: estratégias, cadências, copies, inscrições, toques, respostas e reuniões, com três garantias.

- **Auditoria.** Toda inclusão, alteração e exclusão fica em `banco_central.auditoria`, com o antes, o depois, os campos alterados, quem fez, a carga e a origem.
- **Exclusão que vira marcação.** Nas tabelas do outbound, um `delete` não apaga a linha: preenche `excluido_em`, `excluido_por` e `motivo_exclusao`. As visões `v_*` mostram só o que não foi excluído.
- **Trava de cadência fechada.** Estratégia ou cadência com `fechada_em` preenchido não aceita mudança nela nem nas copies, inscrições e toques que dependem dela.

O desenho das tabelas está no vault: [Repositório de dados - modelo das tabelas do outbound](https://github.com/MotimPR/vault-motim/blob/main/Outbound%20e%20Vendas/Cockpit%20de%20pr%C3%A9-vendas/Reposit%C3%B3rio%20de%20dados%20-%20modelo%20das%20tabelas%20do%20outbound.md).

O esquema guarda dado pessoal. Ele fica fora dos esquemas expostos pela API, com RLS ligada e sem permissão para `anon` e `authenticated`. Nenhum dado de pessoa entra neste repositório: aqui ficam só as migrações (estrutura, funções e catálogos de empresa).

## Migrações (`migracoes/`)

**Esta é a trilha que vale para o esquema.** Um arquivo por migração, com o nome `<versão>_<nome>.sql`, na ordem em que foram aplicadas. A versão é a que o Supabase grava em `supabase_migrations.schema_migrations` quando o conector aplica a migração. O conteúdo é o SQL gravado lá, com duas linhas de cabeçalho (nome e versão; de onde veio).

A pasta `migracoes_pg/` da raiz, com o aplicador `motim_crawler.pg_migracoes`, foi escrita contra o estado do banco de 18/11/2026, nunca foi aplicada em produção e está desatualizada: não use para montar nem para conferir o esquema. Quando o crawler for gravar no banco, o que a `0002_crawler_operacao.sql` traz entra como migração nova nesta pasta, pelo caminho de baixo.

### O que os arquivos têm, conferido em 24/11/2026

São 31 arquivos, de `20261118123523` a `20261124222930` (`repositorio_5_correcoes_da_revisao`). A conferência abaixo vale para eles.

Depois disso entraram, cada um idêntico ao banco por md5 (o arquivo inteiro, sem a quebra de linha final):

- `20261124214449_motor_sinais_base_e_s01`, `20261124214625_s01_carga_e_classificacao` e `20261125000745_s01_correcoes_da_revisao`: o motor de sinais do S01 (PR 24);
- `20261124235415_repositorio_6_copia_diaria`: a cópia diária da Central de Controle (`chaves_rotina`, `carga_central_diaria`, `v_copia_diaria_ultima`), com a Edge Function e o Apps Script descritos em `copia_diaria/LEIA-ME.md`;
- `20261125004001_repositorio_7_slug_exato_e_juntar_pessoas`: a busca exata da página da empresa na `carga_cowork_1o_grau` e a `juntar_pessoas`;
- `20261125020941_repositorio_8_fotos_30_dias_e_avisos`: fotos da Central por 30 dias e a situação `com_aviso`, separada de `com_divergencia`;
- `20261125022115_repositorio_9_abas_fila`: abas [Fila] da Central (`abas_fila`, `fila_grava_time`, `fila_linhas`, `v_fila_direito_usp_aba` e a coluna `selecao_campanha.observacao_time`).
- `20261126161627_s10_revisao_e_limites`: S10, a `s10_nome_visivel`, a `s10_fecha_revisao` e o corpo novo da `s10_carga` (MOT-295), aplicada em 26/11/2026 depois da revisão e do OK do growth.
- `20261126174516_s10_sinal`: S10, a parte confirmada vira sinal (MOT-288): `s10_tipos_rodada`, `s10_registra_sinal`, `s10_corrige_tipo` e a `s10_fecha_revisao` refeita, aplicada em 26/11/2026 depois da revisão (PR 41) e do OK do growth.
- `20261125134702_repositorio_10_resumo_reunioes_e_convites`: a `v_resumo_estrategia` passa a contar convite do LinkedIn enviado como contato trabalhado e reunião pedida e marcada pela coluna "Gerou reunião?" da Central; realizada só pela tabela `reunioes`. Colunas novas `reunioes_pedidas` e `convites_enviados` (decisões do growth em 25/11/2026);
- `20261125134802_repositorio_11_relacionamentos`: `relacionamentos` e `relacionamento_interacoes` (quem deu abertura e o histórico das conversas), com `v_relacionamentos`, `v_relacionamento_interacoes`, `v_fila_hoje` e o gatilho de versão. Os testes do ensaio ficam em `testes/repositorio/11_relacionamentos.sql`.

Cada arquivo foi comparado com o banco, sem o cabeçalho, por md5 do texto (`array_to_string(statements, E'\n')`) e linha a linha:

- **13 são idênticos ao banco.**
- **18 têm valor omitido**, e o cabeçalho de cada um avisa numa terceira linha ("Valor real omitido do repositório (...); a versão aplicada no banco tem o literal.", ou, na `20261118181732`, o aviso do hash). Fora do cabeçalho, as únicas linhas diferentes são essas trocas: nomes do CEO e do growth trocados por papel ou por marcador, o hobby do CEO removido, a turma e os anos de faculdade do CEO trocados por "turma de referência" e "janela de época" (nos comentários) ou por marcador (`'<turma de referência>'`, `<ano final da janela de época>` e afins, onde o número era lógica) e o hash do código da carga temporária trocado por `'<removido>'`.
- **Dois nomes de arquivo diferem do banco:** o da `20261118164702` leva `janela_de_epoca` e o da `20261118230908` leva `janela_nova` no lugar dos anos que o nome tem no banco. O cabeçalho avisa.

### Reaplicar num banco limpo

Os arquivos não reconstroem a produção. Testado em 24/11/2026 num Postgres 16 local vazio (só com os papéis `anon`, `authenticated` e `service_role` criados antes), cada arquivo na sua transação, em ordem: **23 sobem e 8 abortam.**

- `20261118181732`: o `check` da coluna recusa o `'<removido>'`, e o banco fica sem `cargas_temporarias`.
- `20261118164305`, `20261118164702` e `20261118183116`: onde a produção tem a turma e os anos do CEO como número, o arquivo tem marcador, que não é número. A `v_fila_direito_usp` fica numa versão anterior à da produção e a `v_pessoas_completo` não é criada.
- Em cascata, por falta da `v_pessoas_completo` ou da `v_aba_usp_novembro`: `20261118230908`, `20261119205032`, `20261124130939` e `20261124222930`.

Antes da troca da turma e dos anos por marcador, eram 30 de 31, e só a `20261118181732` abortava.

Nos pontos em que o marcador é texto, a migração sobe e o marcador entra como valor de verdade, e o banco reaplicado diverge da produção: o nome da lista de decisores do Apollo, as chaves da planilha do Cowork e as origens do export do LinkedIn que citavam o CEO, o tipo de carga da planilha do CEO no `check` de `cargas`, os textos que a `v_aba_usp_novembro` devolve, os cases por setor (`cases_setor.cases`, que a `v_aba_usp_novembro` mostra na coluna `case_setor`) e 11 cabeçalhos da aba da Direito USP na `repositorio_12` (o nome da lista de decisores do Apollo, os anos da época e 9 com o nome de uma pessoa do time, trocado por "CEO"). Num banco refeito, o Apps Script não casa essas colunas (rotina) com as da aba real e deixa de atualizá-las.

Atualizado em 17/12/2026 (MOT-426): a `saas_geo_1` do repositório não cria o primeiro membro de `saas.membros`. Em produção a linha existe; num banco refeito pelos arquivos não há membro nenhum, e o primeiro admin entra à mão, por SQL. Os anos da janela nova de época, na `20261118230908`, e os da janela antiga, na `20261118161924` e na `20261118162304`, viraram marcador; o `roda.sh` do S01 e do S10 troca esse marcador por ano de teste, como os outros.

Dois cuidados para quem for reaplicar:

- **Ids fixos.** A `v_aba_usp_novembro` e a `20261124130939` usam os ids das listas (1 a 13), que num banco limpo saem iguais aos da produção porque as listas nascem na mesma ordem. A `20261124130939` também atualiza 4 pessoas pelo id, que num banco limpo não existem: o `update` não muda nada.
- **Versão do Postgres.** Os blocos que reescrevem visões e funções a partir de `pg_get_viewdef` e `pg_get_functiondef`, com `replace` e expressão regular, dependem do texto que o Postgres devolve, que muda entre versões. Foram testados no 16; a produção roda no 17.6.

### Como uma migração entra

O fluxo passa pela pasta `migracoes/a_aplicar/` (ver o `LEIA-ME.md` de lá), como nos PRs 44 e 45:

1. **O arquivo e o teste entram por pull request em `a_aplicar/`**, com o nome sem versão (`<nome>.sql`) e o ensaio em `testes/`. O growth revisa o desenho no PR.
2. **Com o PR mesclado e o OK do growth**, a migração é aplicada no Supabase pelo conector (`apply_migration`), e o resultado é conferido no banco.
3. **Um PR curto move o arquivo** de `a_aplicar/` para esta pasta, como `<versão>_<nome>.sql`, com a versão que o Supabase gravou, e registra a aplicação no `LEIA-ME.md` de `a_aplicar/`. O arquivo movido é conferido por md5 contra o SQL gravado em `supabase_migrations.schema_migrations`. Valor que não pode ir para o repositório vira marcador, com o aviso no cabeçalho.

Nenhuma migração é aplicada sem o OK do growth, nem antes de o PR do passo 1 estar mesclado.

O banco é a fonte: se o arquivo e o banco divergirem fora dos valores omitidos que o cabeçalho avisa, vale o que está em `supabase_migrations.schema_migrations`, e o arquivo é corrigido por PR.

### Regras para migração nova

- **Toda tabela nova liga a auditoria na própria migração:**

  ```sql
  select banco_central.ligar_auditoria('<tabela>');
  ```

- **Toda carga diz quem fez o quê.** Antes de gravar, a carga define as variáveis da sessão, para a auditoria registrar o autor, a origem e a carga:

  ```sql
  select set_config('app.usuario', 'nome de quem roda', true),
         set_config('app.origem', 'carga da Central de Controle', true),
         set_config('app.carga_id', '<id em banco_central.cargas>', true);
  ```

  Sem `app.usuario`, a auditoria grava o usuário da sessão do banco.

## Links de PR (esquema `clipping`, MOT-430)

O módulo 3 do SaaS guarda as matérias conquistadas pelo time de PR no esquema `clipping`, criado pela `saas_clipping_1_materias_e_checagens` (`migracoes/20261217144216_saas_clipping_1_materias_e_checagens.sql`, aplicada em 17/12/2026):

- `clipping.veiculos`: um por nome de veículo, com o tier padrão;
- `clipping.materias`: uma por marca e URL canônica, com os campos da seção 4 do PRD do SaaS. `marca` é o slug de `geo.rodadas.marca`. Matéria não se apaga: sai com `excluida_em` e `motivo_exclusao`;
- `clipping.checagens`: cada abertura de link pela checagem de link vivo, só com metadados (status HTTP, URL final, título lido e sha256), sem o texto da página;
- `clipping.listar_materias(marca)`: a única rota de leitura do app, guardada por `saas.e_membro()`, como as de `geo`.

O acesso segue o de `geo` desde a `saas_geo_3`: RLS ligada e forçada, nenhum grant de tabela a `anon` ou `authenticated`, e a `service_role` sem delete. As tabelas de `clipping` não ligam a auditoria de `banco_central` (`ligar_auditoria`), para a migração não tocar aquele esquema; a exclusão é marcação e a checagem é histórico.

**O app grava, por cliente** (`saas_clipping_2_gravar_por_cliente`, MOT-479; `migracoes/20261218003953_saas_clipping_2_gravar_por_cliente.sql`, aplicada em 18/12/2026):

- `clipping.clientes`: um por cliente atendido, com o slug (`marca`) e o nome que a tela mostra. Nasce com a MOTIM; cliente novo entra por dado (a carga dele, com a chave secreta), nunca pelo repositório, que é público. `clipping.materias.marca` aponta para ele;
- `clipping.materias` ganha `criado_por` e `atualizado_por` (a conta que lançou e a da última correção pelo app; nulos nas linhas da carga) e um teto de tamanho nos campos de texto livre;
- `clipping.listar_clientes()`: os clientes, com quantas matérias não excluídas cada um tem;
- `clipping.incluir_materia(...)` e `clipping.corrigir_materia(...)`: as rotas de escrita do app, security definer, só para membro (senão 42501). Calculam a URL canônica, acham o veículo pelo nome sem diferenciar maiúscula (ou criam) e recusam o mesmo link no mesmo cliente (23505, com o id no detalhe), excluída ou não. A correção não muda o cliente, a origem nem os campos fora do formulário, e não corrige matéria excluída (P0002);
- `clipping.url_canonica(url)`: a mesma chave da carga em Python (`clipping/carga.py`, `url_canonica`), consulta recodificada como no `urlencode`. A tabela `testes/saas_clipping/casos_url_canonica.json` é lida pelos dois lados: `tests/test_clipping_url_canonica.py` confere o Python e o ensaio 2 confere o SQL.

Todo membro vê e lança as matérias de todos os clientes (decisão do Felipe, 17/12/2026).

**O tier em camadas e o subtipo do Tier 2** (`saas_clipping_4_tier_em_camadas`, MOT-511; `migracoes/20261224145842_saas_clipping_4_tier_em_camadas.sql`, aplicada em 24/12/2026). Decisões do Felipe de 18/12/2026 (D1 a D4 do MOT-417 e o chat da autora do MOT-511): o tier efetivo de uma matéria é o tier gravado nela, senão a exceção do cliente, senão a do setor do cliente, senão o padrão do veículo, e o relatório mostra a camada que decidiu; o Tier 2 tem subtipo (especializado ou regional premium); só curador muda a régua.

- `clipping.veiculos` ganha `subtipo_tier2`, obrigatório no tier 2 e nulo nos outros;
- `clipping.setores` e `clipping.clientes.setor_id`: um setor por cliente, com o nome entrando por dado;
- `clipping.tier_por_setor` e `clipping.tier_por_cliente`: as exceções de um veículo, com tier, subtipo, motivo, quem e quando;
- `clipping.curadores`: os e-mails @motim.cc que mudam a régua. Entram por dado, como dono do banco; nome de pessoa não entra no repositório;
- `clipping.tier_historico`: uma linha por mudança da régua (padrão do veículo, exceção de setor ou de cliente, setor do cliente), gravada por gatilho em qualquer caminho (`origem` "app" com conta logada, "direto" na carga com a chave secreta). Recusa update, delete e truncate, também do dono;
- `clipping.tier_efetivo(materia)`: o tier, o subtipo e a camada (`materia`, `cliente`, `setor`, `veiculo`; nulos sem tier), para membro. A regra mora na interna `clipping.tier_calculado(marca, veiculo, tier da matéria)`. Quando a matéria decide com tier 2, o subtipo vem só da camada logo abaixo dela, se essa também der 2 (decisão do Felipe na revisão da #152, 18/12/2026);
- `clipping.definir_setor`, `definir_setor_do_cliente`, `definir_tier_veiculo`, `definir_tier_setor` e `definir_tier_cliente`: as rotas de escrita da régua, só para curador (senão 42501); tier nulo tira a exceção ou o padrão.

`clipping.listar_materias` não muda: a tela passa ao tier efetivo pela `clipping.listar_tiers` (`saas_clipping_8`, MOT-519), e a matriz de veículos entra no MOT-517 (com a chave secreta, direto nas tabelas; o histórico registra). A chave secreta insere e troca setores; nas exceções insere sem `definido_por` e troca só tier, subtipo, motivo e `definido_em`, nunca a chave da exceção nem o autor; não apaga exceção. Quem aplica a migração precisa de BYPASSRLS, porque o histórico tem RLS forçada: o topo do arquivo confere e aborta sem ele.

**Entrevista, porta-voz e pauta** (`saas_clipping_5_entrevista_porta_voz_pauta`, MOT-512; `migracoes/20261224175929_saas_clipping_5_entrevista_porta_voz_pauta.sql`, aplicada em 24/12/2026). Decisões D5, D10 e D11 do Felipe (18/12/2026):

- `clipping.materias` ganha `participacao` (`entrevista`, `citacao_de_material`, `mencao`, `artigo_assinado`; nulo é "não classificada", nunca "não foi entrevista") e `pauta_id`. Os textos livres `porta_voz` e `pauta` ficam como legado, sem conversão;
- `clipping.porta_vozes` (nome e cargo) e `clipping.pautas` (nome e origem: `proativa`, `reativa`, `oportunidade`, `espontanea`): os cadastros por cliente, que entram por dado. `clipping.materia_porta_vozes` liga a matéria a vários porta-vozes, cada um com um papel (`entrevistado`, `citado_de_material`, `autor`, `mencionado`);
- `incluir_materia` e `corrigir_materia` ganham `p_indicadores` (jsonb): `{"participacao": "entrevista", "pauta_id": 1, "porta_vozes": [{"id": 1, "papel": "entrevistado"}]}`. Chave ausente não muda nada, chave com `null` limpa e `porta_vozes` troca a lista. Com porta-voz `entrevistado`, a participação tem de ser `entrevista` (23514);
- `incluir_porta_voz`, `corrigir_porta_voz`, `incluir_pauta` e `corrigir_pauta` escrevem os cadastros; `listar_porta_vozes`, `listar_pautas` e `listar_participacoes` leem. Tudo só para membro; a `service_role` não tem acesso às três tabelas novas.

Porta-voz é dado pessoal. Quem sai do cliente fica com `ativo = false`; para apagar a pessoa, a receita do cabeçalho da migração, como dono do banco: procurar em todos os clientes, apagar cada cadastro (as ligações saem junto e a matéria fica) e procurar o nome nos textos livres. A `banco_central.apagar_pessoa_lgpd` não cobre este esquema.

**Ensaio e mutantes**, num Postgres 17 descartável (Docker), da raiz do repositório:

```bash
bash banco_central/testes/saas_clipping/run_local.sh          # os oito ensaios, na ordem de produção (1, 2, 3, 6, 7, 4, 5, 8)
python -I banco_central/testes/saas_clipping/mutantes_1.py
python -I banco_central/testes/saas_clipping/mutantes_2.py
bash banco_central/testes/saas_clipping/run_local.sh 4        # ensaio 4 (saas_clipping_4), aplica a 2 e a 3 antes
python -I banco_central/testes/saas_clipping/mutantes_4.py
bash banco_central/testes/saas_clipping/run_local.sh 4 5      # ensaio 5 (saas_clipping_5), e o 2 e o 4 de novo no fim
python -I banco_central/testes/saas_clipping/mutantes_5.py    # um container só, um banco clonado por mutante
```

O ensaio sobe com um privilégio padrão hostil (`0_privilegio_padrao_hostil.sql`: todo esquema, tabela, sequência e função nova com tudo para `public`, `anon` e `authenticated`), para os `revoke` da migração fazerem efeito e o ensaio pegar o que faltar. As migrações entram na ordem em que produção as recebeu, e os ensaios 2, 4, 6 e 7 rodam de novo no fim quando outra veio depois. As listas de funções, tabelas e políticas são exatas: cada ensaio soma só o que cada migração presente cria.

**Audiência dos veículos** (`saas_clipping_6_audiencia_dos_veiculos`, MOT-514; `migracoes/20261224004810_saas_clipping_6_audiencia_dos_veiculos.sql`, aplicada em 24/12/2026, antes da 7 e da 4). Decisões do Felipe de 18/12/2026 (D7) e 23/12/2026:

- `clipping.veiculo_audiencia`: uma medição por veículo, métrica, fonte e mês, com listas fechadas de métrica e de fonte. Valor de planilha não entra. A `service_role` lê e insere, sem update nem delete;
- `clipping.listar_audiencias(marca)`: as medições dos veículos com matéria não excluída do cliente, só para membro. Qual medição vale no mês e o que se soma é regra do app (`app/src/links/mes.ts`).

```bash
bash banco_central/testes/saas_clipping/run_local.sh 6        # ensaio 6 (saas_clipping_6), sem a 4
python -I banco_central/testes/saas_clipping/mutantes_6.py    # um container só, um banco clonado por mutante
```

**Site dos veículos** (`saas_clipping_7_site_do_veiculo`, MOT-541; `migracoes/20261224040721_saas_clipping_7_site_do_veiculo.sql`, aplicada em 24/12/2026). Decisões do Felipe de 23/12/2026:

- `clipping.veiculos` ganha o site, como foi preenchido (`automatico` ou `confirmado` por pessoa), quando e por quem. Confirmado e sem site quer dizer que o veículo não tem site próprio. Rede social, encurtador, Drive e plataforma de blog sem o nome do blog não valem como site;
- `clipping.corrigir_site_do_veiculo(veiculo, site)`: a correção, só para membro. As medições do site antigo ficam guardadas e saem da conta, também nos meses passados;
- `clipping.sites_sugeridos()` e `clipping.preencher_sites()`, só para a `service_role`: a sugestão pelos links das matérias, com o motivo da dúvida, e o preenchimento dos casos sem dúvida. A migração não preenche nada; o preenchimento é uma escrita à parte, com autorização própria;
- `clipping.veiculo_audiencia` guarda o site medido e a base de país, obrigatórios no Semrush. Zero medido entra; mês ainda não fechado (horário de São Paulo) não entra. A medição vale para todo veículo que tem o site hoje: basta medir cada site uma vez;
- na conta do mês (`app/src/links/mes.ts`), cada site conta uma vez, a parte de um portal não soma com o portal, e só vale a base do Brasil.

```bash
bash banco_central/testes/saas_clipping/run_local.sh 6 7      # ensaio 7 (saas_clipping_7), pede o 6 na mesma chamada
python -I banco_central/testes/saas_clipping/mutantes_7.py    # usa o motor do mutantes_6.py
```

**O tier de todas as matérias do cliente** (`saas_clipping_8_tier_em_lote`, MOT-519; `migracoes/20261224231622_saas_clipping_8_tier_em_lote.sql`, aplicada em 24/12/2026). `clipping.listar_tiers(marca)` devolve, só para membro, uma linha por matéria não excluída do cliente com o mesmo tier, subtipo e camada de `clipping.tier_efetivo`. A tela lê daqui em vez de calcular, para não divergir do banco quando houver exceção gravada.

```bash
bash banco_central/testes/saas_clipping/run_local.sh 4 8      # ensaio 8 (saas_clipping_8), pede o 4 na mesma chamada
python -I banco_central/testes/saas_clipping/mutantes_8.py    # usa o motor do mutantes_6.py
```

**As metas de cada cliente, por ciclo do contrato** (`saas_clipping_9_metas_por_ciclo`, MOT-515; `migracoes/20261226181950_saas_clipping_9_metas_por_ciclo.sql`, aplicada em 26/12/2026). Um ciclo vai do dia 1 de um mês ao último dia de outro, de 1 a 24 meses, e o cliente nunca tem dois ciclos no mesmo mês: quem garante é a chave primária de `clipping.ciclo_meses` (uma linha por mês do ciclo, mantida por gatilho), por qualquer escrita em `clipping.ciclos` (o dono que apagar à mão uma linha de `ciclo_meses` desfaz a garantia naquele mês). `clipping.metas` guarda um número por ciclo e indicador (`total`, `tier_1`, `tier_2`, `tier_2_especializado`, `tier_2_regional`, `tier_3`, `entrevistas`, `backlinks`). A escrita é só pelas rotas, como membro: `definir_ciclo`, `corrigir_ciclo`, `excluir_ciclo` e `definir_meta` (valor nulo tira a meta). Corrigir ou excluir ciclo e trocar ou tirar meta pedem motivo; toda mudança, por qualquer caminho, vira uma linha em `clipping.meta_historico`, que só cresce (não aceita update, delete nem truncate comuns, nem do dono do banco). Motivo só de espaço em branco ou das marcas invisíveis mais comuns conta como sem motivo. `clipping.listar_metas(marca)` devolve cada meta com o `ritmo_mensal` (meta ÷ meses do ciclo, igual em todos os meses) e `em_contagem` (ritmo abaixo de 2: a tela mostra contagem, e não percentual); `clipping.listar_historico_de_metas(marca)` devolve as mudanças. As duas trazem, só para membro, o e-mail de trabalho de quem cadastrou e de quem corrigiu (`criado_por_email`, `atualizado_por_email`, `mudado_por_email`), lido da conta na hora: conta apagada (removida ou marcada com `deleted_at`) e linha gravada sem conta saem com o e-mail nulo, e as tabelas guardam só o id. Quem corrigiu é quem gravou a última correção, por qualquer caminho: um gatilho grava a conta da vez, e a correção feita direto no banco, sem conta, sai sem e-mail. O alcançado não se grava: a tela calcula das matérias. Cliente sem ciclo no mês, ou sem meta no indicador, não tem linha, e a tela diz "meta não cadastrada". A chave secreta não lê nem escreve nas 4 tabelas: meta real entra pelo app, como membro, ou por quem é dono do banco, e nunca por este repositório.

```bash
bash banco_central/testes/saas_clipping/run_local.sh 4 5 6 7 8 9   # ensaio 9 (saas_clipping_9), pede o 4 ao 8 na mesma chamada; roda também as corridas: dois ciclos ao mesmo tempo e as travas de definir_meta e de corrigir_ciclo
python -I banco_central/testes/saas_clipping/mutantes_9.py         # usa o motor do mutantes_6.py; MUTANTES_FATIA=a:b ou MUTANTES_SO=nome,nome rodam uma parte
```

**Com a migração aplicada**, o esquema `clipping` entra em "Exposed schemas" nas configurações da API do projeto, e a carga e a checagem rodam pela linha de comando, com `SUPABASE_URL` e `SUPABASE_SECRET_KEY` no ambiente. As duas são simulação por padrão:

```bash
python -m motim_crawler.clipping carregar --marca motim            # simulação: lê o toml e não grava
python -m motim_crawler.clipping carregar --marca motim --gravar   # grava e confere no banco; rodar de novo não muda nada
python -m motim_crawler.clipping checar --marca motim              # simulação: conta os links e os hosts, sem abrir
python -m motim_crawler.clipping checar --marca motim --abrir --contato <URL ou e-mail> --limite 20
```

O `config/geo/links/<marca>.toml` continua sendo a fonte das matérias; o painel ainda o lê de lá. O arquivo da carga precisa se chamar `<marca>.toml`, e a origem gravada é o caminho dele. Matéria excluída no banco que segue no arquivo não volta: a carga avisa pelo id.

As planilhas de resultados de um cliente entram por `carregar-planilha` (MOT-480): a aba de mensuração de cada ano exportada em CSV, com a coluna `link` trazendo o hiperlink da célula de título. A planilha, o CSV e o nome do cliente ficam **fora do repositório** (ele é público); o nome vai só para o banco, por `--nome`, na criação do cliente.

```bash
python -m motim_crawler.clipping carregar-planilha --marca <slug> --planilha 2025=<fora-do-repo>/2025.csv \
  --planilha 2026=<fora-do-repo>/2026.csv --fora <fora-do-repo>/fora.csv            # simulação: conta e lista o que fica de fora
python -m motim_crawler.clipping carregar-planilha --marca <slug> --nome "<nome na tela>" --planilha ... --gravar
```

Ela só insere o que é novo: matéria do cliente já no banco (lançada ou corrigida pelo app, excluída ou de outra carga) não é tocada. Link do Drive ou de encurtador fica de fora e sai numa lista, sem derrubar a carga; o veículo é achado por `lower(nome)`, e um nome novo entra só sem os espaços das pontas (os de dentro ficam, como no banco). A mídia entra como está na planilha, também só sem os espaços das pontas, como o app grava; o esquema do link vai em minúscula, porque o check `materias_url_original` diferencia a caixa. Grava direto nas tabelas com a chave secreta, como prevê a `saas_clipping_2`.

**Ordem: a carga só grava depois da `saas_clipping_3` (MOT-490) aplicada.** A conferência dessa migração conta os veículos e casa os ids que saem; uma carga antes dela cria veículos e pode casar num id que sai, e a migração aborta. Por isso o `--gravar` lê os veículos antes de qualquer escrita e recusa (saída 2, nada gravado) se dois só diferem na caixa, o sinal de que a migração não rodou. O relatório imprime os links do Drive e de encurtador, que são do cliente: rode no terminal local, nunca num log público (Actions).

A checagem só pede endereço público: host que é IP interno (loopback, rede privada, link-local, reservado, multicast) ou `localhost` não é pedido, e nome de host é conferido na conexão, com o endereço que o DNS devolver, sem proxy. Isso vale para cada salto de redirecionamento, o do robots.txt incluído. O robots.txt é lido por origem (esquema, host e porta) e segue até 5 redirecionamentos. Nada que venha do site derruba a rodada, e as checagens já feitas são gravadas mesmo se ela parar no meio. A checagem nos links reais só roda com o OK do Felipe.

## Classificador de recomendação e tom (`geo.chamadas_classificacao`, `geo.classificacoes` e `geo.rotulos`, MOT-436)

O classificador do monitor de GEO (`src/motim_crawler/geo/classificacao.py`, MOT-431) grava no esquema `geo`, pela `saas_geo_5_classificacoes_e_rotulos` (aplicada em 17/12/2026, versão `20261217163405`):

- `geo.chamadas_classificacao`: uma chamada de um classificador a uma resposta, numa versão da regra, com o modelo que a API devolveu, os tokens e o custo. Quando a saída inteira foi recusada, a chamada guarda o erro e não tem classificação. Uma linha por resposta, classificador e versão da regra: gravar de novo não duplica, e mudar a regra escrita permite classificar de novo sem apagar a anterior;
- `geo.classificacoes`: o que a chamada disse de cada nome do pool (recomendação, tom e o trecho que justifica). Só aponta para chamada sem erro: a chave estrangeira é por `(id, valida)`, e `valida` é calculada como `erro is null`. A decisão combinada dos dois modelos não se grava; o Python calcula;
- `geo.rotulos`: o rótulo de uma pessoa para um nome numa resposta (a amostra do MOT-440), um por resposta, nome e rotulador (apelido, sem e-mail).

O acesso segue o de `geo` desde a `saas_geo_3`: RLS ligada e forçada, nenhum grant de tabela, coluna ou sequência a `anon` ou `authenticated`, e nenhuma função de leitura por enquanto (o painel é calculado pelo Python com a chave secreta). Os revokes incluem a `service_role`, antes dos grants. A `service_role` só lê e insere nas chamadas e nas classificações, e nos rótulos lê, insere e corrige `recomendacao`, `tom` e `rotulado_em`; ela não apaga direto em nenhuma das três. Mas ela apaga respostas e rodadas (desde a `saas_geo_2`), e as chamadas e as classificações saem junto com a resposta (`on delete cascade`). O rótulo não: apagar uma resposta (ou uma rodada) que tem rótulo é recusado (`on delete restrict`), porque o rótulo é trabalho de gente que não se refaz. As três tabelas não ligam a auditoria de `banco_central`.

**Ensaio e mutantes**, num Postgres 17 descartável (Docker), da raiz do repositório:

```bash
bash banco_central/testes/saas_geo/run_local.sh            # etapa 4: a saas_geo_5 e o ensaio 5
python -I banco_central/testes/saas_geo/mutantes_5.py
```

O ensaio 5 sobe com o privilégio padrão hostil de `saas_clipping/` e com um segundo, do formato do Supabase, que dá tudo à `service_role` (`5_privilegio_padrao_hostil_service_role.sql`). Antes da migração, `5_foto_antes.sql` tira uma foto do catálogo, e o caso k9 confere que a migração criou exatamente as três tabelas, as sequências, os índices, os grants e as políticas, e nada mais, e que nenhum objeto que já existia mudou naquilo que a foto cobre (a lista está em `5_foto_antes.sql`): colunas (tipo, not null, identidade, default) e restrições de toda tabela; corpo, configuração, dono, volatilidade, strict, leakproof e resultado de função; RLS, dono e opções de tabela; estado de gatilho, regras, publicações, tipos, objetos grandes e extensões; papéis, quem é membro de quem, a configuração de papel e o acl de parâmetros. O que a foto não lê, ela não garante. Os mutantes que mexem no que é do cluster (papel, membro, configuração de papel, parâmetro) são desfeitos antes de cada banco novo.

## Chat do Cockpit (`saas.chat_*` e esquema `saas_chat`, MOT-539 e MOT-543)

A `saas_chat_1_historico_e_registro` (aplicada em 24/12/2026) cria o histórico das conversas, o registro de uso e o limite do chat:

- **Quem lê:** membro (`saas.e_membro()`) lê as conversas de todos, por select com RLS. O anon e a `service_role` não têm nada.
- **Quem escreve:** o membro só chama `saas.chat_abrir_pergunta`, que confere o limite do dia (São Paulo), reserva o custo da pergunta e devolve a chave dela. O papel `chat_registro` só executa `saas_chat.chat_gravar_resposta` e `saas_chat.chat_gravar_falha`; as duas exigem a chave da pergunta, e ele não lê nem escreve tabela. A `chat_uso` guarda só o hash da chave. Ele nasce sem login e sem senha.
- **O limite:** `saas.chat_config` tem o limite por pessoa por dia e a reserva por pergunta. O gasto soma o custo real das perguntas fechadas e a reserva das abertas; a que passaria do limite dá `PT429` (HTTP 429).
- **A exclusão pela LGPD:** `banco_central.apagar_pessoa_lgpd` mascara as mensagens e os títulos que citam a pessoa, mesmo quando o nome é também de outra gente. Voltam em `citacoes_para_revisar.chat_mensagens_a_conferir`, para conferir à mão, a mensagem com só uma palavra do nome, com a resposta dela, e, nas conversas atingidas, o que veio depois e ficou.
- **O nome de um registro juntado** (`saas_chat_2_exclusao_ressalvas`, aplicada em 24/12/2026) pode ser um cargo ou uma empresa gravado no lugar do nome, e mascarar não tem volta. Ele só mascara inteiro, e nem inteiro se for igual ao nome de uma empresa ou a um cargo do banco; em partes, vai para `chat_mensagens_a_conferir`, com o que vem depois na mesma conversa. O nome de hoje mascara inteiro e em partes, seja o que for: se ele é um cargo ou uma empresa, corrija o nome antes de excluir o registro. O errado vira nome antigo, que segue a mesma regra inteiro e, em partes, só mascara com uma palavra que o nome corrigido também tem: "Zulmira | Gerente Comercial" corrigido para "Zulmira Prado" não mascara "o gerente comercial da Record".
- **Ao conferir `chat_mensagens_a_conferir`,** confira também o título da conversa de cada mensagem (é o começo da primeira pergunta): a lista só traz ids de mensagem, e o título de uma conversa que só foi para a revisão fica como estava.

A `saas_chat_4_configuracao_das_funcoes` (aplicada em 26/12/2026) deixa a configuração de quatro funções do chat e da `public.rls_auto_enable` igual à das funções mais novas; nenhum corpo muda. A `rls_auto_enable` existe na produção e não vem de migração deste repositório: nos ensaios, quem a cria é o `testes/s01/0_rls_auto_enable_local.sql`.

**Ensaio e mutantes**, num Postgres 17 descartável (Docker), sobre a cadeia inteira de migrações:

```bash
bash banco_central/testes/saas_chat/run_local.sh
python -I banco_central/testes/saas_chat/mutantes_1.py
```

### As ferramentas do chat (function `cockpit-chat`, MOT-542)

A `saas_chat_3_ferramentas_de_leitura` (aplicada em 24/12/2026) cria três leituras no esquema `cockpit`, só para membro e com o filtro único `cockpit.pessoas_bloqueadas()`:

- **`ler_atividades_por_estrategia(de, ate, estrategia)`:** totais de toques, respostas e reuniões realizadas por estratégia e canal e por dia e canal, em até 31 dias. Reunião pedida ou marcada fica só no funil do Painel, acumulada: o banco não guarda a data da marcação (decisão do Felipe, 24/12/2026). O que não tem data aparece à parte, somado de todo o histórico (sem data e sem pessoa ligada não aparece). Podem dar menos que o Painel, que conta todo mundo, ou mais, porque aqui entram as estratégias encerradas.
- **`ler_fila_do_chat(dia)`:** a mesma fila da `ler_fila_do_dia` e, à parte, os ids das pessoas dela, que a `chat_gravar_resposta` exige.
- **`ler_historico_do_chat(pergunta)`:** as perguntas e respostas anteriores da conversa, só com a pergunta aberta e de quem chama. O par ligado a quem foi bloqueado ou excluído depois não volta.

A `cockpit_11_configuracao_das_funcoes` (aplicada em 26/12/2026) deixa a configuração destas três leituras e de outras dez funções do esquema `cockpit` (Painel, Fila, relacionamentos, taxas e Sinais) igual à das funções mais novas; nenhum corpo muda, e a `ler_sinais` mantém o `TimeZone` de São Paulo. Ela confere as treze antes de mudar: o ensaio que monta a cadeia sem a `cockpit_6`, a `cockpit_8` ou a `saas_chat_3` precisa deixá-la de fora também.

A function `supabase/functions/cockpit-chat` lê com o login de quem pergunta e grava pelo papel `chat_registro`. Ensaios, com Docker e Deno 2 (o CI só roda o `chat_test.ts` e o `hubspot_test.ts` da function):

```bash
python -I banco_central/testes/cockpit_chat/ensaio_3.py mutantes
python -I banco_central/testes/cockpit_chat/mutantes_function.py
python -I banco_central/testes/cockpit_chat/ponta_a_ponta.py
```

### O chat lê o HubSpot (MOT-563)

A `cockpit_10_conferir_contatos_do_hubspot` (aplicada em 26/12/2026, versão `20261226184526`) cria uma função, `cockpit.conferir_contatos_do_hubspot(pergunta, contatos)`, e não muda nada que já existe. A function `cockpit-chat` lê tarefas no HubSpot e, antes de mandar qualquer coisa ao modelo, pergunta a ela, de cada contato (todos numa chamada só, até 1.000, com o id, os e-mails, os endereços de LinkedIn e se o HubSpot o bloqueia; vão também os contatos que o HubSpot bloqueia, porque é esta função que tira os outros cadastros da mesma pessoa, e ela só enxerga os contatos da mesma chamada; e vão de novo os que a mesma pergunta já leu, para "as tarefas de hoje e as de amanhã" valerem como uma leitura só):

- **`pode`:** o contato é uma pessoa do banco e não está bloqueado. Volta a pessoa, com nome, cargo e empresa **do banco**. Nome de pessoa nunca vem do HubSpot.
- **`bloqueada`:** o contato não aparece, nem em contagem, e o motivo não volta. Vale para quem casa com alguém de `cockpit.pessoas_bloqueadas()`, quem tem lápide (as duas versões do hash), quem está no histórico com bloqueio, quem respondeu "não quero" numa inscrição, quem traz um endereço de LinkedIn que não é um perfil, quem a function manda como bloqueado no HubSpot e quem tem em comum com outro contato bloqueado da mesma chamada uma pessoa do banco, um e-mail ou um perfil (o outro cadastro da mesma pessoa). O endereço dobrado do HubSpot (`/in/http://.../in/<perfil>`) vale pelo perfil de dentro.
- **`sem_par`:** o contato não é ninguém do banco, ou casa com mais de uma pessoa. Só conta.

**O que essa conferência não alcança.** O outro cadastro só sai se os dois estiverem entre os contatos lidos na mesma pergunta. Se o cadastro limpo é lido antes do bloqueado ("amanhã e hoje"), o nome já foi ao modelo na primeira leitura; a partir da segunda, não vai mais. E a ligação tem um nível só: quem saiu por causa do bloqueado não tira um terceiro. Nenhuma chave é cortada: se um contato passa do teto da função (50 e-mails, 10 perfis, 500 caracteres em cada um), numa leitura ou somando as da pergunta, o chat não faz a leitura e diz por quê. O mesmo vale para a chave que se perdeu: um dos seis campos de e-mail ou perfil que não veio na resposta do HubSpot, que não é texto, ou que traz algo que não dá para separar em e-mails. A lista que dá para separar (vírgula, espaço, `Nome <e-mail>`) vai separada. O log da function diz o campo e o que há com ele, sem o valor nem o contato: `campo_ausente`, ou `chave_ilegivel` com `nao_e_texto` ou `nao_separa`. Sem um dos seis campos, o chat não lê tarefa nenhuma do HubSpot: antes de publicar, isso se confere com a chave de verdade. O perfil que o banco não lê (`…/in/nome,`, só o nome, o endereço dentro de outro) não para a leitura: o contato sai, e o nome recuperado vai junto, para o outro cadastro da pessoa sair também. O limite: de um valor sem nome de perfil para achar (página de empresa, `/pub/…`, texto solto), só aquele contato sai, e o outro cadastro pode aparecer, se nada mais ligar os dois.

Só para membro, e só com uma pergunta do chat de quem chama, não mascarada e aberta há menos de 3 minutos (o prazo da function mais a folga; o caso `j1` do ensaio confere a conta). A lápide é conferida com um hash por contato, e não um por lápide, como faz a `tem_lapide` (ressalva A2 da `cockpit_4`); o ensaio prova que a resposta é a mesma. A chave do HubSpot fica no segredo `HUBSPOT_TOKEN_LEITURA`, só de leitura; sem ela, as duas ferramentas dizem que não leram e o chat responde com o banco.

O que as duas ferramentas leem do HubSpot: `hubspot_tarefas` traz as tarefas abertas de um dia e as atrasadas dos 30 dias anteriores (o corte da Fila de hoje; as mais antigas não são lidas, e a resposta diz isso). `hubspot_reunioes` traz só contagens do pipeline de pré-vendas, por etapa (reunião agendada, reunião realizada e negócio perdido) e por dia; não lê pessoa nenhuma, então não passa pela função acima.

```bash
python -I banco_central/testes/cockpit_chat/ensaio_10.py mutantes
python -I banco_central/testes/cockpit_chat/mutantes_function.py
```

## Coleta de notícias (esquema `coleta`, MOT-533)

A `saas_coleta_1_estudo_e_gasto` cria a base, o acesso e o ciclo do estudo: pedir, ver a estimativa e aprovar o gasto. Ela não busca nada e não paga nada. A fila e o registro de cada busca vêm na parte 2; o robô, a tela e a varredura por veículo, depois.

- **Quem entra:** quem é membro (`saas.e_membro()`) e tem linha ativa em `coleta.acessos`. O leitor vê; o solicitante pede, planeja, inicia, para qualquer estudo e cancela o que pediu; o aprovador também aprova gasto e cancela qualquer estudo. A lista nasce vazia, e só o dono do banco inclui e tira, por SQL. Nenhum nome vai para o repositório.
- **Tabelas:** ninguém tem privilégio, nem a `service_role`. Tudo passa pelas funções do esquema `coleta`. As peças internas ficam em `coleta_interno`, que não vai para a API. As tabelas de `coleta` não ligam a auditoria de `banco_central` (`ligar_auditoria`), para a migração não tocar aquele esquema: quem fez o quê fica em `coleta.eventos`, que só cresce, e as mudanças do dono em `config`, `acessos`, `operacoes` e `gastos_fixos` não deixam histórico.
- **O dinheiro:** a aprovação vale para um estudo, uma estimativa e um teto. Aprovar e iniciar conferem o limite do mês de `coleta.config` (mês de calendário em São Paulo): o gasto do mês, mais o que os outros estudos aprovados ainda podem gastar, mais este teto. Iniciar olha também o preço: se subiu depois da estimativa, recusa com `preco_mudou`, e a saída é planejar de novo (o estudo aprovado, parar antes) e aprovar. A recusa fica em `coleta.eventos`.
- **A fila e o livro de gasto** (`saas_coleta_2_fila_e_gasto`): o robô entra com o papel `coleta_robo`, que nasce sem login e só executa seis funções de `coleta_interno`. Ele pega uma tarefa com prazo, reserva o gasto de cada busca em `coleta.chamadas` antes de fazê-la, registra o envio e fecha com o custo real e as matérias, dizendo sempre se há mais páginas (`p_itens` e `p_tem_mais` são obrigatórios com `ok`). O mês e a aprovação são conferidos a cada busca, e a reserva conta até a busca fechar, mesmo com o estudo parado ou cancelado. Se o robô some, o custo fica presumido pela reserva, e a página pode ser pedida de novo, até 3 perdas; a que já foi lida por uma resposta atrasada não é (`pagina_ja_lida`). Se o custo real passa da reserva, o estudo para e só segue com estimativa e OK novos.
- **O que a conta logada lê a mais:** `fechamento` (cada tarefa e cada busca contada uma vez), `resultado` (matérias por marca, com o que faltou ler), `listar_achados`, `listar_tarefas` e, em `listar_eventos`, o nome do robô. Falha, vazio, suspeita e recusa são estados diferentes.
- **Nome de pessoa:** o termo de porta-voz e as matérias citam pessoas, e a exclusão por LGPD (`banco_central.apagar_pessoa_lgpd`) ainda não olha o esquema `coleta`.
- **Para usar:** preencher `coleta.acessos`, `coleta.operacoes` (os preços) e `coleta.config.fornecedor_de_busca`, e pôr o esquema `coleta` nos "Exposed schemas" da API. Nenhum desses passos está na migração.

**Ensaio e mutantes**, num Postgres 17 descartável (Docker), sobre a cadeia inteira de migrações:

```bash
python -I banco_central/testes/coleta/ensaio.py mutantes
python -I banco_central/testes/coleta/ensaio_2.py mutantes 1/3   # a parte 2; repita com 2/3 e 3/3
```

## Porta-vozes: perfil das contas (`eventos.contas`, MOT-587)

A `saas_eventos_3_perfil_das_contas` (aplicada em 27/12/2026, versão `20261227125904`; não depende da `saas_eventos_2`) guarda o perfil de cada cliente de `clipping.clientes` para o módulo Porta-vozes: setores da conta e de quem compra dela, cidades, concorrentes, escopo, renovação e quem atende. Ela não traz nenhuma conta e não muda nada do clipping. Os setores são os 16 segmentos da base de eventos, e não o `setor_id` da régua de tier.

- **Rascunho e conferido:** o perfil entra "não conferido". Quem confirma ou corrige passa a responder por ele, com nome e data, e daí em diante a carga não muda mais nada nele, nem o que está vazio: só diz em que campos o arquivo traz outro valor. "Quem atende" anda à parte: trocar o nome não confere o perfil, e a carga só para de mexer nele depois que uma pessoa o troca.
- **Nulo é "não encontrado".** Só `setores_de_quem_compra` aceita a lista vazia, que é "nenhum". Vazio no arquivo nunca apaga, nem a lista só com item vazio. Sem setor, o perfil não pode ser conferido (23514).
- **Duas pessoas ao mesmo tempo:** `conferir_conta` e `corrigir_conta` pedem a versão lida na `listar_contas`. Se o perfil mudou depois dela, dão `PT409` e não gravam nada, e a `listar_mudancas_da_conta`, com a mesma versão, diz o que mudou.
- **Porta-vozes da conta:** continuam em `clipping.porta_vozes`. A `eventos.corrigir_porta_voz` é a do clipping com a história do que mudou.
- **Acesso:** todo membro lê, confere e corrige qualquer conta. Ninguém tem privilégio de tabela; a `service_role` só executa a carga.

**A carga** lê dois arquivos de fora do repositório, que é público: o JSON das contas e o CSV de quem atende (o formato está em `python -m motim_crawler.contas` e no topo do módulo).

```bash
python -m motim_crawler.contas carregar --contas <fora-do-repo>/contas.json --atendimento <fora-do-repo>/atendimento.csv    # só lê os arquivos
python -m motim_crawler.contas carregar --contas ... --atendimento ... --no-banco    # simula no banco, conta por conta
python -m motim_crawler.contas carregar --contas ... --atendimento ... --gravar      # simula, grava e confere
```

- **Tudo ou nada:** uma conta recusada, e nenhuma é gravada. A conta que falta em `clipping.clientes` é criada, e por isso passa a aparecer também na lista de clientes do clipping. A que já existe só ganha o perfil. Marca com outro nome, ou nome com outra marca, é recusado. O nome só casa sem olhar caixa e espaço: "Conta X" e "Conta X S.A." são dois clientes, e por isso o relatório marca cada cliente novo, para conferir na simulação.
- **Conta com saída não entra**, e o relatório diz o motivo. A que já estava no SaaS, com a mesma marca ou o mesmo nome, continua lá, com aviso.
- **Repetir a carga não muda nada**, nem em `eventos.contas_cargas`: a mesma saída só entra de novo se o motivo mudar.
- **Arquivo ambíguo para a carga antes do banco**, com código 2: chave ou coluna repetida, marca ou nome repetido, e a linha do atendimento que serviria a duas contas (a marca de uma igual ao nome da outra).
- **Tempo:** a API corta em 8 s o comando sem limite próprio, e a rota tem o dela, de 45 s. O banco desfaz a tentativa que passa disso, com `57014`, e o programa tenta 3 vezes. Se todas falharem, ele sai com código 3, porque não separa esse caso da resposta que se perdeu: confira com `--no-banco`, e divida o arquivo das contas se preciso.
- **O relatório traz nome de conta:** o programa não roda no GitHub Actions. Código 1 é falha sem nada gravado, e a conta que o banco recusou na hora de gravar sai no relatório; código 3, falha que pode ter gravado: confira com `--no-banco`.
- **Pedido de exclusão de dado pessoal:** a receita está no cabeçalho da migração, e o ensaio a segue. Uma pessoa confere cada linha achada antes da troca, porque a busca traz também o homônimo. Ela procura também o nome que um porta-voz já teve, que a receita da `saas_clipping_5` não acha.
- **Para gravar:** a migração aplicada, o esquema `eventos` nos "Exposed schemas" e `SUPABASE_URL` e `SUPABASE_SECRET_KEY` no ambiente.

```bash
python -I banco_central/testes/eventos/ensaio_3.py mutantes
```

## Porta-vozes: eventos corporativos (esquema `eventos`, P-MOT-28)

A `saas_eventos_1_base_porta_e_historico` (aplicada em 26/12/2026, versão `20261226135013`) cria a base de eventos no Brasil do módulo Porta-vozes: o evento, por onde se entra nele, até quando, e a história de cada mudança. Ela não traz nenhum evento: a carga e a releitura semanal vêm em partes próprias. Não tem relação com `coleta.eventos`, que é o histórico da coleta de notícias.

- **Quem entra:** todo membro (`saas.e_membro()`) lê, inclui, corrige, exclui e escolhe os acompanhados. Quem não é membro recebe 42501, e não uma lista vazia.
- **Tabelas:** ninguém tem privilégio, nem a `service_role`. Tudo passa pelas 7 rotas: `listar_eventos`, `listar_mudancas`, `incluir_evento`, `corrigir_evento`, `acompanhar_evento`, `excluir_evento` e `restaurar_evento`.
- **Nulo é "não encontrado":** evento sem dia certo, sem porta ou sem prazo é aceito. `previsto` guarda o mês ou o ano enquanto o dia não sai. Porta nula com `porta_conferida_em` quer dizer que alguém procurou nesse dia e não achou.
- **Corrigir manda só o que mudou:** chave ausente em `p_dados` não muda nada, e chave com `null` limpa. Duas pessoas corrigem campos diferentes do mesmo evento sem uma apagar o que a outra escreveu. O que depende do campo limpo sai junto: sem porta não há situação, link nem prazo, e sem início não há fim. O dia publicado aposenta a previsão; o contrário é recusado (23514), e evento adiado sem data nova vai com `inicio` nulo e `previsto` na mesma chamada.
- **Repetido (23505):** mesmo nome, data e cidade, ou sem cidade em um dos dois. Vale ao incluir, ao corrigir um desses campos e ao restaurar, com o id do outro no detalhe. Quem escreve direto na tabela só tem o índice, que compara a igualdade exata.
- **Acompanhados:** até 30 ao mesmo tempo. A lista revela a estratégia dos clientes: fica só no banco, nunca no repositório nem no log do GitHub Actions.
- **História:** `eventos.mudancas` é gravada por gatilho, com o valor de antes e o de depois. Sem nome de quem mudou, a mudança veio de carga, de robô ou de SQL do dono.
- **Para usar:** pôr o esquema `eventos` nos "Exposed schemas" da API. A migração não faz isso.

**Ensaio e mutantes**, num Postgres 17 descartável (Docker), sobre a cadeia inteira de migrações. O ensaio de outro módulo que monta a cadeia sem as `saas_clipping_*` tem de deixar as `saas_eventos_*` de fora também: elas usam a `clipping.nome_limpo`.

```bash
python -I banco_central/testes/eventos/ensaio.py mutantes
```

### A carga da base (`eventos.carregar_eventos` e `python -m motim_crawler.eventos`)

A `saas_eventos_2_carga` (em `a_aplicar/`) cria a rota da carga, só para a `service_role`; a `eventos.cargas`, que diz de que linha do arquivo veio cada evento; e a `eventos.marcas`, que diz que valores são da carga. A `service_role` não ganha mais nada: não lê os eventos nem as tabelas. Os dois arquivos da base ficam **fora do repositório** (ele é público).

```bash
python -m motim_crawler.eventos carregar --base <fora-do-repo>/eventos_brasil.csv --sem-data <fora-do-repo>/semdata.txt               # simulação, sem conexão
python -m motim_crawler.eventos carregar --base ... --sem-data ... --no-banco    # simula no banco: o que é novo, o que mudaria, o que fica
python -m motim_crawler.eventos carregar --base ... --sem-data ... --gravar      # grava e confere
```

- **Tudo ou nada:** a carga é uma chamada só. Uma linha recusada pelo banco, e nada fica gravado; a saída diz o arquivo, a linha e a regra.
- **Não duplica:** a chave é o nome, o link e o ano, como estão no arquivo, e não muda quando alguém corrige o evento. Quando a chave muda, a linha continua o mesmo evento em dois casos: só o link mudou, ou a data ficou mais exata (o evento sem data ganhou uma, ou o mês virou dia), no mesmo ano. O que não veio por carga é o mesmo evento se tiver o mesmo nome, data e cidade, e nele a carga só preenche o que está vazio.
- **O que entra como novo sem ser:** o evento que mudou de nome na origem, ou de link e, junto, de dia ou de grafia da cidade. A linha que perde a data também: ela passa a ser a edição que falta. O antigo fica no banco. A saída diz a linha de cada novo e os ids dos eventos que saíram do arquivo: é por aí que se acha o duplicado.
- **Dos dois duplicados, exclua o que saiu do arquivo**, depois de refazer no outro o que alguém tinha corrigido. Só o evento sem data não se exclui: quando a linha voltar a ficar sem data, é ele que recebe a edição seguinte. Se o excluído for o outro, a linha do arquivo fica excluída com ele, e o que sobrou não recebe mais nada da carga. `eventos.restaurar_evento` desfaz.
- **Duas linhas do mesmo evento:** muda o evento a que está ligada a ele há mais tempo; a outra só preenche o que está vazio. Se a primeira sai do arquivo, a outra passa a mudar o evento. Se as duas passam a dizer outra data ou outra cidade, viram dois eventos. A que sai do arquivo e volta conta da volta: não tira o evento da que ficou.
- **Sair do arquivo não tira do banco.** A carga nunca exclui: só avisa.
- **Não apaga correção:** a carga só muda o campo que ainda está como ela deixou e em que nenhuma pessoa mexeu, pela história. Data, lugar, segmento e porta são grupos. Se o arquivo traz outro dia, outra cidade, outro segmento ou outra porta, o grupo muda inteiro; se alguém corrigiu um campo dele, não muda nada. Se o dia, a cidade, o segmento ou a porta é o mesmo, cada campo vai por si: corrigida só a UF, o local novo do arquivo entra. A saída diz os campos em que ficou o valor do banco.
- **Vazio no arquivo não apaga**, com uma exceção: se o dia, a cidade, o segmento ou a porta mudou, o resto do grupo que a linha não traz é do valor antigo, e sai (dia novo sem fim, cidade nova sem local). A linha que perdeu o dia, a cidade, o segmento ou a porta não mexe no grupo.
- **Excluído não volta**, e a mudança que deixaria um evento repetido de outro, pela mesma regra da correção, não entra. Nos dois casos a saída dá o id. Dois eventos de mesmo nome que trocam de data entre si ficam como estão, e a troca é à mão.
- **A linha passa para outro evento** em uso, com o nome, a data e a cidade dela, em três casos: o evento dela foi excluído; ela mudou de link e o deixaria repetido; ou ela ficou mais exata que ele (ganhou a data, ou o mês virou dia), mesmo que uma pessoa tenha posto outro nome, outra data ou outra cidade nele. O que ficou sem linha sai na lista dos que estão fora do arquivo, a não ser que esteja excluído. A linha de outra data não continua nele, que seria outra edição; só a dele mesmo, se tinha faltado numa carga, e a que é igual a ele em nome, data e cidade. Se o igual a ela está para mudar de data e não pode, a linha espera, com o aviso de repetido. De um dia para outro, a linha fica onde está: se já existe um evento igual a ela, sai o mesmo aviso, e exclui-se um dos dois, depois de refazer no outro o que alguém corrigiu.
- **Cidade corrigida por uma pessoa, quando a linha ganha o dia:** se na mesma carga chega uma linha nova desse dia, da cidade corrigida ou sem cidade, é o mesmo evento. Se ela é da cidade que está no arquivo, são dois: a linha antiga passa para o da cidade dela, e o corrigido sai na lista dos que estão fora do arquivo, sem mudança. Se a pessoa só tirou a cidade, é o mesmo evento.
- **A ordem das linhas no arquivo não muda o resultado.**
- **Edição seguinte de um evento sem data:** a linha sem data não diz o ano. Se uma pessoa pôs o dia no evento, no ano seguinte a linha continua ligada a ele, e a edição que falta tem de ser incluída à mão.
- **Pedido de uma pessoa para apagar um texto:** além do roteiro da `saas_eventos_1`, sempre tire o texto na fonte (ou do arquivo, a cada vez que a base for refeita), veja se o log do banco o guardou (se guardou, ele fica lá até o fim da retenção do plano) e marque o campo, para nenhuma carga escrever nele. O comando está no cabeçalho da migração. A marca é do evento: se a linha passar a outro, o texto que ainda estiver no arquivo volta. E ela prende o grupo: com o `local` marcado, a carga não troca mais a cidade; com a `data_origem`, não troca mais o dia.
- **A saída** traz contagens, ids, números de linha e nomes de campo, nunca o nome de um evento. Código 1 é falha sem nada gravado. Código 3 é falha depois de gravar, ou em que alguma tentativa ficou sem resposta que diga se gravou: confira com `--no-banco`. Se uma tentativa ficou sem resposta e a seguinte deu certo, a saída avisa: os números são os da segunda, e a lista dos novos é a do `--no-banco` de antes.
- **Tempo:** num Postgres local, a base inteira levou de 3 a 13 s por chamada, quase tudo CPU; numa máquina muito ocupada, leva mais. A API corta em 8 s o comando sem limite próprio, e a rota tem o dela, de 45 s. Se passar disso, a saída diz `57014` e nada fica gravado. Enquanto a carga roda, quem lê não espera. Quem corrige um evento espera, e depois de 8 s recebe erro e precisa repetir. Outra carga também espera: tenta 3 vezes e, se a primeira ainda não acabou, sai com `55P03`. Na gravação, é código 1, e nada foi gravado; na conferência que vem depois, é código 3, e a carga está gravada.
- **Antes da primeira carga em produção,** quem aplica vê se o banco registra comandos com os parâmetros: a carga poria o arquivo inteiro no log. São três registros, e cada papel pode ter o seu valor: o `log_min_duration_statement` e o `auto_explain`, que guardam o comando lento, e o `log_statement`, que em `all` guarda todos. O registro não guarda o arquivo se o tempo for `-1`, se o `log_statement` não for `all`, ou se o tamanho do parâmetro for `0`; sem nenhuma linha do `auto_explain`, ele não está carregado e não registra. A documentação da Supabase dá o `auto_explain` ligado em 10 s, e a base leva de 3 a 13 s. Se o log vai guardar, decida antes de carregar: desligar o registro para o papel da API, ou aceitar e contar com o log no pedido de uma pessoa.

```sql
select name, setting from pg_settings where name ~ '^(log_statement|log_min_duration_statement|log_parameter_max_length|auto_explain[.]log_(min_duration|parameter_max_length))$';
select r.rolname, s.setconfig from pg_db_role_setting s left join pg_roles r on r.oid = s.setrole;   -- o que um papel tem de diferente
```

- **Para gravar:** a migração aplicada, o esquema `eventos` nos "Exposed schemas" e `SUPABASE_URL` e `SUPABASE_SECRET_KEY` no ambiente.

```bash
python -I banco_central/testes/eventos/ensaio_2.py mutantes
```

## Rotinas (`rotinas/`)

Roteiros que as tarefas agendadas do Claude seguem para ler e gravar no banco central. Cada um diz as entradas, as guardas, os passos e o que a rotina nunca faz. Endereço de planilha, chave e senha ficam no texto da tarefa agendada ou no cofre, nunca aqui.

- `fila_s10.md` (saiu do repositório; está no vault-motim, ver `rotinas/LEIA-ME.md`): a Fila S10, em dias úteis às 7h10, monta a planilha restrita de qualificação das operações do S10 e grava as decisões do growth (MOT-375).

## Como desfazer

**Restaurar uma mudança.** Ache a linha em `banco_central.auditoria` e passe o `id` dela com o motivo. A função desfaz a inclusão, a alteração ou a exclusão registrada:

```sql
select banco_central.restaurar(<id da auditoria>, 'motivo');
```

**Destravar uma cadência ou estratégia fechada.** O motivo é obrigatório e fica na auditoria:

```sql
select banco_central.destravar('cadencias', <id>, 'motivo');
```

O primeiro argumento aceita `'cadencias'` ou `'estrategias'`.
