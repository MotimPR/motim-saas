"""Abordagem no HubSpot: cria o contato e o negócio de quem foi abordado.

Decisões de 13/11/2026: na abordagem, o crawler cria pela API o contato e o
negócio no HubSpot, com a origem "Direito USP", e guarda o id de volta. A
chave só escreve isso: contato e negócio de quem foi abordado.

Passos de ``abordar_no_hubspot``:
1. confere a elegibilidade (``conferir_abordavel``, a mesma da fila);
2. confere no esquema que as propriedades usadas existem (busca por
   propriedade inexistente não pode voltar vazia e virar duplicata);
3. grava a intenção em ``hubspot_abordagens`` ANTES de chamar a API;
4. procura um contato existente pelo perfil do LinkedIn (nas propriedades
   configuradas, nesta ordem, comparadas pela chave forte), depois pelo
   e-mail guardado (o HubSpot não aceita dois contatos com o mesmo e-mail) e
   depois pelo nome com a empresa; só cria se não achar. Achado ambíguo
   recusa;
5. procura um negócio aberto do contato no pipeline configurado; só cria se
   não houver, associado ao contato;
6. grava ``hubspot_id`` (o id do contato) e ``abordado_em`` por
   ``gravar_abordagem``, fechando a intenção na mesma transação.

Cada id confirmado é gravado na intenção assim que volta. Se o processo cair
no meio, a chamada seguinte retoma do passo seguinte, sem segundo contato nem
segundo negócio. Resta uma janela que nenhum cliente fecha sozinho: a criação
que deu certo no HubSpot e cuja resposta se perdeu (timeout). A criação não é
repetida no mesmo processo, e a retomada procura antes de criar; como a busca
do HubSpot leva alguns segundos para enxergar um objeto novo, a retomada
imediata ainda pode duplicar. Por isso o comando não repete sozinho.

Minimização: o contato leva só nome, sobrenome, empresa, cargo, URL do perfil,
se configurada a propriedade de origem e, pela decisão 34 (16/11/2026), o
e-mail e o telefone guardados em ``contatos_pessoa``, nas propriedades padrão
``email`` e ``phone``. Contato que já existe no HubSpot não é alterado: se ele
tem outro e-mail, o nosso não sobrescreve; a abordagem registra (no log, sem
os valores, e em ``ResultadoAbordagem.email_divergente``) e segue.
"""

from __future__ import annotations

from dataclasses import dataclass, field, replace
from datetime import datetime
from typing import Any

from motim_crawler import contatos
from motim_crawler.abordagem import Abordagem, AbordagemRecusada, conferir_abordavel, gravar_abordagem
from motim_crawler.banco import Conexao, transacao
from motim_crawler.chave import TIPO_CHAVE_FORTE, chave_forte
from motim_crawler.fila import Lista, carregar_para_fila
from motim_crawler.higiene import registrador
from motim_crawler.hubspot.cliente import ClienteHubSpot
from motim_crawler.hubspot.config import ConfigHubSpot, ErroConfigHubSpot
from motim_crawler.relogio import Relogio, iso

log = registrador("motim_crawler.hubspot")

# Associação padrão do HubSpot de negócio para contato.
ASSOCIACAO_NEGOCIO_CONTATO = 3

ESTADO_INICIADA = "iniciada"
ESTADO_CONTATO = "contato_ok"
ESTADO_NEGOCIO = "negocio_ok"
ESTADO_CONCLUIDA = "concluida"
ESTADO_CANCELADA = "cancelada"


@dataclass(frozen=True)
class DadosContato:
    pessoa_id: int
    nome: str
    sobrenome: str
    empresa: str
    cargo: str
    slug: str | None
    # Decisão 34: o contato guardado da pessoa, fora do repr.
    email: str | None = field(default=None, repr=False)
    telefone: str | None = field(default=None, repr=False)

    @property
    def url_perfil(self) -> str | None:
        return f"https://www.linkedin.com/in/{self.slug}" if self.slug else None


@dataclass(frozen=True)
class Intencao:
    id: int
    estado: str
    contato_id: str | None
    contato_criado: bool | None
    negocio_id: str | None
    negocio_criado: bool | None
    iniciada_em: str


