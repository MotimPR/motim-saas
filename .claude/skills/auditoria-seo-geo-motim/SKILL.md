---
name: auditoria-seo-geo-motim
description: Padrão da MOTIM para analisar o SEO e o GEO de um cliente ou prospect, em dois modos: auditoria pré-acesso (só dado público e ferramentas, antes de toda proposta comercial) e auditoria pós-acesso (com Search Console, GA4, CMS e CRM, como primeira entrega depois de fechar), até a linha de base, o plano, o relatório mensal e a operação. Cobre perguntas de largada, escolha do modo, fila de coletas, comandos do Cowork, registro de achados, consolidação, regras de número e de dados, documentos padrão ouro e o pacote que a proposta recebe. Use sempre que alguém pedir auditoria, diagnóstico, análise de SEO e GEO de um cliente ou prospect, linha de base, relatório mensal, "o que rodar" ou comandos do Cowork de auditoria ("audita o site da X", "faz o diagnóstico de SEO", "monta a linha de base", "o que o Cowork precisa coletar").
---

# Auditoria de SEO e GEO na MOTIM

A fonte é a nota `SEO e GEO/Playbook MOTIM de análise, auditoria e relatório de SEO e GEO.md` no vault. Leia a nota antes de começar. **Se esta skill e o playbook divergirem, vale o playbook.** Esta skill traz só os gatilhos e os passos e aponta para o playbook.

**Lugar no fluxo de SEO e GEO** (seção 6 do índice de skills e playbooks): 1. **auditoria pré-acesso** (esta skill); 2. proposta comercial, skill `proposta-seo-geo-motim`; 3. **auditoria pós-acesso** (esta skill), como primeira entrega depois de fechar; 4. operação mensal (seções 14 a 17 do playbook).

## 0. Largada e modo

1. **Perguntar muito, com opções de clique e uma recomendada**, começando por quem está digitando. Perguntas de largada: seção 3.
2. **Escolher o modo** pela tabela da seção 2: prospect ou cliente sem acesso, **auditoria pré-acesso** (sempre antes de toda proposta); cliente que fechou e deu acesso, **auditoria pós-acesso**, que parte do que a pré-acesso deixou.
3. Pasta do projeto no Drive, planilha de leituras do Cowork, pasta de troca única (seção 7) e **planilha de dados coletados** (seção 5.3): todo dado bruto vai para o Drive, e não só o resultado, com dado pessoal trocado na cópia e conferência célula a célula. Troca de site em andamento: o mapa de endereços é a primeira frente (seção 5.5).

## 1. Coletar

1. **Fila de coletas obrigatórias do modo:** catálogo da seção 11.1 (pré-acesso inteiro; no pós-acesso, os dois blocos). "Quando se aplica" só onde a tabela diz.
2. **Método de cada análise:** seção 10; o que já rodou e onde está o comando: seção 11.2. As quatro fontes a testar (Wayback Machine, Bing e Copilot, ferramentas grátis de webmaster, skills e plugins de SEO do Claude Code) estão na seção 11.3: rodam no próximo cliente e entram no inventário depois do primeiro uso.
3. **Comandos do Cowork:** seção 7 (uma planilha de leituras e uma pasta de troca por projeto; perfil do Chrome só para leituras; contas sem histórico; sessões de no máximo 30 respostas nas IAs ao vivo; conferir dado pessoal dentro da página).
4. **Coleta técnica:** abrir o anexo `SEO e GEO/Auditoria de SEO e GEO - catálogo de checagens técnicas.md`. Seção 1: que linhas rodam no modo (coluna Modo: `pré` na auditoria pré-acesso, todas na pós-acesso); seção 3: ritmo de 1 pedido por segundo, `robots.txt` respeitado e o que nunca se faz; seção 4: o catálogo, na ordem das etapas da seção 2. Na pós-acesso, também a indexação por modelo (seção 6); com troca de site, a seção 7.

## 2. Registrar e consolidar

1. **Cada achado com os seis campos** e prioridade; cruzar os repetidos e conferir com a evidência inteira antes de numerar (seção 8). No achado técnico, status, gravidade, alcance e prioridade pelo método do anexo técnico (seção 2); o que não pontua, pela seção 5; a tabela e as listas "não pontuado de propósito", "não checado" e MIGR, pela seção 9.
2. **Diagnóstico consolidado por marca** e **regras de número**: seção 12. **Regras de dados e de cuidado:** seção 13.
3. **Documentos padrão ouro**, sempre no vault e no Drive: seção 9.

## 3. Entregar e passar adiante

1. **Conferência final do anexo técnico** (seção 3) e **checklist do pacote** da seção 19 antes de passar: todo número com selo e fonte; cada sugestão aponta para um achado; o pacote existe no vault e no Drive.
2. **Próximo passo:**
   - no modo **pré-acesso**, a proposta comercial, pela skill `proposta-seo-geo-motim`, que começa deste pacote;
   - no modo **pós-acesso**, o plano com metas e a operação mensal (seções 4 e 14 a 17), com a ferramenta `checar-geo-cliente` para checar os textos de cliente antes de enviar.
3. Aprendizado novo entra no playbook (versão nova, linha de data) e nas notas de tema da base de conhecimento.

## 4. Operação mensal: saúde do tráfego

1. **Todo mês, depois da exportação do Search Console** do mês fechado (site da MOTIM: MOT-72 e MOT-304; clientes: MOT-325), abrir o anexo `SEO e GEO/Auditoria de SEO e GEO - saúde do tráfego e prova de mudança.md`. Seção 1: quando abrir e a ordem; seção 2: dados, calendário, marca e o modo de site pequeno de cada camada; depois as seções 3 (quebra), 4 (gatilho), 5 (diagnóstico, só se o gatilho acender), 6 (queda lenta) e 7 (prova das mudanças que cumpriram a espera).
2. **Fora do ciclo:** quando alguém vê uma queda, seções 3 e 4 (e 5, se o gatilho acender). Quebra vermelha é conserto já, com a data no registro de mudanças. Depois de troca de site ou de modelo, a seção 3 roda de novo de 7 a 10 dias depois do lançamento. Mudança que completa a espera mínima vai à seção 7.
3. **Saída:** o que não vira achado pela seção 8; o que sobe para o relatório (`SEO e GEO/Modelo de relatório mensal de SEO e GEO.md`) e a única ação "próximo" do cliente pela seção 9 do anexo e pela seção 17 do playbook.
