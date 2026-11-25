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
 * O código da rotina fica só nas propriedades do script (Configurações do projeto, Propriedades
 * do script, chave ROTINA_TOKEN). Ele não aparece neste arquivo nem no registro de execução.
 */

const URL_FUNCAO = 'https://ouljcwujlcbjfbcguesa.supabase.co/functions/v1/copia-central';
const FUSO = 'America/Sao_Paulo';
const PROPRIEDADE_TOKEN = 'ROTINA_TOKEN';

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

/**
 * Lê todas as abas e manda para a função do banco.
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

  const token = PropertiesService.getScriptProperties().getProperty(PROPRIEDADE_TOKEN);
  if (!token) throw new Error('Sem código da rotina: rode gerarCodigo primeiro.');

  const grids = {};
  SpreadsheetApp.getActiveSpreadsheet().getSheets().forEach(function (aba) {
    const nome = aba.getName();
    if (abaIgnorada_(nome)) return;
    const valores = cortarVazios_(aba.getDataRange().getDisplayValues());
    // só a aba Estratégias e as abas de cadência saem da planilha: as bases (com dado pessoal)
    // e as abas de outra frente ficam, e o corpo não estoura a memória da função
    if (nome !== 'Estratégias' && !ehAbaDeCadencia_(valores)) return;
    grids[nome] = valores;
  });

  const corpo = JSON.stringify({ grids: grids, lida_em: Utilities.formatDate(agora, FUSO, "yyyy-MM-dd'T'HH:mm:ssXXX") });
  Logger.log('Enviando ' + Object.keys(grids).length + ' abas: ' + Object.keys(grids).join(', ') + ' (' + corpo.length + ' caracteres)');
  const resposta = UrlFetchApp.fetch(URL_FUNCAO, {
    method: 'post',
    contentType: 'application/json',
    payload: corpo,
    headers: {
      'x-rotina-token': token,
    },
    muteHttpExceptions: true,
  });

  const codigoHttp = resposta.getResponseCode();
  const texto = resposta.getContentText();
  Logger.log('HTTP ' + codigoHttp + ': ' + texto.slice(0, 5000));
  if (codigoHttp !== 200) {
    throw new Error('A cópia da Central falhou (HTTP ' + codigoHttp + '): ' + texto.slice(0, 1000));
  }
}

/** Apaga os gatilhos antigos de copiarCentral e cria um diário entre 6h e 7h (São Paulo). */
function instalarGatilho() {
  ScriptApp.getProjectTriggers().forEach(function (g) {
    if (g.getHandlerFunction() === 'copiarCentral') ScriptApp.deleteTrigger(g);
  });
  ScriptApp.newTrigger('copiarCentral').timeBased().everyDays(1).atHour(6).inTimezone(FUSO).create();
  Logger.log('Gatilho diário criado: copiarCentral entre 6h e 7h (' + FUSO + '), só em dia útil.');
}

/** Mesma regra da função no banco: linha 2 começa com "Contato" e alguma linha começa com "Toque". */
function ehAbaDeCadencia_(linhas) {
  if (!linhas || linhas.length < 2 || !linhas[1] || !String(linhas[1][0] || '').startsWith('Contato')) return false;
  return linhas.some(function (l) { return l && String(l[0] || '').startsWith('Toque'); });
}
