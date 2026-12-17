-- Semente da repositorio_13_nao_e_direito_usp, só para o ensaio num banco vazio (MOT-427).
-- A trava da migração pede 252 pessoas da lista 1 com o motivo sem_graduacao, com os IDs da lista de detalhes dela.
-- Aqui entram 252 pessoas inventadas com esses IDs (só o número; nome e chave são de teste). Nada vem de dado real.
insert into banco_central.pessoas (id, chave, nome, direito_usp)
overriding system value
select i, 'teste:repositorio_13:' || i, 'Pessoa de teste ' || i, true
  from unnest(array[
  2,4,6,13,14,18,23,38,40,42,44,46,62,69,70,74,75,85,89,94,
  96,97,99,104,105,106,108,112,120,129,130,131,133,134,136,145,151,154,159,163,
  165,168,169,170,171,173,174,178,179,180,181,182,185,186,187,189,192,193,196,199,
  201,203,204,207,213,215,217,219,221,222,224,225,230,232,233,235,237,239,244,245,
  247,249,251,254,256,257,259,263,267,268,271,272,274,275,277,278,282,283,285,287,
  289,290,291,294,295,297,300,304,305,319,320,321,323,324,326,336,337,342,343,345,
  346,348,353,354,357,359,362,367,370,371,372,373,379,384,385,388,389,394,397,401,
  403,405,406,408,409,412,413,416,418,419,421,423,426,427,429,430,432,435,436,440,
  444,446,448,449,450,451,452,462,463,465,480,485,486,490,491,492,493,494,501,503,
  504,505,506,509,510,512,514,519,521,526,527,532,535,537,538,539,540,546,551,556,
  560,561,563,567,569,570,574,578,579,680,719,926,1206,1493,1548,1752,1802,1914,2374,2621,
  2788,3294,3355,3598,3706,4045,4143,4165,4878,4911,4978,5005,5164,5234,5236,5304,5377,5440,5463,5541,
  5584,5629,5637,5653,5655,5665,5679,5682,7286,7308,7343,7459
  ]::bigint[]) i;

insert into banco_central.pessoa_lista (pessoa_id, lista_id, status, motivo_saida)
select p.id, 1, 'fora_da_fila', 'sem_graduacao' from banco_central.pessoas p where p.chave like 'teste:repositorio_13:%';
