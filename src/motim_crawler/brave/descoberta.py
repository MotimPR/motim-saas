"""A Brave na etapa de descoberta (decisão 18: a descoberta roda todo dia).

A CLI entrega à etapa uma ``FonteBrave``, e não o adaptador: o adaptador só
nasce na execução, com o banco da rodada, porque precisa dele para duas
coisas que a sondagem da F0 já faz do mesmo jeito:

- sincronizar o registro versionado (``config/consultas.toml``) com a tabela
  ``consultas`` (``registro.sincronizar_registro``);
- conferir a cota do mês somada no banco antes de cada requisição
  (``cota.ControleCota``, ligado ao ``reservar_chamada`` do cliente).

O cliente e o adaptador são os de ``cliente.py``, com o teto de chamadas da
rodada. O resto mora na etapa (``etapas.Descoberta``), que é a mesma para
qualquer fonte de termo: a consulta pendente vem primeiro, a régua é
``regua.avaliar_item`` (o gate 1, a âncora na admissão no banco), a lápide é
``banco.tem_lapide`` e a parada por cota, teto ou disjuntor segue
``cliente.motivo_da_parada``, a mesma regra da sondagem.

Montar não chama nada. A simulação usa só ``plano``, que lê o banco.
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field

from motim_crawler.banco import Conexao
from motim_crawler.brave.cliente import FONTE, AdaptadorBrave, ClienteBrave
from motim_crawler.brave.config import ConfigBrave
from motim_crawler.brave.cota import ControleCota, mes_de, usadas_no_mes
from motim_crawler.http import Transporte, transporte_urllib
from motim_crawler.registro import Registro, ids_no_banco, sincronizar_registro
from motim_crawler.relogio import Relogio, agora_iso


@dataclass
class FonteBrave:
    """A fonte ``brave_search`` de uma rodada de descoberta (protocolo ``FonteComPreparo``)."""

    token: str = field(repr=False)
    config: ConfigBrave
    registro: Registro
    teto_chamadas: int
    transporte: Transporte = transporte_urllib
    dormir: Callable[[float], None] | None = None
    monotonico: Callable[[], float] | None = None
    codigo: str = FONTE
    # O adaptador da execução, guardado para o relatório (X-RateLimit-Remaining).
    adaptador: AdaptadorBrave | None = field(default=None, init=False, repr=False)

    def plano(self, conn: Conexao, relogio: Relogio) -> list[str]:
        """Só lê: a cota do mês e as consultas do registro que ainda não estão no banco."""
        mes = mes_de(relogio)
        usadas = usadas_no_mes(conn, FONTE, mes)
        cota = self.config.cota_mensal
        no_banco = ids_no_banco(conn)
        fora = [c.id for c in self.registro.consultas if c.fonte == FONTE and c.enabled and c.id not in no_banco]
        linhas = [f"[{FONTE}] cota do mês {mes}: {usadas} de {cota} usada(s), {max(0, cota - usadas)} restante(s); "
                  f"teto de {self.teto_chamadas} chamada(s) nesta rodada."]
        if fora:
            linhas.append(f"[{FONTE}] registro versão {self.registro.versao}: {len(fora)} consulta(s) ligada(s) "
                          "ainda fora do banco; entram na rodada com --apply.")
        return linhas

    def preparar(self, conn: Conexao, relogio: Relogio) -> AdaptadorBrave:
        """Sincroniza o registro e monta o adaptador com a cota do banco. Não chama a API."""
        sincronizar_registro(conn, self.registro, agora_iso(relogio))
        cota = ControleCota(conn, FONTE, self.config.cota_mensal, relogio)
        opcoes: dict[str, object] = {}
        if self.dormir is not None:
            opcoes["dormir"] = self.dormir
        if self.monotonico is not None:
            opcoes["monotonico"] = self.monotonico
        cliente = ClienteBrave(self.token, api=self.config.api, teto_chamadas=self.teto_chamadas,
                               transporte=self.transporte, reservar_chamada=cota.reservar, **opcoes)
        self.adaptador = AdaptadorBrave(cliente)
        return self.adaptador
