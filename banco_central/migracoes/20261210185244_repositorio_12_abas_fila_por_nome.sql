-- Repositório do outbound, parte 12: abas [Fila] casadas pelo nome do cabeçalho (decisão do growth em 04/12/2026).
-- Nome no Supabase: repositorio_12_abas_fila_por_nome
-- Valor real omitido do repositório (nos cabeçalhos da aba: o nome de uma lista do Apollo, os anos da época, o nome de
-- uma pessoa do time, trocado por "CEO", e o número da turma); a versão aplicada no banco tem o literal (MOT-426).
-- Num banco refeito por este arquivo, os cabeçalhos não batem com os da aba real: o Apps Script casa as colunas
-- (rotina) pelo texto exato e deixa de atualizar as que mudaram. As do time seguem casando em fila_grava_time, que
-- lê o começo do nome (seleção, relação, comentário).
--
-- Por quê: a cópia diária casava as colunas da aba com as da visão pela posição. O time acrescentou
-- colunas na aba da Direito USP ("Enviado?", "TOUCH 1", "TOUCH 2", duas vazias e as da leitura do Cowork)
-- e trocou o nome dela para "Fila | Direito USP", seguindo o padrão das abas novas ("Fila | Sinais CMO",
-- "Fila | Fintech (Cases)"). Com o nome novo, a cópia deixou de reconhecer a aba; religar do jeito antigo
-- casaria nenhuma linha pelo ID e marcaria as 726 pessoas como "saiu da base".
--
-- O que muda:
--   1. o nome da aba pode começar com "[Fila] " ou com "Fila | ";
--   2. cada aba cadastrada guarda os cabeçalhos da visão, na ordem da visão (abas_fila.cabecalhos);
--      a Edge Function devolve linhas e cabeçalhos, e o Apps Script grava cada coluna (rotina) pelo nome;
--   3. a aba da Direito USP passa a se chamar "Fila | Direito USP" no cadastro, com os 79 cabeçalhos da
--      visão v_fila_direito_usp_aba (conferidos em 04/12/2026 contra a linha 2 da aba e contra uma linha
--      da visão: empresa, ano de entrada, cargo e setor batem posição por posição).
--
-- O que não faz: não muda a visão, não muda fila_grava_time nem fila_linhas, não grava nada na planilha.
-- Trava: se a visão não devolver o mesmo número de colunas dos cabeçalhos, a migração para sem mudar nada.

alter table banco_central.abas_fila drop constraint abas_fila_aba_check;
alter table banco_central.abas_fila add constraint abas_fila_aba_check
  check (aba like '[Fila] %' or aba like 'Fila | %');

alter table banco_central.abas_fila add column cabecalhos text[];
comment on column banco_central.abas_fila.cabecalhos is 'Cabeçalhos da visão, na ordem das colunas que a visão devolve (linha 2 da aba, sem as colunas que o time acrescentou). O Apps Script grava cada coluna (rotina) da aba pelo nome; aba sem cabeçalhos cadastrados não recebe nenhuma coluna de volta. Mudar a visão (ordem, nome ou número de colunas) exige atualizar estes cabeçalhos na mesma migração.';

