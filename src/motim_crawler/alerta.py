"""Alerta da operação: Slack com menção ao Felipe e e-mail de reserva.

Decisões de 14/11/2026:

- O alerta vai para o Slack da Motim por um webhook de entrada
  (``MOTIM_SLACK_WEBHOOK``), mencionando o Felipe pelo ID dele no Slack
  (``MOTIM_SLACK_MENCAO``). Nenhum dos dois tem valor no repositório.
- O e-mail é a reserva: SMTP da biblioteca padrão, com servidor, remetente e
  destinatário em variáveis de ambiente.
- Prova de entrega: o Slack só conta como entregue com HTTP 200 e corpo
  ``ok``; o SMTP, sem destinatário recusado. Falha no Slack tenta o e-mail;
  falha nos dois fica gravada no arquivo de estado e a CLI sai com código
  diferente de zero. Nunca em silêncio.
- Sem repetição: o mesmo alerta (as mesmas chaves) não sai de novo dentro da
  janela configurada. O estado fica num JSON em ``data/``, escrito de forma
  atômica.
- A mensagem leva só contagens, etapa, motivo e data: nada de nome, e-mail ou
  texto de erro livre, que pode trazer dado de pessoa.
"""

from __future__ import annotations

import json
import re
import smtplib
import ssl
import urllib.error
import urllib.request
from collections.abc import Callable, Mapping
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from email.message import EmailMessage
from pathlib import Path

from motim_crawler.arquivos import escrever_atomico
from motim_crawler.relogio import Relogio, iso, ler_iso

VARIAVEL_WEBHOOK = "MOTIM_SLACK_WEBHOOK"
VARIAVEL_MENCAO = "MOTIM_SLACK_MENCAO"
VARIAVEL_SMTP_SERVIDOR = "MOTIM_SMTP_SERVIDOR"
VARIAVEL_SMTP_PORTA = "MOTIM_SMTP_PORTA"
VARIAVEL_SMTP_SEGURANCA = "MOTIM_SMTP_SEGURANCA"
VARIAVEL_SMTP_USUARIO = "MOTIM_SMTP_USUARIO"
VARIAVEL_SMTP_SENHA = "MOTIM_SMTP_SENHA"
VARIAVEL_REMETENTE = "MOTIM_ALERTA_REMETENTE"
VARIAVEL_DESTINATARIO = "MOTIM_ALERTA_DESTINATARIO"

# Só o host dos webhooks do Slack: a URL errada não manda o alerta para outro lugar.
PREFIXO_WEBHOOK = "https://hooks.slack.com/"
SEGURANCAS_SMTP = ("starttls", "ssl", "nenhuma")
PORTAS_PADRAO = {"starttls": 587, "ssl": 465, "nenhuma": 25}

_MENCAO = re.compile(r"^[UW][A-Z0-9]{2,}$")
_EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")

# Quantas falhas de entrega o arquivo de estado guarda, das mais novas.
MAX_FALHAS_GUARDADAS = 50
# Envios mais velhos que isto saem do estado: já passaram de qualquer janela razoável.
DIAS_GUARDANDO_ENVIOS = 30
# Abaixo disto de tempo restante, o verificador não começa uma tentativa de envio.
SEGUNDOS_MINIMOS_POR_TENTATIVA = 2.0


class ErroEntrega(Exception):
    """Um canal não entregou. A mensagem não leva URL, senha nem dado pessoal."""


@dataclass(frozen=True)
class Alerta:
    # Identidade do alerta para a janela sem repetição (ex.: "atrasada", "falha:12").
    chaves: tuple[str, ...]
    titulo: str
    linhas: tuple[str, ...]


