# Cópia diária da Central de Controle

> Última atualização: 04/12/2026, abas [Fila] casadas pelo nome do cabeçalho: prefixo "[Fila] " ou "Fila | ", abas não cadastradas viram aviso, a função devolve `{ cabecalhos, linhas }` e o Apps Script grava cada coluna (rotina) pelo nome (migração repositorio_12, `filas.ts`, `filas_teste.mjs`).
> Última atualização: 25/11/2026, abas [Fila] (versão 4 da função, Apps Script com conferirFilas, inicializarFilas e ligarFilas; migrações repositorio_8 e repositorio_9).
> Última atualização: 25/11/2026, a função lê o corpo inteiro antes de ir ao banco (versão 3): com o corpo ainda por ler, o pedido ficava pendurado até o 504.
> Última atualização: 25/11/2026, o Apps Script manda só a aba Estratégias e as abas de cadência (a planilha inteira estourava a função com 504).
> Última atualização: 25/11/2026, verify_jwt desligado e o Apps Script sem a chave anon.
> Última atualização: 25/11/2026, primeira versão no repositório.

Fluxo: o Apps Script da planilha (`apps_script.gs`) lê as abas e manda tudo para a Edge Function `copia-central` (`supabase/functions/copia-central/index.ts`). A função monta o payload com `parser.ts` e chama `banco_central.carga_central_diaria(payload, observacao)` numa transação (migração `20261124235415_repositorio_6_copia_diaria.sql`). A rotina diária das cadências lê `banco_central.v_copia_diaria_ultima` e avisa quando a cópia falha ou fica 7 dias sem rodar.

## Arquivos

- `supabase/functions/copia-central/parser.ts`: `montarPayload(grids, hoje?)`, função pura (Deno e Node, sem dependências).
- `supabase/functions/copia-central/index.ts`: a Edge Function. Aceita só POST, com o cabeçalho `x-rotina-token` conferido pelo sha256 em `banco_central.chaves_rotina` (nome `copia_central` ou começando com `teste_copia`, ativa). Corpo de até 20 MB. O `verify_jwt` fica desligado (`supabase/config.toml`, decisão de 25/11/2026): a chave anon é pública e não protegia nada, e o Apps Script não precisa dela. Quem chama sem o código recebe 401 da própria função. Respostas: 200 `{ok, chave, resumo}`; 401 código da rotina; 405 método; 413 tamanho; 400 `{erro}` para o resto.
- `apps_script.gs`: `gerarCodigo`, `copiarCentral` e `instalarGatilho`. A `copiarCentral` manda só a aba Estratégias e as abas de cadência, pela mesma regra do `parser.ts`: as bases da planilha (Base Direito USP, Contatos e outras, com dado pessoal) não saem dela, e o corpo fica perto de 1 MB. O passo a passo está no topo do arquivo. O código da rotina fica só nas propriedades do script. O banco guarda apenas o sha256, e nada disso passa pelo repositório nem pelo chat.
- `supabase/functions/copia-central/filas.ts`: regras puras das abas [Fila] (prefixos, abas cadastradas, saída com cabeçalhos).
- `filas_teste.mjs`: testes do casamento pelo nome (função `mesclarFila_` do Apps Script e `filas.ts`), sem rede e sem planilha: `node --experimental-strip-types banco_central/copia_diaria/filas_teste.mjs`.
- `casos_ts.ts` e `roda_ts.ts`: testes do parser. Rodam sobre um `grids.json` lido da planilha, que tem dado pessoal e não entra no repositório.

## Abas [Fila]

Decisões do growth em 24/11/2026. Uma aba [Fila] mistura colunas do time e colunas das rotinas:

- o nome da aba começa com `[Fila] `; uma aba `[Base] ` é só leitura do banco e nunca volta para ele;
- na linha 2, o cabeçalho das colunas das rotinas termina com `(rotina)`; as colunas sem a marca são do time, e a coluna `ID no banco central` liga a linha à pessoa;
- a cópia manda de volta só o id e as colunas do time, e o banco grava só a célula que mudou (`fila_grava_time`); a auditoria guarda o valor anterior;
- depois da cópia, o banco devolve as linhas da visão cadastrada em `abas_fila` (`fila_linhas`), e o Apps Script regrava só as colunas `(rotina)`, como texto. Pessoa nova entra no fim; pessoa que saiu fica, com "saiu da base em DD/MM/AAAA" no motivo;
- a primeira é a `[Fila] Direito USP` (79 colunas, visão `v_fila_direito_usp_aba`): colunas do time de B a E (seleção, relação, comentário e onda do CEO) e CA (observação do time). Ela é o único lugar onde o CEO marca; a planilha própria dele deixou de ser lida.

### Casamento pelo nome (desde 04/12/2026)

O time acrescentou colunas na aba da Direito USP e trocou o nome dela para `Fila | Direito USP`, no padrão das abas novas. Do jeito antigo, por posição, a cópia não reconhecia mais a aba, e religar marcaria todo mundo como "saiu da base". A partir da migração `repositorio_12`:

