"""Teste negativo para cada CHECK do esquema.

Cada caso parte de um banco válido (uma pessoa, uma consulta, uma rodada) e
tenta gravar um valor proibido. Todos têm que falhar com ErroIntegridade.
"""


import pytest

from conftest import AGORA, inserir_consulta, inserir_pessoa
from motim_crawler.banco import ErroIntegridade

PESSOA = "INSERT INTO pessoas (nome, status, motivo, criado_em, atualizado_em) VALUES ('X', ?, ?, '{a}', '{a}')".format(a=AGORA)

# Linha de sondagem_consulta com 2 resultados; a série (1, 2) existe na base.
SONDAGEM = ("INSERT INTO sondagem_consulta (rodada_id, consulta_id, paginas, resultados, perfis, escola_curso_ligados, "
            "escola_curso_soltos, admissiveis, decisor_ou_ponte, ja_no_banco, novos_unicos, exterior, brasil, "
            "sem_localidade, lapide, saturada, parada, consulta_enviada) "
            "VALUES (1, 2, 1, 2, {perfis}, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, {saturada}, {parada}, 'q')")

# Empresa (0010): a base já tem a empresa 1 com um levantamento e a lista warm_leads (id 2).
EMPRESA = ("INSERT INTO empresas (tipo_chave, chave, chave_fraca, nome, nome_canonico, origem, criada_em, atualizada_em) "
           "VALUES ({tipo}, {chave}, {fraca}, 'Beta', 'beta', {origem}, '" + AGORA + "', '" + AGORA + "')")
DADOS = ("INSERT INTO dados_empresa (empresa_id, lista_id, fonte, rodada_id, arquivo, linha, prioridade, rotulo, sinais, "
         "conteudo_hash, importado_em) VALUES (1, 2, 'sales_navigator', 1, 'a.csv', 2, {prioridade}, {rotulo}, {sinais}, "
         "{hash_}, '" + AGORA + "')")
LEVANTAMENTO = ("INSERT INTO levantamentos (empresa_id, lista_id, data, ordem, vagas, estado, achadas, criado_em, "
                "concluido_em) VALUES (1, 2, '2026-11-13', 9, {vagas}, {estado}, {achadas}, ?, {concluido})")

