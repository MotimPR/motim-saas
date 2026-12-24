/**
 * Cópia diária da planilha Central de Controle para o banco central (Supabase, schema banco_central).
 *
 * Passo a passo:
 * 1. Na planilha, abra Extensões, Apps Script, e cole este arquivo inteiro no lugar do Código.gs.
 * 2. Rode gerarCodigo e copie do registro de execução só o sha256 que aparece lá.
 * 3. Mande esse sha256 para quem cadastra a chave da rotina no banco (nunca o código em si).
 * 4. Depois do cadastro, rode copiarCentral uma vez: ela pede as autorizações e testa o envio.
 * 5. Rode instalarGatilho para a cópia rodar todo dia útil entre 6h e 7h (horário de São Paulo).
 *
 * Abas [Fila] (nome começando com "[Fila] " ou, desde 04/12/2026, com "Fila | "): na linha 2, o cabeçalho das colunas das rotinas termina com
 * "(rotina)"; as outras colunas são do time, e a coluna "ID no banco central" liga a linha à pessoa.
 * 6. Rode conferirFilas: mostra quantas células do time diferem do banco, sem gravar nada.
 * 7. Se o banco deve valer (aba desatualizada), rode inicializarFilas: regrava a aba inteira a partir do banco.
 * 8. Rode ligarFilas: a partir daí, copiarCentral leva as colunas do time e regrava as colunas (rotina).
 *    Antes disso, copiarCentral não toca nas abas [Fila].
 * As colunas são casadas pelo nome do cabeçalho (o banco manda os cabeçalhos da visão junto com as linhas):
 * o time pode acrescentar, tirar ou mudar colunas de lugar sem quebrar a cópia. Coluna (rotina) que o banco
 * não manda fica como está. Se nenhuma linha casar pelo ID, nada é gravado.
 *
 * Aba de cadência (MOT-560, a "Fila | Sinais CMO"): a que tem as colunas LinkedIn, "<nome>: andamento", "<nome>: data do
 * 1º toque" e "<nome>: observação". Só essas quatro saem da planilha. O banco lê os toques anotados e devolve o ID das
 * linhas que estão sem ele; a cópia preenche só as células vazias da coluna "ID no banco central" e não muda mais nada.
 * Sem a coluna do ID, a aba fica fora da cópia, como as outras. Também fica fora, sem mandar nenhuma linha, a aba que tem a
 * coluna do andamento ou a da data do 1º toque, mas não as quatro (cabeçalho renomeado ou repetido). Nos dois casos, o
 * motivo vai para o resumo da carga do dia no banco, sem nenhum conteúdo da aba.
 *
 * O código da rotina fica só nas propriedades do script (Configurações do projeto, Propriedades
 * do script, chave ROTINA_TOKEN). Ele não aparece neste arquivo nem no registro de execução.
 * O registro de execução mostra só nomes de abas e contagens, nunca o conteúdo das linhas.
 */

const URL_FUNCAO = 'https://ouljcwujlcbjfbcguesa.supabase.co/functions/v1/copia-central';
const FUSO = 'America/Sao_Paulo';
const PROPRIEDADE_TOKEN = 'ROTINA_TOKEN';
const PROPRIEDADE_FILAS = 'FILAS_LIGADAS';
const PREFIXOS_FILA = ['[Fila] ', 'Fila | '];
// Trava de mudança em massa numa rodada (sem tudo): mais que max(5, 5% das linhas da aba) entre pessoas
// novas ou marcadas como fora da base para tudo sem gravar. Para liberar uma rodada só, depois de conferir:
// propriedade do script FILAS_PERMITIR_MASSA = 'sim' (a cópia apaga a propriedade depois de usar).
const PROPRIEDADE_PERMITIR_MASSA = 'FILAS_PERMITIR_MASSA';

// ID no banco central só com dígitos: "1.000" (formato de número da planilha) vira "1000".
function normalizarId_(v) {
  return String(v === null || v === undefined ? '' : v).replace(/\D/g, '');
}
const COLUNA_ID = 'ID no banco central';
const MARCA_ROTINA = '(rotina)';
const LINHA_CABECALHO = 2;
const PRIMEIRA_LINHA = 3;

