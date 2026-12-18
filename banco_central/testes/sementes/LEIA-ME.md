# Sementes do ensaio da cadeia de migrações

Os ensaios do S01 e do S10 (`s01/roda.sh` e `s10/roda.sh`) aplicam a cadeia inteira de `banco_central/migracoes/` num
Postgres vazio. Algumas migrações são de dado: antes de mudar, uma trava confere que o dado real que ela espera está no
banco (por exemplo, a `repositorio_13` exige 252 pessoas da lista 1 com o motivo `sem_graduacao`). Num banco vazio, essa
trava para a cadeia.

Para cada migração assim, esta pasta guarda:

- `<migração>.antes.sql`: o mínimo de dado inventado que a trava pede, aplicado logo antes da migração;
- `<migração>.depois.sql`: aplicado logo depois dela, quando é preciso limpar.

O nome é o do arquivo da migração, sem o `.sql`. O `roda.sh` procura os dois arquivos para cada migração da cadeia. O
arquivo da migração não muda: o md5 dele é conferido contra o `schema_migrations` de produção.

## O que tem aqui hoje (MOT-427, 17/12/2026)

| Migração | Semente | O que a trava pede |
|---|---|---|
| `repositorio_13_nao_e_direito_usp` | `.antes` | 252 pessoas da lista 1 com `sem_graduacao`, com os IDs da lista de detalhes da migração |
| `repositorio_12_abas_fila_por_nome` | `.antes` | uma linha na aba da fila; entram as 26 pessoas que a `repositorio_14` pede e mais uma que fica na aba depois dela |
| `repositorio_14_perfil_nao_achado` | nenhuma | usa a semente da `repositorio_12` |
| `repositorio_15_perfil_achado_volta` | `.depois` | nada; aqui fica a limpeza de todas as sementes acima |
| `saas_clipping_3_veiculos_sem_caixa` (MOT-525, 18/12/2026) | `.antes` e `.depois` | 311 veículos, com os 18 ids e nomes dos 9 grupos repetidos pela caixa que estão na migração, e 24 matérias nos 9 ids que saem; o `.depois` confere que só há o dado da semente, apaga veículos e matérias e volta as duas sequências ao começo |

Só o número dos IDs vem das migrações. Nome e chave das pessoas são de teste (`Pessoa de teste <id>`,
`teste:repositorio_13:<id>`). O repositório é público: nada de dado real, nome de pessoa ou de cliente numa semente.

A limpeza confere antes que `pessoas` e `pessoa_lista` só têm dado das sementes e que nenhuma outra tabela aponta para as
pessoas de teste. Depois apaga as pessoas, as linhas delas na `pessoa_lista` e a auditoria que elas geraram, com os
gatilhos desligados só nessa transação, e confere que não sobrou nada. Os testes do S01 e do S10 rodam sobre a mesma
base vazia de antes das sementes.

## Migração de dado nova com trava

Se a cadeia parar numa trava de dado, crie aqui a semente `.antes` com o mínimo que a trava pede. Se as pessoas
inventadas precisam sair antes dos testes, inclua a chave delas na limpeza, ou mova a limpeza para o `.depois` da nova
última migração de dado.