@dataclass(frozen=True)
class Canais:
    slack_webhook: str = ""
    slack_mencao: str = ""
    smtp_servidor: str = ""
    smtp_porta: int = 587
    smtp_seguranca: str = "starttls"
    smtp_usuario: str = ""
    smtp_senha: str = ""
    remetente: str = ""
    destinatario: str = ""
    # Problemas de configuração, sem valor de segredo, para mostrar na saída.
    avisos: tuple[str, ...] = ()

    @property
    def slack_configurado(self) -> bool:
        return bool(self.slack_webhook)

    @property
    def email_configurado(self) -> bool:
        return bool(self.smtp_servidor and self.remetente and self.destinatario)

    @property
    def algum_configurado(self) -> bool:
        return self.slack_configurado or self.email_configurado

    @classmethod
    def do_ambiente(cls, ambiente: Mapping[str, str]) -> "Canais":
        """Lê os canais do ambiente. Valor malformado desliga o canal com aviso, nunca com o valor."""
        def ler(nome: str) -> str:
            return (ambiente.get(nome) or "").strip()

        avisos: list[str] = []
        webhook = ler(VARIAVEL_WEBHOOK)
        if webhook and not webhook.startswith(PREFIXO_WEBHOOK):
            avisos.append(f"{VARIAVEL_WEBHOOK} não é um webhook do Slack (precisa começar com {PREFIXO_WEBHOOK}); "
                          "Slack desligado")
            webhook = ""
        mencao = ler(VARIAVEL_MENCAO)
        if mencao and not _MENCAO.match(mencao):
            avisos.append(f"{VARIAVEL_MENCAO} fora do formato de ID de membro do Slack (ex.: U0123ABCD); "
                          "o alerta sai sem menção")
            mencao = ""
        if webhook and not mencao:
            avisos.append(f"{VARIAVEL_MENCAO} não definido: o alerta no Slack sai sem mencionar ninguém")

        seguranca = ler(VARIAVEL_SMTP_SEGURANCA).lower() or "starttls"
        servidor = ler(VARIAVEL_SMTP_SERVIDOR)
        if seguranca not in SEGURANCAS_SMTP:
            avisos.append(f"{VARIAVEL_SMTP_SEGURANCA} precisa ser {', '.join(SEGURANCAS_SMTP)}; e-mail desligado")
            servidor = ""
            seguranca = "starttls"
        porta_texto = ler(VARIAVEL_SMTP_PORTA)
        porta = PORTAS_PADRAO[seguranca]
        if porta_texto:
            if porta_texto.isdigit() and 0 < int(porta_texto) < 65536:
                porta = int(porta_texto)
            else:
                avisos.append(f"{VARIAVEL_SMTP_PORTA} precisa ser um número de porta; e-mail desligado")
                servidor = ""
        remetente, destinatario = ler(VARIAVEL_REMETENTE), ler(VARIAVEL_DESTINATARIO)
        for nome, valor in ((VARIAVEL_REMETENTE, remetente), (VARIAVEL_DESTINATARIO, destinatario)):
            if valor and not _EMAIL.match(valor):
                avisos.append(f"{nome} não parece um endereço de e-mail; e-mail desligado")
                servidor = ""
        usuario, senha = ler(VARIAVEL_SMTP_USUARIO), ambiente.get(VARIAVEL_SMTP_SENHA) or ""
        if bool(usuario) != bool(senha):
            avisos.append(f"{VARIAVEL_SMTP_USUARIO} e {VARIAVEL_SMTP_SENHA} vão juntos; e-mail desligado")
            servidor = ""
        if servidor and seguranca == "nenhuma" and usuario:
            avisos.append("SMTP com senha e sem criptografia recusado; use starttls ou ssl; e-mail desligado")
            servidor = ""
        return cls(webhook, mencao, servidor, porta, seguranca, usuario, senha, remetente, destinatario,
                   tuple(avisos))


# Conteúdo

def texto_slack(alerta: Alerta, mencao: str) -> str:
    cabeca = f"<@{mencao}> " if mencao else ""
    corpo = "\n".join(f"- {linha}" for linha in alerta.linhas)
    return f"{cabeca}*Motim crawler: {alerta.titulo}*\n{corpo}"


def assunto_email(alerta: Alerta) -> str:
    return f"[Motim crawler] {alerta.titulo}"


def corpo_email(alerta: Alerta) -> str:
    linhas = [f"Motim crawler: {alerta.titulo}", ""]
    linhas += [f"- {linha}" for linha in alerta.linhas]
    linhas += ["", "Enviado pelo e-mail de reserva: o Slack não confirmou a entrega."]
    return "\n".join(linhas) + "\n"


# Canais

@dataclass(frozen=True)
class RespostaSlack:
    status: int
    corpo: bytes


TransporteSlack = Callable[[str, bytes, float], RespostaSlack]


class _SemRedirecionamento(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):  # noqa: D401
        return None