// Abas de outra frente, que a função ignora: nem são enviadas.
function abaIgnorada_(nome) {
  return nome === 'Copies por pessoa' || nome === 'USP novembro - cadencia' || nome.indexOf('SEQ') === 0;
}

function hex_(bytes) {
  return bytes.map(function (b) { return ('0' + (b & 0xff).toString(16)).slice(-2); }).join('');
}

function sha256Hex_(texto) {
  return hex_(Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, texto, Utilities.Charset.UTF_8));
}

/** Gera o código da rotina (32 bytes em hex), grava nas propriedades do script e mostra só o sha256. */
function gerarCodigo() {
  const props = PropertiesService.getScriptProperties();
  if (props.getProperty(PROPRIEDADE_TOKEN)) {
    Logger.log('Já havia um código: ele foi substituído, e o sha256 novo precisa ser cadastrado no banco.');
  }
  const semente = [Utilities.getUuid(), Utilities.getUuid(), Utilities.getUuid(), String(Date.now()), String(Math.random())].join('|');
  const codigo = sha256Hex_(semente);
  props.setProperty(PROPRIEDADE_TOKEN, codigo);
  Logger.log('sha256 do código da rotina (mande este valor): ' + sha256Hex_(codigo));
}

// Tira as células vazias do fim de cada linha e as linhas vazias do fim da aba.
function cortarVazios_(valores) {
  const linhas = valores.map(function (linha) {
    let fim = linha.length;
    while (fim > 0 && String(linha[fim - 1]) === '') fim--;
    return linha.slice(0, fim).map(String);
  });
  while (linhas.length > 0 && linhas[linhas.length - 1].length === 0) linhas.pop();
  return linhas;
}

/** Mesma regra da função no banco: linha 2 começa com "Contato" e alguma linha começa com "Toque". */
function ehAbaDeCadencia_(linhas) {
  if (!linhas || linhas.length < 2 || !linhas[1] || !String(linhas[1][0] || '').startsWith('Contato')) return false;
  return linhas.some(function (l) { return l && String(l[0] || '').startsWith('Toque'); });
}

// Manda um pedido para a função do banco e devolve { codigo, json }. Não registra o conteúdo.
function chamar_(objeto) {
  const token = PropertiesService.getScriptProperties().getProperty(PROPRIEDADE_TOKEN);
  if (!token) throw new Error('Sem código da rotina: rode gerarCodigo primeiro.');
  const corpo = JSON.stringify(objeto);
  const resposta = UrlFetchApp.fetch(URL_FUNCAO, {
    method: 'post',
    contentType: 'application/json',
    payload: corpo,
    headers: { 'x-rotina-token': token },
    muteHttpExceptions: true,
  });
  const codigo = resposta.getResponseCode();
  const texto = resposta.getContentText();
  let json = null;
  try { json = JSON.parse(texto); } catch (e) { json = null; }
  if (codigo !== 200) {
    const erro = json && json.erro ? json.erro : texto.slice(0, 500);
    Logger.log('HTTP ' + codigo + ': ' + erro);
    throw new Error('A função do banco recusou o pedido (HTTP ' + codigo + '): ' + erro);
  }
  return { codigo: codigo, json: json, caracteres: corpo.length };
}

// Colunas de uma aba [Fila], pelo cabeçalho da linha 2.
function colunasDaAba_(cab) {
  const col = { id: -1, motivo: -1, time: [], rotina: [] };
  cab.forEach(function (h, j) {
    if (h === COLUNA_ID) col.id = j;
    else if (h.slice(-MARCA_ROTINA.length) === MARCA_ROTINA) {
      col.rotina.push(j);
      if (h.indexOf('Motivo fora da fila') === 0) col.motivo = j;
    } else if (h !== '') col.time.push(j);
  });
  return col;
}

// Em que posições está cada uma das quatro colunas da aba de cadência, pelo cabeçalho.
function achadasDaCadencia_(cab) {
  const serve = {
    linkedin: /^linkedin$/, andamento: /^[^:]+: *andamento(?![a-zà-ú])/, primeiro_toque: /^[^:]+: *data do 1[ºo°] toque$/,
    observacao: /^[^:]+: *observa[çc][ãa]o$/,
  };
  const achadas = {};
  Object.keys(serve).forEach(function (campo) {
    achadas[campo] = [];
    cab.forEach(function (h, j) { if (serve[campo].test(h.normalize('NFC').toLowerCase())) achadas[campo].push(j); });
  });
  return achadas;
}

