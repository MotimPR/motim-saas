# Migrações a aplicar

Migrações escritas e ensaiadas, ainda não aplicadas no banco. Quem aplica é a sessão do repositório, pelo conector do Supabase, depois do OK do growth. Depois de aplicada, cada uma vai para `banco_central/migracoes/<versão>_<nome>.sql`, com a versão que o Supabase devolver, e sai daqui.

| Ordem | Arquivo | Nome no Supabase | O que faz |
|---|---|---|---|
| 10 | `10_resumo_reunioes_e_convites.sql` | `repositorio_10_resumo_reunioes_e_convites` | Refaz `v_resumo_estrategia`: convite do LinkedIn enviado conta como contato trabalhado; reunião pedida e marcada passam a vir da coluna "Gerou reunião?" da Central (e da tabela `reunioes`); realizada só da tabela `reunioes`. Duas colunas novas no fim: `reunioes_pedidas` e `convites_enviados` |
| 11 | `11_relacionamentos.sql` | `repositorio_11_relacionamentos` | Cria `relacionamentos` e `relacionamento_interacoes` (quem deu abertura e o histórico das conversas), as visões `v_relacionamentos`, `v_relacionamento_interacoes` e `v_fila_hoje`, e o gatilho de versão para duas telas não gravarem uma por cima da outra |

## Por que

O front do Cockpit de pré-vendas segue as telas que o BDR montou (fila de hoje, relacionamentos, painel e atividades), com o banco central como fonte. Decisões do growth de 25/11/2026: convite enviado conta como contato trabalhado; a meta de 12 reuniões por mês conta reunião realizada, que virá da etapa "Reunião Realizada com Vendas" do HubSpot.

## Ensaio (25/11/2026, no banco de produção, desfeito pelo raise do fim)

**10.** Números depois da troca, iguais aos do painel do BDR por estratégia [medido]:

| Estratégia | Trabalhados | Pediram | Marcadas | Realizadas | Convites |
|---|---|---|---|---|---|
| APAS Alimentos | 63 | 3 | 2 | 0 | 61 |
| APAS Tech | 31 | 1 | 0 | 0 | 0 |
| Superminas | 84 | 0 | 0 | 0 | 28 |
| RH Recrutamento e Seleção | 18 (era 0) | 0 | 0 | 0 | 18 |
| Novas lideranças de marketing | 10 | 0 | 0 | 0 | 10 |
| USP | 11 | 3 | 3 | 0 | 6 |
| NotCo Copies 1 | 19 | 4 | 2 | 0 | 18 |
| NotCo Copies 2 | 13 | 2 | 1 | 0 | 13 |
| Dados e IA | 21 | 2 | 1 | 0 | 19 |
| Consultorias TI | 1 | 0 | 0 | 0 | 0 |
| Total | 271 | 15 | 9 | 0 | 173 |

Respostas, toques e e-mails não mudam. A única mudança nos trabalhados é a RH (18 convites sem mensagem), pela regra nova. Realizadas ficam em 0 até a carga da etapa do HubSpot.

**11.** Os testes estão em `banco_central/testes/repositorio/11_relacionamentos.sql`, com o resultado esperado no cabeçalho. Todos passaram: versão sobe a cada gravação e a segunda gravação com a versão antiga não muda nada; a faixa da fila sai certa para mês futuro, dia passado e sem data; resumo vazio, duplicado ativo e mês fora do dia 1 são recusados; exclusão vira marcação e libera um registro novo; a auditoria grava o autor; RLS ligada e sem acesso para `anon` e `authenticated`.

Nenhuma das duas mexe em tabela que já tem dado.
