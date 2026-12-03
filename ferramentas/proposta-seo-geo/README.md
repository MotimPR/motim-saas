# Ferramentas da proposta de SEO e GEO

Scripts que montaram, conferiram e corrigiram o deck da proposta de SEO e GEO da Greystar (Uliving e Ayra by Greystar), apresentada em 03/12/2026. O processo completo, com as análises, o esqueleto do deck e as regras, está no vault (`MotimPR/vault-motim`): `SEO e GEO/Playbook MOTIM de proposta de SEO e GEO.md`.

Ficam fora deste diretório, porque não são código: o deck modelo da pasta TOPS do Drive, os logos e prints do cliente e o texto do Doc. As partes específicas da proposta da Greystar estão marcadas com `ADAPTAR` no `montar_deck.py`.

## Fluxo

1. **Texto no Doc.** O texto do deck mora num Google Doc, um bloco por slide: `### **Slide N. Título**` (ou `### **A1. Título**` no apêndice), com as seções **Na tela**, **Fala** e **Fonte**. O Doc é a fonte; o deck é gerado a partir dele.
2. **Exportar e limpar.** Exporte o Doc em Markdown (no Claude Code, `read_file_content` do conector do Drive grava um JSON com o campo `fileContent`) e rode:
   `python normalizar_doc.py export.json trabalho/deck.txt`
3. **Ler os slides.** `python ler_doc.py trabalho/deck.txt trabalho/slides.json`
4. **Montar o deck.** Com o modelo em `trabalho/modelo.pptx`, os logos em `trabalho/logos/` e os prints em `trabalho/prints/`:
   `PROPOSTA_PASTA=trabalho python montar_deck.py`
   Sai `trabalho/deck.pptx`. As regras visuais vêm do modelo: título em Lato Light 24 pt, traço roxo, logo do cliente no lugar do logo do modelo, faixa de resultado de 0,8", número de página, fonte mínima de 9 pt, rodapé com as fontes numeradas.
5. **Checar.** `python checar_deck.py trabalho/deck.pptx`
   Mede cada palavra com a fonte Lato contra a largura da caixa ou da célula e acusa palavra quebrada, texto que estoura a caixa e tabela que cresce além do previsto. Depois, renderize e olhe todos os slides:
   `soffice --headless --convert-to pdf deck.pptx` e `pdftoppm -r 55 -png deck.pdf p`.
6. **Subir no Google Slides.** Suba o pptx convertido para Google Apresentações. A partir daí a versão oficial é a do Google Slides, e as mudanças são feitas direto nela pelo conector do Google Slides, para não perder comentários. Versões antigas vão para uma pasta OLD, nunca para a lixeira.
7. **Deck já editado à mão.** Se o deck foi editado no Google Slides e precisa de correções em lote sem o conector, `aplicar_no_deck_editado.py` mostra como trocar slides inteiros pelo gerado, corrigir trechos e reordenar o apêndice num pptx exportado.

## Dependências

Python 3.12, `python-pptx` e `Pillow`; as fontes Lato instaladas em `/usr/share/fonts/truetype/lato/`; LibreOffice e `pdftoppm` (poppler) para renderizar. Ficam fora do `pyproject.toml`, porque o crawler usa só a biblioteca padrão.
