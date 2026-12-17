# motim-saas

Código da MOTIM: o crawler e o banco central de relacionamento, o monitor de presença em IA (GEO) e o app do SaaS em `https://saas.motim.cc`.

O repositório é público desde 17/12/2026. O manual de operação, o desenho e as decisões ficam no vault da MOTIM, que é privado. Nenhum dado de pessoa, de cliente ou de prospect entra aqui: o banco local, os relatórios por rodada, as respostas coletadas e o `.env` ficam fora do git.

## Pastas

- `src/motim_crawler/`: o crawler e as rotinas em Python, inclusive o monitor de GEO (`geo/`) e o S10 (`s10/`).
- `app/`: o app React do SaaS (ver `app/README.md`).
- `banco_central/`: migrações, testes e rotinas do banco central no Supabase.
- `migracoes_pg/`: o esquema Postgres do crawler.
- `supabase/`: as edge functions.
- `config/`: configuração versionada, sem segredo e sem dado de pessoa.
- `tests/`: a suíte do Python.

## Como rodar

Requer Python 3.12 ou mais novo. No Windows, rode com `PYTHONUTF8=1`.

```bash
python -m venv .venv
.venv/bin/python -m pip install -e ".[teste]"      # Windows: .venv\Scripts\python
python -m pytest -q
```

A suíte roda sem rede e sem credencial: uma fixture automática apaga as chaves do ambiente e bloqueia conexões. O workflow `.github/workflows/testes.yml` roda a suíte em todo pull request e em todo push na `main`.

Toda mudança de código entra por pull request.
