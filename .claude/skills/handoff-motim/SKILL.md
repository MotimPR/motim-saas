---
name: handoff-motim
description: Gera um handoff verificado da frente Motim (agência de PR em que o Felipe trabalha em part-time como Growth PM e GTM Engineer) e salva em fm-vault/08 - Motim/Handoffs, com rotação (arquivo novo a cada marco grande, o anterior congela). Cobre a execução do GTM, os testes de outbound, as frentes de SEO e GEO e de produto, os decks e as rotinas. Use quando o handoff for da Motim, ao fechar um bloco de trabalho ou antes de compactar a sessão. Não usar para aplica.ai, Corre Talent ou LinkedIn pessoal, que têm skill própria.
---

# Handoff — Motim

Gera um handoff **verificado** e **pronto para colar**, específico da frente Motim. A regra de ouro do Felipe: **nunca reportar de memória, confirmar a verdade de campo primeiro.** Handoff otimista com fato errado é pior que nenhum.

## Passo 1 — Verificar a verdade de campo

Liste as superfícies e confira cada uma antes de escrever. Afirmar que algo não existe exige varrer todas.

- **Vault:** `C:\Users\felip\Desktop\Obsidian Vault\fm-vault\08 - Motim` (privado, desde 06/11; os handoffs ficam aqui, e o `vault-motim` só recebe doc revisado para a equipe). O fm-vault é git: a prova é o `origin/main` mais o disco. Leia o último handoff em `Handoffs/`, o `00 - MOC Motim.md` e o que mudou na sessão.
- **GTM:** `C:\Users\felip\Desktop\Obsidian Vault\vault-motim\Planejamento e Roadmap\GTM da Motim.md`, a versão do time, desde 06/11. É a fonte do plano. O `vault-motim` é o repositório privado `MotimPR/vault-motim`, lido pela equipe e no vault-sync: confira o `origin/main`, e nada só do Felipe entra nele. As notas de pesquisa ficam em `Pesquisa/`. O que é só do Felipe (proposta, handoffs, reuniões) segue em `fm-vault/08 - Motim`. Confira se as decisões da sessão já entraram nele.
- **Decks:**
  - resumido, aprovado pelo Tupi: https://claude.ai/artifact/TPdzbXgomEAkSQm9CUmcBj
  - completo do GTM: https://claude.ai/artifact/WjW15hiRLs5cCUsG9majzB

  Use Artifact `list` com `scope: "files"` e `read` com `path` para conferir versão e conteúdo. O Felipe edita pela página, então não confie na última cópia local.
- **Reuniões:** a pasta `Reuniões/`, o Wispr Flow, o Drive e o Gmail. Reunião gravada no Meet pelo Gaba fica no Drive **dele** e pode só aparecer quando ele compartilhar. Em 03/11 eu disse que uma reunião não tinha sido gravada, e ela estava lá. Nunca afirme ausência sem dizer quais superfícies olhou.
- **HubSpot e Apollo:** quando o acesso existir, os números do handoff saem deles. Sem acesso, marque o número como provisório.

Anote toda divergência entre o handoff anterior e o estado real. Ela vira correção.

## Passo 2 — Escrever o handoff

Salve em `fm-vault/08 - Motim/Handoffs/AAAA-MM-DD - <frente ou marco>.md`.

**Rotação:** a cada marco grande, abra um arquivo novo. O anterior congela com um aviso no topo, "Handoff substituído em DD/MM, ver [[nome do novo]]", e não é mais editado. No mesmo marco, atualize o arquivo do dia, empilhando a nota de última atualização no topo, sem apagar as anteriores.

Atualize também o `00 - MOC Motim.md`, com o link do handoff novo e a nota de última atualização.

**Commit direto, sem Slack:** o fm-vault pede commit e push direto na main, por pathspec (`git commit -- "08 - Motim"`). Esta frente não posta em canal nenhum.

**Estrutura:**

1. **Título + contexto:** a frente, o papel do Felipe e o objetivo do bloco.
2. **Missão / próximos passos:** o que a próxima sessão ataca, em ordem.
3. **O que foi feito (verificado):** com a prova de cada item (arquivo, versão do deck, reunião).
4. **Onde está:** notas e decks vivos, com caminho e link. Aponte a seção do GTM em vez de copiar.
5. **O que está fechado:** escopo, remuneração, prazo e decisões com o Gaba e o Tupi, com a data e a fonte.
6. **Estado dos testes:** para cada teste, hipótese, número medido, expectativa e próximo passo. Separe medido de estimado.
7. **Pendências:** o que espera o Felipe, o Gaba ou o Tupi, com o dono de cada uma.
8. **Regras da frente:**
   - todo padrão é provisório até o histórico do HubSpot e do Apollo;
   - todo slide é relido antes de ser editado;
   - no deck, nada de salário, cansaço do Gaba, dúvida sobre BDRs ou resistência da equipe;
   - as notas `10` e `11` são só do Felipe e não vão para deck nenhum.
9. **JÁ RESOLVIDO, não reabrir:** decisões fechadas na sessão.
10. **Pedido de abertura da próxima sessão:** obrigatório, sempre o ÚLTIMO bloco, já preenchido, para o Felipe colar como primeira mensagem do chat novo:

   ```
   Sou o autor da frente Motim. Foco agora: <bloco, com os testes ou entregas em aberto>.
   Leia antes de qualquer coisa:
   - este handoff: fm-vault/08 - Motim/Handoffs/<arquivo>;
   - a seção 0 do playbook "vault-aplicaai/Tecnologia/Playbook — revisão de PR, custo x segurança (conjunto Simulados).md" (regras de sessão e de modelo, que valem para toda a operação).
   Sessões irmãs: <nomes, ou nenhuma>.
   Regras do papel: nenhum número sai como fato sem o histórico do HubSpot e do Apollo, e todo slide é relido antes de ser editado.
   Antes de agir, me faça as perguntas do que não ficou claro: decisões pendentes, ambiguidades e o que mudou desde <data do handoff>.
   ```

## Quando gerar

- Ao fechar cada bloco de trabalho: uma leva de testes, um report mensal, um deck.
- Antes de compactar, sem esperar pedido: sessão já compactou 1 vez, aviso de contexto baixo ou fim de dia longo.

## Estilo

- PT-BR, sem travessão no texto e sem jargão desnecessário. Conciso.
- Self-contained: a próxima sessão não deve precisar desta conversa.
- Links como markdown clicável.
- Handoff grande vai para o arquivo. No chat, só um resumo curto e o caminho.