// As quatro colunas da aba de cadência, ou null quando falta alguma ou duas servem para o mesmo campo.
function colunasDaCadencia_(cab) {
  const achadas = achadasDaCadencia_(cab);
  const col = {};
  const completas = Object.keys(achadas).every(function (campo) { col[campo] = achadas[campo][0]; return achadas[campo].length === 1; });
  return completas ? col : null;
}

// O motivo de uma aba com jeito de cadência ("<nome>: andamento" ou "<nome>: data do 1º toque") ficar fora, ou null quando
// ela tem as quatro colunas ou é de outro tipo. Sem isso, um cabeçalho renomeado faria a aba seguir como as de seleção, com
// todas as colunas. A Direito USP tem "Andamento da abordagem (rotina)", que não é desse jeito.
function foraDaCadencia_(cab) {
  const achadas = achadasDaCadencia_(cab);
  if (!(achadas.andamento.length || achadas.primeiro_toque.length) || colunasDaCadencia_(cab)) return null;
  return 'esperava uma coluna de cada: ' + Object.keys(achadas).map(function (campo) { return campo + ' ' + achadas[campo].length; }).join(', ');
}

// As linhas da aba de cadência que vão para o banco: as que têm ID ou link, só com as quatro colunas.
function linhasDaCadencia_(cab, linhas, colId, col) {
  return linhas.filter(function (l) {
    return normalizarId_(l[colId]) !== '' || String(l[col.linkedin] || '').trim() !== '';
  }).map(function (l) {
    const campos = {};
    Object.keys(col).forEach(function (c) { campos[cab[col[c]]] = String(l[col[c]] === undefined ? '' : l[col[c]]); });
    return { id: normalizarId_(l[colId]), campos: campos };
  });
}

// Onde escrever os IDs que o banco devolveu ([{ link, id }]): só em linha com a célula do ID vazia e o mesmo link.
// Devolve [{ i, id, link }], com i a posição em linhas. A aba é relida antes, então linha que mudou de lugar não atrapalha.
function idsAPreencher_(linhas, colId, colLink, ids) {
  const porLink = {};
  ids.forEach(function (x) { porLink['l:' + String(x.link).trim()] = normalizarId_(x.id); });
  const res = [];
  linhas.forEach(function (l, i) {
    const link = String(l[colLink] === undefined ? '' : l[colLink]).trim();
    const id = porLink['l:' + link];
    if (id && String(l[colId] === undefined ? '' : l[colId]).trim() === '') res.push({ i: i, id: id, link: link });
  });
  return res;
}

// Preenche o ID das linhas da aba de cadência que estavam sem ele. Nenhuma outra célula é tocada.
function preencherIds_(idsFilas) {
  Object.keys(idsFilas || {}).forEach(function (nomeAba) {
    const aba = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(nomeAba);
    if (!aba) return;
    const valores = aba.getDataRange().getDisplayValues();
    const cab = valores[LINHA_CABECALHO - 1].map(function (h) { return String(h).trim(); });
    const colId = colunasDaAba_(cab).id;
    const col = colunasDaCadencia_(cab);
    if (colId < 0 || !col) return;
    const celulas = idsAPreencher_(valores.slice(LINHA_CABECALHO), colId, col.linkedin, idsFilas[nomeAba]);
    let n = 0;
    celulas.forEach(function (c) {
      // alguém pode ordenar a aba enquanto os IDs são escritos: se o link da linha mudou, o ID fica para a próxima cópia
      if (aba.getRange(PRIMEIRA_LINHA + c.i, col.linkedin + 1).getDisplayValue().trim() !== c.link) return;
      aba.getRange(PRIMEIRA_LINHA + c.i, colId + 1).setNumberFormat('@').setValue(c.id);
      n++;
    });
    Logger.log(nomeAba + ': ' + n + ' IDs preenchidos, de ' + idsFilas[nomeAba].length + ' que o banco devolveu.');
  });
}

