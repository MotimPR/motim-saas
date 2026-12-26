#!/usr/bin/env python3
"""Monta os lotes do histórico de abordagens de 2023 a 2026 para a função
banco_central.carga_abordagens_historicas.

Lê os arquivos originais (com dado pessoal) de uma pasta FORA do repositório e
escreve os lotes, em JSON, noutra pasta FORA do repositório. Na tela saem só
contagens. Nada daqui deve ser copiado para o repositório, o vault, o Slack ou
o chat.

Uso:
  python3 -I monta_lotes.py pipedrive <pasta da cópia do Pipedrive> <pasta de saída>
  python3 -I monta_lotes.py rd <csv dos leads> <csv dos envios> <pasta de saída> [pasta com os destinatários por envio]
  python3 -I monta_lotes.py apollo <pasta com contatos.jsonl, tarefas.jsonl, bloqueios.jsonl> <pasta de saída>
  python3 -I monta_lotes.py hubspot <pasta com optout.jsonl> <pasta de saída>

Decisões do growth em 25/11/2026 (vault, "Histórico de abordagens de 2023 a
2026 - levantamento e desenho"): contam o outbound direto, as tarefas de
LinkedIn do Apollo, o e-mail marketing da RD e a pessoa que esteve num negócio
do Pipedrive; não contam as atividades internas do Pipedrive (Tarefa e
Lembrete); Recusado na RD e descadastro no Apollo viram bloqueio.
"""
import collections
import csv
import datetime
import glob
import io
import json
import os
import re
import sys

csv.field_size_limit(10 ** 9)
HOJE = datetime.date.today().isoformat()
TAMANHO_DO_LOTE = 1500

# tipo de atividade do Pipedrive -> canal do histórico (None: não conta)
CANAL_PIPEDRIVE = {
    'E-mail': 'email', 'snovio': 'email', 'FUP': 'followup', 'Chamada': 'ligacao', 'Whatsapp': 'whatsapp',
    'Linkedin': 'linkedin', 'Reunião de Briefing': 'reuniao', 'Reunião de fechamento': 'reuniao',
    'No-show': 'reuniao', 'Proposta': 'proposta', 'Tarefa': None, 'Lembrete': None,
}


def le_csv(caminho, delimitador=','):
    bruto = open(caminho, 'rb').read()
    cod = 'utf-16' if bruto[:2] in (b'\xff\xfe', b'\xfe\xff') else 'utf-8-sig'
    return list(csv.DictReader(io.StringIO(bruto.decode(cod), newline=''), delimiter=delimitador))


def dia(texto):
    """A data, em AAAA-MM-DD, de um texto de data e hora. Nulo se não for data ou for futura."""
    texto = (texto or '').strip()
    m = re.match(r'(\d{4})-(\d{2})-(\d{2})', texto) or None
    if m:
        d = '-'.join(m.groups())
    else:
        m = re.match(r'(\d{2})/(\d{2})/(\d{4})', texto)
        if not m:
            return None
        # DD/MM/AAAA, como o Pipedrive e a RD Station exportam no Brasil
        d = f'{m.group(3)}-{m.group(2)}-{m.group(1)}'
    try:
        datetime.date.fromisoformat(d)
    except ValueError:
        return None
    return d if '2000-01-01' <= d <= HOJE else None


def emails_de(*campos):
    achados = []
    for c in campos:
        for e in re.split(r'[,;\s]+', (c or '').strip().lower()):
            if re.fullmatch(r'[^@\s]+@[^@\s]+\.[^@\s]+', e) and e not in achados:
                achados.append(e)
    return achados


def perfil_linkedin(texto):
    """O endereço do perfil, no formato https://www.linkedin.com/in/<nome>, ou nulo.

    Só o endereço /in/ vale: no antigo /pub/ o nome sozinho pode ser de outra pessoa.
    Alguns cadastros trazem o endereço repetido (/in/https://www.linkedin.com/in/<nome>):
    vale o último /in/. O que vem depois de ? ou # não conta."""
    endereco = re.split(r'[?#]', (texto or '').strip(), maxsplit=1)[0]
    nomes = re.findall(r'/in/([^/\s]+)', endereco)
    # endereço repetido e cortado no meio: sobra "https:" ou o site no lugar do nome
    if not nomes or re.fullmatch(r'https?:|.*linkedin\.com', nomes[-1], re.IGNORECASE):
        return None
    return 'https://www.linkedin.com/in/' + nomes[-1]


