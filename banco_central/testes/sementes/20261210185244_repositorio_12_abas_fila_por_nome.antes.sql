-- Semente da repositorio_12_abas_fila_por_nome, só para o ensaio num banco vazio (MOT-427).
-- A trava da 12 conta as colunas da primeira linha da aba "[Fila] Direito USP", então a aba precisa de ao menos uma linha.
-- Entram as 26 pessoas que a trava da repositorio_14 pede (os IDs dela), na lista 1 como candidato e sem motivo, e
-- mais uma pessoa que fica na aba depois da 14 (a 14 confere o tamanho das linhas que sobram). Só o número do ID vem
-- das migrações; nome e chave são de teste. A limpeza fica na semente .depois da repositorio_15.
insert into banco_central.pessoas (id, chave, nome, direito_usp)
overriding system value
select i, 'teste:repositorio_14:' || i, 'Pessoa de teste ' || i, true
  from unnest(array[7293,7296,7297,7299,7305,7307,7310,7313,7316,7322,7323,7335,7337,7340,7342,7344,7346,7347,
                    7349,7350,7354,7448,7452,7453,7467,7470]::bigint[]) i;
insert into banco_central.pessoas (id, chave, nome, direito_usp)
overriding system value values (900001, 'teste:fila:900001', 'Pessoa de teste 900001', true);

insert into banco_central.pessoa_lista (pessoa_id, lista_id, status)
select p.id, 1, 'candidato' from banco_central.pessoas p
 where p.chave like 'teste:repositorio_14:%' or p.chave = 'teste:fila:900001';