@dataclass(frozen=True)
class PlanoAbordagem:
    """O que a abordagem faria, sem chamar a API. Só nomes de propriedade, sem valores pessoais."""

    pessoa_id: int
    lista: str
    retomada: str | None
    propriedades_contato: tuple[str, ...]
    busca_linkedin: tuple[str, ...]
    pipeline: str
    estagio: str
    nome_negocio: str


@dataclass(frozen=True)
class ResultadoAbordagem:
    pessoa_id: int
    lista: str
    contato_id: str
    contato_criado: bool
    negocio_id: str
    negocio_criado: bool
    abordado_em: str
    retomada: bool
    # O contato já existia no HubSpot com outro e-mail: o nosso não foi gravado.
    email_divergente: bool = False


# Dados locais

def dados_do_contato(conn: Conexao, pessoa_id: int) -> DadosContato:
    linha = conn.execute("SELECT nome, empresa, cargo FROM pessoas WHERE id = ?", (pessoa_id,)).fetchone()
    if linha is None:
        raise LookupError(f"pessoa {pessoa_id} não existe")
    partes = (linha["nome"] or "").split()
    empresa = (linha["empresa"] or "").strip()
    if not partes or not empresa:
        raise AbordagemRecusada(f"pessoa {pessoa_id} sem nome ou sem empresa: não dá para criar o contato")
    slug = conn.execute(
        "SELECT valor FROM identificadores WHERE pessoa_id = ? AND tipo = ? AND ate IS NULL "
        "ORDER BY desde DESC, id DESC LIMIT 1", (pessoa_id, TIPO_CHAVE_FORTE)).fetchone()
    contato = contatos.da_pessoa(conn, pessoa_id)
    return DadosContato(pessoa_id, partes[0], " ".join(partes[1:]), empresa, (linha["cargo"] or "").strip(),
                        slug[0] if slug else None, contato.email, contato.telefone)


def propriedades_do_contato(dados: DadosContato, config: ConfigHubSpot) -> dict[str, str]:
    """Só o mínimo. Campo vazio não vai; e-mail e telefone só se guardados (decisão 34)."""
    a = config.abordagem
    propriedades = {
        "firstname": dados.nome,
        "lastname": dados.sobrenome,
        "company": dados.empresa,
        "jobtitle": dados.cargo,
        a.propriedade_linkedin_gravar: dados.url_perfil or "",
        "email": dados.email or "",
        "phone": dados.telefone or "",
    }
    if a.propriedade_origem:
        propriedades[a.propriedade_origem] = a.valor_origem
    return {k: v for k, v in propriedades.items() if v}


def nome_do_negocio(dados: DadosContato, config: ConfigHubSpot) -> str:
    # A origem vai no nome do negócio enquanto não há propriedade de origem.
    return f"{config.abordagem.valor_origem} - {dados.empresa}"


def _lista_id(conn: Conexao, lista: Lista) -> int:
    linha = conn.execute("SELECT id FROM listas WHERE codigo = ?", (lista.codigo,)).fetchone()
    if linha is None:
        raise LookupError(f"lista {lista.codigo} não existe")
    return int(linha[0])


def intencao_aberta(conn: Conexao, pessoa_id: int, lista: Lista) -> Intencao | None:
    linha = conn.execute(
        "SELECT * FROM hubspot_abordagens WHERE pessoa_id = ? AND lista_id = ? "
        "AND estado NOT IN (?, ?)", (pessoa_id, _lista_id(conn, lista), ESTADO_CONCLUIDA, ESTADO_CANCELADA),
    ).fetchone()
    if linha is None:
        return None

    def _bool(valor: Any) -> bool | None:
        return None if valor is None else bool(valor)

    return Intencao(linha["id"], linha["estado"], linha["contato_id"], _bool(linha["contato_criado"]),
                    linha["negocio_id"], _bool(linha["negocio_criado"]), linha["iniciada_em"])


# O maior entre o agora (passado duas vezes) e o início: o relógio que volta
# nunca grava atualização antes do início. CASE em vez do max() de dois
# argumentos, que só o SQLite tem.
_MAIOR_QUE_INICIO = "CASE WHEN ? > iniciada_em THEN ? ELSE iniciada_em END"