CASOS = {
    # pessoas
    "pessoa_status_fora_do_vocabulario": ("INSERT INTO pessoas (status, criado_em, atualizado_em) VALUES ('ativo', ?, ?)", (AGORA, AGORA)),
    "pessoa_motivo_fora_do_vocabulario": (PESSOA, ("descartado", "nao_gostei")),
    "pessoa_descartado_sem_motivo": (PESSOA, ("descartado", None)),
    "pessoa_estacionado_sem_motivo": (PESSOA, ("estacionado", None)),
    "pessoa_pausado_sem_motivo": (PESSOA, ("pausado", None)),
    "pessoa_a_confirmar_sem_motivo": (PESSOA, ("a_confirmar", None)),
    "pessoa_descartado_com_motivo_transitorio": (PESSOA, ("descartado", "falta_curso")),
    "pessoa_descartado_com_motivo_de_admissao": (PESSOA, ("descartado", "sem_escola_curso")),
    "pessoa_estacionado_com_motivo_de_ancora": (PESSOA, ("estacionado", "so_pos")),
    # Só a âncora descarta (0008): veto e cargo fora do recorte, não.
    "pessoa_descartado_com_veto": (PESSOA, ("descartado", "cliente")),
    "pessoa_descartado_com_cargo_fora_do_recorte": (PESSOA, ("descartado", "academia")),
    "pessoa_pausado_com_motivo_de_cargo": (PESSOA, ("pausado", "academia")),
    "pessoa_a_confirmar_com_motivo_permanente": (PESSOA, ("a_confirmar", "obituario")),
    "pessoa_qualificado_com_motivo": (PESSOA, ("qualificado", "falta_curso")),
    "pessoa_candidato_com_motivo": (PESSOA, ("candidato", "setor_publico")),
    "pessoa_confirmado_sem_data": (PESSOA, ("confirmado", None)),
    "pessoa_papel": ("INSERT INTO pessoas (papel, criado_em, atualizado_em) VALUES ('chefe', ?, ?)", (AGORA, AGORA)),
    "pessoa_unidade": ("INSERT INTO pessoas (unidade, criado_em, atualizado_em) VALUES ('fea', ?, ?)", (AGORA, AGORA)),
    "pessoa_nota_acima": ("INSERT INTO pessoas (nota, criado_em, atualizado_em) VALUES (101, ?, ?)", (AGORA, AGORA)),
    "pessoa_nota_abaixo": ("INSERT INTO pessoas (nota, criado_em, atualizado_em) VALUES (-1, ?, ?)", (AGORA, AGORA)),
    "pessoa_data_fora_de_iso": ("INSERT INTO pessoas (criado_em, atualizado_em) VALUES ('13/11/2026', ?)", (AGORA,)),
    "pessoa_marcas_nao_json": ("INSERT INTO pessoas (marcas, criado_em, atualizado_em) VALUES ('nao json', ?, ?)", (AGORA, AGORA)),
    "pessoa_funcoes_objeto": ("INSERT INTO pessoas (funcoes, criado_em, atualizado_em) VALUES ('{}', ?, ?)", (AGORA, AGORA)),
    "pessoa_evidencia_contraria_bool": ("INSERT INTO pessoas (evidencia_contraria, criado_em, atualizado_em) VALUES (2, ?, ?)", (AGORA, AGORA)),
    "pessoa_tipo_errado_strict": ("INSERT INTO pessoas (nota, criado_em, atualizado_em) VALUES ('alta', ?, ?)", (AGORA, AGORA)),
    # identificadores
    "identificador_tipo": ("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) VALUES (1, 'email', 'x', 1, 'manual', ?)", (AGORA,)),
    "identificador_valor_vazio": ("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) VALUES (1, 'apollo', '', 1, 'manual', ?)", (AGORA,)),
    "identificador_ate_antes_de_desde": ("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde, ate) VALUES (1, 'apollo', 'x', 1, 'manual', ?, '2020-01-01T00:00:00Z')", (AGORA,)),
    # fontes
    "fonte_tipo": ("INSERT INTO fontes VALUES ('f', 'F', 'robo', '[]', 'fraca', NULL, 0, 0, 1, NULL)", ()),
    "fonte_forca": ("INSERT INTO fontes VALUES ('f', 'F', 'termo', '[]', 'total', NULL, 0, 0, 1, NULL)", ()),
    "fonte_prova_nao_lista": ("INSERT INTO fontes VALUES ('f', 'F', 'termo', '\"x\"', 'fraca', NULL, 0, 0, 1, NULL)", ()),
    "fonte_ia_bool": ("INSERT INTO fontes VALUES ('f', 'F', 'termo', '[]', 'fraca', NULL, 2, 0, 1, NULL)", ()),
    "fonte_robo_bool": ("INSERT INTO fontes VALUES ('f', 'F', 'termo', '[]', 'fraca', NULL, 0, 2, 1, NULL)", ()),
    "fonte_enabled_bool": ("INSERT INTO fontes VALUES ('f', 'F', 'termo', '[]', 'fraca', NULL, 0, 0, 3, NULL)", ()),
    "fonte_desligada_sem_motivo": ("INSERT INTO fontes VALUES ('f', 'F', 'termo', '[]', 'fraca', NULL, 0, 0, 0, NULL)", ()),
    "fonte_validade_zero": ("INSERT INTO fontes VALUES ('f', 'F', 'termo', '[]', 'fraca', 0, 0, 0, 1, NULL)", ()),
    # consultas
    "consulta_texto_vazio": ("INSERT INTO consultas (fonte, texto, criada_em) VALUES ('manual', '  ', ?)", (AGORA,)),
    "consulta_tier": ("INSERT INTO consultas (fonte, texto, tier, criada_em) VALUES ('manual', 't', 0, ?)", (AGORA,)),
    "consulta_desligada_sem_motivo": ("INSERT INTO consultas (fonte, texto, enabled, criada_em) VALUES ('manual', 't', 0, ?)", (AGORA,)),
    "consulta_fixa_bool": ("INSERT INTO consultas (fonte, texto, fixa_por_estrategia, criada_em) VALUES ('manual', 't', 5, ?)", (AGORA,)),
    # listas
    "lista_codigo": ("INSERT INTO listas (codigo, nome, criada_em) VALUES ('Lista Nova', 'n', ?)", (AGORA,)),
    # rodadas
    "rodada_status": ("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) VALUES ('descoberta', 'quase', 'x', '{}', 'v', 1, ?)", (AGORA,)),
    "rodada_etapa": ("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) VALUES ('raspagem', 'em_andamento', 'x', '{}', 'v', 1, ?)", (AGORA,)),
    "rodada_aberta_com_fim": ("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, terminada_em) VALUES ('descoberta', 'em_andamento', 'x', '{}', 'v', 1, ?, ?)", (AGORA, AGORA)),
    "rodada_fechada_sem_fim": ("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) VALUES ('descoberta', 'ok', 'x', '{}', 'v', 1, ?)", (AGORA,)),
    "rodada_fim_antes_do_inicio": ("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, terminada_em) VALUES ('descoberta', 'ok', 'x', '{}', 'v', 1, ?, '2020-01-01T00:00:00Z')", (AGORA,)),
    "rodada_contador_negativo": ("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, chamadas) VALUES ('descoberta', 'em_andamento', 'x', '{}', 'v', 1, ?, -1)", (AGORA,)),
    "rodada_parametros_lista": ("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) VALUES ('descoberta', 'em_andamento', 'x', '[]', 'v', 1, ?)", (AGORA,)),
    "rodada_escopo_vazio": ("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) VALUES ('descoberta', 'em_andamento', '', '{}', 'v', 1, ?)", (AGORA,)),
    # rodada_consulta
    "serie_status": ("INSERT INTO rodada_consulta (rodada_id, consulta_id, status) VALUES (1, 1, 'talvez')", ()),
    "serie_motivo": ("INSERT INTO rodada_consulta (rodada_id, consulta_id, status, motivo) VALUES (1, 1, 'erro', 'setor_publico')", ()),
    "serie_erro_sem_motivo": ("INSERT INTO rodada_consulta (rodada_id, consulta_id, status) VALUES (1, 1, 'erro')", ()),
    "serie_pendente_sem_motivo": ("INSERT INTO rodada_consulta (rodada_id, consulta_id, status) VALUES (1, 1, 'pendente')", ()),
    "serie_http_status": ("INSERT INTO rodada_consulta (rodada_id, consulta_id, status, http_status) VALUES (1, 1, 'ok', 99)", ()),
    # evidencias
    "evidencia_prova": ("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) VALUES (1, 'manual', 't', 'consulta', 'forte', ?, 1)", (AGORA,)),
    "evidencia_forca": ("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) VALUES (1, 'manual', 't', 'curso', 'total', ?, 1)", (AGORA,)),
    "evidencia_trecho_vazio": ("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) VALUES (1, 'manual', '', 'curso', 'forte', ?, 1)", (AGORA,)),
    "evidencia_versao_regras": ("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) VALUES (1, 'manual', 't', 'curso', 'forte', ?, 0)", (AGORA,)),
    # evidencias (0004): localizador e referência na origem não podem ser vazios
    "evidencia_localizador_vazio": ("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras, localizador) VALUES (1, 'manual', 't', 'curso', 'forte', ?, 1, ' ')", (AGORA,)),
    "evidencia_ref_origem_vazia": ("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras, ref_origem) VALUES (1, 'manual', 't', 'curso', 'forte', ?, 1, '')", (AGORA,)),
    "rodada_etapa_importacao_fora_do_vocabulario": ("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) VALUES ('importacao_cvm', 'em_andamento', 'x', '{}', 'v', 1, ?)", (AGORA,)),
    # relacoes_conhecidas (0004)
    "relacao_tipo_chave": ("INSERT INTO relacoes_conhecidas (tipo_chave, chave, relacao, com, fonte, visto_em) VALUES ('apollo', 'x', 'primeiro_grau', 'gaba', 'linkedin_export', '2026-11-14')", ()),
    "relacao_chave_vazia": ("INSERT INTO relacoes_conhecidas (tipo_chave, chave, relacao, com, fonte, visto_em) VALUES ('linkedin_slug', '', 'primeiro_grau', 'gaba', 'linkedin_export', '2026-11-14')", ()),
    "relacao_tipo": ("INSERT INTO relacoes_conhecidas (tipo_chave, chave, relacao, com, fonte, visto_em) VALUES ('linkedin_slug', 'x', 'segundo_grau', 'gaba', 'linkedin_export', '2026-11-14')", ()),
    "relacao_com": ("INSERT INTO relacoes_conhecidas (tipo_chave, chave, relacao, com, fonte, visto_em) VALUES ('linkedin_slug', 'x', 'primeiro_grau', 'motim', 'linkedin_export', '2026-11-14')", ()),
    "relacao_visto_em_fora_de_iso": ("INSERT INTO relacoes_conhecidas (tipo_chave, chave, relacao, com, fonte, visto_em) VALUES ('linkedin_slug', 'x', 'primeiro_grau', 'gaba', 'linkedin_export', '14 Nov 2026')", ()),
    "relacao_conectado_em_com_hora": ("INSERT INTO relacoes_conhecidas (tipo_chave, chave, relacao, com, fonte, conectado_em, visto_em) VALUES ('linkedin_slug', 'x', 'primeiro_grau', 'gaba', 'linkedin_export', '2026-11-14T00:00:00Z', '2026-11-14')", ()),
    "relacao_ausente_antes_de_visto": ("INSERT INTO relacoes_conhecidas (tipo_chave, chave, relacao, com, fonte, visto_em, ausente_desde) VALUES ('linkedin_slug', 'x', 'primeiro_grau', 'gaba', 'linkedin_export', '2026-11-14', '2026-11-14')", ()),
    "relacao_fonte_inexistente": ("INSERT INTO relacoes_conhecidas (tipo_chave, chave, relacao, com, fonte, visto_em) VALUES ('linkedin_slug', 'x', 'primeiro_grau', 'gaba', 'planilha', '2026-11-14')", ()),
    # transicoes
    "transicao_para": ("INSERT INTO transicoes (pessoa_id, de, para, em) VALUES (1, NULL, 'sumido', ?)", (AGORA,)),
    # lapides
    "lapide_motivo": ("INSERT INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES (?, 1, 'cliente', ?)", ("a" * 64, AGORA)),
    "lapide_hash_curto": ("INSERT INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES ('abc', 1, 'pediu_nao_abordar', ?)", (AGORA,)),
    "lapide_hash_nao_hex": ("INSERT INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES (?, 1, 'pediu_nao_abordar', ?)", ("z" * 64, AGORA)),
    "lapide_versao": ("INSERT INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES (?, 0, 'pediu_nao_abordar', ?)", ("a" * 64, AGORA)),
    # exclusoes
    "exclusao_motivo": ("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) VALUES ('pessoa', 1, 'falta_curso', 'hubspot', ?, ?)", (AGORA, AGORA)),
    "exclusao_tipo": ("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) VALUES ('grupo', 1, 'cliente', 'hubspot', ?, ?)", (AGORA, AGORA)),
    "exclusao_pessoa_sem_id": ("INSERT INTO exclusoes (tipo, empresa, motivo, fonte, sincronizada_em, criada_em) VALUES ('pessoa', 'Alfa', 'cliente', 'hubspot', ?, ?)", (AGORA, AGORA)),
    "exclusao_empresa_sem_nome": ("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) VALUES ('empresa', 1, 'cliente', 'hubspot', ?, ?)", (AGORA, AGORA)),
    "exclusao_sem_data_de_sync": ("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) VALUES ('pessoa', 1, 'cliente', 'hubspot', 'ontem', ?)", (AGORA,)),
    # exclusoes (0003)
    "exclusao_chave_em_pessoa": ("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em, empresa_chave) VALUES ('pessoa', 1, 'cliente', 'hubspot', ?, ?, 'alfa')", (AGORA, AGORA)),
    "exclusao_chave_vazia": ("INSERT INTO exclusoes (tipo, empresa, motivo, fonte, sincronizada_em, criada_em, empresa_chave) VALUES ('empresa', 'Alfa', 'cliente', 'hubspot', ?, ?, ' ')", (AGORA, AGORA)),
    "exclusao_hubspot_id_vazio": ("INSERT INTO exclusoes (tipo, empresa, motivo, fonte, sincronizada_em, criada_em, hubspot_id) VALUES ('empresa', 'Alfa', 'cliente', 'hubspot', ?, ?, '')", (AGORA, AGORA)),
    # sincronizacoes_exclusoes (0003)
    "sincronizacao_sem_empresas": ("INSERT INTO sincronizacoes_exclusoes (fonte, sincronizada_em, empresas_lidas, negocios_lidos, exclusoes_gravadas, chamadas) VALUES ('hubspot', ?, 0, 0, 0, 1)", (AGORA,)),
    "sincronizacao_data_fora_de_iso": ("INSERT INTO sincronizacoes_exclusoes (fonte, sincronizada_em, empresas_lidas, negocios_lidos, exclusoes_gravadas, chamadas) VALUES ('hubspot', 'hoje', 5, 0, 0, 1)", ()),
    "sincronizacao_negativa": ("INSERT INTO sincronizacoes_exclusoes (fonte, sincronizada_em, empresas_lidas, negocios_lidos, exclusoes_gravadas, chamadas) VALUES ('hubspot', ?, 5, -1, 0, 1)", (AGORA,)),
    # hubspot_abordagens (0003)
    "hubspot_abordagem_estado": ("INSERT INTO hubspot_abordagens (pessoa_id, lista_id, estado, iniciada_em, atualizada_em) VALUES (1, 1, 'quase', ?, ?)", (AGORA, AGORA)),
    "hubspot_abordagem_contato_ok_sem_id": ("INSERT INTO hubspot_abordagens (pessoa_id, lista_id, estado, iniciada_em, atualizada_em) VALUES (1, 1, 'contato_ok', ?, ?)", (AGORA, AGORA)),
    "hubspot_abordagem_negocio_ok_sem_id": ("INSERT INTO hubspot_abordagens (pessoa_id, lista_id, estado, contato_id, contato_criado, iniciada_em, atualizada_em) VALUES (1, 1, 'negocio_ok', '11', 1, ?, ?)", (AGORA, AGORA)),
    "hubspot_abordagem_criado_bool": ("INSERT INTO hubspot_abordagens (pessoa_id, lista_id, estado, contato_id, contato_criado, iniciada_em, atualizada_em) VALUES (1, 1, 'contato_ok', '11', 2, ?, ?)", (AGORA, AGORA)),
    "hubspot_abordagem_atualizada_antes": ("INSERT INTO hubspot_abordagens (pessoa_id, lista_id, estado, iniciada_em, atualizada_em) VALUES (1, 1, 'iniciada', ?, '2020-01-01T00:00:00Z')", (AGORA,)),
    # consultas (0004): id estável do registro
    "consulta_registro_id_maiusculo": ("INSERT INTO consultas (fonte, texto, registro_id, criada_em) VALUES ('manual', 't', 'Dusp-1', ?)", (AGORA,)),
    "consulta_registro_id_espaco": ("INSERT INTO consultas (fonte, texto, registro_id, criada_em) VALUES ('manual', 't', 'dusp 1', ?)", (AGORA,)),
    "consulta_critica_bool": ("INSERT INTO consultas (fonte, texto, critica, criada_em) VALUES ('manual', 't', 2, ?)", (AGORA,)),
    # cota_uso (0004)
    "cota_mes_fora_do_formato": ("INSERT INTO cota_uso (fonte, mes, chamadas, atualizada_em) VALUES ('brave_search', '11/2026', 1, ?)", (AGORA,)),
    "cota_chamadas_negativas": ("INSERT INTO cota_uso (fonte, mes, chamadas, atualizada_em) VALUES ('brave_search', '2026-11', -1, ?)", (AGORA,)),
    "cota_data_fora_de_iso": ("INSERT INTO cota_uso (fonte, mes, chamadas, atualizada_em) VALUES ('brave_search', '2026-11', 1, 'hoje')", ()),
    # sondagem_consulta (0004)
    "sondagem_perfis_acima_dos_resultados": (SONDAGEM.format(perfis=5, saturada=0, parada="'fim'"), ()),
    "sondagem_saturada_sem_teto": (SONDAGEM.format(perfis=1, saturada=1, parada="'fim'"), ()),
    "sondagem_teto_sem_saturada": (SONDAGEM.format(perfis=1, saturada=0, parada="'teto'"), ()),
    "sondagem_parada_desconhecida": (SONDAGEM.format(perfis=1, saturada=0, parada="'cansou'"), ()),
    # pessoa_lista
    "lista_status": ("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (1, 1, 'ativo', ?)", (AGORA,)),
    "lista_descartado_sem_motivo": ("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (1, 1, 'descartado', ?)", (AGORA,)),
    "lista_estacionado_sem_motivo": ("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (1, 1, 'estacionado', ?)", (AGORA,)),
    "lista_pausado_sem_motivo": ("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (1, 1, 'pausado', ?)", (AGORA,)),
    "lista_a_confirmar_sem_motivo": ("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (1, 1, 'a_confirmar', ?)", (AGORA,)),
    "lista_candidato_com_motivo": ("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, motivo, atualizado_em) VALUES (1, 1, 'candidato', 'cliente', ?)", (AGORA,)),
    # pessoa_lista: abordagem (0002). Data e id do HubSpot só andam juntos.
    "lista_abordado_sem_hubspot_id": ("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, abordado_em, atualizado_em) VALUES (1, 1, 'confirmado', ?, ?)", (AGORA, AGORA)),
    "lista_hubspot_id_sem_abordado": ("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, hubspot_id, atualizado_em) VALUES (1, 1, 'confirmado', 'hs-1', ?)", (AGORA,)),
    "lista_hubspot_id_vazio": ("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, abordado_em, hubspot_id, atualizado_em) VALUES (1, 1, 'confirmado', ?, '  ', ?)", (AGORA, AGORA)),
    "lista_abordado_fora_de_iso": ("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, abordado_em, hubspot_id, atualizado_em) VALUES (1, 1, 'confirmado', '13/11/2026', 'hs-1', ?)", (AGORA,)),
    # conferencias (0005)
    "conferencia_tipo": ("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, criada_em) VALUES (1, 1, '2026-11-13', 'olhar', 1, ?)", (AGORA,)),
    "conferencia_estado": ("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, estado, criada_em) VALUES (1, 1, '2026-11-13', 'confirmar', 1, 'feita', ?)", (AGORA,)),
    "conferencia_data_com_hora": ("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, criada_em) VALUES (1, 1, ?, 'confirmar', 1, ?)", (AGORA, AGORA)),
    "conferencia_ordem_zero": ("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, criada_em) VALUES (1, 1, '2026-11-13', 'confirmar', 0, ?)", (AGORA,)),
    "conferencia_tentativas_negativas": ("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, tentativas, criada_em) VALUES (1, 1, '2026-11-13', 'confirmar', 1, -1, ?)", (AGORA,)),
    "conferencia_pendente_com_resultado": ("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, resultado, criada_em) VALUES (1, 1, '2026-11-13', 'confirmar', 1, 'confere', ?)", (AGORA,)),
    "conferencia_concluida_sem_data": ("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, estado, resultado, criada_em) VALUES (1, 1, '2026-11-13', 'confirmar', 1, 'conferida', 'confere', ?)", (AGORA,)),
    "conferencia_estado_sem_resultado_certo": ("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, estado, resultado, criada_em, conferida_em) VALUES (1, 1, '2026-11-13', 'confirmar', 1, 'conferida', 'inconclusivo', ?, ?)", (AGORA, AGORA)),
    "conferencia_nao_aberta_com_confere": ("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, estado, resultado, criada_em, conferida_em) VALUES (1, 1, '2026-11-13', 'confirmar', 1, 'nao_aberta', 'confere', ?, ?)", (AGORA, AGORA)),
    "conferencia_resultado_fora_do_vocabulario": ("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, estado, resultado, criada_em, conferida_em) VALUES (1, 1, '2026-11-13', 'confirmar', 1, 'conferida', 'talvez', ?, ?)", (AGORA, AGORA)),
    "conferencia_antes_da_criacao": ("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, estado, resultado, criada_em, conferida_em) VALUES (1, 1, '2026-11-13', 'confirmar', 1, 'conferida', 'confere', ?, '2020-01-01T00:00:00Z')", (AGORA,)),
    "conferencia_pessoa_inexistente": ("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, criada_em) VALUES (999, 1, '2026-11-13', 'confirmar', 1, ?)", (AGORA,)),
    "pessoa_descartado_com_motivo_novo_de_pausa": (PESSOA, ("pausado", "so_pos")),
    # enriquecimento (0007)
    "enriquecimento_tentativas_negativas": ("INSERT INTO enriquecimentos (pessoa_id, tentativas, desfecho, rodada_id, avaliado_em) VALUES (1, -1, 'abaixo_do_criterio', 1, ?)", (AGORA,)),
    "enriquecimento_desfecho": ("INSERT INTO enriquecimentos (pessoa_id, desfecho, rodada_id, avaliado_em) VALUES (1, 'talvez', 1, ?)", (AGORA,)),
    "enriquecimento_teto_sem_tentativa": ("INSERT INTO enriquecimentos (pessoa_id, tentativas, desfecho, rodada_id, avaliado_em) VALUES (1, 0, 'teto_de_tentativas', 1, ?)", (AGORA,)),
    "campo_fora_do_vocabulario": ("INSERT INTO campos_enriquecimento (pessoa_id, campo, estado, valor, origem, rodada_id, avaliado_em) VALUES (1, 'religiao', 'coberto', 'x', 'regra', 1, ?)", (AGORA,)),
    "campo_coberto_sem_valor": ("INSERT INTO campos_enriquecimento (pessoa_id, campo, estado, origem, rodada_id, avaliado_em) VALUES (1, 'papel', 'coberto', 'derivado', 1, ?)", (AGORA,)),
    "campo_nao_coberto_com_valor": ("INSERT INTO campos_enriquecimento (pessoa_id, campo, estado, valor, origem, motivo, rodada_id, avaliado_em) VALUES (1, 'pais', 'nao_coberto', 'BR', 'regra', 'x', 1, ?)", (AGORA,)),
    "campo_nao_coberto_sem_motivo": ("INSERT INTO campos_enriquecimento (pessoa_id, campo, estado, origem, rodada_id, avaliado_em) VALUES (1, 'pais', 'nao_coberto', 'regra', 1, ?)", (AGORA,)),
    "campo_literal_sem_termo": ("INSERT INTO campos_enriquecimento (pessoa_id, campo, estado, valor, origem, rodada_id, avaliado_em) VALUES (1, 'curso', 'coberto', 'direito', 'regra', 1, ?)", (AGORA,)),
    "campo_literal_derivado": ("INSERT INTO campos_enriquecimento (pessoa_id, campo, estado, valor, termo, origem, rodada_id, avaliado_em) VALUES (1, 'ano', 'coberto', '1990', '1990', 'derivado', 1, ?)", (AGORA,)),
    "campo_nivel_fora": ("INSERT INTO campos_enriquecimento (pessoa_id, campo, estado, valor, origem, rodada_id, avaliado_em) VALUES (1, 'nivel', 'coberto', 'tecnico', 'regra', 1, ?)", (AGORA,)),
    "campo_pais_minusculo": ("INSERT INTO campos_enriquecimento (pessoa_id, campo, estado, valor, origem, rodada_id, avaliado_em) VALUES (1, 'pais', 'coberto', 'br', 'regra', 1, ?)", (AGORA,)),
    "campo_ano_com_letra": ("INSERT INTO campos_enriquecimento (pessoa_id, campo, estado, valor, termo, origem, rodada_id, avaliado_em) VALUES (1, 'ano', 'coberto', '19x0', '19x0', 'regra', 1, ?)", (AGORA,)),
    "campo_escola_outra": ("INSERT INTO campos_enriquecimento (pessoa_id, campo, estado, valor, termo, origem, rodada_id, avaliado_em) VALUES (1, 'escola', 'coberto', 'puc', 'PUC', 'regra', 1, ?)", (AGORA,)),
    "formacao_pos_que_qualifica": ("INSERT INTO formacoes (pessoa_id, rodada_id, trecho, nivel, origem, qualifica, coletada_em) VALUES (1, 1, 't', 'mestrado', 'regra', 1, ?)", (AGORA,)),
    "formacao_pos_sem_motivo": ("INSERT INTO formacoes (pessoa_id, rodada_id, trecho, nivel, origem, qualifica, coletada_em) VALUES (1, 1, 't', 'pos', 'regra', 0, ?)", (AGORA,)),
    "formacao_graduacao_com_motivo": ("INSERT INTO formacoes (pessoa_id, rodada_id, trecho, nivel, origem, qualifica, motivo, coletada_em) VALUES (1, 1, 't', 'graduacao', 'regra', 1, 'so_pos', ?)", (AGORA,)),
    "formacao_nivel_fora": ("INSERT INTO formacoes (pessoa_id, rodada_id, trecho, nivel, origem, qualifica, coletada_em) VALUES (1, 1, 't', 'tecnico', 'regra', 0, ?)", (AGORA,)),
    "formacao_trecho_vazio": ("INSERT INTO formacoes (pessoa_id, rodada_id, trecho, nivel, origem, qualifica, coletada_em) VALUES (1, 1, ' ', 'graduacao', 'regra', 1, ?)", (AGORA,)),
    "resposta_ia_desfecho": ("INSERT INTO respostas_ia (pessoa_id, rodada_id, desfecho, resposta_bruta, criada_em) VALUES (1, 1, 'otima', '{}', ?)", (AGORA,)),
    "resposta_ia_tokens_negativos": ("INSERT INTO respostas_ia (pessoa_id, rodada_id, desfecho, resposta_bruta, tokens_entrada, criada_em) VALUES (1, 1, 'recebida', '{}', -1, ?)", (AGORA,)),
    "enriquecimento_desfecho_so_pos_sem_prefixo": ("INSERT INTO enriquecimentos (pessoa_id, desfecho, rodada_id, avaliado_em) VALUES (1, 'so_pos', 1, ?)", (AGORA,)),
    "lapide_motivo_fora": ("INSERT INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES (?, 1, 'outro_curso', ?)", ("e" * 64, AGORA)),
    "resposta_ia_valida_sem_corpo": ("INSERT INTO respostas_ia (pessoa_id, rodada_id, desfecho, criada_em) VALUES (1, 1, 'valida', ?)", (AGORA,)),
    # elegibilidade_lista e transicoes_elegibilidade (0008)
    "elegibilidade_situacao_fora": ("INSERT INTO elegibilidade_lista (pessoa_id, lista_id, situacao, rodada_id, avaliada_em) VALUES (1, 1, 'sumida', 1, ?)", (AGORA,)),
    "elegibilidade_vetada_sem_motivo": ("INSERT INTO elegibilidade_lista (pessoa_id, lista_id, situacao, rodada_id, avaliada_em) VALUES (1, 1, 'vetada', 1, ?)", (AGORA,)),
    "elegibilidade_elegivel_com_motivo": ("INSERT INTO elegibilidade_lista (pessoa_id, lista_id, situacao, motivo, rodada_id, avaliada_em) VALUES (1, 1, 'elegivel', 'cliente', 1, ?)", (AGORA,)),
    "elegibilidade_fora_do_recorte_com_veto": ("INSERT INTO elegibilidade_lista (pessoa_id, lista_id, situacao, motivo, rodada_id, avaliada_em) VALUES (1, 1, 'fora_do_recorte', 'cliente', 1, ?)", (AGORA,)),
    "elegibilidade_disparados_objeto": ("INSERT INTO elegibilidade_lista (pessoa_id, lista_id, situacao, disparados, rodada_id, avaliada_em) VALUES (1, 1, 'elegivel', '{}', 1, ?)", (AGORA,)),
    "transicao_elegibilidade_para": ("INSERT INTO transicoes_elegibilidade (pessoa_id, lista_id, para, rodada_id, em) VALUES (1, 1, 'sumida', 1, ?)", (AGORA,)),
    # contatos_pessoa (0009)
    "contato_tipo_fora": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('linkedin_slug', 'p', 'fax', '+5511987654321', 'fonte_publica', '2026-11-12')", ()),
    "contato_tipo_chave_fora": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('cvm', 'p', 'email', 'a@exemplo.invalid', 'fonte_publica', '2026-11-12')", ()),
    "contato_origem_fora": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('linkedin_slug', 'p', 'email', 'a@exemplo.invalid', 'apollo', '2026-11-12')", ()),
    "contato_email_maiusculo": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('linkedin_slug', 'p', 'email', 'A@exemplo.invalid', 'fonte_publica', '2026-11-12')", ()),
    "contato_email_sem_arroba": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('linkedin_slug', 'p', 'email', 'exemplo.invalid', 'fonte_publica', '2026-11-12')", ()),
    "contato_email_com_espaco": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('linkedin_slug', 'p', 'email', 'a b@exemplo.invalid', 'fonte_publica', '2026-11-12')", ()),
    "contato_telefone_sem_mais": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('linkedin_slug', 'p', 'telefone', '5511987654321', 'fonte_publica', '2026-11-12')", ()),
    "contato_telefone_formatado": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('linkedin_slug', 'p', 'telefone', '+55 11 98765-4321', 'fonte_publica', '2026-11-12')", ()),
    "contato_telefone_curto": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('linkedin_slug', 'p', 'telefone', '+551234', 'fonte_publica', '2026-11-12')", ()),
    "contato_conexoes_com_telefone": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('linkedin_slug', 'p', 'telefone', '+5511987654321', 'export_gaba_conexoes', '2026-11-12')", ()),
    "contato_mensagens_com_email": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('linkedin_slug', 'p', 'email', 'a@exemplo.invalid', 'export_gaba_mensagens', '2026-11-12')", ()),
    "contato_data_fora": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('linkedin_slug', 'p', 'email', 'a@exemplo.invalid', 'fonte_publica', '12/11/2026')", ()),
    "contato_chave_vazia": ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) VALUES ('linkedin_slug', '', 'email', 'a@exemplo.invalid', 'fonte_publica', '2026-11-12')", ()),
    # empresas, dados_empresa, empresa_lista, vinculos e levantamentos (0010)
    "empresa_tipo_chave_fora": (EMPRESA.format(tipo="'cnpj'", chave="'x'", fraca=0, origem="'warm_leads'"), ()),
    "empresa_chave_com_maiuscula": (EMPRESA.format(tipo="'dominio'", chave="'Alfa.invalid'", fraca=0, origem="'warm_leads'"), ()),
    "empresa_chave_vazia": (EMPRESA.format(tipo="'dominio'", chave="' '", fraca=0, origem="'warm_leads'"), ()),
    "empresa_nome_sem_chave_fraca": (EMPRESA.format(tipo="'nome'", chave="'beta'", fraca=0, origem="'warm_leads'"), ()),
    "empresa_dominio_como_fraca": (EMPRESA.format(tipo="'dominio'", chave="'beta.invalid'", fraca=1, origem="'warm_leads'"), ()),
    "empresa_origem_fora": (EMPRESA.format(tipo="'nome'", chave="'beta'", fraca=1, origem="'planilha'"), ()),
    "dados_empresa_prioridade_fora": (DADOS.format(prioridade="'P4'", rotulo="'sem_rotulo'", sinais="'{}'", hash_="'" + "a" * 64 + "'"), ()),
    "dados_empresa_rotulo_fora": (DADOS.format(prioridade="'P1'", rotulo="'vip'", sinais="'{}'", hash_="'" + "a" * 64 + "'"), ()),
    "dados_empresa_sinais_lista": (DADOS.format(prioridade="'P1'", rotulo="'sem_rotulo'", sinais="'[]'", hash_="'" + "a" * 64 + "'"), ()),
    "dados_empresa_hash_curto": (DADOS.format(prioridade="'P1'", rotulo="'sem_rotulo'", sinais="'{}'", hash_="'abc'"), ()),
    "dados_empresa_data_fora": ("INSERT INTO dados_empresa (empresa_id, lista_id, fonte, rodada_id, arquivo, linha, levantado_em, prioridade, rotulo, sinais, conteudo_hash, importado_em) VALUES (1, 2, 'sales_navigator', 1, 'a.csv', 2, '13/11/2026', 'P1', 'sem_rotulo', '{}', ?, ?)", ("b" * 64, AGORA)),
    "empresa_lista_rotulo_fora": ("INSERT INTO empresa_lista (empresa_id, lista_id, rotulo, prioridade, dados_id, entrou_em, atualizada_em) VALUES (1, 1, 'vip', 'P1', 1, ?, ?)", (AGORA, AGORA)),
    "empresa_lista_prioridade_fora": ("INSERT INTO empresa_lista (empresa_id, lista_id, rotulo, prioridade, dados_id, entrou_em, atualizada_em) VALUES (1, 1, 'sem_rotulo', 'P9', 1, ?, ?)", (AGORA, AGORA)),
    "empresa_lista_atualizada_antes_de_entrar": ("INSERT INTO empresa_lista (empresa_id, lista_id, rotulo, prioridade, dados_id, entrou_em, atualizada_em) VALUES (1, 1, 'sem_rotulo', 'P1', 1, ?, '2020-01-01T00:00:00Z')", (AGORA,)),
    "vinculo_inicio_fora": ("INSERT INTO vinculos (pessoa_id, empresa_id, inicio, fonte, visto_em) VALUES (1, 1, 'há 2 anos', 'cowork', ?)", (AGORA,)),
    "vinculo_ate_antes_de_visto": ("INSERT INTO vinculos (pessoa_id, empresa_id, fonte, visto_em, ate) VALUES (1, 1, 'cowork', ?, '2020-01-01T00:00:00Z')", (AGORA,)),
    "levantamento_tres_vagas": (LEVANTAMENTO.format(vagas=3, estado="'pendente'", achadas="NULL", concluido="NULL"), (AGORA,)),
    "levantamento_estado_fora": (LEVANTAMENTO.format(vagas=2, estado="'feito'", achadas=1, concluido="'" + AGORA + "'"), (AGORA,)),
    "levantamento_pendente_com_resultado": (LEVANTAMENTO.format(vagas=2, estado="'pendente'", achadas=1, concluido="NULL"), (AGORA,)),
    "levantamento_concluido_sem_achadas": (LEVANTAMENTO.format(vagas=2, estado="'concluido'", achadas=0, concluido="'" + AGORA + "'"), (AGORA,)),
    "levantamento_sem_resultado_com_achadas": (LEVANTAMENTO.format(vagas=2, estado="'sem_resultado'", achadas=1, concluido="'" + AGORA + "'"), (AGORA,)),
    "levantamento_achadas_acima_das_vagas": (LEVANTAMENTO.format(vagas=1, estado="'concluido'", achadas=2, concluido="'" + AGORA + "'"), (AGORA,)),
    # transicoes_lista (0002)
    "transicao_lista_evento": ("INSERT INTO transicoes_lista (pessoa_id, lista_id, evento, para, em) VALUES (1, 1, 'mudou', 'confirmado', ?)", (AGORA,)),
    "transicao_lista_para": ("INSERT INTO transicoes_lista (pessoa_id, lista_id, evento, para, em) VALUES (1, 1, 'status', 'sumido', ?)", (AGORA,)),
    "transicao_lista_abordagem_sem_hubspot_id": ("INSERT INTO transicoes_lista (pessoa_id, lista_id, evento, para, em) VALUES (1, 1, 'abordagem', 'confirmado', ?)", (AGORA,)),
}