do $do$
declare
  v_cab text[] := array[
    'Nome (rotina)',
    'Seleção do CEO (entra / talvez / não)',
    'Relação com o CEO (conhecido / conexão fria = intermediário / desconhecido / dúvida / próximo demais)',
    'Comentário do CEO',
    'Onda (V0 / V1 / segunda onda)',
    'LinkedIn da pessoa (rotina)',
    'Empresa (rotina)',
    'Ano de entrada na faculdade (fonte) (rotina)',
    'Ganchos (rotina)',
    'Sinais (rotina)',
    'Conversa com o CEO (export do LinkedIn) (rotina)',
    'Andamento da abordagem (rotina)',
    'Resumo em uma linha (rotina)',
    'Canal sugerido (rotina)',
    'Ex-alunos na mesma empresa (rotina)',
    'Histórico no HubSpot (empresa e pessoa) (rotina)',
    'Responsável pelo marketing da empresa (rotina)',
    'Case do setor (rotina)',
    'Nota (0 a 100) (rotina)',
    'Elegível para o teste (rotina)',
    'Motivo fora da fila (rotina)',
    'Microcluster (rotina)',
    'Graduação em Direito USP (confirmada / a confirmar / fora) (rotina)',
    'Escolhido no teste de novembro (lista de 25) (rotina)',
    'Lista Apollo <nome da lista de decisores do growth no Apollo> (rotina)',
    'Lista Apollo USP - Direito (ampla) (rotina)',
    'Sales Navigator 1º grau (Cowork) (rotina)',
    'Export LinkedIn do CEO (conexão, convite, conversa) (rotina)',
    'Todas as fontes da pessoa (rotina)',
    'Cargo (rotina)',
    'Fonte do cargo (rotina)',
    'Papel (decisor, ponte, fora) (rotina)',
    'Fonte do papel (rotina)',
    'Área (rotina)',
    'No cargo desde (rotina)',
    'Troca de cargo recente em (rotina)',
    'Cidade (rotina)',
    'País (rotina)',
    'Contexto (rotina)',
    'Domínio da empresa (rotina)',
    'LinkedIn da empresa (rotina)',
    'Setor (rotina)',
    'Fonte do setor (rotina)',
    'Funcionários (número) (rotina)',
    'Porte (faixa) (rotina)',
    'Fonte do porte (rotina)',
    'Crescimento do quadro de funcionários em 12 meses (rotina)',
    'Cliente ideal (ICP) (rotina)',
    'Situação no HubSpot (rotina)',
    'Warm leads (prioridade / rótulo) (rotina)',
    'Empresa seguida pelo CEO (rotina)',
    'Observações da empresa (rotina)',
    'Formação (curso, instituição, anos, fonte) (rotina)',
    'Ano de conclusão (rotina)',
    'Turma (rotina)',
    'Época (antes / contemporâneo / depois / sem ano) (rotina)',
    'Mesma turma do CEO (rotina)',
    'Grau de conexão com o CEO (rotina)',
    'Conectados desde (rotina)',
    'Convite (direção e data) (rotina)',
    'Conexões em comum (rotina)',
    'Fonte da relação (rotina)',
    'Sobre (resumo do perfil) (rotina)',
    'Seguidores (rotina)',
    'Carreira anterior (rotina)',
    'Cargos anteriores (rotina)',
    'Publicação e recomendações (rotina)',
    'Fonte do perfil (rotina)',
    'E-mail Apollo 1 (rotina)',
    'E-mail Apollo 2 (rotina)',
    'E-mail Apollo 3 (rotina)',
    'E-mail do LinkedIn (dados de contato, Cowork) (rotina)',
    'Telefone Apollo (sede da empresa) (rotina)',
    'Telefone do LinkedIn (dados de contato, Cowork) (rotina)',
    'Só pela caixa do CEO (decisão 34) (rotina)',
    'Apollo ID (rotina)',
    'HubSpot ID (rotina)',
    'ID no banco central',
    'Observação do time'
  ];
  v_n int;
begin
  if not exists (select 1 from banco_central.abas_fila where aba = '[Fila] Direito USP') then
    raise exception 'repositorio_12: a aba [Fila] Direito USP não está cadastrada; nada foi mudado';
  end if;
  select jsonb_array_length(banco_central.fila_linhas('[Fila] Direito USP') -> 0) into v_n;
  if v_n is distinct from array_length(v_cab, 1) then
    raise exception 'repositorio_12: a visão devolve % colunas e os cabeçalhos são %; nada foi mudado', v_n, array_length(v_cab, 1);
  end if;
  if v_cab[78] <> 'ID no banco central' then
    raise exception 'repositorio_12: a coluna 78 dos cabeçalhos não é o ID no banco central';
  end if;
  update banco_central.abas_fila
     set aba = 'Fila | Direito USP',
         cabecalhos = v_cab,
         observacao = coalesce(observacao || ' ', '') || 'Desde 04/12/2026 a aba se chama "Fila | Direito USP" e as colunas são casadas pelo nome do cabeçalho.'
   where aba = '[Fila] Direito USP';
end
$do$;

comment on table banco_central.abas_fila is 'Abas [Fila] da Central de Controle (nome começando com "[Fila] " ou "Fila | "): a lista de cada uma, a visão que entrega as linhas e os cabeçalhos dessa visão, na ordem dela. A cópia diária casa as colunas da aba com as da visão pelo nome do cabeçalho; a coluna_id liga a linha à pessoa.';