def _executar(conn: Conexao, sql: str, parametros: tuple) -> None:
    """Uma escrita curta e confirmada na hora (a intenção sobrevive à queda)."""
    with transacao(conn, imediata=True):
        conn.execute(sql, parametros)


def _abrir_intencao(conn: Conexao, pessoa_id: int, lista: Lista, agora: str) -> None:
    _executar(conn, "INSERT INTO hubspot_abordagens (pessoa_id, lista_id, estado, iniciada_em, atualizada_em) "
                    "VALUES (?, ?, ?, ?, ?)", (pessoa_id, _lista_id(conn, lista), ESTADO_INICIADA, agora, agora))


def _cancelar(conn: Conexao, intencao: Intencao, agora: str) -> None:
    _executar(conn, f"UPDATE hubspot_abordagens SET estado = ?, atualizada_em = {_MAIOR_QUE_INICIO} WHERE id = ?",
              (ESTADO_CANCELADA, agora, agora, intencao.id))


def config_da_lista(conn: Conexao, lista: Lista, config: ConfigHubSpot) -> ConfigHubSpot:
    """A origem é a da lista: a direito_usp usa a do config; as outras, o nome da lista no banco.

    Assim a pessoa achada pelos warm leads não entra no HubSpot como "Direito USP".
    """
    if lista.codigo == "direito_usp":
        return config
    linha = conn.execute("SELECT nome FROM listas WHERE codigo = ?", (lista.codigo,)).fetchone()
    if linha is None:
        raise LookupError(f"lista {lista.codigo} não existe")
    return replace(config, abordagem=replace(config.abordagem, valor_origem=linha["nome"]))


# Planejamento (simulação: nenhuma chamada)

def planejar_abordagem(conn: Conexao, pessoa_id: int, lista: Lista, config: ConfigHubSpot, *,
                       relogio: Relogio) -> PlanoAbordagem:
    """O que ``abordar_no_hubspot`` faria. Só lê o banco; não chama a API."""
    config = config_da_lista(conn, lista, config)
    intencao = intencao_aberta(conn, pessoa_id, lista)
    if intencao is None or intencao.estado == ESTADO_INICIADA:
        conferir_abordavel(carregar_para_fila(conn, pessoa_id, lista), lista, relogio(),
                           horas_validade_exclusoes=config.exclusoes.horas_validade)
    dados = dados_do_contato(conn, pessoa_id)
    a = config.abordagem
    return PlanoAbordagem(
        pessoa_id=pessoa_id,
        lista=lista.codigo,
        retomada=None if intencao is None else intencao.estado,
        propriedades_contato=tuple(propriedades_do_contato(dados, config)),
        busca_linkedin=a.propriedades_linkedin if dados.slug else (),
        pipeline=a.pipeline,
        estagio=a.estagio,
        nome_negocio=nome_do_negocio(dados, config),
    )


# API

def conferir_esquema(cliente: ClienteHubSpot, config: ConfigHubSpot) -> None:
    """As propriedades do contato usadas na busca e na criação existem na conta."""
    a = config.abordagem
    nomes = list(a.propriedades_linkedin) + ([a.propriedade_origem] if a.propriedade_origem else [])
    faltam = [n for n in nomes if not cliente.existe_propriedade("contacts", n)]
    if faltam:
        raise ErroConfigHubSpot(f"propriedades do contato que não existem no HubSpot: {', '.join(faltam)}; "
                                "confira o config/hubspot.toml (o crawler não cria propriedade)")


def _perfis(contato: dict[str, Any], config: ConfigHubSpot) -> list[str]:
    """Chaves fortes do contato, na ordem das propriedades configuradas."""
    chaves = []
    for nome in config.abordagem.propriedades_linkedin:
        valor = contato["properties"].get(nome)
        chave = chave_forte(valor) if isinstance(valor, str) else None
        if chave and chave not in chaves:
            chaves.append(chave)
    return chaves


def _email_divergente(contato: dict[str, Any], dados: DadosContato) -> bool:
    """O contato existente tem um e-mail diferente do nosso (o nosso não sobrescreve)."""
    deles = contato["properties"].get("email")
    if not dados.email or not isinstance(deles, str) or not deles.strip():
        return False
    return deles.strip().lower() != dados.email


