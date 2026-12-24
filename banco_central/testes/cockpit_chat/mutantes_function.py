"""Mutantes da Edge Function cockpit-chat (MOT-542): cada guarda retirada tem de derrubar o teste dela.

Uso, da raiz do repositório (precisa do Deno 2): python -I banco_central/testes/cockpit_chat/mutantes_function.py
Copia supabase/functions para uma pasta temporária, troca um trecho (que tem de aparecer uma vez só) e roda só o teste
esperado. Antes, a suíte inteira tem de passar sem troca. 6 ao mesmo tempo. Sai 0 só com todos mortos.
"""

import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

ORIGEM = pathlib.Path(__file__).resolve().parents[3] / "supabase" / "functions"
A, L, F, M, R, C = "atender.ts", "laco.ts", "ferramentas.ts", "modelo.ts", "registro.ts", "custo.ts"
# (nome, arquivo, início do nome do teste, de, para)
TROCAS = [
    ("não membro passa", A, "quem não é membro", "!== true) return json(req, 403", "=== undefined) return json(req, 403"),
    ("sem login passa", A, "quem não é membro", "if (!/^Bearer \\S+$/.test(autorizacao)) return json(req, 401, { erro: \"sem login\" });", ""),
    ("limite do dia sem 429", A, "limite do dia", "if (e.status === 429 || e.codigo === \"PT429\") {", "if (false) {"),
    ("mascarada vai ao modelo", A, "pergunta mascarada", "if (aberta.mascarada) {", "if (false) {"),
    ("mascarada ausente vale como não", A, "pergunta mascarada", "a.mascarada !== false", "a.mascarada === true"),
    ("mascarada fica aberta", A, "pergunta mascarada", "    await fechar({ tipo: \"falha\", ...contaZero(\"mascarada\") });\n", ""),
    ("corpo sem teto", A, "corpo ruim", "corpoComTeto(req, TETO_CORPO)", "corpoComTeto(req, 1e9)"),
    ("conversa sem conferência", A, "corpo ruim", "if (conversa !== null && !(", "if (false && !("),
    ("falha não é gravada", A, "erro no meio", "} else await d.registro.falha(aberta, fim);", "}"),
    ("histórico que falta passa", A, "histórico que não vem", "if (h.length !== 1) throw new Error(\"histórico não veio\");", "if (h.length !== 1) h.push({ historico: { mensagens: [], omitidas: 0 }, pessoas: [] });"),
    ("fechar a aba cancela o modelo", A, "a tela fecha", "saida = null; // a tela fechou: o trabalho segue", "controle.abort(\"cancelada\");"),
    ("sem prazo", A, "prazo e desligamento", "controle.abort(\"prazo\")", "null"),
    ("desligamento não acha a pergunta", A, "prazo e desligamento", "  d.vivas.add(controle);\n", ""),
    ("a chave no log", A, "o log não leva", "pergunta: aberta.pergunta, fim: fim.tipo", "pergunta: aberta.pergunta, chave: aberta.chave, fim: fim.tipo"),
    ("resposta que não gravou fica aberta", A, "a gravação da resposta", "          await d.registro.falha(aberta, { ...fim, parada: \"erro_ao_gravar\" });\n", ""),
    ("resposta não gravada sem aviso", A, "a gravação da resposta", "else if (resposta === null) evento(", "else if (false) evento("),
    ("data em UTC", A, "a data é", "timeZone: \"America/Sao_Paulo\"", "timeZone: \"UTC\""),
    ("sete rodadas", L, "teto de 6 rodadas", "TETO_RODADAS = 6", "TETO_RODADAS = 7"),
    ("última rodada com ferramenta", L, "teto de 6 rodadas", "comFerramentas: !ultima", "comFerramentas: true"),
    ("gasta além da reserva", L, "teto de custo", "Math.min(TETO_SAIDA, Math.floor(((ultima ? folga : folga - PARA_FECHAR_USD) * 1e6) / PRECO.saida))", "TETO_SAIDA"),
    ("reserva sem valor passa", L, "teto de custo", "if (!(maxTokens >= MINIMO_SAIDA))", "if (maxTokens < MINIMO_SAIDA)"),
    ("rodada cara com ferramenta", L, "teto de custo", " || folga < PARA_FECHAR_USD + (2 * MINIMO_SAIDA * PRECO.saida) / 1e6", ""),
    ("resposta vazia é gravada", L, "resposta vazia", "if (!daRodada.trim()) return", "if (false) return"),
    ("resposta longa é gravada", L, "resposta vazia", "if (texto.length > TETO_RESPOSTA - AVISO_CORTE.length) return falha(\"resposta_longa_demais\");", ""),
    ("ferramenta roda em parada que não é tool_use", L, "resposta vazia", "if (v.parada !== \"tool_use\") return falha(v.parada);", ""),
    ("corte sem aviso", L, "resposta vazia", "        texto += AVISO_CORTE;\n", ""),
    ("parada fora do formato do banco", L, "resposta vazia", "/^[a-z_]{1,40}$/.test(parada) ? parada : \"outra\"", "parada"),
    ("chamada cortada de graça", L, "erro no meio", "saida: maxTokens });", "saida: 0 });"),
    ("recusa cobrada", L, "erro no meio", "if (f.cobrada) {", "if (true) {"),
    ("pessoas da fila fora", L, "as pessoas gravadas", "for (const id of r.pessoas) pessoas.add(id);", ""),
    ("pessoas do histórico fora", L, "as pessoas gravadas", "new Set(e.pessoasDoHistorico)", "new Set<number>()"),
    ("mais de 5.000 pessoas", L, "as pessoas gravadas", "        if (pessoas.size > TETO_PESSOAS) return falha(\"pessoas_demais\");\n", ""),
    ("consultas sem teto na rodada", L, "consultas demais", "if (i >= TETO_FERRAMENTAS_POR_RODADA)", "if (false)"),
    ("nome inventado vai ao registro", F, "instrução escondida", "FERRAMENTAS.some((f) => f.name === nome) ? nome : \"desconhecida\"", "nome"),
    ("nome do modelo vira função do banco", F, "instrução escondida", "        return falhou(\"ferramenta que não existe\");", "        texto = JSON.stringify(await rpc(\"cockpit\", nome, {}, sinal)); break;"),
    ("dia sem conferência", F, "instrução escondida", "if (typeof v !== \"string\" || !/^\\d{4}-\\d{2}-\\d{2}$/.test(v)) throw new EntradaInvalida(`${nome} tem de ser um dia AAAA-MM-DD`);", "if (typeof v === \"string\") return v;"),
    ("parâmetro extra passa", F, "instrução escondida", "if (sobra !== undefined)", "if (false)"),
    ("ids tortos passam", F, "as pessoas gravadas", "if (!Array.isArray(v) || !v.every((x) => Number.isSafeInteger(x) && x > 0))", "if (!Array.isArray(v))"),
    ("fila sem corte", F, "fila grande demais", "while (texto.length > teto && ", "while (false && "),
    ("mensagem do banco vai ao modelo", F, "ferramenta que falha", "return falhou(\"a consulta falhou; diga que o dado não veio\");", "return falhou(String((e as ErroRpc).detalhe));"),
    ("nome inventado no log", F, "o log não leva", "ferramenta: nomeParaRegistro(nome), erro", "ferramenta: nome + \" SIGILO\", erro"),
    ("cache de 1 hora", M, "SDK: o pedido", "        cache_control: { type: \"ephemeral\" },\n", "        cache_control: { type: \"ephemeral\", ttl: \"1h\" },\n"),
    ("sem esforço declarado", M, "SDK: o pedido", "        output_config: { effort: \"low\" },\n", ""),
    ("ferramentas somem na última", M, "SDK: o pedido", "tools: FERRAMENTAS as unknown as Anthropic.Tool[],", "tools: (p.comFerramentas ? FERRAMENTAS : []) as unknown as Anthropic.Tool[],"),
    ("outro modelo", C, "SDK: o pedido", "MODELO = \"claude-sonnet-5-6\"", "MODELO = \"claude-opus-5-6\""),
    ("fluxo cortado sem cobrança", M, "SDK: recusa", "throw new FalhaModelo(\"erro_do_modelo\", true, comecou);", "throw new FalhaModelo(\"erro_do_modelo\", false, comecou);"),
    ("preço da saída errado", C, "caminho feliz", "saida: 10 }", "saida: 5 }"),
    ("erro do banco com o valor", R, "registro: sem conexão", "super(`registro ${codigo}`);", "super(`registro ${codigo} SIGILO`);"),
]