@pytest.fixture
def base(conn):
    inserir_pessoa(conn)
    inserir_consulta(conn)
    conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
                 "VALUES ('descoberta', 'em_andamento', 'x', '{}', 'v', 1, ?)", (AGORA,))
    # Série (1, 2), para a sondagem_consulta; os casos da série usam (1, 1) livre.
    inserir_consulta(conn, texto="segunda consulta sintética")
    conn.execute("INSERT INTO rodada_consulta (rodada_id, consulta_id, status) VALUES (1, 2, 'ok')")
    conn.execute(EMPRESA.format(tipo="'nome'", chave="'alfa'", fraca=1, origem="'warm_leads'").replace("'Beta', 'beta'", "'Alfa', 'alfa'"))
    conn.execute(DADOS.format(prioridade="'P1'", rotulo="'sem_rotulo'", sinais="'{}'", hash_="'" + "c" * 64 + "'"))
    conn.execute("INSERT INTO empresa_lista (empresa_id, lista_id, rotulo, prioridade, dados_id, entrou_em, atualizada_em) "
                 "VALUES (1, 2, 'sem_rotulo', 'P1', 1, ?, ?)", (AGORA, AGORA))
    return conn


def test_empresa_valida_e_aceita(base):
    # Controle positivo dos casos da 0010: as formas coerentes gravam.
    base.execute(EMPRESA.format(tipo="'dominio'", chave="'beta.invalid'", fraca=0, origem="'warm_leads'"))
    base.execute("INSERT INTO vinculos (pessoa_id, empresa_id, inicio, fonte, visto_em) VALUES (1, 1, '2024-03', 'cowork', ?)",
                 (AGORA,))
    base.execute(LEVANTAMENTO.format(vagas=2, estado="'concluido'", achadas=2, concluido="'" + AGORA + "'"), (AGORA,))
    assert base.execute("SELECT count(*) FROM empresas").fetchone()[0] == 2