def _reaproveitar(contato: dict[str, Any], dados: DadosContato) -> tuple[str, bool, bool]:
    divergente = _email_divergente(contato, dados)
    if divergente:
        # Sem os valores: só que diverge.
        log.info("abordagem da pessoa %d: o contato %s já tem outro e-mail no HubSpot; não sobrescrito",
                 dados.pessoa_id, contato["id"])
    return contato["id"], False, divergente


def _resolver_contato(cliente: ClienteHubSpot, dados: DadosContato,
                      config: ConfigHubSpot) -> tuple[str, bool, bool]:
    """(id, criado agora, e-mail divergente). Existente: (id, False, ...); criado: (id, True, False)."""
    a = config.abordagem
    lidas = ["firstname", "lastname", "company", "email", *a.propriedades_linkedin]
    if dados.slug:
        # A busca só estreita; quem decide é a chave forte, comparada aqui.
        grupos = [[{"propertyName": p, "operator": "CONTAINS_TOKEN", "value": f"*{dados.slug}*"}]
                  for p in a.propriedades_linkedin]
        achados = list({c["id"]: c for c in cliente.buscar("contacts", grupos, lidas)
                        if dados.slug in _perfis(c, config)}.values())
        if len(achados) > 1:
            raise AbordagemRecusada(f"pessoa {dados.pessoa_id}: {len(achados)} contatos no HubSpot com o mesmo "
                                    "perfil do LinkedIn; resolva a duplicata no HubSpot antes")
        if achados:
            return _reaproveitar(achados[0], dados)

    if dados.email:
        # O HubSpot recusa criar um segundo contato com o mesmo e-mail: quem já
        # tem o e-mail é a pessoa, salvo se o perfil do LinkedIn dele for outro.
        com_email = cliente.buscar("contacts", [[{"propertyName": "email", "operator": "EQ", "value": dados.email}]],
                                   lidas)
        if dados.slug and any(_perfis(c, config) and dados.slug not in _perfis(c, config) for c in com_email):
            raise AbordagemRecusada(f"pessoa {dados.pessoa_id}: o e-mail guardado já está num contato do HubSpot "
                                    "com outro perfil do LinkedIn; resolva no HubSpot antes")
        if len(com_email) > 1:
            raise AbordagemRecusada(f"pessoa {dados.pessoa_id}: {len(com_email)} contatos no HubSpot com o mesmo "
                                    "e-mail; resolva no HubSpot antes")
        if com_email:
            return com_email[0]["id"], False, False

    filtros = [{"propertyName": "firstname", "operator": "EQ", "value": dados.nome},
               {"propertyName": "company", "operator": "EQ", "value": dados.empresa}]
    if dados.sobrenome:
        filtros.insert(1, {"propertyName": "lastname", "operator": "EQ", "value": dados.sobrenome})
    candidatos = cliente.buscar("contacts", [filtros], lidas)
    # Mesmo nome e empresa, mas outro perfil do LinkedIn: é outra pessoa.
    if dados.slug:
        candidatos = [c for c in candidatos if not _perfis(c, config) or dados.slug in _perfis(c, config)]
    if len(candidatos) > 1:
        raise AbordagemRecusada(f"pessoa {dados.pessoa_id}: {len(candidatos)} contatos no HubSpot com o mesmo "
                                "nome e empresa; resolva no HubSpot antes")
    if candidatos:
        return _reaproveitar(candidatos[0], dados)

    criado = cliente.criar("contacts", propriedades_do_contato(dados, config))
    return criado["id"], True, False


def _resolver_negocio(cliente: ClienteHubSpot, contato_id: str, dados: DadosContato,
                      config: ConfigHubSpot) -> tuple[str, bool]:
    """Negócio aberto do contato no pipeline configurado (False) ou o criado agora (True)."""
    a = config.abordagem
    for negocio_id in cliente.associados("contacts", contato_id, "deals"):
        negocio = cliente.ler("deals", negocio_id, ["pipeline", "dealstage"])
        propriedades = negocio["properties"]
        if propriedades.get("pipeline") == a.pipeline and \
                propriedades.get("dealstage") not in config.exclusoes.estagios_fechados:
            return negocio["id"], False
    criado = cliente.criar(
        "deals",
        {"dealname": nome_do_negocio(dados, config), "pipeline": a.pipeline, "dealstage": a.estagio},
        associacoes=[{"to": {"id": contato_id},
                      "types": [{"associationCategory": "HUBSPOT_DEFINED",
                                 "associationTypeId": ASSOCIACAO_NEGOCIO_CONTATO}]}],
    )
    return criado["id"], True