def primeiro(*valores):
    for v in valores:
        if v and v.strip():
            return v.strip()
    return None


class Acumulador:
    """Junta as abordagens por contato e canal: primeira data, última e quantidade."""

    def __init__(self):
        self.d = collections.defaultdict(dict)

    def soma(self, contato, canal, data, quantidade=1, precisao='medida', detalhe=None):
        if not data:
            return False
        a = self.d[contato].setdefault(canal, {'canal': canal, 'primeira_em': data, 'ultima_em': data, 'quantidade': 0,
                                               'precisao': precisao, '_det': collections.Counter()})
        a['primeira_em'] = min(a['primeira_em'], data)
        a['ultima_em'] = max(a['ultima_em'], data)
        a['quantidade'] += quantidade
        # a precisão mais fraca vale para a linha
        ordem = ['medida', 'ultima_data', 'inscricao', 'estimada']
        a['precisao'] = max(a['precisao'], precisao, key=ordem.index)
        if detalhe:
            a['_det'][detalhe] += quantidade
        return True

    def de(self, contato):
        saida = []
        for a in self.d.get(contato, {}).values():
            a = dict(a)
            det = a.pop('_det')
            if det:
                a['detalhe'] = ', '.join(f'{k} {v}' for k, v in sorted(det.items()))
            saida.append(a)
        return saida


def grava(fonte, contatos, saida, lote):
    os.makedirs(saida, exist_ok=True)
    for velho in glob.glob(os.path.join(saida, f'{fonte}_*.json')):
        os.remove(velho)
    n = 0
    for i in range(0, len(contatos), TAMANHO_DO_LOTE):
        n += 1
        with open(os.path.join(saida, f'{fonte}_{n:03d}.json'), 'w', encoding='utf-8') as f:
            json.dump({'fonte': fonte, 'lote': f'{lote} (parte {n})', 'contatos': contatos[i:i + TAMANHO_DO_LOTE]}, f, ensure_ascii=False)
    ab = [a for c in contatos for a in c.get('abordagens', [])]
    datas = sorted(a['ultima_em'] for a in ab)
    corte = (datetime.date.today() - datetime.timedelta(days=180)).isoformat()
    print(f'{fonte}: {len(contatos)} contatos em {n} lote(s)')
    print('  com perfil do LinkedIn:', sum(1 for c in contatos if c.get('linkedin')),
          '| com e-mail:', sum(1 for c in contatos if c.get('emails')),
          '| sem um nem outro:', sum(1 for c in contatos if not c.get('linkedin') and not c.get('emails')),
          '| com bloqueio:', sum(1 for c in contatos if c.get('bloqueio')))
    print('  linhas de abordagem:', len(ab), '| toques somados:', sum(a['quantidade'] for a in ab),
          '| de', min((a['primeira_em'] for a in ab), default=None), 'a', datas[-1] if datas else None)
    print('  por canal (linhas, toques):', {k: (sum(1 for a in ab if a['canal'] == k), sum(a['quantidade'] for a in ab if a['canal'] == k))
                                            for k in sorted({a['canal'] for a in ab})})
    print(f'  contatos com abordagem desde {corte}:',
          sum(1 for c in contatos if any(a['ultima_em'] >= corte for a in c.get('abordagens', []))))