def suite(pasta, filtro=None):
    cmd = ["deno", "test", "--no-check", "--allow-net=127.0.0.1", "--allow-env", *(["--filter", f"/^{re.escape(filtro)}/"] if filtro else []), "chat_test.ts"]
    r = subprocess.run(cmd, cwd=pasta / "cockpit-chat", capture_output=True, text=True, encoding="utf-8", errors="replace", check=False,
                       timeout=60, env={**os.environ, "NO_COLOR": "1"})
    m = re.search(r"\| (\d+) passed.*?\| (\d+) failed", r.stdout)
    return (int(m[1]), int(m[2])) if m else (0, 0), (r.stdout + r.stderr)[-600:]


def main():
    with tempfile.TemporaryDirectory() as tmp:
        raiz = pathlib.Path(tmp)

        def copia(n):
            return shutil.copytree(ORIGEM, raiz / n)

        (passou, falhou), saida = suite(copia("original"))
        print(f"sem troca: {passou} passaram, {falhou} falharam")
        if not passou or falhou:
            print(saida)
            return 1

        def um(x):
            i, (nome, arquivo, teste, de, para) = x
            pasta = copia(f"m{i}")
            alvo = pasta / "cockpit-chat" / arquivo
            s = alvo.read_bytes().decode("utf-8").replace("\r\n", "\n")
            if s.count(de) != 1:
                return f"  TROCA INVÁLIDA ({s.count(de)} vezes): {nome}"
            alvo.write_bytes(s.replace(de, para).encode("utf-8"))
            (ok, ruim), fim = suite(pasta, teste)
            # morto só com o teste esperado rodando e falhando: erro de carga (0 e 0) não conta
            return None if ruim else f"  MUTANTE VIVO: {nome} ({ok} passaram)" + ("" if ok else f"\n{fim}")

        with ThreadPoolExecutor(6) as fila:
            vivos = [v for v in fila.map(um, enumerate(TROCAS)) if v]
        print("\n".join([*vivos, f"mutantes da cockpit-chat: {len(TROCAS) - len(vivos)} de {len(TROCAS)} mortos, cada um no teste esperado"]))
        return 1 if vivos else 0


if __name__ == "__main__":
    sys.exit(main())
