# Cópia diária da Central de Controle

> Última atualização: 25/11/2026, a função lê o corpo inteiro antes de ir ao banco (versão 3): com o corpo ainda por ler, o pedido ficava pendurado até o 504.
> Última atualização: 25/11/2026, o Apps Script manda só a aba Estratégias e as abas de cadência (a planilha inteira estourava a função com 504).
> Última atualização: 25/11/2026, verify_jwt desligado e o Apps Script sem a chave anon.
> Última atualização: 25/11/2026, primeira versão no repositório.

Fluxo: o Apps Script da planilha (`apps_script.gs`) lê as abas e manda tudo para a Edge Function `copia-central` (`supabase/functions/copia-central/index.ts`). A função monta o payload com `parser.ts` e chama `banco_central.carga_central_diaria(payload, observacao)` numa transação (migração `20261124235415_repositorio_6_copia_diaria.sql`). A rotina diária das cadências lê `banco_central.v_copia_diaria_ultima` e avisa quando a cópia falha ou fica 7 dias sem rodar.

## Arquivos

- `supabase/functions/copia-central/parser.ts`: `montarPayload(grids, hoje?)`, função pura (Deno e Node, sem dependências).
- `supabase/functions/copia-central/index.ts`: a Edge Function. Aceita só POST, com o cabeçalho `x-rotina-token` conferido pelo sha256 em `banco_central.chaves_rotina` (nome `copia_central` ou começando com `teste_copia`, ativa). Corpo de até 20 MB. O `verify_jwt` fica desligado (`supabase/config.toml`, decisão de 25/11/2026): a chave anon é pública e não protegia nada, e o Apps Script não precisa dela. Quem chama sem o código recebe 401 da própria função. Respostas: 200 `{ok, chave, resumo}`; 401 código da rotina; 405 método; 413 tamanho; 400 `{erro}` para o resto.
- `apps_script.gs`: `gerarCodigo`, `copiarCentral` e `instalarGatilho`. A `copiarCentral` manda só a aba Estratégias e as abas de cadência, pela mesma regra do `parser.ts`: as bases da planilha (Base Direito USP, Contatos e outras, com dado pessoal) não saem dela, e o corpo fica perto de 1 MB. O passo a passo está no topo do arquivo. O código da rotina fica só nas propriedades do script. O banco guarda apenas o sha256, e nada disso passa pelo repositório nem pelo chat.
- `casos_ts.ts` e `roda_ts.ts`: testes do parser. Rodam sobre um `grids.json` lido da planilha, que tem dado pessoal e não entra no repositório.

## Publicar a função

Sempre a partir da `main`, com os dois arquivos de `supabase/functions/copia-central/` e `verify_jwt` desligado. Na nuvem, a versão 1 foi publicada pelo conector do Supabase em 24/11/2026, a versão 2 (sem `verify_jwt`) e a versão 3 (corpo lido antes do banco, log por etapa e prazo de conexão) em 25/11/2026.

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