def pipedrive(pasta, saida):
    def arq(nome):
        return le_csv(glob.glob(os.path.join(pasta, f'{nome}-*.csv'))[0])

    atividades, pessoas, orgs = arq('activities'), arq('people'), arq('organizations')
    negocios, participantes = arq('deals'), arq('deal_participants')
    org = {o['ID']: o for o in orgs}
    ac = Acumulador()
    fora = collections.Counter()
    for a in atividades:
        pid = a['ID da pessoa de contato'].strip()
        if a['Concluído'] != 'Concluído':
            fora['não concluída'] += 1
        elif a['Tipo'] not in CANAL_PIPEDRIVE:
            fora['tipo desconhecido: ' + a['Tipo']] += 1
        elif CANAL_PIPEDRIVE[a['Tipo']] is None:
            fora['atividade interna (Tarefa ou Lembrete)'] += 1
        elif not pid:
            fora['sem pessoa'] += 1
        elif not ac.soma(pid, CANAL_PIPEDRIVE[a['Tipo']], dia(a['Data e hora de conclusão']), detalhe=a['Tipo']):
            fora['sem data de conclusão'] += 1
    criado = {n['ID']: dia(n['Negócio criado em']) for n in negocios}
    pares = {(n['ID da pessoa de contato'].strip(), n['ID']) for n in negocios if n['ID da pessoa de contato'].strip()}
    pares |= {(p['Participante ID'].strip(), p['Negócio ID'].strip()) for p in participantes if p['Participante ID'].strip()}
    for pid, nid in sorted(pares):
        if not ac.soma(pid, 'negocio', criado.get(nid)):
            fora['negócio sem data'] += 1
    for p in pessoas:
        if p['Último e-mail enviado'].strip():
            ac.soma(p['ID'], 'email_caixa', dia(p['Último e-mail enviado']), precisao='ultima_data')
    contatos = []
    indice = {p['ID']: p for p in pessoas}
    for pid in sorted(ac.d, key=lambda x: int(x) if x.isdigit() else 0):
        p = indice.get(pid)
        if p is None:
            fora['pessoa que não está na tabela de pessoas'] += 1
            continue
        o = org.get(p['ID da organização'].strip(), {})
        emp_li = primeiro(o.get('Perfil do LinkedIn'), o.get('🏢 Linkedin'))
        contatos.append({
            'id': pid,
            'linkedin': perfil_linkedin(p['👤 Linkedin']),
            'emails': emails_de(p['E-mail - Trabalho'], p['E-mail - Residencial'], p['E-mail - Outros']),
            'empresa': primeiro(o.get('Nome'), p['Organização']),
            'dominio': primeiro(o.get('Site'), o.get('🏢 Site')),
            'empresa_linkedin': emp_li if emp_li and '/company/' in emp_li else None,
            'abordagens': ac.de(pid),
        })
    print('Pipedrive: atividades', len(atividades), '| fora:', dict(fora))
    grava('pipedrive', contatos, saida, 'Pipedrive, cópia de 19/10/2026')