// As contagens que não são zero, para o registro de execução.
function contagens_(c) {
  const res = {};
  Object.keys(c || {}).forEach(function (k) { if (c[k] !== 0) res[k] = c[k]; });
  return JSON.stringify(res);
}

function ehAbaFila_(nome) {
  return PREFIXOS_FILA.some(function (p) { return String(nome).indexOf(p) === 0; });
}

function abasFila_() {
  return SpreadsheetApp.getActiveSpreadsheet().getSheets().filter(function (aba) {
    return ehAbaFila_(aba.getName());
  });
}

// As colunas do time de cada aba [Fila]: { aba: [{ id, campos: { cabeçalho: valor } }] }.
// Em fora, quando vem, entra o motivo de cada aba de cadência que não vai: { aba: motivo }.
function lerFilas_(fora) {
  const filas = {};
  abasFila_().forEach(function (aba) {
    const nome = aba.getName();
    const valores = aba.getDataRange().getDisplayValues();
    if (valores.length < LINHA_CABECALHO) return;
    const cab = valores[LINHA_CABECALHO - 1].map(function (h) { return String(h).trim(); });
    const col = colunasDaAba_(cab);
    if (col.id < 0) {
      Logger.log('A aba ' + nome + ' não tem a coluna "' + COLUNA_ID + '" na linha ' + LINHA_CABECALHO + ': fica fora da cópia.');
      if (fora && (colunasDaCadencia_(cab) || foraDaCadencia_(cab))) fora[nome] = 'sem a coluna "' + COLUNA_ID + '"';
      return;
    }
    const motivo = foraDaCadencia_(cab);
    if (motivo) {
      Logger.log('A aba ' + nome + ' parece de cadência, mas não tem as quatro colunas: fica fora da cópia até corrigir (' + motivo + ').');
      if (fora) fora[nome] = motivo;
      return;
    }
    const cadencia = colunasDaCadencia_(cab);
    if (cadencia) {
      filas[nome] = linhasDaCadencia_(cab, valores.slice(LINHA_CABECALHO), col.id, cadencia);
      return;
    }
    const repetidos = col.time.map(function (j) { return cab[j]; })
      .filter(function (h, i, arr) { return arr.indexOf(h) !== i; });
    if (repetidos.length) {
      Logger.log('A aba ' + nome + ' tem cabeçalho do time repetido (' + repetidos.join(', ') + '): fica fora da cópia até corrigir.');
      return;
    }
    filas[nome] = valores.slice(LINHA_CABECALHO)
      .filter(function (l) { return normalizarId_(l[col.id]) !== ''; })
      .map(function (l) {
        const campos = {};
        col.time.forEach(function (j) { campos[cab[j]] = String(l[j] === undefined ? '' : l[j]); });
        return { id: normalizarId_(l[col.id]), campos: campos };
      });
  });
  return filas;
}

// Junta índices de coluna em blocos contínuos [início, fim].
function blocos_(indices) {
  const ord = indices.slice().sort(function (a, b) { return a - b; });
  const res = [];
  ord.forEach(function (j) {
    if (res.length && res[res.length - 1][1] === j - 1) res[res.length - 1][1] = j;
    else res.push([j, j]);
  });
  return res;
}

