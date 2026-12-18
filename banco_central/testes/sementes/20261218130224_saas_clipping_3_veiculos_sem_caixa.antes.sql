-- Semente do ensaio da cadeia (S01 e S10) para a saas_clipping_3 (MOT-525). Só para o Postgres descartável do ensaio;
-- nunca rodar no Supabase.
-- A trava da migração (MOT-490) confere: 311 veículos; os 9 grupos repetidos pela caixa são exatamente os 18 ids e
-- nomes da própria migração; 24 matérias nos 9 ids que saem; tier_padrao nulo nos que saem. Esta semente põe só isso.
-- Os 18 ids e nomes vêm da migração, que já é pública. Os outros 293 veículos são de teste
-- ('Veículo de teste <id>'), e as 24 matérias também (domínio exemplo-clip3.test). A marca é a 'motim', que a
-- saas_clipping_2 cria. A limpeza fica no .depois.

insert into clipping.veiculos (id, nome)
  overriding system value
  select g, coalesce(r.nome, 'Veículo de teste ' || g)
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

-- 24 matérias nos 9 ids que saem (as contagens por id de produção no levantamento; a trava só confere o total)
insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)
  select 'motim', c.id, u, u, 'Matéria de teste ' || n, date '2025-01-01' + n, 'materia', 'semente:saas_clipping_3'
    from (values (7, 5), (15, 1), (38, 1), (116, 4), (147, 1), (129, 3), (238, 3), (264, 5), (277, 1)) as c (id, qtd)
    cross join lateral generate_series(1, c.qtd) n
    cross join lateral (select 'https://exemplo-clip3.test/v' || c.id || '/' || n) as x (u);