def rd(csv_leads, csv_envios, saida, pasta_destinatarios=None):
    leads = le_csv(csv_leads, '\t')
    envios = le_csv(csv_envios, ';')
    ac = Acumulador()
    medidos = set()
    if pasta_destinatarios:
        # um arquivo por envio, exportado da RD: rd_envio_<id>_<AAAA-MM-DD>_destinatarios.csv
        for caminho in sorted(glob.glob(os.path.join(pasta_destinatarios, 'rd_envio_*_destinatarios.csv'))):
            m = re.search(r'rd_envio_(\d+)_(\d{4}-\d{2}-\d{2})_destinatarios', os.path.basename(caminho))
            bruto = open(caminho, 'rb').read()
            texto = bruto.decode('utf-16' if bruto[:2] in (b'\xff\xfe', b'\xfe\xff') else 'utf-8-sig', errors='replace')
            achados = set(re.findall(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', texto))
            for e in achados:
                ac.soma(e.lower(), 'email_marketing', m.group(2), detalhe='envios lidos')
            medidos.add(m.group(2))
            print(f'  envio {m.group(1)} de {m.group(2)}: {len(achados)} destinatários lidos')
    # sem a lista de destinatários, a aproximação: os envios para a base inteira
    # (3.000 ou mais enviados) foram para quem estava apto a e-mail e já era lead
    estimados = []
    sem_data = 0
    for e in envios:
        d = dia(e['data_envio'])
        try:
            n = int(re.sub(r'\D', '', e['enviados']) or 0)
        except ValueError:
            n = 0
        if d and d not in medidos and n >= 3000:
            estimados.append(d)
    for l in leads:
        if l['Status para comunicação por email'] != 'true':
            continue
        # sem data de criação nem de conversão, vale a etiqueta de importação mais antiga
        # (importacao-AAAA-MM-DD), que a RD grava ao importar uma lista
        importacoes = sorted(re.findall(r'importacao-(\d{4}-\d{2}-\d{2})', l['Tags'] or ''))
        desde = dia(l['Data de criação']) or dia(l['Data da primeira conversão']) or (dia(importacoes[0]) if importacoes else None)
        if desde is None:
            # sem data de entrada não dá para saber se já era lead no envio: não estima
            sem_data += 1
            continue
        for d in estimados:
            if desde <= d:
                ac.soma(l['Email'].strip().lower(), 'email_marketing', d, precisao='estimada', detalhe='envios para a base inteira')
    contatos = []
    for l in leads:
        e = l['Email'].strip().lower()
        recusou = l['Base legal para comunicação'].strip() == 'Recusado'
        ab = ac.de(e)
        if not ab and not recusou:
            continue
        contatos.append({
            'id': e, 'emails': emails_de(e),
            'linkedin': perfil_linkedin(l['Linkedin']),
            'empresa': primeiro(l['Empresa']), 'dominio': primeiro(l['Website'], l['site da empresa']),
            'bloqueio': 'recusou_comunicacao' if recusou else None,
            'abordagens': ab,
        })
    # destinatário lido que não está mais na base de leads: entra só com o e-mail
    conhecidos = {c['id'] for c in contatos}
    for e in sorted(set(ac.d) - conhecidos - {l['Email'].strip().lower() for l in leads}):
        contatos.append({'id': e, 'emails': emails_de(e), 'abordagens': ac.de(e)})
    print('RD: leads', len(leads), '| envios com destinatários lidos:', len(medidos), '| envios estimados (base inteira):', len(estimados),
          '| aptos sem data de entrada, fora da estimativa:', sem_data)
    grava('rd_station', contatos, saida, 'RD Station, exportação de 19/11/2026')


def apollo(pasta, saida):
    """Lê o que a leitura do Apollo pelo conector deixou na pasta:
    sequencias.json  [{id, com_envio}]
    contatos.jsonl   {id, email, emails[], linkedin_url, org_nome, conta_nome, dominio, dominios[], org_linkedin[],
                      hubspot_vid, email_unsubscribed, ccs: [{seq, added_at, inactive_reason}]}
    tarefas.jsonl    {contact_id, tipo, completed_at}
    bloqueios.jsonl  {contact_id, tipo}                      (tipo descadastro)
    emails_avulsos.jsonl {contact_id, enviado_em}            (e-mails 1:1 sincronizados, opcional)
    """
    def linhas(nome):
        caminho = os.path.join(pasta, nome)
        return [json.loads(x) for x in open(caminho, encoding='utf-8') if x.strip()] if os.path.exists(caminho) else []

    contatos_ap, tarefas, bloqueios, avulsos = linhas('contatos.jsonl'), linhas('tarefas.jsonl'), linhas('bloqueios.jsonl'), linhas('emails_avulsos.jsonl')
    com_envio = {s['id'] for s in json.load(open(os.path.join(pasta, 'sequencias.json'), encoding='utf-8')) if s.get('com_envio')}
    ac = Acumulador()
    fora = collections.Counter()
    for c in contatos_ap:
        for s in c.get('ccs') or []:
            if s.get('seq') not in com_envio:
                fora['inscrição em sequência sem envio'] += 1
            elif not ac.soma(c['id'], 'email', dia(s.get('added_at')), precisao='inscricao', detalhe='sequências'):
                fora['inscrição sem data'] += 1
    for t in tarefas:
        # convite de conexão e mensagem contam; ver o perfil e interagir com post não são abordagem
        if t.get('tipo') not in ('linkedin_step_connect', 'linkedin_step_message'):
            fora['tarefa que não é abordagem: ' + str(t.get('tipo'))] += 1
        elif not t.get('contact_id') or not ac.soma(t['contact_id'], 'linkedin', dia(t.get('completed_at')),
                                                    detalhe='convites' if t['tipo'].endswith('connect') else 'mensagens'):
            fora['tarefa sem contato ou sem data'] += 1
    for m in avulsos:
        if not m.get('contact_id') or not ac.soma(m['contact_id'], 'email_caixa', dia(m.get('enviado_em')), detalhe='e-mails 1:1 sincronizados'):
            fora['e-mail avulso sem contato ou sem data'] += 1
    descadastrados = {b['contact_id'] for b in bloqueios if b.get('tipo') == 'descadastro' and b.get('contact_id')}
    descadastrados |= {c['id'] for c in contatos_ap if c.get('email_unsubscribed') is True
                       or any(s.get('inactive_reason') == 'unsubscribed' for s in c.get('ccs') or [])}
    indice = {c['id']: c for c in contatos_ap}
    saida_contatos = []
    for cid in sorted(set(ac.d) | descadastrados):
        c = indice.get(cid)
        if c is None:
            fora['contato de tarefa, e-mail ou bloqueio que não veio na lista de contatos'] += 1
            continue
        emp_li = next((x for x in c.get('org_linkedin') or [] if x), None)
        saida_contatos.append({
            'id': cid, 'apollo_id': cid, 'hubspot_id': primeiro(str(c.get('hubspot_vid') or '')),
            'linkedin': perfil_linkedin(c.get('linkedin_url')) or primeiro(c.get('linkedin_url')),
            'emails': emails_de(c.get('email'), *(c.get('emails') or [])),
            'empresa': primeiro(c.get('org_nome'), c.get('conta_nome')),
            'dominio': primeiro(c.get('dominio'), *(c.get('dominios') or [])), 'empresa_linkedin': emp_li,
            'bloqueio': 'descadastro' if cid in descadastrados else None,
            'abordagens': ac.de(cid),
        })
    print('Apollo: contatos lidos', len(contatos_ap), '| tarefas lidas', len(tarefas), '| e-mails avulsos', len(avulsos), '| fora:', dict(fora))
    grava('apollo', saida_contatos, saida, 'Apollo, leitura de 25/11/2026')


def hubspot(pasta, saida):
    """O opt-out de e-mail do HubSpot (hs_email_optout), lido pelo conector em
    optout.jsonl: {id, email, emails_extra[], linkedin, empresa, site}. Vira
    bloqueio (descadastro), sem abordagem. O bounce não entra (decisão de 25/11/2026)."""
    caminho = os.path.join(pasta, 'optout.jsonl')
    linhas = [json.loads(x) for x in open(caminho, encoding='utf-8') if x.strip()]
    contatos = []
    for c in linhas:
        contatos.append({
            'id': str(c['id']), 'hubspot_id': str(c['id']),
            'emails': emails_de(c.get('email'), *(c.get('emails_extra') or [])),
            'linkedin': perfil_linkedin(c.get('linkedin')),
            'empresa': primeiro(c.get('empresa')), 'dominio': primeiro(c.get('site')),
            'bloqueio': 'descadastro', 'abordagens': [],
        })
    print('HubSpot: opt-outs lidos', len(linhas))
    grava('hubspot', contatos, saida, 'HubSpot, opt-out lido em 25/11/2026')


if __name__ == '__main__':
    modo = sys.argv[1] if len(sys.argv) > 1 else ''
    if modo == 'pipedrive' and len(sys.argv) == 4:
        pipedrive(sys.argv[2], sys.argv[3])
    elif modo == 'rd' and len(sys.argv) in (5, 6):
        rd(*sys.argv[2:])
    elif modo == 'apollo' and len(sys.argv) == 4:
        apollo(sys.argv[2], sys.argv[3])
    elif modo == 'hubspot' and len(sys.argv) == 4:
        hubspot(sys.argv[2], sys.argv[3])
    else:
        sys.exit(__doc__)