@pytest.mark.parametrize("nome", sorted(CASOS))
def test_check_recusa(base, nome):
    sql, parametros = CASOS[nome]
    with pytest.raises(ErroIntegridade):
        base.execute(sql, parametros)


def test_todo_check_tem_caso_negativo(conn):
    # Cada tabela do esquema com CHECK aparece em pelo menos um caso.
    tabelas = [r[0] for r in conn.execute(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND sql LIKE '%CHECK%'")]
    sqls = " ".join(sql for sql, _ in CASOS.values())
    for tabela in tabelas:
        assert f"INTO {tabela} " in sqls or f"INTO {tabela}(" in sqls, tabela


def test_sondagem_valida_e_aceita(base):
    # Controle positivo: a mesma linha com valores coerentes grava.
    base.execute(SONDAGEM.format(perfis=2, saturada=1, parada="'teto'"))


def test_contato_valido_e_aceito(base):
    # Controle positivo dos casos de contatos_pessoa: as formas normalizadas gravam.
    for tipo, valor, origem in (("email", "fulana.exemplo+crm@exemplo.invalid", "export_gaba_conexoes"),
                                ("telefone", "+5511987654321", "export_gaba_mensagens"),
                                ("telefone", "+442079460958", "fonte_publica")):
        base.execute("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em, rodada_id) "
                     "VALUES ('linkedin_slug', 'perfil-sintetico', ?, ?, ?, '2026-11-12', 1)", (tipo, valor, origem))
    assert base.execute("SELECT count(*) FROM contatos_pessoa").fetchone()[0] == 3


@pytest.mark.parametrize("nome", sorted(n for n in CASOS if n.startswith(("dados_empresa_", "levantamento_"))))
def test_casos_da_0010_falham_so_pelo_valor_proibido(base, nome):
    # O caso troca um valor só: com o valor certo, a mesma linha grava.
    certo = {
        "dados_empresa_prioridade_fora": DADOS.format(prioridade="'P2'", rotulo="'sem_rotulo'", sinais="'{}'", hash_="'" + "a" * 64 + "'"),
        "dados_empresa_rotulo_fora": DADOS.format(prioridade="'P1'", rotulo="'ex_cliente'", sinais="'{}'", hash_="'" + "a" * 64 + "'"),
        "dados_empresa_sinais_lista": DADOS.format(prioridade="'P1'", rotulo="'sem_rotulo'", sinais="'{}'", hash_="'" + "a" * 64 + "'"),
        "dados_empresa_hash_curto": DADOS.format(prioridade="'P1'", rotulo="'sem_rotulo'", sinais="'{}'", hash_="'" + "d" * 64 + "'"),
        "dados_empresa_data_fora": CASOS["dados_empresa_data_fora"][0].replace("'13/11/2026'", "'2026-11-13'"),
    }
    if nome == "dados_empresa_data_fora":
        base.execute(certo[nome], CASOS[nome][1])
    elif nome in certo:
        base.execute(certo[nome])
    else:
        base.execute(LEVANTAMENTO.format(vagas=2, estado="'pendente'", achadas="NULL", concluido="NULL"), (AGORA,))
