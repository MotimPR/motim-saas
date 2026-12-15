"""Monitor de GEO: a presença das marcas nas respostas das IAs (MOT-241).

Roda o pool de perguntas de cada marca nos motores de IA pela API, com a
busca na web ligada, e guarda a resposta inteira, as fontes e o custo de cada
chamada. Substitui a pergunta feita à mão, uma por uma, no chat de cada IA.

As peças:
- ``config``: lê o ``config/geo.toml`` (motores, modelos, preços, instrução);
- ``pool``: lê o pool de perguntas de cada marca (``config/geo/<marca>.toml``);
- ``motores``: um cliente por IA, todos com a mesma forma de resposta;
- ``mencao``: acha a marca e os concorrentes no texto e nas fontes, por regra;
- ``rodadas``: grava e lê as respostas, uma linha JSON por resposta;
- ``coleta``: planeja e roda uma rodada, com nova tentativa e retomada;
- ``leitura``: calcula a presença de cada marca a partir das rodadas gravadas.

Regras que valem aqui dentro:
- simulação por padrão: só ``--apply`` chama as APIs, que são pagas;
- grava-se o que a IA devolveu; a menção de marca é calculada na leitura;
- erro nunca vira zero: pergunta que não rodou fica sem linha, não com "não
  aparece";
- a resposta da API não é a da tela do app. A origem (API) fica em cada linha.
"""