// Junta as linhas do banco com as da aba, casando as colunas pelo nome do cabeçalho. Função pura (testada
// em banco_central/copia_diaria/filas_teste.mjs). tudo = false: só as colunas (rotina); tudo = true: todas
// as colunas que o banco manda. Devolve as linhas atuais já mescladas, as novas, as colunas a gravar e as
// contagens; lança erro quando gravar seria perigoso (sem ID no banco, ou nenhuma linha casando pelo ID).
function mesclarFila_(cabAba, cabBanco, atuais, linhasBanco, tudo, hoje, permitirMassa) {
  const col = colunasDaAba_(cabAba);
  if (col.id < 0) throw new Error('a aba não tem a coluna "' + COLUNA_ID + '"');
  const idBanco = cabBanco.indexOf(COLUNA_ID);
  if (idBanco < 0) throw new Error('o banco não mandou a coluna "' + COLUNA_ID + '"');
  const deOnde = cabAba.map(function (h) { return h === '' ? -1 : cabBanco.indexOf(h); });
  const faltando = col.rotina.filter(function (j) { return deOnde[j] < 0; }).map(function (j) { return cabAba[j]; });
  const colunas = cabAba.map(function (_, j) { return j; }).filter(function (j) {
    return deOnde[j] >= 0 && (tudo || col.rotina.indexOf(j) >= 0);
  });

  const colunasNovas = cabAba.map(function (_, j) { return j; }).filter(function (j) { return deOnde[j] >= 0; });

  const posicao = {};
  atuais.forEach(function (l, i) { const id = normalizarId_(l[col.id]); if (id) posicao[id] = i; });

  const vistos = {};
  const novas = [];
  let nAtualizadas = 0;
  linhasBanco.forEach(function (lb) {
    const id = normalizarId_(lb[idBanco]);
    if (!id) return;
    vistos[id] = true;
    const valor = function (j) { const k = deOnde[j]; return k >= 0 && lb[k] !== null && lb[k] !== undefined ? String(lb[k]) : ''; };
    if (Object.prototype.hasOwnProperty.call(posicao, id)) {
      const linha = atuais[posicao[id]];
      colunas.forEach(function (j) { linha[j] = valor(j); });
      nAtualizadas++;
    } else {
      novas.push(cabAba.map(function (_, j) { return valor(j); }));
    }
  });

  const idsAba = Object.keys(posicao);
  if (atuais.length && !idsAba.length && linhasBanco.length) {
    throw new Error('a aba tem linhas, mas nenhuma com ID; nada foi gravado');
  }
  if (idsAba.length && linhasBanco.length && nAtualizadas === 0) {
    throw new Error('nenhuma linha da aba casou pelo ID com o banco; nada foi gravado');
  }

  let nSairam = 0;
  if (col.motivo >= 0 && deOnde[col.motivo] >= 0) {
    atuais.forEach(function (l) {
      const id = normalizarId_(l[col.id]);
      if (id && !vistos[id] && String(l[col.motivo]).indexOf('saiu da base') !== 0) {
        l[col.motivo] = 'saiu da base em ' + hoje;
        nSairam++;
      }
    });
  }
  const limite = Math.max(5, Math.ceil(idsAba.length * 0.05));
  if (!tudo && !permitirMassa && idsAba.length && (nSairam > limite || novas.length > limite)) {
    throw new Error('mudança em massa (' + novas.length + ' pessoas novas, ' + nSairam + ' fora da base; limite ' + limite +
      '); nada foi gravado. Confira e, se estiver certo, libere uma rodada com a propriedade ' + PROPRIEDADE_PERMITIR_MASSA + ' = sim');
  }
  return { atuais: atuais, novas: novas, colunas: colunas, colunasNovas: colunasNovas, faltando: faltando, nAtualizadas: nAtualizadas, nSairam: nSairam };
}

