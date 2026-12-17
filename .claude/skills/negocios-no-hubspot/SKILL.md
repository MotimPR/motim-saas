---
name: negocios-no-hubspot
description: Padrão da MOTIM para criar e atualizar negócios (cards) e empresas no HubSpot a partir de uma conversa de prospecção, de uma leitura do Cowork, de uma reunião ou de um pedido direto. Cobre pipeline e etapa, dono, título, descrição em blocos, campos obrigatórios de cada etapa, checagem de duplicados e a volta do ID para o banco central. Use sempre que alguém pedir para criar, mover ou atualizar negócio no HubSpot ("cria o card no HubSpot", "sobe os negócios", "passa para reunião agendada", "cria o deal").
---

# Negócios no HubSpot da MOTIM

Fonte das regras: `Memórias/HubSpot - negócios de outbound, padrão de título, descrição e campos.md`. Contexto dos dados: `Centro de dados/Guia de dados - HubSpot.md`. Leia os dois antes de começar.

## 1. Perguntas de largada (com opções de clique e a recomendada primeiro)

1. Quem está pedindo (nome e papel).
2. De onde vêm os dados: leitura do Cowork, reunião, banco central, planilha ou conversa.
3. Quais pessoas ou contas viram negócio, e por qual critério (na Direito USP: qualquer interesse comercial; não viram negócio aceitar conexão sem conversa, resposta só pessoal e indicação que recusou).
4. Quem é o dono (quem conduz a conversa).
5. Se o banco central já recebeu esse resultado. A regra é banco primeiro.

Não pergunte o que a memória já decidiu: pipeline, padrão de título, descrição e campos.

## 2. Onde entra

| Situação da conversa | Pipeline | Etapa |
|---|---|---|
| Respondeu com interesse, indicou alguém, pediu para falar mais para frente | Pipeline de pré vendas | Em Contato para Qualificação |
| Reunião marcada (ou a confirmar) | Pipeline de pré vendas | Reunião Agendada com Vendas |
| Reunião aconteceu | Pipeline de pré vendas | Reunião Realizada com Vendas |
| Depois da reunião com vendas | Pipeline de vendas 2026 | 1. Briefing (negócio novo, ligado à mesma empresa) |

IDs (04/12/2026, confira com `discover_hubspot_schema` GET_PIPELINES antes de usar):
- Pré-vendas `930425192`: Em Contato para Qualificação `1427905128`; Reunião Agendada com Vendas `1427905129`; Reunião Realizada com Vendas `1427905130`; Negócio Perdido `1427905134`.
- Vendas 2026 `930504363`: 1. Briefing `1428877468`.
- Dono (CEO): `88731444` (confira com `search_owners`).

## 3. Antes de criar

1. `discover_hubspot_schema` GET_OBJECT_TYPES de DEAL e COMPANY: o acesso de escrita precisa estar AVAILABLE.
2. Procure a empresa pelo nome (`CONTAINS_TOKEN`) e pelo domínio. Se existir, use. Se houver duas, use a que tem domínio e avise.
3. Procure negócios da empresa. Se já houver um aberto, não crie outro. Proponha atualizar e mostre etapa e dono atuais.
4. Junte, para cada pessoa: empresa, cargo (do banco: `vinculos` atual), relação com o CEO (`relacao_ceo`), ano de entrada (`formacoes`), datas dos toques e da resposta, reunião, sinal comercial, próximo passo. Pessoa sempre pelo ID do banco, nunca pelo nome no chat.

## 4. Como preencher

**Título:** `Empresa - Cargo | Campanha`. Sem nome de pessoa.

**Descrição (Deal Description), blocos nesta ordem:**

```
ORIGEM: outbound <campanha> (<gancho>, abordagem manual do CEO)
RELAÇÃO: <conhecido|desconhecido> do CEO; entrou na faculdade em <ano>, <antes|depois> dele (<ano de entrada do CEO>)
CONTATO: <cargo> (<decisor|ponte>)
LINHA DO TEMPO: T1 DD/MM <canal>; resposta DD/MM; <e-mail, reunião, remarcação>
SITUAÇÃO: <situação da leitura>
SINAL: <o que a pessoa disse que importa para vender, ou "nenhum registrado">
PRÓXIMO PASSO: <ação, data e quem faz>
FONTE: leitura do Cowork DD/MM/AAAA; banco central, pessoa <ID>
OBSERVAÇÃO: <só quando houver aproximação, dúvida ou pessoa a confirmar>
```

Sem e-mail, telefone ou nome de pessoa na descrição.

**Campos de todo negócio:**
- `hubspot_owner_id` (dono);
- `deal_source` = `outbound`;
- `hs_next_step` (curto);
- `resumo_do_contexto_do_lead` (uma frase);
- `canal_do_primeiro_contato` (`email`, `whatsapp`, `linkedin`, `telefone`, `outro`);
- `data_da_primeira_resposta` (AAAA-MM-DD);
- `temperatura` (`frio`, `morno`, `quente`).

**Campos a mais na etapa Reunião Agendada com Vendas:**
- `dor_identificada` ("Nenhuma ainda" quando a conversa não disse);
- `decisores_mapeados` (ver abaixo);
- `data_do_agendamento` (a data da reunião);
- `expectativa_do_cliente_para_reuniao` (`apresentacao_institucional_e_produtos` ou `discovery_de_projeto`).

**Temperatura:**
- Quente: reunião marcada ou feita, pediu material ou proposta.
- Morno: respondeu com abertura, pediu para falar mais para frente, indicou alguém, ou reunião a confirmar.
- Frio: o resto.

**Decisor:** cargo + "(contato da conversa; nome a completar)", até existir caminho do banco para o HubSpot que não passe pelo chat. Avise quem pediu que o nome falta.

**Data aproximada:** só com decisão de quem pediu, e escrita no bloco OBSERVAÇÃO.

## 5. Confirmar e criar

1. Mostre a tabela com uma linha por negócio: ID da pessoa, título, pipeline, etapa, dono, empresa (existe ou criar). Peça aprovação com opções de clique.
2. Crie primeiro as empresas que faltam (no máximo 10 objetos por chamada, dono preenchido).
3. Crie os negócios já com a associação à empresa.
4. Se o HubSpot recusar por campo obrigatório, não contorne. Mostre quais campos faltam, proponha os valores a partir da conversa e pergunte.
5. Mudança de dono ou de etapa em negócio que já existe: sempre com aprovação explícita.

## 6. Depois de criar

1. Grave no banco central, na mesma carga do resultado:
   - `relacionamentos`: uma linha por pessoa, com `hubspot_deal_id`, `motivo_abertura`, `proximo_passo`, `responsavel` e `retomar_em`;
   - `reunioes.hubspot_deal_id` nas reuniões da pessoa.
   - Atualize o `resumo` da carga.
2. Responda com o link de cada negócio, o que ficou pendente (nome do decisor, confirmações do CEO) e a próxima rodada de perguntas.
3. Decisão nova sobre o padrão entra na memória do HubSpot no mesmo dia, com commit direto na main do vault.
