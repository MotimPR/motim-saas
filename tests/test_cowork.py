"""Conferência pelo Cowork: geração da lista do dia e importação do resultado.

Dados sintéticos, sem rede. Nenhum código daqui abre o LinkedIn: os testes só
escrevem e leem o CSV que o Cowork preencheria.
"""

import csv
import io
import json
import re
from datetime import timedelta

import pytest

from conftest import AGORA, MOMENTO, SEGREDO_TESTE, inserir_pessoa
from motim_crawler import banco, cowork
from motim_crawler.cli import main
from motim_crawler.cowork import CAPACIDADE_DIARIA, CapacidadeDiaria, Selecao, selecionar
from motim_crawler.relogio import relogio_fixo

DATA = "2026-11-13"
CARGO_VELHO = "2026-01-02T00:00:00Z"
_EMAIL = re.compile(r"[\w.+-]+@[\w-]+\.[\w.]+")


def _pessoa(conn, slug, *, nota=50, status="candidato", motivo=None, confirmada=False,
            cargo_conferido_em=None, papel="decisor", cargo="Diretora Financeira", empresa=None,
            evidencia_escola=False):
    pid = inserir_pessoa(conn, nome=f"Pessoa {slug}", cargo=cargo, empresa=empresa or f"Empresa {slug}",
                         papel=papel, nota=nota, confirmado_em=AGORA if confirmada else None,
                         cargo_conferido_em=cargo_conferido_em,
                         status=status, motivo=motivo)
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'linkedin_slug', ?, 1, 'manual', ?)", (pid, slug, AGORA))
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, motivo, atualizado_em) VALUES (?, 1, ?, ?, ?)",
                 (pid, status, motivo, AGORA))
    if evidencia_escola or confirmada:
        conn.execute("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) "
                     "VALUES (?, 'manual', 'Direito pela USP', 'escola_curso', 'forte', ?, 1)", (pid, AGORA))
    return pid


def _confirmado(conn, slug, **campos):
    """Já confirmado, decisor, com o cargo conferido há mais de 60 dias: precisa reconfirmar."""
    campos.setdefault("cargo_conferido_em", CARGO_VELHO)
    campos.setdefault("status", "confirmado")
    return _pessoa(conn, slug, confirmada=True, **campos)


def _rodar(caminho, *args, relogio=None, saida=None):
    saida = saida if saida is not None else io.StringIO()
    codigo = main(["--db", str(caminho), *args], relogio=relogio or relogio_fixo(MOMENTO), saida=saida)
    return codigo, saida.getvalue()


def _gerar(caminho, data=DATA, apply=True, relogio=None):
    args = ["cowork", "gerar", "--data", data] + (["--apply"] if apply else [])
    return _rodar(caminho, *args, relogio=relogio)


def _arquivo(caminho, data=DATA):
    return caminho.parent / "cowork" / f"cowork-direito_usp-{data}.csv"


def _ler(caminho_csv):
    texto = caminho_csv.read_text(encoding="utf-8-sig")
    return list(csv.DictReader(io.StringIO(texto)))


def _preencher(caminho_csv, destino, resultados, padrao=None):
    """Preenche as colunas de resultado como o Cowork faria. ``resultados`` vai por pessoa_id."""
    linhas = _ler(caminho_csv)
    for linha in linhas:
        valores = resultados.get(int(linha["pessoa_id"]), padrao)
        if valores is not None:
            linha.update(valores)
    buffer = io.StringIO()
    escritor = csv.DictWriter(buffer, fieldnames=cowork.COLUNAS, lineterminator="\n")
    escritor.writeheader()
    escritor.writerows(linhas)
    destino.write_text(buffer.getvalue(), encoding="utf-8")
    return destino


def _importar(caminho, arquivo, apply=True, relogio=None):
    args = ["cowork", "importar", "--arquivo", str(arquivo)] + (["--apply"] if apply else [])
    return _rodar(caminho, *args, relogio=relogio)


CONFERE = {"curso": "Direito", "unidade": "Largo", "nivel": "graduação", "ano": "1998",
           "cargo_atual": "Diretora Financeira", "empresa_atual": "Alfa S.A.", "resultado": "confere"}