// Regrava as abas [Fila] com as linhas do banco ({ cabecalhos, linhas } por aba), casando pelo nome.
// Pessoa nova entra no fim; pessoa que saiu fica, com "saiu da base em DD/MM/AAAA" no motivo.
function aplicarFilas_(saida, tudo) {
  if (!saida) return;
  const planilha = SpreadsheetApp.getActiveSpreadsheet();
  const hoje = Utilities.formatDate(new Date(), FUSO, 'dd/MM/yyyy');
  Object.keys(saida).forEach(function (nomeAba) {
    const aba = planilha.getSheetByName(nomeAba);
    const pacote = saida[nomeAba];
    if (!aba || !pacote) return;
    if (Array.isArray(pacote) || !Array.isArray(pacote.cabecalhos)) {
      throw new Error('A aba ' + nomeAba + ': o banco mandou linhas sem cabeçalhos (formato antigo, por posição). Nada foi gravado; publique a versão nova da função copia-central.');
    }
    const linhasBanco = pacote.linhas || [];
    if (!linhasBanco.length) return;
    const nColunas = aba.getLastColumn();
    const cab = aba.getRange(LINHA_CABECALHO, 1, 1, nColunas).getDisplayValues()[0].map(function (h) { return String(h).trim(); });
    const nAtuais = Math.max(aba.getLastRow() - LINHA_CABECALHO, 0);
    const atuais = nAtuais > 0 ? aba.getRange(PRIMEIRA_LINHA, 1, nAtuais, cab.length).getDisplayValues() : [];
    const cabBanco = pacote.cabecalhos.map(function (h) { return String(h).trim(); });

    const props = PropertiesService.getScriptProperties();
    const permitirMassa = props.getProperty(PROPRIEDADE_PERMITIR_MASSA) === 'sim';
    const r = mesclarFila_(cab, cabBanco, atuais, linhasBanco, tudo, hoje, permitirMassa);
    if (permitirMassa) props.deleteProperty(PROPRIEDADE_PERMITIR_MASSA);

    // grava como texto (formato @): número, data e fórmula entram como vieram do banco
    if (r.atuais.length && r.colunas.length) {
      blocos_(r.colunas).forEach(function (b) {
        const faixa = aba.getRange(PRIMEIRA_LINHA, b[0] + 1, r.atuais.length, b[1] - b[0] + 1);
        faixa.setNumberFormat('@');
        faixa.setValues(r.atuais.map(function (l) { return l.slice(b[0], b[1] + 1); }));
      });
    }
    // pessoa nova: só as colunas que o banco manda; as do time que o banco não conhece ficam intocadas
    if (r.novas.length) {
      blocos_(r.colunasNovas).forEach(function (b) {
        const faixa = aba.getRange(PRIMEIRA_LINHA + r.atuais.length, b[0] + 1, r.novas.length, b[1] - b[0] + 1);
        faixa.setNumberFormat('@');
        faixa.setValues(r.novas.map(function (l) { return l.slice(b[0], b[1] + 1); }));
      });
    }
    Logger.log(nomeAba + ': ' + r.nAtualizadas + ' linhas atualizadas (' + (tudo ? 'todas as colunas do banco' : 'colunas (rotina)') +
      '), ' + r.novas.length + ' pessoas novas no fim, ' + r.nSairam + ' marcadas como fora da base' +
      (r.faltando.length ? '; ' + r.faltando.length + ' colunas (rotina) da aba não vieram do banco e ficaram como estavam' : '') + '.');
  });
}

/**
 * Lê as abas e manda para a função do banco.
 * Pelo gatilho, não faz nada no sábado e no domingo. Rodada à mão, copia em qualquer dia.
 */
function copiarCentral(evento) {
  const agora = new Date();
  const peloGatilho = !!(evento && evento.triggerUid);
  const diaDaSemana = Number(Utilities.formatDate(agora, FUSO, 'u')); // 1 = segunda, 7 = domingo
  if (peloGatilho && diaDaSemana >= 6) {
    Logger.log('Fim de semana: a cópia não roda.');
    return;
  }

  const grids = {};
  SpreadsheetApp.getActiveSpreadsheet().getSheets().forEach(function (aba) {
    const nome = aba.getName();
    if (abaIgnorada_(nome) || ehAbaFila_(nome)) return;
    const valores = cortarVazios_(aba.getDataRange().getDisplayValues());
    // só a aba Estratégias e as abas de cadência saem da planilha: as bases (com dado pessoal)
    // e as abas de outra frente ficam, e o corpo não estoura a memória da função
    if (nome !== 'Estratégias' && !ehAbaDeCadencia_(valores)) return;
    grids[nome] = valores;
  });

  const filasLigadas = PropertiesService.getScriptProperties().getProperty(PROPRIEDADE_FILAS) === 'sim';
  const filasFora = {};
  const filas = filasLigadas ? lerFilas_(filasFora) : {};
  const pedido = { grids: grids, lida_em: Utilities.formatDate(agora, FUSO, "yyyy-MM-dd'T'HH:mm:ssXXX") };
  if (Object.keys(filas).length) pedido.filas = filas;
  if (Object.keys(filasFora).length) pedido.filas_fora = filasFora;

  Logger.log('Enviando ' + Object.keys(grids).length + ' abas: ' + Object.keys(grids).join(', ') +
    (filasLigadas ? '; abas [Fila]: ' + (Object.keys(filas).join(', ') || 'nenhuma') : '; abas [Fila] desligadas'));
  const r = chamar_(pedido);
  Logger.log('HTTP 200 (' + r.caracteres + ' caracteres enviados). Resumo: ' + JSON.stringify(r.json.resumo));
  Object.keys(r.json.filas || {}).forEach(function (aba) {
    const f = r.json.filas[aba];
    if (f.ligada !== undefined) logarCadencia_(aba, f);
    else Logger.log(aba + ', colunas do time: ' + JSON.stringify(f.contagens) + '; avisos: ' + (f.avisos || []).length);
  });
  logarAvisosFilas_(r.json.avisos);
  aplicarFilas_(r.json.filas_saida, false);
  preencherIds_(r.json.ids_filas);
}