def transporte_slack_urllib(url: str, corpo: bytes, timeout: float) -> RespostaSlack:
    """Transporte real, com urllib. Os testes nunca o usam (há fixture que o barra)."""
    pedido = urllib.request.Request(url, data=corpo, method="POST",
                                    headers={"Content-Type": "application/json; charset=utf-8"})
    abridor = urllib.request.build_opener(_SemRedirecionamento)
    try:
        with abridor.open(pedido, timeout=timeout) as resposta:
            return RespostaSlack(resposta.status, resposta.read(200))
    except urllib.error.HTTPError as exc:
        try:
            lido = exc.read(200) or b""
        except Exception:
            lido = b""
        return RespostaSlack(exc.code, lido)
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        # Só o tipo: a mensagem do sistema pode trazer a URL, que é segredo.
        raise ErroEntrega(f"Slack inacessível ({type(exc).__name__})") from None


def enviar_slack(alerta: Alerta, canais: Canais, *, transporte: TransporteSlack, timeout: float) -> None:
    if not canais.slack_configurado:
        raise ErroEntrega(f"Slack não configurado ({VARIAVEL_WEBHOOK} vazio)")
    corpo = json.dumps({"text": texto_slack(alerta, canais.slack_mencao)}).encode("utf-8")
    resposta = transporte(canais.slack_webhook, corpo, timeout)
    # O webhook de entrada responde 200 com o corpo "ok"; qualquer outra coisa não é entrega.
    if resposta.status != 200:
        raise ErroEntrega(f"Slack respondeu HTTP {resposta.status}")
    if resposta.corpo.strip() != b"ok":
        raise ErroEntrega("Slack respondeu HTTP 200 sem confirmar a entrega")


FabricaSmtp = Callable[..., smtplib.SMTP]


def enviar_email(alerta: Alerta, canais: Canais, *, timeout: float, fabrica_smtp: FabricaSmtp | None = None,
                 fabrica_smtp_ssl: FabricaSmtp | None = None) -> None:
    if not canais.email_configurado:
        raise ErroEntrega(f"e-mail não configurado ({VARIAVEL_SMTP_SERVIDOR}, {VARIAVEL_REMETENTE} e "
                          f"{VARIAVEL_DESTINATARIO})")
    mensagem = EmailMessage()
    mensagem["Subject"] = assunto_email(alerta)
    mensagem["From"] = canais.remetente
    mensagem["To"] = canais.destinatario
    mensagem.set_content(corpo_email(alerta))
    contexto = ssl.create_default_context()
    conexao = None
    try:
        # A fábrica é lida na hora da chamada, para a barreira dos testes valer.
        if canais.smtp_seguranca == "ssl":
            fabrica = fabrica_smtp_ssl or smtplib.SMTP_SSL
            conexao = fabrica(canais.smtp_servidor, canais.smtp_porta, timeout=timeout, context=contexto)
        else:
            fabrica = fabrica_smtp or smtplib.SMTP
            conexao = fabrica(canais.smtp_servidor, canais.smtp_porta, timeout=timeout)
            if canais.smtp_seguranca == "starttls":
                conexao.starttls(context=contexto)
        if canais.smtp_usuario:
            conexao.login(canais.smtp_usuario, canais.smtp_senha)
        recusados = conexao.send_message(mensagem)
        if recusados:
            raise ErroEntrega(f"o servidor SMTP recusou {len(recusados)} destinatário(s)")
        conexao.quit()
        conexao = None
    except (smtplib.SMTPException, OSError) as exc:
        raise ErroEntrega(f"SMTP falhou ({type(exc).__name__})") from None
    finally:
        if conexao is not None:
            try:
                conexao.close()
            except Exception:
                pass


# Estado: janela sem repetição e falhas de entrega

def caminho_estado(banco: Path) -> Path:
    # Ao lado do banco (data/, fora do git e do vault).
    return banco.resolve().parent / "alerta-estado.json"