INCONCLUSIVO = {"resultado": "inconclusivo"}


def _status(conn, pid):
    pl = conn.execute("SELECT status, motivo FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone()
    p = conn.execute("SELECT status, motivo, confirmado_em, cargo_conferido_em FROM pessoas WHERE id = ?",
                     (pid,)).fetchone()
    return (pl["status"], pl["motivo"]), p


# Divisão das vagas (regra pura)

def test_capacidade_e_decisao_de_13_11():
    assert (CAPACIDADE_DIARIA.total, CAPACIDADE_DIARIA.reconfirmacoes) == (10, 3)
    with pytest.raises(ValueError):
        CapacidadeDiaria(total=3, reconfirmacoes=4)


def test_selecionar_tres_mais_sete():
    s = selecionar(list(range(1, 6)), list(range(10, 30)))
    assert s == Selecao((1, 2, 3), tuple(range(10, 17)))
    assert len(s.ids) == 10


def test_selecionar_sem_reconfirmacao_as_vagas_vao_para_os_novos():
    assert selecionar([], list(range(10, 30))).confirmar == tuple(range(10, 20))
    assert selecionar([1], list(range(10, 30))) == Selecao((1,), tuple(range(10, 19)))


def test_sobra_dos_novos_nao_vai_para_reconfirmacao():
    assert selecionar(list(range(1, 9)), [20]) == Selecao((1, 2, 3), (20,))


def test_rampa_so_pela_configuracao():
    assert len(selecionar([], list(range(100)), CapacidadeDiaria(total=15, reconfirmacoes=3)).ids) == 15


# Geração

def test_gerar_ordem_tres_reconfirmacoes_depois_sete_novos(caminho_banco, conn):
    recon = [_confirmado(conn, f"conf-{i}", nota=40 + i) for i in range(5)]
    novos = [_pessoa(conn, f"novo-{i}", nota=10 + i) for i in range(9)]
    codigo, texto = _gerar(caminho_banco)
    assert codigo == 0, texto
    linhas = conn.execute("SELECT pessoa_id, tipo, ordem, estado FROM conferencias ORDER BY ordem").fetchall()
    assert [r["tipo"] for r in linhas] == ["reconfirmar"] * 3 + ["confirmar"] * 7
    # Reconfirmação pela nota (maior primeiro); novos também.
    assert [r["pessoa_id"] for r in linhas[:3]] == [recon[4], recon[3], recon[2]]
    assert [r["pessoa_id"] for r in linhas[3:]] == list(reversed(novos))[:7]
    assert {r["estado"] for r in linhas} == {"pendente"}
    arquivo = _ler(_arquivo(caminho_banco))
    assert [int(l["pessoa_id"]) for l in arquivo] == [r["pessoa_id"] for r in linhas]
    assert arquivo[0]["tipo"] == "reconfirmar" and arquivo[0]["conferir"] == "cargo; empresa"
    assert arquivo[3]["conferir"] == "curso; unidade; nível; ano; cargo; empresa"
    assert arquivo[0]["url_perfil"] == "https://www.linkedin.com/in/conf-4/"
    assert arquivo[0]["cargo_declarado"] == "Diretora Financeira" and arquivo[0]["declarado_em"] == "2026-01-02"
    assert all(l[c] == "" for l in arquivo for c in cowork.COLUNAS_RESULTADO)
    assert "valores aceitos" in texto


def test_gerar_sem_reconfirmacao_pendente_da_dez_novos(caminho_banco, conn):
    for i in range(12):
        _pessoa(conn, f"novo-{i}", nota=i)
    # Confirmado com o cargo conferido há pouco não precisa reconfirmar.
    _confirmado(conn, "fresco", cargo_conferido_em=AGORA)
    assert _gerar(caminho_banco)[0] == 0
    tipos = [r[0] for r in conn.execute("SELECT tipo FROM conferencias ORDER BY ordem")]
    assert tipos == ["confirmar"] * 10


def test_reconfirmacao_respeita_vetos_e_teto_por_empresa(caminho_banco, conn):
    a = _confirmado(conn, "a", nota=90, empresa="Mesma Empresa")
    _confirmado(conn, "b", nota=80, empresa="Mesma Empresa")  # mesmo papel e empresa: fica para depois
    _confirmado(conn, "advogado", nota=70, cargo="Advogado", papel="nao_decisor")
    c = _confirmado(conn, "c", nota=60)
    assert _gerar(caminho_banco)[0] == 0
    recon = [r[0] for r in conn.execute("SELECT pessoa_id FROM conferencias WHERE tipo = 'reconfirmar' ORDER BY ordem")]
    assert recon == [a, c]


def test_confirmacao_pula_quem_tem_veto_que_a_conferencia_nao_resolve(caminho_banco, conn):
    ok = _pessoa(conn, "ok", nota=10)
    cliente = _pessoa(conn, "cliente", nota=90)
    conn.execute("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('pessoa', ?, 'cliente', 'hubspot', ?, ?)", (cliente, AGORA, AGORA))
    descartado = _pessoa(conn, "descartado", nota=95, status="descartado", motivo="obituario")
    assert _gerar(caminho_banco)[0] == 0
    ids = [r[0] for r in conn.execute("SELECT pessoa_id FROM conferencias")]
    assert ids == [ok] and cliente not in ids and descartado not in ids


def test_gerar_e_idempotente_para_a_mesma_data(caminho_banco, conn):
    for i in range(4):
        _pessoa(conn, f"novo-{i}", nota=i)
    assert _gerar(caminho_banco)[0] == 0
    primeiro = _arquivo(caminho_banco).read_bytes()
    _pessoa(conn, "chegou-depois", nota=99)
    codigo, texto = _gerar(caminho_banco)
    assert codigo == 0 and "já existia" in texto
    assert conn.execute("SELECT count(*) FROM conferencias").fetchone()[0] == 4
    assert _arquivo(caminho_banco).read_bytes() == primeiro
    # Quem está numa lista em aberto não entra na lista do dia seguinte.
    amanha = relogio_fixo(MOMENTO + timedelta(days=1))
    assert _gerar(caminho_banco, "2026-11-14", relogio=amanha)[0] == 0
    assert [r[0] for r in conn.execute("SELECT pessoa_id FROM conferencias WHERE data = '2026-11-14'")] == [5]


def test_gerar_em_simulacao_nao_grava(caminho_banco, conn):
    _pessoa(conn, "novo", nota=1)
    antes = caminho_banco.read_bytes()
    codigo, texto = _gerar(caminho_banco, apply=False)
    assert codigo == 0 and "[simulação]" in texto and "1 para confirmar" in texto
    assert caminho_banco.read_bytes() == antes
    assert conn.execute("SELECT count(*) FROM conferencias").fetchone()[0] == 0
    assert not _arquivo(caminho_banco).parent.exists()


def test_gerar_recusa_data_passada(caminho_banco, conn):
    codigo, texto = _gerar(caminho_banco, "2026-11-01")
    assert codigo == 2 and "já passou" in texto


def test_email_nunca_aparece_no_arquivo_gerado(caminho_banco, conn):
    pid = _pessoa(conn, "com-email", nota=1, cargo="Diretora (fulana@exemplo.com.br)")
    conn.execute("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) "
                 "VALUES (?, 'manual', 'Contato: fulana@exemplo.com.br, Direito pela USP', 'escola_curso', 'fraca', "
                 "?, 1)", (pid, AGORA))
    conn.execute("UPDATE pessoas SET cargo = 'Diretora' WHERE id = ?", (pid,))
    assert _gerar(caminho_banco)[0] == 0
    texto = _arquivo(caminho_banco).read_text(encoding="utf-8-sig")
    assert str(pid) in texto
    assert not _EMAIL.search(texto)
    assert not any("mail" in coluna for coluna in cowork.COLUNAS)


# Importação

@pytest.fixture
def lista_gerada(caminho_banco, conn):
    """Uma lista do dia com uma reconfirmação e uma confirmação nova."""
    recon = _confirmado(conn, "recon", nota=80, empresa="Alfa S.A.")
    novo = _pessoa(conn, "novo", nota=50)
    assert _gerar(caminho_banco)[0] == 0
    return {"recon": recon, "novo": novo, "csv": _arquivo(caminho_banco)}


def _resultado(tmp_path, lista, **por_pessoa):
    padrao = {"recon": {"resultado": "confere"}, "novo": CONFERE}
    padrao.update(por_pessoa)
    return _preencher(lista["csv"], tmp_path / "resultado.csv",
                      {lista[chave]: valores for chave, valores in padrao.items()})


def test_confirmacao_valida_grava_evidencia_e_confirma(tmp_path, caminho_banco, conn, lista_gerada):
    novo = lista_gerada["novo"]
    codigo, texto = _importar(caminho_banco, _resultado(tmp_path, lista_gerada))
    assert codigo == 0, texto
    lista, pessoa = _status(conn, novo)
    assert lista == ("confirmado", None)
    assert pessoa["status"] == "confirmado" and pessoa["confirmado_em"] == AGORA
    assert pessoa["cargo_conferido_em"] == AGORA
    evidencias = {(r["prova"], r["forca"]) for r in conn.execute(
        "SELECT prova, forca FROM evidencias WHERE pessoa_id = ? AND fonte = 'cowork'", (novo,))}
    assert evidencias == {("escola_curso", "forte"), ("ano", "forte"), ("cargo", "forte"), ("empresa", "forte")}
    assert conn.execute("SELECT unidade, empresa FROM pessoas WHERE id = ?", (novo,)).fetchone()[:] == (
        "largo", "Alfa S.A.")
    transicao = conn.execute("SELECT de, para FROM transicoes_lista WHERE pessoa_id = ? AND evento = 'status'",
                             (novo,)).fetchone()
    assert transicao[:] == ("candidato", "confirmado")
    estados = {r[0]: (r[1], r[2]) for r in conn.execute("SELECT pessoa_id, estado, resultado FROM conferencias")}
    assert estados[novo] == ("conferida", "confere")
    rodada = conn.execute("SELECT * FROM rodadas").fetchone()
    assert (rodada["etapa"], rodada["status"], rodada["buscados"]) == ("confirmacao", "ok", 2)
    assert json.loads(rodada["parametros"])["resultado"] == {"confirmados": 1, "reconfirmados": 1}
    relatorio = caminho_banco.parent / "relatorios" / f"rodada-{rodada['id']:05d}-confirmacao.md"
    assert "confirmados: 1" in relatorio.read_text()


def test_confirmacao_sem_cargo_nao_confirma_e_sai_da_lista(tmp_path, caminho_banco, conn, lista_gerada):
    novo = lista_gerada["novo"]
    incompleto = dict(CONFERE, cargo_atual="", empresa_atual="")
    assert _importar(caminho_banco, _resultado(tmp_path, lista_gerada, novo=incompleto))[0] == 0
    lista, pessoa = _status(conn, novo)
    assert lista == ("candidato", None) and pessoa["confirmado_em"] is None
    assert conn.execute("SELECT count(*) FROM evidencias WHERE pessoa_id = ? AND prova = 'escola_curso' "
                        "AND fonte = 'cowork'", (novo,)).fetchone()[0] == 1
    amanha = relogio_fixo(MOMENTO + timedelta(days=1))
    assert _gerar(caminho_banco, "2026-11-14", relogio=amanha)[0] == 0
    assert conn.execute("SELECT count(*) FROM conferencias WHERE data = '2026-11-14'").fetchone()[0] == 0


@pytest.mark.parametrize("campos, motivo", [
    ({"curso": "Direito", "unidade": "Ribeirão Preto", "nivel": "graduação"}, "ribeirao_preto_confirmada"),
    ({"curso": "Direito", "unidade": "não USP", "nivel": "graduação"}, "nao_usp"),
    ({"curso": "Direito", "unidade": "Largo", "nivel": "pós"}, "so_pos"),
    ({"curso": "outro", "unidade": "outra USP", "nivel": "graduação"}, "outro_curso"),
    ({"curso": "outro", "unidade": "Largo", "nivel": "graduação"}, "outro_curso"),
])
def test_ancora_contrariada_descarta_com_motivo_proprio(tmp_path, caminho_banco, conn, lista_gerada, campos, motivo,
                                                       monkeypatch):
    # Só pós deixa lápide (decisão 26), e a lápide pede o segredo local.
    monkeypatch.setenv("MOTIM_LAPIDE_SEGREDO", SEGREDO_TESTE.decode())
    novo = lista_gerada["novo"]
    resultado = dict(campos, resultado="não confere")
    codigo, texto = _importar(caminho_banco, _resultado(tmp_path, lista_gerada, novo=resultado))
    assert codigo == 0, texto
    lista, pessoa = _status(conn, novo)
    assert lista == ("descartado", motivo)
    assert (pessoa["status"], pessoa["motivo"]) == ("descartado", motivo)
    assert pessoa["confirmado_em"] is None
    rodada = conn.execute("SELECT descartes_por_motivo FROM rodadas").fetchone()[0]
    assert json.loads(rodada) == {motivo: 1}
    # Descarte pela âncora não grava evidência de escola e curso.
    assert conn.execute("SELECT count(*) FROM evidencias WHERE pessoa_id = ? AND fonte = 'cowork' "
                        "AND prova = 'escola_curso'", (novo,)).fetchone()[0] == 0
    # Só pós ganha lápide, pelo mesmo caminho do enriquecimento; os outros descartes, não.
    assert banco.tem_lapide(conn, "linkedin_slug", "novo", SEGREDO_TESTE) is (motivo == "so_pos")
    if motivo == "so_pos":
        assert conn.execute("SELECT motivo FROM lapides").fetchone()[0] == "so_pos"
        assert "lapides_so_pos=1" in texto


def test_so_pos_sem_segredo_recusa_tudo_e_nada_descarta(tmp_path, caminho_banco, conn, lista_gerada):
    so_pos = {"curso": "Direito", "unidade": "Largo", "nivel": "pós", "resultado": "não confere"}
    codigo, texto = _importar(caminho_banco, _resultado(tmp_path, lista_gerada, novo=so_pos))
    assert codigo == 1 and "MOTIM_LAPIDE_SEGREDO" in texto
    assert _status(conn, lista_gerada["novo"])[0] == ("candidato", None)
    assert conn.execute("SELECT count(*) FROM lapides").fetchone()[0] == 0
    assert conn.execute("SELECT count(*) FROM conferencias WHERE estado = 'pendente'").fetchone()[0] == 2


@pytest.mark.parametrize("resultado", ["inconclusivo", "perfil não abriu"])
def test_confirmacao_inconclusiva_de_qualificado_vai_a_a_confirmar(tmp_path, caminho_banco, conn, resultado):
    pid = _pessoa(conn, "qualificada", status="qualificado", evidencia_escola=True)
    assert _gerar(caminho_banco)[0] == 0
    arquivo = _preencher(_arquivo(caminho_banco), tmp_path / "r.csv", {pid: {"resultado": resultado}})
    codigo, texto = _importar(caminho_banco, arquivo)
    assert codigo == 0, texto
    lista, pessoa = _status(conn, pid)
    assert lista == ("a_confirmar", "conferencia_inconclusiva")
    assert (pessoa["status"], pessoa["motivo"]) == ("a_confirmar", "conferencia_inconclusiva")
    assert conn.execute("SELECT descartados FROM rodadas").fetchone()[0] == 0
    # O gate não desfaz: inconclusivo só sai com evidência nova, pela conferência.
    from motim_crawler.fila import LISTA_DIREITO_USP
    from motim_crawler.gate import decidir
    assert decidir(conn, pid, LISTA_DIREITO_USP, relogio=relogio_fixo(MOMENTO)).novo is None


def test_nao_confere_sem_motivo_nao_descarta_e_recusa_tudo(tmp_path, caminho_banco, conn, lista_gerada):
    sem_motivo = {"curso": "Direito", "unidade": "Largo", "nivel": "graduação", "resultado": "não confere"}
    antes = caminho_banco.read_bytes()
    codigo, texto = _importar(caminho_banco, _resultado(tmp_path, lista_gerada, novo=sem_motivo))
    assert codigo == 1 and "sem motivo de descarte" in texto
    assert _status(conn, lista_gerada["novo"])[0] == ("candidato", None)
    assert conn.execute("SELECT count(*) FROM conferencias WHERE estado = 'pendente'").fetchone()[0] == 2
    assert conn.execute("SELECT status FROM rodadas").fetchone()[0] == "abortada"
    assert caminho_banco.read_bytes() != antes  # só a rodada abortada, nada da carga


def test_reconfirmacao_cargo_igual_atualiza_a_data(tmp_path, caminho_banco, conn, lista_gerada):
    recon = lista_gerada["recon"]
    assert _importar(caminho_banco, _resultado(tmp_path, lista_gerada))[0] == 0
    lista, pessoa = _status(conn, recon)
    assert lista == ("confirmado", None)
    assert pessoa["cargo_conferido_em"] == AGORA
    assert conn.execute("SELECT count(*) FROM transicoes_lista WHERE pessoa_id = ? AND evento = 'status'",
                        (recon,)).fetchone()[0] == 0


def test_reconfirmacao_confere_com_o_mesmo_cargo_escrito_de_outro_jeito(tmp_path, caminho_banco, conn, lista_gerada):
    # "Confere" com cargo e empresa iguais aos do banco (sem acento, caixa e forma jurídica) vale.
    igual = {"cargo_atual": "diretora financeira", "empresa_atual": "ALFA SA", "resultado": "confere"}
    assert _importar(caminho_banco, _resultado(tmp_path, lista_gerada, recon=igual))[0] == 0
    assert _status(conn, lista_gerada["recon"])[1]["cargo_conferido_em"] == AGORA


def test_reconfirmacao_confere_com_cargo_diferente_e_erro(tmp_path, caminho_banco, conn, lista_gerada):
    diferente = {"cargo_atual": "CEO", "empresa_atual": "Alfa S.A.", "resultado": "confere"}
    codigo, texto = _importar(caminho_banco, _resultado(tmp_path, lista_gerada, recon=diferente))
    assert codigo == 1 and "cargo diferente do banco" in texto
    assert _status(conn, lista_gerada["recon"])[1]["cargo_conferido_em"] == CARGO_VELHO


def test_reconfirmacao_cargo_mudado_reabre_o_gate(tmp_path, caminho_banco, conn, lista_gerada):
    recon = lista_gerada["recon"]
    mudou = {"cargo_atual": "CEO", "empresa_atual": "Beta Ltda", "resultado": "não confere"}
    assert _importar(caminho_banco, _resultado(tmp_path, lista_gerada, recon=mudou))[0] == 0
    lista, pessoa = _status(conn, recon)
    assert lista == ("a_confirmar", "cargo_desatualizado")
    assert pessoa["cargo_conferido_em"] == CARGO_VELHO  # a data só muda com conferência bem-sucedida
    linha = conn.execute("SELECT cargo, empresa, cargo_fonte FROM pessoas WHERE id = ?", (recon,)).fetchone()
    assert linha[:] == ("CEO", "Beta Ltda", "cowork")


def test_reconfirmacao_cargo_mudado_para_fora_do_perfil_pausa(tmp_path, caminho_banco, conn, lista_gerada):
    recon = lista_gerada["recon"]
    mudou = {"cargo_atual": "Advogado", "empresa_atual": "Gama Advogados", "resultado": "não confere"}
    assert _importar(caminho_banco, _resultado(tmp_path, lista_gerada, recon=mudou))[0] == 0
    lista, pessoa = _status(conn, recon)
    assert lista == ("pausado", "posicao_nova_fora_do_perfil")
    assert (pessoa["status"], pessoa["motivo"]) == ("pausado", "posicao_nova_fora_do_perfil")


def test_reconfirmacao_fecha_o_gate_reaberto(tmp_path, caminho_banco, conn):
    pid = _confirmado(conn, "reaberto", status="a_confirmar", motivo="cargo_desatualizado")
    assert _gerar(caminho_banco)[0] == 0
    assert conn.execute("SELECT tipo FROM conferencias WHERE pessoa_id = ?", (pid,)).fetchone()[0] == "reconfirmar"
    arquivo = _preencher(_arquivo(caminho_banco), tmp_path / "r.csv", {pid: {"resultado": "confere"}})
    assert _importar(caminho_banco, arquivo)[0] == 0
    lista, pessoa = _status(conn, pid)
    assert lista == ("confirmado", None) and pessoa["status"] == "confirmado"
    assert pessoa["cargo_conferido_em"] == AGORA


@pytest.mark.parametrize("resultado, estado", [("inconclusivo", "inconclusiva"), ("perfil não abriu", "nao_aberta")])
def test_inconclusivo_soma_tentativa_e_nao_muda_nada(tmp_path, caminho_banco, conn, lista_gerada, resultado, estado):
    recon, novo = lista_gerada["recon"], lista_gerada["novo"]
    antes = {pid: tuple(_status(conn, pid)[1]) for pid in (recon, novo)}
    falhou = {"resultado": resultado}
    assert _importar(caminho_banco, _resultado(tmp_path, lista_gerada, recon=falhou, novo=falhou))[0] == 0
    for pid in (recon, novo):
        assert tuple(_status(conn, pid)[1]) == antes[pid]
    linhas = conn.execute("SELECT estado, tentativas FROM conferencias").fetchall()
    assert {(r[0], r[1]) for r in linhas} == {(estado, 1)}
    assert conn.execute("SELECT count(*) FROM evidencias WHERE fonte = 'cowork'").fetchone()[0] == 0
    assert conn.execute("SELECT descartados FROM rodadas").fetchone()[0] == 0

    # Sai da lista diária até chegar evidência nova de outra fonte.
    amanha = relogio_fixo(MOMENTO + timedelta(days=1))
    assert _gerar(caminho_banco, "2026-11-14", relogio=amanha)[0] == 0
    assert conn.execute("SELECT count(*) FROM conferencias WHERE data = '2026-11-14'").fetchone()[0] == 0
    conn.execute("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) "
                 "VALUES (?, 'manual', 'Faculdade de Direito da USP', 'escola_curso', 'media', "
                 "'2026-11-14T12:00:00Z', 1)", (novo,))
    depois = relogio_fixo(MOMENTO + timedelta(days=2))
    assert _gerar(caminho_banco, "2026-11-15", relogio=depois)[0] == 0
    nova = conn.execute("SELECT pessoa_id, tentativas FROM conferencias WHERE data = '2026-11-15'").fetchall()
    assert [(r[0], r[1]) for r in nova] == [(novo, 1)]


def test_tentativas_acumulam(tmp_path, caminho_banco, conn, lista_gerada):
    novo = lista_gerada["novo"]
    assert _importar(caminho_banco, _resultado(tmp_path, lista_gerada, novo=INCONCLUSIVO))[0] == 0
    conn.execute("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) "
                 "VALUES (?, 'manual', 'Direito pela USP', 'escola_curso', 'media', '2026-11-14T12:00:00Z', 1)",
                 (novo,))
    depois = relogio_fixo(MOMENTO + timedelta(days=2))
    assert _gerar(caminho_banco, "2026-11-15", relogio=depois)[0] == 0
    arquivo = _preencher(_arquivo(caminho_banco, "2026-11-15"), tmp_path / "r2.csv", {novo: INCONCLUSIVO})
    assert _importar(caminho_banco, arquivo, relogio=depois)[0] == 0
    assert conn.execute("SELECT tentativas FROM conferencias WHERE data = '2026-11-15'").fetchone()[0] == 2


# Validação do arquivo

def test_valor_fora_da_lista_e_erro_contado_e_nada_grava(tmp_path, caminho_banco, conn, lista_gerada):
    ruim = dict(CONFERE, unidade="FGV", curso="Medicina")
    codigo, texto = _importar(caminho_banco, _resultado(tmp_path, lista_gerada, novo=ruim))
    assert codigo == 1
    assert "2 erro(s) de linha" in texto and "unidade fora da lista" in texto and "curso fora da lista" in texto
    # A outra linha, válida, também não foi gravada: tudo ou nada.
    assert _status(conn, lista_gerada["recon"])[1]["cargo_conferido_em"] == CARGO_VELHO
    assert conn.execute("SELECT count(*) FROM conferencias WHERE estado = 'pendente'").fetchone()[0] == 2
    assert conn.execute("SELECT count(*) FROM evidencias WHERE fonte = 'cowork'").fetchone()[0] == 0


def test_resultado_vazio_e_erro(tmp_path, caminho_banco, conn, lista_gerada):
    codigo, texto = _importar(caminho_banco, _resultado(tmp_path, lista_gerada, novo={"resultado": ""}))
    assert codigo == 1 and "resultado vazio" in texto


def test_pessoa_fora_da_lista_recusa_o_arquivo(tmp_path, caminho_banco, conn, lista_gerada):
    intrusa = _pessoa(conn, "intrusa", nota=1)
    arquivo = _resultado(tmp_path, lista_gerada)
    texto = arquivo.read_text(encoding="utf-8")
    linha = texto.splitlines()[-1].replace(f",{lista_gerada['novo']},", f",{intrusa},", 1)
    arquivo.write_text(texto + linha + "\n", encoding="utf-8")
    codigo, saida = _importar(caminho_banco, arquivo)
    assert codigo == 1 and f"a pessoa {intrusa} não está em aberto" in saida
    assert conn.execute("SELECT count(*) FROM conferencias WHERE estado = 'pendente'").fetchone()[0] == 2


def test_linha_de_outra_data_recusa_o_arquivo(tmp_path, caminho_banco, conn, lista_gerada):
    arquivo = _resultado(tmp_path, lista_gerada, novo=dict(CONFERE, data="2026-11-12"))
    codigo, texto = _importar(caminho_banco, arquivo)
    assert codigo == 1 and "mistura datas" in texto
    arquivo = _resultado(tmp_path, lista_gerada, recon={"resultado": "confere", "data": "2026-11-12"},
                         novo=dict(CONFERE, data="2026-11-12"))
    codigo, texto = _importar(caminho_banco, arquivo)
    assert codigo == 1 and "não há lista em aberto para 2026-11-12" in texto


def test_lista_incompleta_recusa_o_arquivo(tmp_path, caminho_banco, conn, lista_gerada):
    arquivo = _resultado(tmp_path, lista_gerada)
    linhas = arquivo.read_text(encoding="utf-8").splitlines()
    arquivo.write_text("\n".join(linhas[:-1]) + "\n", encoding="utf-8")
    codigo, texto = _importar(caminho_banco, arquivo)
    assert codigo == 1 and "faltam 1 pessoa(s)" in texto


def test_lista_ja_importada_nao_importa_de_novo(tmp_path, caminho_banco, conn, lista_gerada):
    arquivo = _resultado(tmp_path, lista_gerada)
    assert _importar(caminho_banco, arquivo)[0] == 0
    codigo, texto = _importar(caminho_banco, arquivo)
    assert codigo == 1 and "não há lista em aberto" in texto


def test_cabecalho_diferente_recusa(tmp_path, caminho_banco, conn, lista_gerada):
    arquivo = tmp_path / "ruim.csv"
    arquivo.write_text("pessoa_id,resultado\n1,confere\n", encoding="utf-8")
    codigo, texto = _importar(caminho_banco, arquivo)
    assert codigo == 1 and "cabeçalho" in texto


def test_importar_em_simulacao_nao_grava(tmp_path, caminho_banco, conn, lista_gerada):
    arquivo = _resultado(tmp_path, lista_gerada)
    antes = caminho_banco.read_bytes()
    codigo, texto = _importar(caminho_banco, arquivo, apply=False)
    assert codigo == 0 and "[simulação]" in texto and "confirmados=1" in texto
    assert caminho_banco.read_bytes() == antes
    assert conn.execute("SELECT count(*) FROM rodadas").fetchone()[0] == 0
    assert conn.execute("SELECT count(*) FROM conferencias WHERE estado = 'pendente'").fetchone()[0] == 2


def test_arquivo_inexistente_sai_com_2(caminho_banco, tmp_path):
    assert _importar(caminho_banco, tmp_path / "nao-existe.csv")[0] == 2


def test_nenhum_codigo_do_cowork_abre_rede(caminho_banco, conn, tmp_path, lista_gerada):
    # A fixture automática já falha em qualquer conexão; o fluxo inteiro roda sem ela.
    assert _importar(caminho_banco, _resultado(tmp_path, lista_gerada))[0] == 0
