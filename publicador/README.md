# Robô da publicação do blog

Leva ao site os textos que alguém publicou no módulo Blog do SaaS (MOT-584). Roda no workflow `publicar-blog.yml`, um por vez, chamado pela Edge Function `blog-publicar`.

1. **O repositório do site manda.** O robô baixa a `main` do site e acerta o banco com ela: fecha o pedido que outra execução largou e traz o texto que alguém mexeu direto no repositório.
2. **Um pedido por vez.** Escreve o arquivo do texto, a imagem e a troca de frase nos textos de origem; roda a checagem do site (a mesma da tela); gera o site; compara a página com o texto aprovado; grava na `main`. Se algo falha antes de gravar, o pedido fecha com o motivo, que aparece na tela, e o site fica como estava.
3. **Uma prévia por execução.** Publica o site gerado no branch da prévia, abre as páginas e confirma cada pedido. Sem pedido na fila, a prévia também sai se o blog da `main` mudou desde a última.
4. **Índice.** Guarda no banco o índice do site, que a tela usa na checagem.

Só arquivos do blog podem mudar: `src/data/posts/*.json` e `public/wp-content/uploads/`. O robô recusa o commit se qualquer outro arquivo tiver mudado.

| Arquivo | O que faz |
|---|---|
| `robo.mjs` | a ordem dos passos |
| `banco.mjs` | chama as funções do esquema `blog_publicacao`, pelo `psql` |
| `site.mjs` | git, build isolado e envio da prévia |
| `post.mjs` | banco para arquivo e arquivo para banco, checagem e comparação da página |
| `no-ar.mjs` | baixa a imagem e confere a página no ar |
| `supabase-raiz-2021.crt` | certificado raiz da Supabase, público, com que o `psql` confere o servidor. Vale até 26/04/2031; o novo sai do painel, em Database Settings |

## O que precisa existir

No GitHub, o ambiente `blog-publicacao`, só da branch `main`:

| Nome | Tipo | O que é |
|---|---|---|
| `BLOG_PUBLICADOR_DB_URL` | segredo | conexão do papel `blog_publicador`, no modo sessão |
| `BLOG_APP_CHAVE` | segredo | chave do GitHub App instalado só no `motim-site`, com permissão de escrever arquivos |
| `BLOG_APP_CLIENT_ID` | variável | o Client ID do App |

No Supabase, o segredo `BLOG_TOKEN_DISPARO` da function `blog-publicar`: token do GitHub só deste repositório, só com permissão de Actions.

## Quando algo para

- **O pedido fica na fila.** O robô não foi chamado. A tela mostra "Chamar o robô de novo"; também dá para rodar o workflow à mão, sem escolher nada.
- **A execução ficou vermelha.** O resumo traz só a etapa e o código, porque o log é público. O motivo de cada texto está na tela.
- **O pedido ficou em "publicando".** A execução foi cortada, ou o GitHub não respondeu ao envio. A próxima execução confere a `main` do site e conclui o pedido, ou o fecha como falha.
- **"O site tem outro arquivo no endereço deste rascunho".** O texto nunca foi ao ar pelo banco, mas há um arquivo com o endereço dele no repositório, diferente de tudo o que foi publicado. O robô não escolhe, e o texto não publica enquanto isso durar. Uma pessoa decide no `motim-site`: apagar o arquivo, e o rascunho fica livre; ou deixar o arquivo igual ao que o robô gravou, rodar o robô e só então mudar o texto.
- **Desligar.** Desative o workflow `Publicar o blog` no GitHub. Os pedidos esperam na fila.

## Testes

- `npm test`, nesta pasta: sem rede e sem banco, com git de verdade em pastas temporárias.
- `python -I -X utf8 publicador/ensaio/ponta_a_ponta.py <clone do motim-site>`, da raiz: Postgres descartável, o site de verdade e uma cópia local do repositório dele. Com `docker` no fim, gera o site no container do workflow.