- o nome da aba começa com `[Fila] ` ou com `Fila | `;
- `abas_fila.cabecalhos` guarda os cabeçalhos da visão, na ordem dela; a função devolve `{ cabecalhos, linhas }` por aba e avisos (`aba_fila_nao_cadastrada`, `aba_fila_sem_cabecalhos`, `aba_fila_tamanho_diferente`), sem derrubar a cópia;
- o Apps Script grava cada coluna (rotina) pelo nome. O time pode acrescentar, tirar ou mudar colunas de lugar; coluna (rotina) que o banco não manda fica como está;
- travas (todas param a aba sem gravar nada):
  - banco sem a coluna de ID; aba com linhas mas nenhuma com ID; nenhuma linha da aba casando pelo ID;
  - mudança em massa numa rodada comum: mais que max(5, 5% das linhas da aba) entre pessoas novas ou marcadas como fora da base. Para liberar uma rodada só, depois de conferir, crie a propriedade do script `FILAS_PERMITIR_MASSA` = `sim`; a cópia apaga a propriedade depois de usar;
  - resposta no formato antigo (linhas sem cabeçalhos);
- o ID é comparado só pelos dígitos ("1.000" na planilha casa com 1000 no banco);
- só os campos do time que a visão conhece seguem para o banco (seleção, relação, comentário, onda e observação do time); colunas novas do time, mesmo com nome parecido, não sobrescrevem esses campos;
- cabeçalho do time repetido tira a aba da cópia até ser corrigido;
- pessoa nova recebe só as colunas que o banco manda; as colunas do time que o banco não conhece ficam intocadas;
- **mudar a visão de uma aba (ordem, nome ou número de colunas) exige atualizar `abas_fila.cabecalhos` na mesma migração.** A função só confere o número de colunas;
- aba sem a coluna "ID no banco central" (como `Fila | Sinais CMO`) fica fora da cópia, com registro no log.

Para publicar, nesta ordem: (0) rodar `desligarFilas` no Apps Script atual, para nenhuma rodada automática pegar a meia publicação; (1) aplicar a migração `a_aplicar/repositorio_12_abas_fila_por_nome.sql`; (2) publicar a função `copia-central` com `filas.ts`; (3) colar o `apps_script.gs` novo na planilha; (4) rodar `conferirFilas` e conferir as contagens; (5) só então `ligarFilas`. Nunca rodar `inicializarFilas` na aba da Direito USP: ela regravaria as colunas do time com o que está no banco.

Para ligar: `conferirFilas` (quantas células do time diferem do banco, sem gravar), `inicializarFilas` se o banco deve valer, e `ligarFilas`. Antes do `ligarFilas`, a `copiarCentral` não toca nas abas [Fila].

## Publicar a função

Sempre a partir da `main`, com os três arquivos de `supabase/functions/copia-central/` (`index.ts`, `parser.ts` e `filas.ts`; sem o `filas.ts` o import quebra) e `verify_jwt` desligado (o padrão do conector é ligado: passe `verify_jwt: false`). Na nuvem, a versão 1 foi publicada pelo conector do Supabase em 24/11/2026, a versão 2 (sem `verify_jwt`) a versão 3 (corpo lido antes do banco, log por etapa e prazo de conexão) e a versão 4 (modos copiar, conferir_filas e linhas, para as abas [Fila]) em 25/11/2026. A versão 5 (abas `[Fila] ` ou `Fila | `, casadas pelo nome do cabeçalho, PR 43) foi publicada em 10/12/2026, logo depois da migração `repositorio_12`.

## Formato do payload

```
{
  estrategias: [{ codigo, nome, situacao, aba_central, lista, inicio, usa_hs, link_hs, ref }],
  abas: [{
    estrategia, cadencia_padrao,
    copies: [{ cadencia, toque_n, variacao, nome_toque, canal, texto, aprovacao, ref }],
    inscricoes: [{
      cadencia, nome, empresa, cargo, linkedin_url, slug, andamento, gerou_reuniao,
      conexao_em, conexao_linkedin, ref,
      toques: [{ toque_n, nome, canal, texto, aprovacao, envio, enviado_em, ref,
                 resposta: { texto, data, analise, interesse } | null }]
    }]
  }],
  abas_lidas: [nome da aba],
  fotos: [{ aba, linhas, conteudo }],   // matriz original de cada aba lida, inclusive Estratégias
  lida_em?: texto                        // só quando o Apps Script manda
}
```

- Datas em `aaaa-mm-dd` (vêm de `dd/mm/aaaa` ou do número de série do Sheets com 5 dígitos).
- `situacao`: `em_andamento`, `em_pausa`, `planejada`, `encerrada`. Situação desconhecida na aba Estratégias faz a carga terminar com erro.
- `aprovacao` da copy: `aprovado`, `aguardando`, `em_elaboracao`, `ajustar`, `cortar`, `suspenso` ou `pendente`. No toque, `aprovacao` é o texto da célula.
- `envio`: `enviado`, `nao_enviado`, `suspenso` ou `planejado`. `interesse`: `indicou`, `nao`, `interessado` ou nulo.
- `ref`: `Aba!Coluna` na inscrição, `Aba!ColunaLinha` no toque e na copy.
- `slug`: o trecho depois de `linkedin.com/in/`, sem decodificar.
- Aba de cadência: a linha 2 começa com `Contato` e alguma linha começa com `Toque`. Aba fora do mapa vira estratégia com código igual ao slug do nome e cadência igual ao nome, e entra em `estrategias` como planejada. `Fora da cadência` soma as inscrições em `apas_alimentos`, com cadência própria. Ficam de fora: `Copies por pessoa`, `USP novembro - cadencia` e as que começam com `SEQ`.

## Testes

```
npx -y tsx banco_central/copia_diaria/casos_ts.ts <grids.json>
```

Na construção, o parser foi comparado com o leitor em Python das cargas 3 e 4 e deu paridade completa. A cópia de teste (carga 5) rodou duas vezes sem duplicar nada.
