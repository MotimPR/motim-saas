-- Só para o ensaio fora do Supabase (ensaio_2.py), depois do auth mínimo e antes da saas_blog_2. Nunca rodar no Supabase.
-- O pedaço do Storage que a saas_blog_2 usa: as tabelas storage.buckets e storage.objects com as colunas do Supabase que
-- interessam, de um dono que não é quem aplica a migração, com a RLS ligada e tudo liberado na tabela para anon,
-- authenticated e service_role, como no Supabase (lá, quem fecha é a regra por linha).
-- O que este mínimo NÃO tem: a API do Storage. Tamanho e tipo do arquivo, envio, cópia e link assinado não passam por
-- aqui; o ensaio só prova o que o Postgres decide, que é a regra por linha.
create role supabase_storage_admin nologin noinherit;
create schema storage;
create table storage.buckets (
  id                  text primary key,
  name                text not null unique,
  owner               uuid,
  created_at          timestamptz default now(),
  updated_at          timestamptz default now(),
  public              boolean default false,
  avif_autodetection  boolean default false,
  file_size_limit     bigint,
  allowed_mime_types  text[],
  owner_id            text
);
create table storage.objects (
  id                uuid primary key default gen_random_uuid(),
  bucket_id         text references storage.buckets (id),
  name              text,
  owner             uuid,
  created_at        timestamptz default now(),
  updated_at        timestamptz default now(),
  last_accessed_at  timestamptz default now(),
  metadata          jsonb,
  path_tokens       text[] generated always as (string_to_array(name, '/')) stored,
  version           text,
  owner_id          text,
  user_metadata     jsonb,
  unique (bucket_id, name)
);
alter schema storage owner to supabase_storage_admin;
alter table storage.buckets owner to supabase_storage_admin;
alter table storage.objects owner to supabase_storage_admin;
alter table storage.buckets enable row level security;
alter table storage.objects enable row level security;
grant usage on schema storage to anon, authenticated, service_role;
grant all on storage.buckets, storage.objects to anon, authenticated, service_role;
-- um bucket de outro módulo: o ensaio confere que as regras da saas_blog_2 não mudam nada nele
insert into storage.buckets (id, name, public) values ('outro-modulo', 'outro-modulo', false);
