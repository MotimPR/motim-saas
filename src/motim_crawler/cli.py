"""CLI: ``python -m motim_crawler <comando>``.

Todo comando roda em simulação por padrão. Gravar exige ``--apply``.

Códigos de saída:
  0 ok
  1 falha (rodada abortada, erro inesperado)
  2 argumento inválido
  3 banco ausente ou em versão errada
  4 trava ocupada (outra rodada)
  5 rodada parcial
  6 saude verificar: problema achado e avisado (alerta entregue ou já enviado na janela)
  130 interrompida (Ctrl+C)
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import time
from collections import Counter
from collections.abc import Callable, Mapping
from datetime import date, timedelta
from pathlib import Path
from typing import TextIO

from motim_crawler import __version__
from motim_crawler.abordagem import AbordagemRecusada, gravar_abordagem, marcar_abordado
from motim_crawler.adaptadores import AdaptadorFonte, CargaEncoding, CargaIndisponivel, CargaLayout, CargaTruncada
from motim_crawler.agenda import ErroAgenda, Instalacao, comandos_de_registro, gerar as gerar_agenda
from motim_crawler.agenda_config import (
    ALERTA_RESERVA,
    SAUDE_RESERVA,
    ErroConfigAgenda,
    carregar_config as carregar_config_agenda,
)
from motim_crawler.alerta import Alerta, Canais, FabricaSmtp, TransporteSlack, caminho_estado, entregar
from motim_crawler.arquivos import escrever_atomico
from motim_crawler.brave.cliente import FONTE as FONTE_BRAVE
from motim_crawler.brave.cliente import VARIAVEL_TOKEN as VARIAVEL_TOKEN_BRAVE
from motim_crawler.brave.cliente import AdaptadorBrave, ClienteBrave, ErroConfiguracaoBrave, token_do_ambiente
from motim_crawler.brave.descoberta import FonteBrave
from motim_crawler.brave.config import ConfigBrave, ErroConfigBrave
from motim_crawler.brave.config import carregar_config as carregar_config_brave
from motim_crawler.brave.cota import ControleCota
from motim_crawler.brave.sondagem import ErroSelecao, Sondagem, relatorio_markdown, selecionar
from motim_crawler.banco import (
    Conexao,
    ErroBanco,
    ErroDados,
    abrir,
    abrir_sem_conferir,
    contar_por_status,
    criar_ou_migrar,
    listar_migracoes,
    pendentes,
    simulacao,
    transacao,
)
from motim_crawler.ciclo import (
    CHAVE_CICLO,
    VARIAVEL_CICLO,
    Ciclo,
    Lancar,
    argv_base_padrao,
    caminho_trava_ciclo,
    lancar_sem_janela,
)
from motim_crawler.chave import chave_forte
from motim_crawler.config import RAIZ_REPOSITORIO, caminho_banco
from motim_crawler import contatos
from motim_crawler import cowork
from motim_crawler import dia_cowork
from motim_crawler import empresas
from motim_crawler.empresas import Fila
from motim_crawler.enriquecimento import IA_SEM_CHAVE, PAGINAS_DESLIGADAS
from motim_crawler.etapas import ETAPAS, TETO_CHAMADAS_PADRAO, fonte_ativa
from motim_crawler.fila import (
    LISTA_DIREITO_USP,
    LISTAS_EM_ORDEM,
    ForaDaLeva,
    MOTIVOS_DE_CONTEXTO,
    Lista,
    lista_pelo_codigo,
    bloqueio_por_exclusoes,
    carregar_para_fila,
    fila_de_abordagem,
    montar_leva_do_banco,
    ultima_sincronizacao_exclusoes,
)
from motim_crawler.higiene import higienizar
from motim_crawler.hubspot.abordagem import abordar_no_hubspot, planejar_abordagem
from motim_crawler.hubspot.cliente import ClienteHubSpot, ErroHubSpot
from motim_crawler.http import Transporte, chave_bem_formada, transporte_urllib
from motim_crawler.hubspot.config import ConfigHubSpot, ErroConfigHubSpot, carregar_config
from motim_crawler.hubspot.exclusoes import ErroSincronizacao, sincronizar_exclusoes
from motim_crawler.ia import VARIAVEL_TOKEN as VARIAVEL_TOKEN_IA, ClienteAnthropic, ErroConfiguracaoIA
from motim_crawler.ia_config import ErroConfigIA
from motim_crawler.ia_config import carregar_config as carregar_config_ia
from motim_crawler.importadores.config import ErroConfigImportadores, carregar_config as carregar_config_importadores
from motim_crawler.importadores.connections import AdaptadorConnections, ImportarConnections
from motim_crawler.importadores.cvm import AdaptadorCvm, ImportarCvm
from motim_crawler.importadores.mensagens import AdaptadorMensagens, dono_do_perfil
from motim_crawler.importadores.warm_leads import FONTE as FONTE_WARM_LEADS
from motim_crawler.importadores.warm_leads import AdaptadorWarmLeads, ImportarWarmLeads
from motim_crawler.lapide import SegredoAusente, segredo_do_ambiente
from motim_crawler import relacoes
from motim_crawler.motivos import Status
from motim_crawler.paginas.cliente import FONTE_PAGINA, ClientePaginas
from motim_crawler.paginas.config import ErroConfigPaginas
from motim_crawler.paginas.config import carregar_config as carregar_config_paginas
from motim_crawler.paginas.transporte import Transporte as TransportePaginas, transporte_urllib as transporte_paginas_urllib
from motim_crawler.registro import ErroRegistro, carregar_registro, pendentes_no_banco, sincronizar_registro
from motim_crawler.relogio import Relogio, agora_iso, iso, ler_iso, relogio_sistema
from motim_crawler import rodada as motor
from motim_crawler.saude import com_aviso_de_config, diagnosticar, diagnostico_sem_banco
from motim_crawler.trava import TravaBanco, TravaOcupada

SAIDA_OK = 0
SAIDA_FALHA = 1
SAIDA_ARGUMENTO = 2
SAIDA_BANCO = 3
SAIDA_TRAVA = 4
SAIDA_PARCIAL = 5
SAIDA_ALERTA = 6
SAIDA_INTERROMPIDA = 130


def _parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="motim_crawler", description="Crawler do banco de relacionamento da Motim.")
    p.add_argument("--db", help="caminho do banco SQLite (padrão: MOTIM_DB ou data/motim.db na raiz do clone)")
    p.add_argument("--config-hubspot", help="config do HubSpot (padrão: MOTIM_HUBSPOT_CONFIG ou config/hubspot.toml)")
    p.add_argument("--config-importadores",
                   help="config dos importadores (padrão: MOTIM_IMPORTADORES_CONFIG ou config/importadores.toml)")
    p.add_argument("--config-agenda",
                   help="config do ciclo, do verificador e da agenda (padrão: MOTIM_AGENDA_CONFIG ou config/agenda.toml)")
    p.add_argument("--version", action="version", version=__version__)
    sub = p.add_subparsers(dest="comando", required=True)

    init = sub.add_parser("init", help="cria o banco e aplica as migrações")
    init.add_argument("--apply", action="store_true", help="grava de verdade (sem isto, só simula)")

    sub.add_parser("status", help="mostra o estado do banco (só leitura)")

    rod = sub.add_parser("rodada", help="roda uma etapa")
    rod.add_argument("--etapa", required=True, choices=sorted(ETAPAS))
    rod.add_argument("--apply", action="store_true", help="grava e chama as fontes (sem isto, só simula)")
    rod.add_argument("--fonte", help="só esta fonte (fonte desligada só roda quando nomeada)")
    rod.add_argument("--lista", type=_codigo_lista,
                     help="código da lista (padrão: direito_usp; no gate, sem --lista, todas as listas)")
    rod.add_argument("--teto-chamadas", type=int, default=TETO_CHAMADAS_PADRAO)
    rod.add_argument("--config-paginas",
                     help="config das páginas fora do LinkedIn (padrão: MOTIM_PAGINAS_CONFIG ou config/paginas.toml)")
    rod.add_argument("--config-ia", help="config da IA, com o modelo (padrão: MOTIM_IA_CONFIG ou config/ia.toml)")
    rod.add_argument("--config-brave",
                     help="descoberta: config da Brave, com a cota do mês (padrão: MOTIM_BRAVE_CONFIG ou config/brave.toml)")
    rod.add_argument("--registro",
                     help="descoberta: registro de consultas (padrão: MOTIM_REGISTRO_CONSULTAS ou config/consultas.toml)")

    rep = sub.add_parser("repontuar", help="recalcula a nota de todos do zero")
    rep.add_argument("--apply", action="store_true", help="grava (sem isto, só simula)")

    abo = sub.add_parser("abordado", help="registra a abordagem de quem está confirmado")
    abo.add_argument("--pessoa", type=int, required=True, help="id da pessoa no banco local")
    abo.add_argument("--lista", required=True, type=_codigo_lista, help="código da lista (ex.: direito_usp, warm_leads)")
    origem = abo.add_mutually_exclusive_group(required=True)
    origem.add_argument("--hubspot-id", help="id do contato no HubSpot, criado fora do crawler")
    origem.add_argument("--criar-no-hubspot", action="store_true",
                        help="cria (ou reaproveita) o contato e o negócio no HubSpot pela API")
    abo.add_argument("--apply", action="store_true", help="grava e chama o HubSpot (sem isto, só simula)")

    son = sub.add_parser("sondar", help="F0: mede uma amostra de consultas da Brave (sem gravar pessoa)")
    son.add_argument("--lista", default="direito_usp", help="código da lista do registro (padrão: direito_usp)")
    son.add_argument("--consulta", action="append", default=[], metavar="ID",
                     help="id do registro; repetível. Sem ele, entra a amostra (pendentes primeiro)")
    son.add_argument("--amostra", type=int, help="consultas na amostra (padrão: config/brave.toml)")
    son.add_argument("--teto-chamadas", type=int, help="teto de chamadas da sondagem (padrão: config/brave.toml)")
    son.add_argument("--forcar", action="store_true",
                     help="roda também as consultas desligadas nomeadas em --consulta (fica gravado na rodada)")
    son.add_argument("--config-brave", help="config da Brave (padrão: MOTIM_BRAVE_CONFIG ou config/brave.toml)")
    son.add_argument("--registro", help="registro de consultas (padrão: MOTIM_REGISTRO_CONSULTAS ou config/consultas.toml)")
    son.add_argument("--apply", action="store_true", help="chama a Brave e grava a rodada (sem isto, só simula)")

    fon = sub.add_parser("fonte", help="liga ou desliga uma fonte (tabela fontes)")
    fon_sub = fon.add_subparsers(dest="acao_fonte", required=True)
    lig = fon_sub.add_parser("ligar", help="liga a fonte; a Brave também sincroniza o registro de consultas")
    lig.add_argument("codigo", help="código da fonte (ex.: brave_search)")
    lig.add_argument("--registro", help="registro de consultas (padrão: MOTIM_REGISTRO_CONSULTAS ou config/consultas.toml)")
    lig.add_argument("--apply", action="store_true", help="grava (sem isto, só mostra o que mudaria)")
    des = fon_sub.add_parser("desligar", help="desliga a fonte, com motivo")
    des.add_argument("codigo", help="código da fonte (ex.: brave_search)")
    des.add_argument("--motivo", required=True, help="por que a fonte fica desligada (gravado na tabela fontes)")
    des.add_argument("--apply", action="store_true", help="grava (sem isto, só mostra o que mudaria)")

    hub = sub.add_parser("hubspot", help="integração com o HubSpot")
    hub_sub = hub.add_subparsers(dest="acao_hubspot", required=True)
    sinc = hub_sub.add_parser("sincronizar-exclusoes",
                              help="lê do HubSpot clientes, ex-clientes e negociação aberta")
    sinc.add_argument("--apply", action="store_true",
                      help="grava as exclusões (sem isto, só lê o HubSpot e mostra os totais)")

    imp = sub.add_parser("importar", help="importa uma fonte de conjunto inteiro, de um arquivo local")
    imp_sub = imp.add_subparsers(dest="fonte_importacao", required=True)
    con = imp_sub.add_parser("connections", help="Connections.csv do export do LinkedIn do Gaba")
    con.add_argument("--arquivo", required=True, help="caminho do Connections.csv (guarde em data/, fora do git)")
    con.add_argument("--data-export", required=True, type=_data_iso, help="data do export, AAAA-MM-DD")
    con.add_argument("--mensagens", help="messages.csv do arquivo completo (opcional): só o telefone que a conexão "
                                         "mandou ao Gaba é guardado, nunca o texto (decisão 34)")
    dono = con.add_mutually_exclusive_group()
    dono.add_argument("--dono-url", help="URL do perfil do LinkedIn do dono do export (o Gaba), para ignorar as "
                                         "mensagens dele")
    dono.add_argument("--perfil", help="Profile.csv do mesmo arquivo, de onde sai a URL do dono (só a URL é lida)")
    con.add_argument("--apply", action="store_true", help="grava (sem isto, só simula numa cópia em memória)")
    cvm = imp_sub.add_parser("cvm", help="administradores e conselheiros do formulário de referência da CVM")
    cvm.add_argument("--pasta", required=True, help="pasta com o CSV extraído do zip da CVM (em data/)")
    cvm.add_argument("--ano", required=True, type=int, help="ano do formulário, AAAA")
    cvm.add_argument("--apply", action="store_true", help="grava (sem isto, só simula numa cópia em memória)")

    wl = imp_sub.add_parser("warm-leads", help="empresas-alvo dos warm leads (CSVs do guia do Sales Navigator)")
    wl.add_argument("--arquivo", required=True, action="append",
                    help="CSV do guia (repita para cada arquivo; os arquivos juntos são a base inteira da lista). "
                         "Guarde em data/, fora do git")
    wl.add_argument("--apply", action="store_true", help="grava (sem isto, só simula numa cópia em memória)")

    cic = sub.add_parser("ciclo", help="roda as etapas do dia em ordem, cada uma atrás da sua guarda")
    cic.add_argument("--apply", action="store_true",
                     help="roda as etapas e grava (sem isto, só avalia as guardas e mostra o plano)")

    sau = sub.add_parser("saude", help="verificador independente da rodada diária e alerta")
    sau_sub = sau.add_subparsers(dest="acao_saude", required=True)
    ver = sau_sub.add_parser("verificar", help="confere a última rodada ok do ciclo e alerta se passou do prazo ou falhou")
    ver.add_argument("--apply", action="store_true", help="manda o alerta (sem isto, só mostra o diagnóstico)")
    tes = sau_sub.add_parser("testar-alerta", help="manda uma mensagem de teste pelos canais do alerta")
    tes.add_argument("--apply", action="store_true", help="manda de verdade (sem isto, só mostra os canais)")

    age = sub.add_parser("agenda", help="tarefas do Agendador de Tarefas do Windows")
    age_sub = age.add_subparsers(dest="acao_agenda", required=True)
    ins = age_sub.add_parser("instalar",
                             help="escreve o lançador e o XML das duas tarefas (não registra nem executa nada)")
    ins.add_argument("--apply", action="store_true", help="escreve os arquivos (sem isto, só mostra o que escreveria)")
    ins.add_argument("--saida", help="pasta dos arquivos (padrão: data/agenda, ao lado do banco)")
    ins.add_argument("--pythonw", help="pythonw.exe do ambiente virtual (padrão: o do ambiente atual, no Windows)")
    ins.add_argument("--repo", help="raiz do repositório (padrão: esta cópia)")
    ins.add_argument("--usuario", help="DOMINIO\\usuario dono das tarefas (padrão: o usuário atual, no Windows)")
    cow = sub.add_parser("cowork", help="conferência perfil a perfil pelo Cowork, na conta do Gaba")
    cow_sub = cow.add_subparsers(dest="acao_cowork", required=True)
    ger = cow_sub.add_parser("gerar", help="gera a lista do dia (reconfirmações primeiro, depois novos)")
    ger.add_argument("--data", required=True, type=_data_iso, help="data da conferência, AAAA-MM-DD")
    ger.add_argument("--lista", type=_codigo_lista,
                     help="só esta lista (padrão: o dia com as duas listas, a direito_usp primeiro e a warm_leads "
                          "nas vagas que sobrarem)")
    ger.add_argument("--apply", action="store_true", help="grava a lista e o CSV em data/cowork/ (sem isto, só simula)")
    cim = cow_sub.add_parser("importar", help="importa o resultado do dia (perfis ou levantamento), tudo ou nada")
    cim.add_argument("--arquivo", required=True,
                     help="o CSV do dia (perfis ou levantamento, reconhecido pelo cabeçalho) preenchido pelo Cowork "
                          "e revisado pelo Gaba")
    cim.add_argument("--apply", action="store_true", help="grava (sem isto, só simula numa cópia em memória)")
    emp = sub.add_parser("empresas", help="empresas das listas guiadas pela empresa (só leitura)")
    emp_sub = emp.add_subparsers(dest="acao_empresas", required=True)
    efila = emp_sub.add_parser("fila", help="a fila de venda, de parceria ou de espera de uma lista, na ordem")
    efila.add_argument("--lista", type=_codigo_lista, default="warm_leads")
    efila.add_argument("--fila", choices=[f.value for f in Fila if f != Fila.NENHUMA], default=Fila.PARCERIA.value)
    return p


def _codigo_lista(texto: str) -> str:
    """Código da lista; aceita o traço ("warm-leads" vira "warm_leads")."""
    return lista_pelo_codigo(texto).codigo


def _data_iso(texto: str) -> date:
    if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", texto):
        raise argparse.ArgumentTypeError(f"data fora do formato AAAA-MM-DD: {texto!r}")
    try:
        return date.fromisoformat(texto)
    except ValueError:
        raise argparse.ArgumentTypeError(f"data inválida: {texto!r}") from None


def main(
    argv: list[str] | None = None,
    *,
    relogio: Relogio = relogio_sistema,
    adaptadores: Mapping[str, AdaptadorFonte] | None = None,
    saida: TextIO | None = None,
    transporte_hubspot: Transporte | None = None,
    transporte_brave: Transporte | None = None,
    dormir: Callable[[float], None] = time.sleep,
    transporte_paginas: TransportePaginas | None = None,
    monotonico: Callable[[], float] = time.monotonic,
    ambiente: Mapping[str, str] | None = None,
    transporte_slack: TransporteSlack | None = None,
    fabrica_smtp: FabricaSmtp | None = None,
    lancar_processo: Lancar | None = None,
    transporte_ia: Transporte | None = None,
) -> int:
    saida = saida or sys.stdout
    args = _parser().parse_args(argv)
    banco = caminho_banco(args.db)

    def dizer(texto: str) -> None:
        # Toda saída da CLI passa pelo higienizador: e-mail e telefone nunca
        # saem por aqui (decisão 34).
        print(higienizar(texto), file=saida)

    def config() -> ConfigHubSpot:
        return carregar_config(args.config_hubspot)

    def cliente() -> ClienteHubSpot:
        # Só aqui o token é lido; a simulação da abordagem nunca chega a isto.
        return ClienteHubSpot.do_ambiente(transporte=transporte_hubspot or transporte_urllib, dormir=dormir)

    try:
        if args.comando == "init":
            return _init(banco, args.apply, relogio, dizer)
        if args.comando == "status":
            return _status(banco, relogio, dizer, config())
        if args.comando == "empresas":
            return _empresas_fila(banco, args.lista, Fila(args.fila), dizer)
        if args.comando == "abordado" and args.criar_no_hubspot:
            return _abordado_no_hubspot(banco, args.pessoa, args.lista, args.apply, relogio, dizer, config(), cliente)
        if args.comando == "abordado":
            return _abordado(banco, args.pessoa, args.lista, args.hubspot_id, args.apply, relogio, dizer, config())
        if args.comando == "hubspot":
            return _sincronizar_exclusoes(banco, args.apply, relogio, dizer, config(), cliente)
        if args.comando == "sondar":
            return _sondar(banco, args, relogio, dizer, transporte_brave or transporte_urllib, dormir, monotonico)
        if args.comando == "importar":
            return _importar(banco, args, relogio, dizer)
        if args.comando == "fonte":
            return _fonte(banco, args, relogio, dizer)
        if args.comando == "cowork" and args.acao_cowork == "gerar":
            return _cowork_gerar(banco, args.data, args.lista, args.apply, relogio, dizer)
        if args.comando == "cowork":
            return _cowork_importar(banco, Path(args.arquivo), args.apply, relogio, dizer)
        if args.comando == "agenda":
            return _agenda(banco, args, relogio, dizer, os.environ if ambiente is None else ambiente)
        if args.comando == "ciclo":
            return _ciclo(banco, args, relogio, dizer, ambiente=os.environ if ambiente is None else ambiente,
                          monotonico=monotonico, dormir=dormir, lancar=lancar_processo or lancar_sem_janela)
        if args.comando == "saude":
            return _saude(banco, args, relogio, dizer, ambiente=os.environ if ambiente is None else ambiente,
                          monotonico=monotonico, transporte_slack=transporte_slack, fabrica_smtp=fabrica_smtp)
        marca = _marca_do_ciclo(os.environ if ambiente is None else ambiente)
        if args.comando == "repontuar":
            return _rodada(banco, "repontuar", args.apply, {**marca}, relogio, adaptadores or {}, dizer)
        parametros = {"fonte": args.fonte, "lista": args.lista or LISTA_DIREITO_USP.codigo,
                      "teto_chamadas": args.teto_chamadas, **marca}
        if args.etapa == "gate":
            # O gate só grava com exclusões frescas, pela mesma validade da fila.
            # Sem --lista, roda todas as listas (o ciclo diário roda assim).
            parametros = {"lista": args.lista, "horas_validade_exclusoes": config().exclusoes.horas_validade,
                          **marca}
        servicos = dict(adaptadores or {})
        if args.etapa == "descoberta" and FONTE_BRAVE not in servicos:
            _montar_brave(banco, servicos, parametros, args, os.environ if ambiente is None else ambiente,
                          transporte_brave, dormir, monotonico, dizer)
        if args.etapa == "enriquecimento":
            config_paginas = carregar_config_paginas(args.config_paginas)
            if not config_paginas.ligada:
                # Decisão 27: desligada até a F0. Sem cliente, nenhuma página
                # é pedida, nem com --fonte pagina_web; a etapa roda igual.
                servicos.pop(FONTE_PAGINA, None)
                parametros["paginas"] = PAGINAS_DESLIGADAS
                if args.fonte == FONTE_PAGINA:
                    dizer(f"aviso: --fonte {FONTE_PAGINA} sem efeito: a busca de páginas está desligada na "
                          "configuração (decisão 27, até a F0)")
            elif FONTE_PAGINA not in servicos:
                # Criar o cliente não faz pedido nenhum: a etapa só o usa com a
                # fonte ligada ou nomeada (--fonte pagina_web), e a simulação nunca.
                assert config_paginas.url_sobre is not None
                servicos[FONTE_PAGINA] = ClientePaginas(transporte_paginas or transporte_paginas_urllib,
                                                        url_sobre=config_paginas.url_sobre, dormir=dormir)
            if "ia" not in servicos:
                _montar_ia(servicos, parametros, args.config_ia, os.environ if ambiente is None else ambiente,
                           transporte_ia, dizer)
        return _rodada(banco, args.etapa, args.apply, parametros, relogio, servicos, dizer)
    except ErroBanco as exc:
        dizer(f"ERRO de banco: {exc}")
        return SAIDA_BANCO
    except TravaOcupada as exc:
        dizer(f"RECUSADO: {exc}")
        return SAIDA_TRAVA
    except SegredoAusente as exc:
        dizer(f"ERRO: {exc}")
        return SAIDA_FALHA
    except ErroConfigPaginas as exc:
        dizer(f"ERRO de configuração das páginas: {exc}")
        return SAIDA_FALHA
    except ErroConfigIA as exc:
        dizer(f"ERRO de configuração da IA: {exc}")
        return SAIDA_FALHA
    except ErroConfiguracaoIA as exc:
        # A mensagem nunca traz a chave.
        dizer(f"ERRO: {exc}")
        return SAIDA_FALHA
    except ErroConfigHubSpot as exc:
        dizer(f"ERRO de configuração do HubSpot: {exc}")
        return SAIDA_FALHA
    except ErroHubSpot as exc:
        # A mensagem do cliente não tem token nem dado pessoal.
        dizer(f"ERRO do HubSpot ({type(exc).__name__}): {exc}")
        return SAIDA_FALHA
    except (ErroConfigBrave, ErroRegistro) as exc:
        dizer(f"ERRO de configuração ({type(exc).__name__}): {exc}")
        return SAIDA_FALHA
    except ErroConfiguracaoBrave as exc:
        dizer(f"ERRO: {exc}")
        return SAIDA_FALHA
    except ErroSelecao as exc:
        dizer(f"RECUSADO: {exc}")
        return SAIDA_ARGUMENTO
    except ErroConfigImportadores as exc:
        dizer(f"ERRO de configuração dos importadores: {exc}")
        return SAIDA_FALHA
    except ErroConfigAgenda as exc:
        dizer(f"ERRO de configuração da agenda: {exc}")
        return SAIDA_FALHA


def _montar_brave(banco: Path, servicos: dict, parametros: dict, args: argparse.Namespace,
                  ambiente: Mapping[str, str], transporte: Transporte | None, dormir: Callable[[float], None],
                  monotonico: Callable[[], float], dizer) -> None:
    """Monta a fonte da Brave da etapa de descoberta (decisões 18 e 21).

    Só quando a fonte está ligada na tabela ``fontes`` (ou nomeada em
    ``--fonte``). Montar não chama nada: o adaptador nasce na execução, com o
    registro sincronizado e a cota do banco, e a simulação nunca o monta. Sem a
    chave, a descoberta pula as consultas da Brave com o motivo, sem erro
    fatal (``parametros["sem_adaptador"]``). Chave presente e mal formada é erro.
    """
    conn = abrir(banco, somente_leitura=True)
    try:
        ativa = fonte_ativa(conn, FONTE_BRAVE, args.fonte)
    finally:
        conn.close()
    if not ativa:
        return
    token = ambiente.get(VARIAVEL_TOKEN_BRAVE, "").strip()
    if not token:
        parametros["sem_adaptador"] = {FONTE_BRAVE: f"{VARIAVEL_TOKEN_BRAVE} não definido"}
        dizer(f"aviso: a fonte {FONTE_BRAVE} está ligada, mas {VARIAVEL_TOKEN_BRAVE} não está definido: "
              "a descoberta pula as consultas da Brave")
        return
    if not chave_bem_formada(token):
        raise ErroConfiguracaoBrave(f"{VARIAVEL_TOKEN_BRAVE} malformado (tem espaço ou caractere de controle)")
    config = carregar_config_brave(args.config_brave)
    registro = carregar_registro(args.registro)
    servicos[FONTE_BRAVE] = FonteBrave(token, config, registro, args.teto_chamadas,
                                       transporte=transporte or transporte_urllib, dormir=dormir,
                                       monotonico=monotonico)
    parametros["registro_versao"] = registro.versao
    parametros["cota_mensal_brave"] = config.cota_mensal


def _fonte(banco: Path, args: argparse.Namespace, relogio: Relogio, dizer) -> int:
    """Liga ou desliga uma fonte. Simula por padrão; com --apply, grava.

    Ligar a Brave também leva o registro de consultas para o banco, pelo mesmo
    ``sincronizar_registro`` da descoberta e da sondagem: é dele que a guarda
    do ciclo lê as consultas ativas.
    """
    ligar = args.acao_fonte == "ligar"
    registro = carregar_registro(args.registro) if ligar else None
    das_consultas = [c for c in registro.consultas if c.fonte == args.codigo] if registro else []
    motivo = None if ligar else args.motivo.strip()
    if not ligar and not motivo:
        dizer("RECUSADO: --motivo não pode ficar vazio")
        return SAIDA_ARGUMENTO

    def ler(conn: Conexao):
        return conn.execute("SELECT enabled, motivo_desligada FROM fontes WHERE codigo = ?", (args.codigo,)).fetchone()

    if not args.apply:
        conn = abrir(banco, somente_leitura=True)
        try:
            linha = ler(conn)
        finally:
            conn.close()
        if linha is None:
            dizer(f"RECUSADO: fonte desconhecida: {args.codigo!r}")
            return SAIDA_ARGUMENTO
        agora = "ligada" if linha["enabled"] else f"desligada ({linha['motivo_desligada']})"
        dizer(f"[simulação] fonte {args.codigo}: hoje {agora}; ficaria {'ligada' if ligar else 'desligada'}.")
        if das_consultas:
            dizer(f"[simulação] sincronizaria o registro versão {registro.versao}: "  # type: ignore[union-attr]
                  f"{len(das_consultas)} consulta(s) desta fonte, {sum(c.enabled for c in das_consultas)} ligada(s).")
        dizer("[simulação] nada gravado. Use --apply para gravar.")
        return SAIDA_OK

    with TravaBanco(banco):
        conn = abrir(banco)
        try:
            if ler(conn) is None:
                dizer(f"RECUSADO: fonte desconhecida: {args.codigo!r}")
                return SAIDA_ARGUMENTO
            if das_consultas:
                # Antes de ligar: se o registro não sincroniza, a fonte fica como estava.
                sincronizar_registro(conn, registro, agora_iso(relogio))  # type: ignore[arg-type]
            with transacao(conn):
                conn.execute("UPDATE fontes SET enabled = ?, motivo_desligada = ? WHERE codigo = ?",
                             (int(ligar), motivo, args.codigo))
        finally:
            conn.close()
    if das_consultas:
        dizer(f"registro versão {registro.versao} sincronizado: {len(das_consultas)} consulta(s) "  # type: ignore[union-attr]
              f"de {args.codigo}.")
    dizer(f"fonte {args.codigo} {'ligada' if ligar else 'desligada'}.")
    return SAIDA_OK


def _montar_ia(servicos: dict, parametros: dict, config_ia: str | None, ambiente: Mapping[str, str],
               transporte: Transporte | None, dizer) -> None:
    """Monta o cliente da IA da etapa de enriquecimento (decisão 25), com o modelo da configuração.

    Montar não chama nada: a etapa só chama a IA com ``--apply``, no caso
    ambíguo e dentro do teto de chamadas; a simulação nunca. Sem a chave, a
    etapa segue sem IA, o ambíguo fica pendente e a rodada grava o motivo
    (``"ia": IA_SEM_CHAVE``). Chave presente e mal formada é erro.
    """
    config = carregar_config_ia(config_ia)
    token = ambiente.get(VARIAVEL_TOKEN_IA, "").strip()
    if not token:
        parametros["ia"] = IA_SEM_CHAVE
        dizer(f"aviso: {VARIAVEL_TOKEN_IA} não definido: a etapa segue sem IA e o caso ambíguo fica pendente")
        return
    servicos["ia"] = ClienteAnthropic(token, modelo=config.modelo, transporte=transporte or transporte_urllib)
    parametros["ia_modelo_selo"] = config.selo


def _init(banco: Path, aplicar: bool, relogio: Relogio, dizer) -> int:
    if not aplicar:
        if banco.exists():
            conn = abrir_sem_conferir(banco)
            try:
                faltam = pendentes(conn)
            finally:
                conn.close()
        else:
            faltam = listar_migracoes()
            dizer(f"[simulação] criaria o banco em {banco}")
        nomes = ", ".join(m.nome for m in faltam) or "nenhuma"
        dizer(f"[simulação] migrações a aplicar: {nomes}. Use --apply para gravar.")
        return SAIDA_OK
    banco.parent.mkdir(parents=True, exist_ok=True)
    with TravaBanco(banco):
        antes, depois = criar_ou_migrar(banco)
        conn = abrir(banco)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
        finally:
            conn.close()
    dizer(f"banco em {banco}: esquema {antes} -> {depois}.")
    if orfas:
        dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
    return SAIDA_OK


def _status(banco: Path, relogio: Relogio, dizer, config: ConfigHubSpot) -> int:
    conn = abrir(banco, somente_leitura=True)
    try:
        por_status = contar_por_status(conn)
        total = conn.execute("SELECT count(*) FROM pessoas").fetchone()[0]
        dizer(f"banco: {banco}")
        dizer(f"pessoas: {total}")
        for status in Status:
            dizer(f"  {status.value}: {por_status.get(status.value, 0)}")
        soma = sum(por_status.values())
        dizer(f"total bate com a soma por status: {'sim' if soma == total else 'NÃO'} ({soma} de {total})")
        horas = config.exclusoes.horas_validade
        sincronizada = ultima_sincronizacao_exclusoes(conn)
        bloqueio = bloqueio_por_exclusoes(sincronizada, relogio(), horas)
        dizer(f"exclusões do HubSpot: última sincronização "
              f"{iso(sincronizada) if sincronizada else 'nenhuma'} (validade {horas} h)"
              + (f"; FILA BLOQUEADA: {bloqueio.value}" if bloqueio else ""))
        for lista in LISTAS_EM_ORDEM:
            if conn.execute("SELECT 1 FROM listas WHERE codigo = ?", (lista.codigo,)).fetchone() is None:
                continue
            na_lista = conn.execute(
                "SELECT pl.status, count(*) FROM pessoa_lista pl JOIN listas l ON l.id = pl.lista_id "
                "WHERE l.codigo = ? GROUP BY pl.status ORDER BY pl.status", (lista.codigo,)).fetchall()
            dizer(f"pessoas na lista {lista.codigo}: {sum(r[1] for r in na_lista)}"
                  + (" (" + ", ".join(f"{r[0]}={r[1]}" for r in na_lista) + ")" if na_lista else ""))
            camada = conn.execute(
                "SELECT e.situacao, count(*) FROM elegibilidade_lista e JOIN listas l ON l.id = e.lista_id "
                "WHERE l.codigo = ? GROUP BY e.situacao ORDER BY e.situacao", (lista.codigo,)).fetchall()
            dizer(f"terceira camada ({lista.codigo}, último gate): "
                  + (", ".join(f"{r[0]}={r[1]}" for r in camada) or "o gate ainda não rodou"))
            if not lista.guiada_por_empresa:
                dizer(_linha_contexto(conn, lista.codigo))
            fila = fila_de_abordagem(conn, lista, relogio=relogio, horas_validade_exclusoes=horas)
            dizer(f"fila de abordagem ({lista.codigo}): {len(fila)}")
            leva = montar_leva_do_banco(conn, lista, relogio=relogio, horas_validade_exclusoes=horas)
            fora = {razao: sum(1 for _, r in leva.ficam if r == razao) for razao in ForaDaLeva}
            rotulo_leva = "próxima leva" if lista == LISTA_DIREITO_USP else f"próxima leva ({lista.codigo})"
            dizer(f"{rotulo_leva}: {len(leva.entram)} (ficam para depois: "
                  f"{fora[ForaDaLeva.TETO_EMPRESA]} pelo teto por empresa, {fora[ForaDaLeva.SEM_EMPRESA]} sem empresa)")
        for linha in _linhas_empresas(conn):
            dizer(linha)
        presentes, encerradas = relacoes.contar(conn)
        dizer(f"relações conhecidas (1º grau do Gaba, pelo export): {presentes} valendo, {encerradas} encerradas")
        guardados = contatos.contar(conn)
        dizer(f"contatos guardados (decisão 34, só contagem): {guardados[contatos.TIPO_EMAIL]} e-mail(s), "
              f"{guardados[contatos.TIPO_TELEFONE]} telefone(s)")
        abertas = conn.execute("SELECT count(*) FROM rodadas WHERE status = 'em_andamento'").fetchone()[0]
        dizer(f"rodadas em andamento: {abertas}")
        ultima_ok = conn.execute(
            "SELECT max(terminada_em) FROM rodadas WHERE status = 'ok' AND etapa = 'descoberta'").fetchone()[0]
        if ultima_ok:
            dias = (relogio() - ler_iso(ultima_ok)) // timedelta(days=1)
            dizer(f"dias desde a última descoberta ok: {dias}")
        else:
            dizer("dias desde a última descoberta ok: nenhuma descoberta ok ainda")
    finally:
        conn.close()
    return SAIDA_OK if soma == total else SAIDA_FALHA


def _linha_contexto(conn: Conexao, codigo_lista: str) -> str:
    """Decisão 37: quantos o contexto do vínculo tira da fila de venda, pelo último gate (decisivo ou não)."""
    contagem: Counter[str] = Counter()
    for (disparados,) in conn.execute(
            "SELECT e.disparados FROM elegibilidade_lista e JOIN listas l ON l.id = e.lista_id WHERE l.codigo = ?",
            (codigo_lista,)):
        contagem.update(set(json.loads(disparados)))
    partes = ", ".join(f"{m.value}={contagem.get(m.value, 0)}" for m in sorted(MOTIVOS_DE_CONTEXTO))
    return f"fora da fila de venda pelo contexto do vínculo ({codigo_lista}, último gate, decisão 37): {partes}"


def _linhas_empresas(conn: Conexao) -> list[str]:
    """A visão por empresa do status: só contagens, sem nome."""
    contagem = empresas.contar(conn)
    linhas = [f"empresas no banco: {contagem.total}"]
    for lista, n in contagem.por_lista.items():
        linhas.append(f"empresas na lista {lista}: {n} (com pessoa achada: {contagem.com_pessoa.get(lista, 0)}, "
                      f"sem pessoa: {contagem.sem_pessoa.get(lista, 0)}, ausentes da última carga: "
                      f"{contagem.ausentes.get(lista, 0)})")
        linhas.append("  por rótulo: " + ", ".join(f"{k}={v}" for k, v in sorted(contagem.por_rotulo[lista].items())))
        linhas.append("  por prioridade: "
                      + ", ".join(f"{k}={v}" for k, v in sorted(contagem.por_prioridade[lista].items())))
        linhas.append("  por fila: " + ", ".join(f"{k}={v}" for k, v in sorted(contagem.por_fila[lista].items())))
        pendentes = conn.execute(
            "SELECT count(*) FROM levantamentos lv JOIN listas l ON l.id = lv.lista_id "
            "WHERE l.codigo = ? AND lv.estado = 'pendente'", (lista,)).fetchone()[0]
        linhas.append(f"  levantamentos do Cowork em aberto: {pendentes}")
    return linhas


def _empresas_fila(banco: Path, codigo_lista: str, fila: Fila, dizer) -> int:
    """Uma fila de empresas, na ordem dos warm leads. Só empresa: nenhum nome de pessoa."""
    conn = abrir(banco, somente_leitura=True)
    try:
        if conn.execute("SELECT 1 FROM listas WHERE codigo = ?", (codigo_lista,)).fetchone() is None:
            dizer(f"RECUSADO: lista desconhecida: {codigo_lista}")
            return SAIDA_ARGUMENTO
        na_fila = empresas.empresas_da_fila(conn, codigo_lista, fila)
    finally:
        conn.close()
    dizer(f"fila de {fila.value} ({codigo_lista}): {len(na_fila)} empresa(s), na ordem (prioridade, sinais, "
          "grau do decisor)")
    for posicao, empresa in enumerate(na_fila, start=1):
        s = empresa.sinais
        sinais = ", ".join(nome for nome, ligado in (("viu o perfil do CEO", s.viu_perfil_ceo),
                                                     ("histórico na caixa", s.historico_caixa),
                                                     ("gatilho", s.gatilho), ("decisor ativo", s.decisor_ativo))
                           if ligado) or "sem sinal"
        grau = f"{s.grau_decisor}º grau" if s.grau_decisor else "sem decisor visível"
        dizer(f"{posicao}. [{empresa.empresa_id}] {empresa.nome}: {empresa.prioridade}, {empresa.rotulo.value}, "
              f"{sinais}, decisor em {grau}")
    return SAIDA_OK


def _abordado(banco: Path, pessoa_id: int, codigo_lista: str, hubspot_id: str, aplicar: bool, relogio: Relogio,
              dizer, config: ConfigHubSpot) -> int:
    lista = Lista(codigo_lista)
    quando = relogio()
    horas = config.exclusoes.horas_validade
    if not aplicar:
        conn = abrir(banco, somente_leitura=True)
        try:
            abordagem = marcar_abordado(carregar_para_fila(conn, pessoa_id, lista), lista, hubspot_id, quando,
                                        horas_validade_exclusoes=horas)
        except (LookupError, AbordagemRecusada) as exc:
            dizer(f"RECUSADO: {exc}")
            return SAIDA_FALHA
        finally:
            conn.close()
        dizer(f"[simulação] gravaria a abordagem da pessoa {pessoa_id} na lista {lista.codigo} "
              f"(HubSpot {abordagem.hubspot_id}, em {abordagem.abordado_em}).")
        dizer("[simulação] nada gravado. Use --apply para gravar.")
        return SAIDA_OK

    with TravaBanco(banco):
        conn = abrir(banco)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
            if orfas:
                dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
            abordagem = marcar_abordado(carregar_para_fila(conn, pessoa_id, lista), lista, hubspot_id, quando,
                                        horas_validade_exclusoes=horas)
            gravar_abordagem(conn, pessoa_id, abordagem)
        except (LookupError, AbordagemRecusada) as exc:
            dizer(f"RECUSADO: {exc}")
            return SAIDA_FALHA
        finally:
            conn.close()
    dizer(f"abordagem gravada: pessoa {pessoa_id}, lista {lista.codigo}, HubSpot {abordagem.hubspot_id}, "
          f"em {abordagem.abordado_em}.")
    return SAIDA_OK


def _abordado_no_hubspot(banco: Path, pessoa_id: int, codigo_lista: str, aplicar: bool, relogio: Relogio, dizer,
                         config: ConfigHubSpot, fazer_cliente: Callable[[], ClienteHubSpot]) -> int:
    """Cria (ou reaproveita) contato e negócio no HubSpot e grava a abordagem."""
    lista = Lista(codigo_lista)
    if not aplicar:
        # Simulação: banco só leitura e nenhuma chamada ao HubSpot.
        conn = abrir(banco, somente_leitura=True)
        try:
            plano = planejar_abordagem(conn, pessoa_id, lista, config, relogio=relogio)
        except (LookupError, AbordagemRecusada) as exc:
            dizer(f"RECUSADO: {exc}")
            return SAIDA_FALHA
        finally:
            conn.close()
        if plano.retomada:
            dizer(f"[simulação] retomaria a abordagem da pessoa {pessoa_id} parada em {plano.retomada}.")
        busca = (f"pelo perfil do LinkedIn em {', '.join(plano.busca_linkedin)} e " if plano.busca_linkedin else "")
        dizer(f"[simulação] procuraria o contato {busca}pelo nome com a empresa; só criaria se não achasse.")
        dizer(f"[simulação] contato novo levaria só: {', '.join(plano.propriedades_contato)}.")
        dizer(f"[simulação] negócio no pipeline {plano.pipeline}, estágio {plano.estagio}, "
              f"nome \"{plano.nome_negocio}\", associado ao contato.")
        dizer(f"[simulação] gravaria a abordagem da pessoa {pessoa_id} na lista {lista.codigo} com o id do contato.")
        dizer("[simulação] nada gravado e nenhuma chamada feita. Use --apply para criar no HubSpot.")
        return SAIDA_OK

    cliente = fazer_cliente()
    with TravaBanco(banco):
        conn = abrir(banco)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
            if orfas:
                dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
            resultado = abordar_no_hubspot(pessoa_id, lista, conn=conn, cliente=cliente, config=config,
                                           relogio=relogio)
        except (LookupError, AbordagemRecusada) as exc:
            dizer(f"RECUSADO: {exc}")
            return SAIDA_FALHA
        except ErroHubSpot as exc:
            dizer(f"ERRO do HubSpot ({type(exc).__name__}): {exc}")
            dizer("O que já foi criado ficou registrado; rode o mesmo comando de novo para retomar.")
            return SAIDA_FALHA
        finally:
            conn.close()
    dizer(f"abordagem gravada: pessoa {pessoa_id}, lista {lista.codigo}, contato {resultado.contato_id} "
          f"({'criado' if resultado.contato_criado else 'reaproveitado'}), negócio {resultado.negocio_id} "
          f"({'criado' if resultado.negocio_criado else 'reaproveitado'}), em {resultado.abordado_em}"
          + (" (retomada)." if resultado.retomada else "."))
    if resultado.email_divergente:
        dizer("o contato já existia no HubSpot com outro e-mail: o e-mail guardado não foi gravado (decisão 34).")
    dizer(f"chamadas ao HubSpot: {cliente.chamadas}")
    return SAIDA_OK


def _sincronizar_exclusoes(banco: Path, aplicar: bool, relogio: Relogio, dizer, config: ConfigHubSpot,
                           fazer_cliente: Callable[[], ClienteHubSpot]) -> int:
    """Lê as exclusões do HubSpot. Grava só com --apply, tudo ou nada."""
    cliente = fazer_cliente()
    if not aplicar:
        # Simulação: lê o HubSpot (só GET) e o banco só para leitura; não grava.
        conn = abrir(banco, somente_leitura=True)
        try:
            carga = sincronizar_exclusoes(conn, cliente, config.exclusoes, relogio=relogio, gravar=False)
        except ErroSincronizacao as exc:
            dizer(f"ERRO na sincronização: {exc}")
            return SAIDA_FALHA
        finally:
            conn.close()
        for linha in carga.linhas_de_resumo():
            dizer(f"[simulação] {linha}")
        dizer("[simulação] nada gravado. Use --apply para trocar as exclusões.")
        return SAIDA_OK

    with TravaBanco(banco):
        conn = abrir(banco)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
            if orfas:
                dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
            carga = sincronizar_exclusoes(conn, cliente, config.exclusoes, relogio=relogio, gravar=True)
        except ErroSincronizacao as exc:
            dizer(f"ERRO na sincronização: {exc}")
            return SAIDA_FALHA
        finally:
            conn.close()
    for linha in carga.linhas_de_resumo():
        dizer(linha)
    dizer("exclusões do HubSpot gravadas; a fila vale pelas próximas "
          f"{config.exclusoes.horas_validade} h.")
    return SAIDA_OK


def _dono_do_export(args: argparse.Namespace, dizer) -> str | None:
    """A chave forte do dono do export, pela URL passada ou pelo Profile.csv. None se não deu."""
    if args.dono_url:
        dono = chave_forte(args.dono_url)
        if dono is None:
            dizer("ERRO: --dono-url precisa ser a URL de um perfil do LinkedIn (linkedin.com/in/...).")
        return dono
    if args.perfil:
        try:
            return dono_do_perfil(Path(args.perfil))
        except (CargaLayout, CargaIndisponivel, CargaEncoding, CargaTruncada) as exc:
            dizer(f"ERRO: {exc}")
            return None
    dizer("ERRO: com --mensagens, diga quem é o dono do export: --dono-url ou --perfil (Profile.csv).")
    return None


def _importar(banco: Path, args: argparse.Namespace, relogio: Relogio, dizer) -> int:
    """Importação de conjunto inteiro. Simula numa cópia em memória; grava só com --apply, tudo ou nada."""
    config = carregar_config_importadores(args.config_importadores)
    hoje = relogio().date()
    if args.fonte_importacao == "connections":
        if args.data_export > hoje:
            dizer(f"ERRO: a data do export ({args.data_export.isoformat()}) está no futuro.")
            return SAIDA_ARGUMENTO
        mensagens = None
        if args.mensagens:
            dono = _dono_do_export(args, dizer)
            if dono is None:
                return SAIDA_ARGUMENTO
            mensagens = AdaptadorMensagens(Path(args.mensagens), dono)
        elif args.dono_url or args.perfil:
            dizer("ERRO: --dono-url e --perfil só valem com --mensagens.")
            return SAIDA_ARGUMENTO
        etapa = ImportarConnections(AdaptadorConnections(Path(args.arquivo), config.connections), args.data_export,
                                    mensagens)
        parametros = {"fonte": "linkedin_export", "arquivo": Path(args.arquivo).name,
                      "data_referencia": args.data_export.isoformat()}
        if mensagens is not None:
            parametros["mensagens"] = mensagens.caminho.name
    elif args.fonte_importacao == "warm-leads":
        etapa = ImportarWarmLeads(AdaptadorWarmLeads([Path(a) for a in args.arquivo], config.warm_leads))
        parametros = {"fonte": FONTE_WARM_LEADS, "lista": etapa.lista,
                      "arquivos_pedidos": [Path(a).name for a in args.arquivo]}
    else:
        if not 2000 <= args.ano <= hoje.year:
            dizer(f"ERRO: ano fora do intervalo aceito (2000 a {hoje.year}): {args.ano}.")
            return SAIDA_ARGUMENTO
        etapa = ImportarCvm(AdaptadorCvm(Path(args.pasta), args.ano, config.cvm))
        parametros = {"fonte": "cvm", "arquivo": config.cvm.nome_arquivo(args.ano), "ano": args.ano,
                      "lista": etapa.lista}
    segredo = segredo_do_ambiente()
    rotulo = f"importação {args.fonte_importacao}"

    if not args.apply:
        # Simulação: o banco abre só para leitura e a carga roda inteira numa
        # cópia em memória, pelo mesmo caminho do --apply. O arquivo da fonte é
        # lido (é local, sem rede); o banco não é tocado.
        with simulacao(banco, segredo=segredo) as memoria:
            ctx = motor.Contexto(memoria, relogio, parametros, {}, segredo)
            try:
                resultado = motor.executar(ctx, etapa)
            except motor.RodadaAbortada as exc:
                dizer(f"[simulação] {rotulo}: ERRO, a carga seria recusada inteira: {exc.erro}")
                return SAIDA_FALHA
        for linha in _linhas_importacao(rotulo, resultado.contadores, etapa.resultado):
            dizer(f"[simulação] {linha}")
        dizer("[simulação] nada gravado. Use --apply para gravar.")
        return SAIDA_OK

    with TravaBanco(banco):
        conn = abrir(banco, segredo=segredo)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
            if orfas:
                dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
            ctx = motor.Contexto(conn, relogio, parametros, {}, segredo)
            try:
                resultado = motor.executar(ctx, etapa)
            except motor.RodadaInterrompida as exc:
                _relatorio(conn, banco, exc.rodada_id, etapa.nome, dizer)
                dizer(f"rodada {exc.rodada_id} interrompida (Ctrl+C); nada da carga foi gravado.")
                return SAIDA_INTERROMPIDA
            except motor.RodadaAbortada as exc:
                _relatorio(conn, banco, exc.rodada_id, etapa.nome, dizer)
                dizer(f"rodada {exc.rodada_id} abortada, nada da carga foi gravado: {exc.erro}")
                return SAIDA_FALHA
            _relatorio(conn, banco, resultado.rodada_id, etapa.nome, dizer)
        finally:
            conn.close()
    for linha in _linhas_importacao(f"rodada {resultado.rodada_id} ({rotulo})", resultado.contadores,
                                    etapa.resultado):
        dizer(linha)
    return SAIDA_OK


def _cowork_gerar(banco: Path, data: date, codigo_lista: str | None, aplicar: bool, relogio: Relogio, dizer) -> int:
    """Lista do dia do Cowork. Simula por padrão; com --apply grava a lista e o CSV.

    Sem --lista, o dia junta as duas listas (decisão 35): a direito_usp
    primeiro, a warm_leads nas vagas que sobrarem, com o levantamento das
    empresas sem pessoa num segundo arquivo.
    """
    if codigo_lista is not None:
        return _cowork_gerar_lista(banco, data, Lista(codigo_lista), aplicar, relogio, dizer)
    if not aplicar:
        conn = abrir(banco, somente_leitura=True)
        try:
            dia = dia_cowork.planejar_dia(conn, data, relogio=relogio)
        except (LookupError, ValueError) as exc:
            dizer(f"RECUSADO: {exc}")
            return SAIDA_ARGUMENTO
        finally:
            conn.close()
        for linha in dia_cowork.descricao_do_dia(dia):
            dizer(f"[simulação] {linha}")
        dizer(f"[simulação] escreveria {cowork.caminho_do_arquivo(banco, dia.perfis)}")
        if dia.levantamentos:
            dizer(f"[simulação] escreveria {dia_cowork.caminho_do_arquivo_de_levantamento(banco, dia)}")
        dizer("[simulação] nada gravado. Use --apply para gravar a lista e o arquivo.")
        return SAIDA_OK

    with TravaBanco(banco):
        conn = abrir(banco)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
            if orfas:
                dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
            try:
                dia = dia_cowork.planejar_dia(conn, data, relogio=relogio)
            except (LookupError, ValueError) as exc:
                dizer(f"RECUSADO: {exc}")
                return SAIDA_ARGUMENTO
            dia_cowork.gravar_dia(conn, dia, relogio=relogio)
            # Depois do banco: se a escrita falhar, gerar de novo a mesma data
            # reescreve os mesmos arquivos a partir do dia gravado.
            destino = cowork.caminho_do_arquivo(banco, dia.perfis)
            escrever_atomico(destino, cowork.csv_da_lista(dia.perfis))
            destino_lev = None
            if dia.levantamentos:
                destino_lev = dia_cowork.caminho_do_arquivo_de_levantamento(banco, dia)
                escrever_atomico(destino_lev, dia_cowork.csv_dos_levantamentos(dia))
        finally:
            conn.close()
    for linha in dia_cowork.descricao_do_dia(dia):
        dizer(linha)
    dizer(f"arquivo em {destino}")
    if destino_lev is not None:
        dizer(f"levantamento em {destino_lev} (resultado: {' | '.join(dia_cowork.RESULTADOS_LEVANTAMENTO)})")
    aceitos = cowork.valores_aceitos()
    dizer("valores aceitos no resultado: " + "; ".join(f"{campo}: {' | '.join(v)}" for campo, v in aceitos.items()))
    return SAIDA_OK


def _cowork_gerar_lista(banco: Path, data: date, lista: Lista, aplicar: bool, relogio: Relogio, dizer) -> int:
    """A lista do dia de uma lista só (--lista)."""
    if not aplicar:
        conn = abrir(banco, somente_leitura=True)
        try:
            lista_do_dia = cowork.planejar_lista(conn, lista, data, relogio=relogio)
        except (LookupError, ValueError) as exc:
            dizer(f"RECUSADO: {exc}")
            return SAIDA_ARGUMENTO
        finally:
            conn.close()
        for linha in cowork.descricao_da_lista(lista_do_dia):
            dizer(f"[simulação] {linha}")
        dizer(f"[simulação] escreveria {cowork.caminho_do_arquivo(banco, lista_do_dia)}")
        dizer("[simulação] nada gravado. Use --apply para gravar a lista e o arquivo.")
        return SAIDA_OK

    with TravaBanco(banco):
        conn = abrir(banco)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
            if orfas:
                dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
            try:
                lista_do_dia = cowork.planejar_lista(conn, lista, data, relogio=relogio)
            except (LookupError, ValueError) as exc:
                dizer(f"RECUSADO: {exc}")
                return SAIDA_ARGUMENTO
            cowork.gravar_lista(conn, lista_do_dia, relogio=relogio)
            destino = cowork.caminho_do_arquivo(banco, lista_do_dia)
            escrever_atomico(destino, cowork.csv_da_lista(lista_do_dia))
        finally:
            conn.close()
    for linha in cowork.descricao_da_lista(lista_do_dia):
        dizer(linha)
    dizer(f"arquivo em {destino}")
    aceitos = cowork.valores_aceitos()
    dizer("valores aceitos no resultado: " + "; ".join(f"{campo}: {' | '.join(v)}" for campo, v in aceitos.items()))
    return SAIDA_OK


def _cowork_importar(banco: Path, arquivo: Path, aplicar: bool, relogio: Relogio, dizer) -> int:
    """Resultado do Cowork. Simula numa cópia em memória; grava só com --apply, tudo ou nada."""
    if not arquivo.is_file():
        dizer(f"ERRO: arquivo não encontrado: {arquivo}")
        return SAIDA_ARGUMENTO
    # O arquivo de levantamento (warm leads) se reconhece pelo cabeçalho.
    levantamento = dia_cowork.cabecalho_do_arquivo(arquivo) == dia_cowork.COLUNAS_LEVANTAMENTO
    etapa = dia_cowork.ImportarLevantamento(arquivo) if levantamento else cowork.ImportarCowork(arquivo)
    parametros = {"fonte": cowork.FONTE_COWORK, "arquivo": arquivo.name,
                  "tipo": "levantamento" if levantamento else "perfis"}

    def recusado(prefixo: str, erro: str) -> int:
        dizer(f"{prefixo}RECUSADO, nada gravado: {erro}")
        for linha in etapa.erros:
            dizer(f"{prefixo}  {linha}")
        return SAIDA_FALHA

    segredo = segredo_do_ambiente()
    if not aplicar:
        with simulacao(banco, segredo=segredo) as memoria:
            try:
                resultado = motor.executar(motor.Contexto(memoria, relogio, parametros, {}, segredo), etapa)
            except motor.RodadaAbortada as exc:
                return recusado("[simulação] ", exc.erro)
        dizer(f"[simulação] {_linha_cowork(etapa, resultado.contadores)}")
        dizer("[simulação] nada gravado. Use --apply para gravar.")
        return SAIDA_OK

    with TravaBanco(banco):
        conn = abrir(banco, segredo=segredo)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
            if orfas:
                dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
            try:
                resultado = motor.executar(motor.Contexto(conn, relogio, parametros, {}, segredo), etapa)
            except motor.RodadaInterrompida as exc:
                _relatorio(conn, banco, exc.rodada_id, etapa.nome, dizer)
                dizer(f"rodada {exc.rodada_id} interrompida (Ctrl+C); nada do arquivo foi gravado.")
                return SAIDA_INTERROMPIDA
            except motor.RodadaAbortada as exc:
                _relatorio(conn, banco, exc.rodada_id, etapa.nome, dizer)
                return recusado(f"rodada {exc.rodada_id}: ", exc.erro)
            _relatorio(conn, banco, resultado.rodada_id, etapa.nome, dizer)
        finally:
            conn.close()
    dizer(f"rodada {resultado.rodada_id} (cowork): {_linha_cowork(etapa, resultado.contadores)}")
    return SAIDA_OK


def _linha_cowork(etapa: cowork.ImportarCowork | dia_cowork.ImportarLevantamento, c: motor.Contadores) -> str:
    if isinstance(etapa, dia_cowork.ImportarLevantamento):
        texto = (f"levantamento de {etapa.data}: vagas={c.buscados} pessoas_novas={c.novos} "
                 f"ja_no_banco={c.alterados} sem_pessoa={c.duplicados} ignoradas={c.descartados}")
    else:
        texto = (f"lista de {etapa.data}: linhas={c.buscados} alteradas={c.alterados} descartadas={c.descartados} "
                 f"sem_mudanca={c.duplicados}")
    if etapa.resultado:
        texto += "; " + ", ".join(f"{k}={v}" for k, v in etapa.resultado.items())
    return texto


def _linhas_importacao(rotulo: str, c: motor.Contadores, resultado: Mapping[str, int]) -> list[str]:
    linhas = [f"{rotulo}: linhas lidas={c.buscados} novas={c.novos} atualizadas={c.alterados} "
              f"sem_mudanca={c.duplicados} ignoradas={c.descartados}"]
    if c.descartes_por_motivo:
        linhas.append("ignoradas por motivo: " + ", ".join(
            f"{m.value}={n}" for m, n in sorted(c.descartes_por_motivo.items())))
    if resultado:
        linhas.append("resultado: " + ", ".join(f"{k}={v}" for k, v in sorted(resultado.items())))
    return linhas


def _sondar(banco: Path, args, relogio: Relogio, dizer, transporte: Transporte,
            dormir: Callable[[float], None], monotonico: Callable[[], float]) -> int:
    """F0. Simula por padrão (sem chamada); com --apply chama a Brave dentro da cota e grava a rodada."""
    config = carregar_config_brave(args.config_brave)
    registro = carregar_registro(args.registro)
    amostra = config.sondagem.amostra if args.amostra is None else args.amostra
    teto = config.sondagem.teto_chamadas if args.teto_chamadas is None else args.teto_chamadas
    if teto < 1:
        raise ErroSelecao("o teto de chamadas precisa ser de pelo menos 1")
    segredo = segredo_do_ambiente()

    def montar(conn: Conexao, fabrica=None) -> tuple[Sondagem, dict]:
        selecao = selecionar(registro, lista=args.lista, nomeadas=args.consulta, amostra=amostra,
                             forcar=args.forcar, pendentes=pendentes_no_banco(conn))
        etapa = Sondagem(registro, selecao, config, teto, fabrica)
        return etapa, etapa.parametros(args.lista, args.forcar)

    if not args.apply:
        # Simulação: banco só leitura, nenhuma chave lida e nenhuma chamada.
        conn = abrir(banco, somente_leitura=True, segredo=segredo)
        try:
            etapa, parametros = montar(conn)
            plano = motor.simular(motor.Contexto(conn, relogio, parametros, {}, segredo), etapa)
        finally:
            conn.close()
        dizer("[simulação] sondagem da F0 (Brave)")
        for linha in plano.linhas:
            dizer(f"[simulação] {linha}")
        dizer("[simulação] nada gravado. Use --apply para chamar a Brave.")
        return SAIDA_OK

    # A chave é lida antes da trava: sem ela, nada é aberto nem gravado.
    token = token_do_ambiente()

    def fabrica(cota: ControleCota) -> AdaptadorBrave:
        cliente = ClienteBrave(token, api=config.api, teto_chamadas=teto, transporte=transporte, dormir=dormir,
                               monotonico=monotonico, reservar_chamada=cota.reservar)
        return AdaptadorBrave(cliente)

    with TravaBanco(banco):
        conn = abrir(banco, segredo=segredo)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
            if orfas:
                dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
            etapa, parametros = montar(conn, fabrica)
            ctx = motor.Contexto(conn, relogio, parametros, {}, segredo)
            try:
                resultado = motor.executar(ctx, etapa)
            except motor.RodadaInterrompida as exc:
                _relatorio_sondagem(conn, banco, exc.rodada_id, config, etapa, dizer)
                dizer(f"sondagem {exc.rodada_id} interrompida (Ctrl+C); gravada como interrompida.")
                return SAIDA_INTERROMPIDA
            except motor.RodadaAbortada as exc:
                _relatorio_sondagem(conn, banco, exc.rodada_id, config, etapa, dizer)
                dizer(f"sondagem {exc.rodada_id} abortada: {exc.erro}")
                return SAIDA_FALHA
            _relatorio_sondagem(conn, banco, resultado.rodada_id, config, etapa, dizer)
        finally:
            conn.close()
    c = resultado.contadores
    dizer(f"sondagem {resultado.rodada_id}: {resultado.status.value}; chamadas={c.chamadas} resultados={c.buscados} "
          f"novos_unicos={c.novos} ja_no_banco={c.duplicados} erros={c.erros} pendentes={c.pendentes}")
    return {
        motor.StatusRodada.OK: SAIDA_OK,
        motor.StatusRodada.PARCIAL: SAIDA_PARCIAL,
    }.get(resultado.status, SAIDA_FALHA)


def _relatorio_sondagem(conn, banco: Path, rodada_id: int, config: ConfigBrave, etapa: Sondagem, dizer) -> None:
    # Ao lado do banco (data/, fora do git e do vault), só com números agregados.
    destino = banco.resolve().parent / "sondagens" / f"sondagem-{rodada_id:05d}.md"
    texto = relatorio_markdown(conn, rodada_id, motor.resumo_markdown(conn, rodada_id),
                               cota_mensal=config.cota_mensal, limite_restante=etapa.limite_restante)
    escrever_atomico(destino, higienizar(texto))
    dizer(f"relatório da sondagem em {destino}")


def _caminho_relatorio(banco: Path, rodada_id: int, etapa: str) -> Path:
    # Ao lado do banco (data/, fora do git e do vault).
    return banco.resolve().parent / "relatorios" / f"rodada-{rodada_id:05d}-{etapa}.md"


def _marca_do_ciclo(ambiente: Mapping[str, str]) -> dict[str, str]:
    """Aberta pelo ciclo agendado, a rodada leva o id dele em ``parametros``; manual, não leva nada."""
    id_ciclo = ambiente.get(VARIAVEL_CICLO, "").strip()
    return {CHAVE_CICLO: id_ciclo} if id_ciclo else {}


def _rodada(banco: Path, nome_etapa: str, aplicar: bool, parametros: dict, relogio: Relogio,
            adaptadores: Mapping[str, AdaptadorFonte], dizer) -> int:
    etapa = ETAPAS[nome_etapa]
    segredo = segredo_do_ambiente()
    if not aplicar:
        # Simulação: banco só leitura e nenhum adaptador chamado.
        conn = abrir(banco, somente_leitura=True, segredo=segredo)
        try:
            ctx = motor.Contexto(conn, relogio, parametros, adaptadores, segredo)
            plano = motor.simular(ctx, etapa)
        finally:
            conn.close()
        dizer(f"[simulação] etapa {nome_etapa}")
        for linha in plano.linhas:
            dizer(f"[simulação] {linha}")
        dizer("[simulação] nada gravado. Use --apply para gravar.")
        return SAIDA_OK

    with TravaBanco(banco):
        conn = abrir(banco, segredo=segredo)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
            if orfas:
                dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
            ctx = motor.Contexto(conn, relogio, parametros, adaptadores, segredo)
            try:
                resultado = motor.executar(ctx, etapa)
            except motor.RodadaInterrompida as exc:
                _relatorio(conn, banco, exc.rodada_id, nome_etapa, dizer)
                dizer(f"rodada {exc.rodada_id} interrompida (Ctrl+C); gravada como interrompida.")
                return SAIDA_INTERROMPIDA
            except motor.RodadaAbortada as exc:
                _relatorio(conn, banco, exc.rodada_id, nome_etapa, dizer)
                dizer(f"rodada {exc.rodada_id} abortada: {exc.erro}")
                return SAIDA_FALHA
            _relatorio(conn, banco, resultado.rodada_id, nome_etapa, dizer)
        finally:
            conn.close()
    c = resultado.contadores
    dizer(
        f"rodada {resultado.rodada_id} ({nome_etapa}): {resultado.status.value}; chamadas={c.chamadas} "
        f"buscados={c.buscados} novos={c.novos} duplicados={c.duplicados} descartados={c.descartados} "
        f"alterados={c.alterados} erros={c.erros} pendentes={c.pendentes}"
    )
    return {
        motor.StatusRodada.OK: SAIDA_OK,
        motor.StatusRodada.PARCIAL: SAIDA_PARCIAL,
    }.get(resultado.status, SAIDA_FALHA)


def _relatorio(conn, banco: Path, rodada_id: int, etapa: str, dizer) -> None:
    destino = _caminho_relatorio(banco, rodada_id, etapa)
    escrever_atomico(destino, higienizar(motor.resumo_markdown(conn, rodada_id)))
    dizer(f"resumo em {destino}")


def _saude(banco: Path, args: argparse.Namespace, relogio: Relogio, dizer, *, ambiente: Mapping[str, str],
           monotonico: Callable[[], float], transporte_slack: TransporteSlack | None,
           fabrica_smtp: FabricaSmtp | None) -> int:
    """Verificador independente. Só lê o banco; com --apply, manda o alerta."""
    inicio = monotonico()
    erro_config: str | None = None
    try:
        agenda = carregar_config_agenda(args.config_agenda)
        config_saude, config_alerta = agenda.saude, agenda.alerta
    except ErroConfigAgenda as exc:
        # O verificador ainda alerta com a reserva; a configuração quebrada vira um problema.
        config_saude, config_alerta = SAUDE_RESERVA, ALERTA_RESERVA
        erro_config = type(exc).__name__
        dizer(f"AVISO: {exc}")

    def restante() -> float:
        return config_saude.teto_segundos - (monotonico() - inicio)

    canais = Canais.do_ambiente(ambiente)
    for aviso in canais.avisos:
        dizer(f"AVISO: {aviso}")
    descricao_canais = (f"Slack {'configurado' if canais.slack_configurado else 'não configurado'}, "
                        f"e-mail {'configurado' if canais.email_configurado else 'não configurado'}")

    def entregar_alerta(alerta: Alerta, ignorar_janela: bool = False) -> int:
        entrega = entregar(alerta, canais, caminho=caminho_estado(banco), relogio=relogio,
                           janela_horas=config_alerta.janela_repeticao_horas, timeout=config_alerta.timeout_segundos,
                           restante=restante, transporte_slack=transporte_slack, fabrica_smtp=fabrica_smtp,
                           ignorar_janela=ignorar_janela)
        for aviso in entrega.avisos:
            if aviso not in canais.avisos:
                dizer(f"AVISO: {aviso}")
        for falha in entrega.falhas:
            dizer(f"falha de entrega: {falha}")
        if entrega.situacao == "suprimido":
            dizer(f"alerta já enviado nas últimas {config_alerta.janela_repeticao_horas} h; não repetido.")
        elif entrega.situacao == "entregue":
            dizer(f"alerta entregue por {entrega.canal}.")
        else:
            dizer(f"ERRO: o alerta não foi entregue em nenhum canal; a falha ficou gravada em "
                  f"{caminho_estado(banco).name}.")
        return SAIDA_OK if entrega.ok else SAIDA_FALHA

    if args.acao_saude == "testar-alerta":
        alerta = Alerta(("teste",), "alerta de teste",
                        ("Mensagem de teste do canal de alerta, pedida à mão.", f"Enviada em {iso(relogio())}."))
        if not args.apply:
            dizer(f"[simulação] canais: {descricao_canais}. Use --apply para mandar a mensagem de teste.")
            return SAIDA_OK
        return entregar_alerta(alerta, ignorar_janela=True)

    try:
        conn = abrir(banco, somente_leitura=True)
        try:
            diagnostico = diagnosticar(conn, relogio, config_saude)
        finally:
            conn.close()
    except (ErroBanco, ErroDados) as exc:
        dizer(f"ERRO de banco: {exc}")
        # O nome do erro no alerta é o do driver (o ErroDados embrulha o original).
        original = exc.__cause__ if isinstance(exc, ErroDados) and exc.__cause__ is not None else exc
        diagnostico = diagnostico_sem_banco(relogio, type(original).__name__)
    if erro_config:
        diagnostico = com_aviso_de_config(diagnostico, erro_config)
    for linha in diagnostico.linhas:
        dizer(linha)
    for problema in diagnostico.problemas:
        dizer(f"PROBLEMA: {problema.descricao}")
    if diagnostico.saudavel:
        dizer(f"saudável: há rodada ok dentro do prazo de {config_saude.prazo_horas} h, sem falha depois dela.")

    if not args.apply:
        situacao = "nada a alertar" if diagnostico.saudavel else "alertaria"
        dizer(f"[simulação] {situacao}; canais: {descricao_canais}. Use --apply para mandar o alerta.")
        return SAIDA_OK if diagnostico.saudavel else SAIDA_ALERTA
    if not canais.algum_configurado and diagnostico.saudavel:
        # Sem canal, o verificador nunca vai conseguir alertar: isso aparece já, não no dia do problema.
        dizer("ERRO: nenhum canal de alerta configurado (MOTIM_SLACK_WEBHOOK ou o SMTP do e-mail de reserva).")
        return SAIDA_FALHA
    if diagnostico.saudavel:
        return SAIDA_OK
    codigo = entregar_alerta(diagnostico.alerta())
    return SAIDA_ALERTA if codigo == SAIDA_OK else codigo


def _ciclo(banco: Path, args: argparse.Namespace, relogio: Relogio, dizer, *, ambiente: Mapping[str, str],
           monotonico: Callable[[], float], dormir: Callable[[float], None], lancar: Lancar) -> int:
    """Ciclo diário. Simula por padrão; com --apply, roda as etapas e grava cada uma em rodadas."""
    agenda = carregar_config_agenda(args.config_agenda)
    horas = carregar_config(args.config_hubspot).exclusoes.horas_validade
    # Confere o banco antes de tudo: caminho errado falha com código 3, sem criar trava nem arquivo.
    abrir(banco, somente_leitura=True).close()
    ciclo = Ciclo(banco, agenda.ciclo, horas_validade_exclusoes=horas, relogio=relogio, monotonico=monotonico,
                  dormir=dormir, ambiente=ambiente,
                  argv_base=argv_base_padrao(banco.resolve(), config_hubspot=args.config_hubspot),
                  lancar=lancar, dizer=dizer)
    if not args.apply:
        ciclo.simular()
        dizer("[simulação] nada gravado e nenhum processo aberto. Use --apply para rodar o ciclo.")
        return SAIDA_OK
    try:
        with TravaBanco(caminho_trava_ciclo(banco)):
            resultado = ciclo.executar()
    except TravaOcupada as exc:
        if "ciclo.lock" in str(exc):
            dizer("RECUSADO: outro ciclo está em andamento neste banco. Espere ele terminar; "
                  "não apague o arquivo de trava.")
            return SAIDA_TRAVA
        raise
    except KeyboardInterrupt:
        dizer("ciclo interrompido (Ctrl+C) fora de uma etapa.")
        return SAIDA_INTERROMPIDA
    if resultado.orfas:
        dizer(f"{len(resultado.orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {resultado.orfas}")
    dizer(resultado.resumo())
    return resultado.codigo_saida()


def _agenda(banco: Path, args: argparse.Namespace, relogio: Relogio, dizer, ambiente: Mapping[str, str]) -> int:
    """Escreve o lançador e os dois XMLs do Agendador. Nunca registra nem executa nada."""
    config = carregar_config_agenda(args.config_agenda)
    pasta = Path(args.saida) if args.saida else banco.resolve().parent / "agenda"
    pythonw = args.pythonw
    if not pythonw:
        if sys.platform != "win32":
            dizer("ERRO: fora do Windows, informe --pythonw com o caminho do pythonw.exe do ambiente virtual.")
            return SAIDA_ARGUMENTO
        pythonw = str(Path(sys.prefix) / "Scripts" / "pythonw.exe")
    if sys.platform == "win32" and not Path(pythonw).exists():
        dizer(f"ERRO: {pythonw} não existe. Rode de dentro do ambiente virtual ou informe --pythonw.")
        return SAIDA_ARGUMENTO
    repo = args.repo or str(RAIZ_REPOSITORIO)
    usuario = args.usuario
    if not usuario and ambiente.get("USERNAME"):
        dominio = ambiente.get("USERDOMAIN", "")
        usuario = f"{dominio}\\{ambiente['USERNAME']}" if dominio else ambiente["USERNAME"]
    try:
        instalacao = Instalacao(pythonw, repo, str(banco.resolve()), str(pasta.resolve()), usuario)
    except ErroAgenda as exc:
        dizer(f"ERRO: {exc}")
        return SAIDA_ARGUMENTO
    arquivos = gerar_agenda(instalacao, config, relogio().date())
    if not args.apply:
        for arquivo in arquivos:
            dizer(f"[simulação] escreveria {pasta / arquivo.nome}")
        dizer("[simulação] nada escrito, registrado ou executado. Use --apply para escrever os arquivos.")
        return SAIDA_OK
    for arquivo in arquivos:
        escrever_atomico(pasta / arquivo.nome, arquivo.conteudo, encoding=arquivo.encoding)
        dizer(f"escrito: {pasta / arquivo.nome}")
    dizer("Nada foi registrado nem executado. Para registrar as duas tarefas, rode num Prompt de Comando:")
    for comando in comandos_de_registro(instalacao, config):
        dizer(f"  {comando}")
    return SAIDA_OK