// A aba de cadência (MOT-560): o que entrou, ou entraria, no banco.
function logarCadencia_(aba, f) {
  Logger.log(aba + ', cadência ' + (f.ligada ? 'ligada' : 'desligada no banco') + (f.conferir ? ', só conferência (nada gravado)' : ', gravada') +
    ': ' + contagens_(f.contagens));
  (f.avisos || []).forEach(function (a) { Logger.log('Aviso da aba ' + aba + ': ' + a.tipo + (a.codigo ? ' (' + a.codigo + ')' : '') + (a.id ? ', pessoa ' + a.id : '')); });
}

function logarAvisosFilas_(avisos) {
  (avisos || []).forEach(function (a) { Logger.log('Aviso das abas [Fila]: ' + a.tipo + ' (' + a.aba + ')' + (a.detalhe ? ': ' + a.detalhe : '')); });
}

/** Compara as colunas do time das abas [Fila] com o banco, sem gravar nada. */
function conferirFilas() {
  const filas = lerFilas_();
  if (!Object.keys(filas).length) { Logger.log('Nenhuma aba [Fila] encontrada.'); return; }
  const r = chamar_({ modo: 'conferir_filas', filas: filas });
  logarAvisosFilas_(r.json.avisos);
  Object.keys(r.json.conferencia || {}).forEach(function (aba) {
    const c = r.json.conferencia[aba];
    if (c.ligada !== undefined) { logarCadencia_(aba, c); return; }
    Logger.log(aba + ': células do time que diferem do banco ' + JSON.stringify(c.contagens) +
      '; avisos: ' + (c.avisos || []).length + '; ids de exemplo: ' + (c.exemplos_ids || []).length);
  });
  Logger.log('Nada foi gravado. Se a aba deve valer, rode ligarFilas e depois copiarCentral. Se o banco deve valer, rode inicializarFilas.');
}

/** Regrava as abas [Fila] inteiras a partir do banco (o banco vale, inclusive nas colunas do time). */
function inicializarFilas() {
  const nomes = abasFila_().map(function (aba) { return aba.getName(); });
  if (!nomes.length) { Logger.log('Nenhuma aba [Fila] encontrada.'); return; }
  const r = chamar_({ modo: 'linhas', abas_fila: nomes });
  logarAvisosFilas_(r.json.avisos);
  aplicarFilas_(r.json.filas_saida, true);
}

/** Liga o envio das colunas do time das abas [Fila] na copiarCentral. */
function ligarFilas() {
  PropertiesService.getScriptProperties().setProperty(PROPRIEDADE_FILAS, 'sim');
  Logger.log('Abas [Fila] ligadas: a copiarCentral passa a levar as colunas do time e a regravar as colunas (rotina).');
}

/** Desliga o envio das abas [Fila]: a copiarCentral volta a ignorá-las. */
function desligarFilas() {
  PropertiesService.getScriptProperties().deleteProperty(PROPRIEDADE_FILAS);
  Logger.log('Abas [Fila] desligadas.');
}

/** Apaga os gatilhos antigos de copiarCentral e cria um diário entre 6h e 7h (São Paulo). */
function instalarGatilho() {
  ScriptApp.getProjectTriggers().forEach(function (g) {
    if (g.getHandlerFunction() === 'copiarCentral') ScriptApp.deleteTrigger(g);
  });
  ScriptApp.newTrigger('copiarCentral').timeBased().everyDays(1).atHour(6).inTimezone(FUSO).create();
  Logger.log('Gatilho diário criado: copiarCentral entre 6h e 7h (' + FUSO + '), só em dia útil.');
}