def abordar_no_hubspot(pessoa_id: int, lista: Lista, *, conn: Conexao, cliente: ClienteHubSpot,
                       config: ConfigHubSpot, relogio: Relogio) -> ResultadoAbordagem:
    """Cria (ou reaproveita) contato e negócio e grava a abordagem. Idempotente; retoma depois de queda."""
    config = config_da_lista(conn, lista, config)
    intencao = intencao_aberta(conn, pessoa_id, lista)
    retomada = intencao is not None
    quando: datetime = relogio()
    agora = iso(quando)

    if intencao is None or intencao.estado == ESTADO_INICIADA:
        # Nada confirmado no HubSpot ainda: a elegibilidade decide de novo.
        try:
            conferir_abordavel(carregar_para_fila(conn, pessoa_id, lista), lista, quando,
                               horas_validade_exclusoes=config.exclusoes.horas_validade)
        except AbordagemRecusada:
            if intencao is not None:
                _cancelar(conn, intencao, agora)
            raise
    dados = dados_do_contato(conn, pessoa_id)

    if intencao is None or intencao.contato_id is None:
        conferir_esquema(cliente, config)
    if intencao is None:
        _abrir_intencao(conn, pessoa_id, lista, agora)
        intencao = intencao_aberta(conn, pessoa_id, lista)
        assert intencao is not None

    contato_id, contato_criado = intencao.contato_id, intencao.contato_criado
    email_divergente = False
    if contato_id is None:
        try:
            contato_id, contato_criado, email_divergente = _resolver_contato(cliente, dados, config)
        except AbordagemRecusada:
            # Ambiguidade achada antes de qualquer criação: nada a retomar.
            _cancelar(conn, intencao, agora)
            raise
        dono = conn.execute("SELECT pessoa_id FROM identificadores WHERE tipo = 'hubspot' AND valor = ?",
                            (contato_id,)).fetchone()
        if dono is not None and dono[0] != pessoa_id:
            _cancelar(conn, intencao, agora)
            raise AbordagemRecusada(f"o contato do HubSpot achado já está ligado à pessoa {dono[0]}")
        _executar(conn, "UPDATE hubspot_abordagens SET estado = ?, contato_id = ?, contato_criado = ?, "
                        f"atualizada_em = {_MAIOR_QUE_INICIO} WHERE id = ?",
                  (ESTADO_CONTATO, contato_id, int(bool(contato_criado)), agora, agora, intencao.id))
        log.info("abordagem da pessoa %d: contato %s (%s)", pessoa_id, contato_id,
                 "criado" if contato_criado else "reaproveitado")

    negocio_id, negocio_criado = intencao.negocio_id, intencao.negocio_criado
    if negocio_id is None:
        negocio_id, negocio_criado = _resolver_negocio(cliente, contato_id, dados, config)
        _executar(conn, "UPDATE hubspot_abordagens SET estado = ?, negocio_id = ?, negocio_criado = ?, "
                        f"atualizada_em = {_MAIOR_QUE_INICIO} WHERE id = ?",
                  (ESTADO_NEGOCIO, negocio_id, int(bool(negocio_criado)), agora, agora, intencao.id))
        log.info("abordagem da pessoa %d: negócio %s (%s)", pessoa_id, negocio_id,
                 "criado" if negocio_criado else "reaproveitado")

    def _concluir(c: Conexao) -> None:
        c.execute(f"UPDATE hubspot_abordagens SET estado = ?, atualizada_em = {_MAIOR_QUE_INICIO} WHERE id = ?",
                  (ESTADO_CONCLUIDA, agora, agora, intencao.id))

    gravar_abordagem(conn, pessoa_id, Abordagem(lista.codigo, contato_id, agora), antes_do_commit=_concluir)
    return ResultadoAbordagem(pessoa_id, lista.codigo, contato_id, bool(contato_criado), negocio_id,
                              bool(negocio_criado), agora, retomada, email_divergente)
