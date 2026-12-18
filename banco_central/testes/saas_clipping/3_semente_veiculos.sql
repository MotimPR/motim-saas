-- Só para o ensaio fora do Supabase (run_local.sh 3 e mutantes_3.py), depois da saas_clipping_2 e antes da
-- saas_clipping_3. Nunca rodar no Supabase.
-- Monta o esquema clipping como produção estava no levantamento do MOT-490 [medido em 17/12/2026]: 311 veículos, com os
-- 18 ids e nomes dos 9 grupos repetidos pela caixa e as mesmas contagens de matérias por id; os outros 293 com nome de
-- teste. As matérias são de teste (domínio exemplo3.test) e guardam no caminho o id do veículo em que nasceram
-- (https://exemplo3.test/v<id>/<n>), para o ensaio conferir para onde cada uma foi.

insert into clipping.veiculos (id, nome)
  overriding system value
  select g, coalesce(r.nome, 'Veículo de teste 3 ' || g)
    from generate_series(1, 311) g
    left join (values
      (8, 'ABC da Comunicação'), (7, 'ABC Da Comunicação'),
      (10, 'ADNews'), (15, 'AdNews'),
      (37, 'Blog do Lago'), (38, 'Blog do lago'),
      (310, 'iG'), (116, 'IG'),
      (146, 'Jornalistas & Cia'), (147, 'Jornalistas & cia'),
      (149, 'Jornow'), (129, 'JorNow'),
      (239, 'Propmark'), (238, 'PropMark'),
      (262, 'SEGS'), (264, 'Segs'),
      (276, 'TecFlow'), (277, 'Tecflow')) as r (id, nome) on r.id = g;

do $$ begin perform setval(pg_get_serial_sequence('clipping.veiculos', 'id'), 311); end $$;

-- matérias por id, como em produção nos 18; mais 2 em cada um de 5 ids fora dos grupos
insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)
  select 'motim', c.id, u, u, 'Matéria de teste ' || n, date '2025-01-01' + n, 'materia', 'ensaio'
    from (values (8, 19), (7, 5), (10, 4), (15, 1), (37, 1), (38, 1), (310, 8), (116, 4), (146, 3), (147, 1), (149, 5),
                 (129, 3), (239, 16), (238, 3), (262, 8), (264, 5), (276, 1), (277, 1),
                 (1, 2), (50, 2), (100, 2), (200, 2), (311, 2)) as c (id, qtd)
    cross join lateral generate_series(1, c.qtd) n
    cross join lateral (select 'https://exemplo3.test/v' || c.id || '/' || n) as x (u);
