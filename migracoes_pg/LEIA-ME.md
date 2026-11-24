# migracoes_pg (desatualizada)

Esta pasta e o aplicador `motim_crawler.pg_migracoes` foram escritos contra o estado do `banco_central` de 18/11/2026 e nunca foram aplicados em produção. O banco mudou depois disso, e os arquivos daqui não acompanham.

A trilha que vale para o esquema é `banco_central/migracoes/`, um arquivo por migração com a versão que o Supabase grava (ver `banco_central/README.md`).

Quando o crawler for gravar no banco, o que a `0002_crawler_operacao.sql` traz entra como migração nova em `banco_central/migracoes/`. Os arquivos `0001` e `0002` ficam aqui porque os testes do esquema (`tests/test_pg_*.py`) dependem deles.
