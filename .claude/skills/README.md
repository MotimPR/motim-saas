# Skills da Brave Search API

Instruções para assistentes de código (Claude Code e outros que seguem o padrão Agent Skills) chamarem a Brave Search API. Não mudam o crawler: o código do `motim_crawler` chama a API pelo próprio cliente.

## Origem

- Repositório oficial: https://github.com/brave/brave-search-skills
- Commit copiado: `62793e0c49ed2fc7c8f0c99a8ab8898abdf32a1d` (12/08/2026), sem alteração no conteúdo.
- Licença MIT, copiada em `LICENSE-brave-search-skills`.

## O que entrou

| Skill | Endpoint | Para quê, na Motim |
|---|---|---|
| `web-search` | `/res/v1/web/search` | vagas por `site:` e descoberta de ex-alunos |
| `news-search` | `/res/v1/news/search` | sinais das empresas (notícias com filtro de data) |

As duas estão no plano "Search" da Brave.

## O que ficou de fora, e por quê

- `bx`: manda o assistente instalar um binário rodando um script baixado da internet direto no shell (`curl ... | sh`). Não entra.
- `answers`: plano pago por uso, com custo por busca e por token. Um assistente poderia gastar sem aprovação. Contraria a decisão 45 (plano gratuito primeiro).
- As demais (imagens, vídeos, lugares, sugestão, correção, `llm-context`) não têm uso no plano do crawler. Entram depois, se fizerem falta, com a mesma revisão.

## A chave

As skills leem a chave da variável `BRAVE_SEARCH_API_KEY`. Nunca grave a chave em arquivo do repositório.

- **Sessão na nuvem (claude.ai/code):** a chave fica no cofre do ambiente e a rede da sessão a acrescenta no cabeçalho `X-Subscription-Token` de toda requisição para `api.search.brave.com`. Use um valor qualquer na variável, que é sobrescrito: `BRAVE_SEARCH_API_KEY=proxy-injected`.
- **Máquina do Felipe:** a chave do crawler está em `MOTIM_BRAVE_TOKEN`, variável do usuário do Windows (guia "como ligar", no vault). Para usar as skills ali, leia dela sem copiar o valor para outro arquivo.

## Cuidados

- Toda busca gasta cota do plano. O crawler soma a cota no banco; as buscas feitas pelas skills não entram nessa conta.
- Conteúdo de terceiro: ao atualizar, copie de novo do repositório oficial, leia a diferença e registre o commit novo aqui.

---

# Skills da operação da Motim (cópias)

As demais pastas daqui (`auditoria-seo-geo-motim`, `briefing-motim`, `cards-no-linear`, `checar-geo-cliente`, `copy-outbound-motim`, `deck-de-cases-motim`, `escrita-motim`, `espelho-direito-usp`, `linear-registro-arquivados`, `negocios-no-hubspot`, `prd`, `proposta-seo-geo-motim`, `reuniao-para-vault-e-linear`, `share-of-voice-motim`) são **cópias**. Não edite aqui.

- **Fonte:** o `.claude/skills/` do vault da Motim (`MotimPR/vault-motim`). As pastas `fichas/` (de cliente) e a `handoff-motim` não vêm para este repositório, que é público. Corrija na fonte e copie de novo.
- **Cópia:** pelo `_sync/sincronizar.py` da `Morgan240/claude-skills`, por PR de um clone de sessão deste repo:
  - `python -I sincronizar.py copiar --produto motim --repo <clone>`
  - `python -I sincronizar.py verificar --produto motim --repo <clone>` (sai 1 com drift)
- **Playbooks:** as skills apontam para playbooks e memórias que ficam no vault-motim (Playbook de SEO e GEO, Guia de escrita, Playbook de Linear e outros). Eles não estão neste repo. A skill só funciona por inteiro numa sessão que também tenha o vault-motim. Se vier só com este repo, peça o playbook ou abra o vault.
- **Por que estão aqui** (Felipe, 16/12/2026): para uma sessão aberta no motim-saas, inclusive na nuvem, achar as skills da operação.
