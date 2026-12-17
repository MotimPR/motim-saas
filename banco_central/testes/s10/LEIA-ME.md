# Testes das migrações do S10

Rodam num Postgres local e descartável, com dados inventados: `bash banco_central/testes/s10/roda.sh`. O manual completo saiu do repositório, que é público desde 17/12/2026, e está no vault-motim (privado), em `Tecnologia/motim-saas — tirado do repositório público (2026-12-17)/banco_central/testes/s10/LEIA-ME.md`.

## Como rodar num postgres:17 descartável

Da raiz do repositório, com o Docker no ar:

```bash
bash banco_central/testes/roda_no_docker.sh s10
```

Sem argumento, o `roda_no_docker.sh` roda o S01 e o S10. Ele sobe um `postgres:17` com `docker run --rm`, aplica a cadeia
inteira de `banco_central/migracoes/` (e, no S01, a de `a_aplicar/`) e roda os casos. Passa quando termina com
"roteiro do S10: N de N conferências passaram".

As migrações de dado que têm trava de dado real (a `repositorio_13` em diante) recebem uma semente de dado inventado antes
de aplicar. A semente está em `banco_central/testes/sementes/`, e o LEIA-ME de lá explica (MOT-427).
