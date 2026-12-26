# Carga dos textos antigos do blog

Os textos que já estão no site entram no módulo Blog do SaaS como "no ar", para o time abrir e corrigir. A carga só copia: não muda o site, e nenhum texto muda ao entrar.

`monta_carga.py` monta o SQL a partir do git do `motim-site`. Ele não conecta em banco. A saída traz os textos inteiros, e este repositório é público: ela só pode ficar numa pasta fora de qualquer repositório git.

```
python -I -X utf8 banco_central/cargas/blog/monta_carga.py --site <clone do motim-site> --enderecos <lista.txt> --saida <pasta fora de repositório>
```

`--enderecos` é um arquivo com um endereço por linha (o que vem depois de `/blog/`). `--todos` monta o blog inteiro, em arquivos de até 20 textos.

## Gravar em produção

Pede o OK do growth, para cada leva. Quem roda é o dono do banco: `blog.importar_do_site` não tem execute para ninguém, nem para a conta do time.

1. `git fetch` no clone do site e montar na hora, para o texto do banco ser o do site.
2. Conferir o md5 de cada arquivo com o que o comando imprimiu.
3. Rodar cada arquivo inteiro, na ordem. No `psql`, com `-v ON_ERROR_STOP=1`: sem isso, uma carga que parou ainda mostra a tabela e sai como se tivesse dado certo. Cada um entra todo ou não entra: antes de terminar, ele compara o que gravou com o que veio, campo a campo.
4. Ler a tabela que ele devolve: uma linha por texto, com `no_ar` e `igual ao site`. `não está no banco` quer dizer que a carga parou.

Rodar de novo não duplica e não mexe em texto que já está no banco, nem no rascunho dele. Texto que nasceu no editor e já foi ao ar também fica como está. Se o endereço for de um rascunho do editor, a carga para. Isso vale por arquivo: o que parou não grava nada, e os anteriores já entraram.

## Depois de carregar

- **O texto carregado se muda pelo SaaS.** Mudança feita direto no arquivo do site não chega ao banco. Rodar a carga de novo mostra esses casos como `diferente do site`, e não conserta.
- **Vazio no arquivo vira nulo no banco** (`imagem`, `atualizado`, `faq`). Quem escrever o arquivo de volta põe `""` em `imagem` e `atualizado`, como o site tem hoje, para o arquivo não mudar sem motivo.
- **A primeira mudança regrava o texto inteiro.** Abrir não muda nada. Depois da primeira letra, o editor também tira espaço sobrando, bloco vazio e link sem texto (10 links, em 9 dos 204 textos), e padroniza a escrita do HTML. O leitor vê a mesma página, menos em dois textos, com diferenças pequenas que o teste do editor lista.
- O texto entra sem ficha. Correção pequena não pede ficha; atualização pede.

## Provas

- `tests/test_blog_carga.py`: o montador, no CI.
- `python -I -X utf8 banco_central/testes/saas_blog/ensaio_carga.py`: o SQL num Postgres descartável. Com `SITE=<clone do motim-site>`, com todos os textos de verdade.
- `app/src/blog/idaEVolta.test.ts`: passar pelo editor não muda a página do texto. Com `POSTS_DO_SITE=<pasta src/data/posts>`, com todos os textos de verdade.