def carregar_estado(caminho: Path) -> tuple[dict, str | None]:
    """Devolve o estado e um aviso. Estado ilegível vale como vazio: repetir é melhor que calar."""
    try:
        dados = json.loads(caminho.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return {"enviados": {}, "falhas_entrega": []}, None
    except (OSError, ValueError) as exc:
        return {"enviados": {}, "falhas_entrega": []}, f"estado do alerta ilegível ({type(exc).__name__}); recomeçado"
    if not isinstance(dados, dict):
        return {"enviados": {}, "falhas_entrega": []}, "estado do alerta fora do formato; recomeçado"
    enviados = dados.get("enviados")
    falhas = dados.get("falhas_entrega")
    dados["enviados"] = enviados if isinstance(enviados, dict) else {}
    dados["falhas_entrega"] = falhas if isinstance(falhas, list) else []
    return dados, None


def salvar_estado(caminho: Path, estado: dict) -> None:
    escrever_atomico(caminho, json.dumps(estado, ensure_ascii=False, indent=2, sort_keys=True) + "\n")


def _enviado_em(estado: dict, chave: str) -> datetime | None:
    texto = estado["enviados"].get(chave)
    if not isinstance(texto, str):
        return None
    try:
        return ler_iso(texto)
    except ValueError:
        return None


def _dentro_da_janela(estado: dict, chaves: tuple[str, ...], agora: datetime, janela: timedelta) -> bool:
    if not chaves:
        return False
    for chave in chaves:
        quando = _enviado_em(estado, chave)
        if quando is None or agora - quando >= janela or quando > agora:
            return False
    return True


@dataclass
class Entrega:
    # "entregue", "suprimido" (já enviado dentro da janela) ou "falhou".
    situacao: str
    canal: str | None = None
    falhas: list[str] = field(default_factory=list)
    avisos: list[str] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return self.situacao in ("entregue", "suprimido")


def entregar(
    alerta: Alerta,
    canais: Canais,
    *,
    caminho: Path,
    relogio: Relogio,
    janela_horas: int,
    timeout: float,
    restante: Callable[[], float],
    transporte_slack: TransporteSlack | None = None,
    fabrica_smtp: FabricaSmtp | None = None,
    fabrica_smtp_ssl: FabricaSmtp | None = None,
    ignorar_janela: bool = False,
) -> Entrega:
    """Manda o alerta pelo Slack e, se falhar, pelo e-mail. Grava o desfecho no estado."""
    agora = relogio()
    estado, aviso = carregar_estado(caminho)
    avisos = [aviso] if aviso else []
    avisos += list(canais.avisos)
    if not ignorar_janela and _dentro_da_janela(estado, alerta.chaves, agora, timedelta(hours=janela_horas)):
        return Entrega("suprimido", avisos=avisos)

    falhas: list[str] = []
    canal: str | None = None
    tentativas: list[tuple[str, Callable[[float], None]]] = [
        ("slack", lambda t: enviar_slack(alerta, canais, transporte=transporte_slack or transporte_slack_urllib,
                                         timeout=t)),
        ("email", lambda t: enviar_email(alerta, canais, timeout=t, fabrica_smtp=fabrica_smtp,
                                         fabrica_smtp_ssl=fabrica_smtp_ssl)),
    ]
    for nome, tentar in tentativas:
        sobra = restante()
        if sobra < SEGUNDOS_MINIMOS_POR_TENTATIVA:
            falhas.append(f"{nome}: sem tempo dentro do limite do verificador")
            continue
        try:
            tentar(min(float(timeout), sobra))
        except ErroEntrega as exc:
            falhas.append(f"{nome}: {exc}")
            continue
        except AssertionError:
            # Barreira dos testes contra rede real: tem de aparecer, não virar falha de canal.
            raise
        except Exception as exc:
            # Erro inesperado num canal não pode impedir a tentativa no outro.
            falhas.append(f"{nome}: erro inesperado ({type(exc).__name__})")
            continue
        canal = nome
        break

    limite = agora - timedelta(days=DIAS_GUARDANDO_ENVIOS)
    estado["enviados"] = {c: q for c, q in estado["enviados"].items()
                          if (d := _enviado_em(estado, c)) is not None and d >= limite}
    if canal is not None:
        for chave in alerta.chaves:
            estado["enviados"][chave] = iso(agora)
        estado["ultimo_envio"] = {"em": iso(agora), "canal": canal, "chaves": list(alerta.chaves),
                                  "falhas_antes": falhas}
        resultado = Entrega("entregue", canal, falhas, avisos)
    else:
        estado["falhas_entrega"].append({"em": iso(agora), "chaves": list(alerta.chaves), "falhas": falhas})
        estado["falhas_entrega"] = estado["falhas_entrega"][-MAX_FALHAS_GUARDADAS:]
        resultado = Entrega("falhou", None, falhas, avisos)
    try:
        salvar_estado(caminho, estado)
    except OSError as exc:
        # Sem o estado, o próximo verificador repete o alerta; melhor que calar.
        resultado.avisos.append(f"não consegui gravar o estado do alerta ({type(exc).__name__})")
    return resultado
