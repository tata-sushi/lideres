/* dominio-txt.js — TXT de importação de admissões na folha (Domínio, usado pela Cadis).
 *
 * Posições da planilha "layout_txt" da Cadis (107) mais 6 do fim, escritas no formato do arquivo do Lugarh: ver linhaTxt().
 * Os códigos internos (cargo, jornada, depto, agência, município) ficam em dominio-codigos.json.
 *
 * Puro: não lê banco nem tela. Nada de dado de pessoa aqui.
 *   DominioTxt.sugerir(ficha, cod, colab) → valores iniciais do formulário + dicas
 *   DominioTxt.gerar(ficha, cod, form)    → { linha, campos, avisos }
 */
(function (root) {
  'use strict';
  var TOTAL = 107;
  var EMPRESA = '8652', CONVENCAO = '6', SINDICATO = '4266', BRASIL = '30';
  var SEM_CONTA = '381';   // "BANCO INVALIDO" na lista da Cadis: banco de quem ainda não tem conta

  // unidade do portal → filial/serviço no Domínio (o mesmo código nos dois campos) e nome no centro de custo
  var FILIAIS = [
    { v: '1', l: '1 · 23.894.533/0001-60 (Itaim / Administrativo)' }, { v: '2', l: '2 · 23.894.533/0002-40' },
    { v: '3', l: '3 · 23.894.533/0003-21' }, { v: '4', l: '4 · 23.894.533/0004-02' },
    { v: '5', l: '5 · 23.894.533/0005-93' }, { v: '6', l: '6 · 23.894.533/0006-74' },
    { v: '7', l: '7 · 23.894.533/0007-55 (Pinheiros)' }, { v: '8', l: '8 · 23.894.533/0008-36 (Poke - Pinheiros / Tatá House Pinheiros)' }
  ];
  var UNIDADES = {
    'ITAIM': { filial: '1', cc: 'ITAIM' }, 'ITAIM BIBI': { filial: '1', cc: 'ITAIM' },
    'ADMINISTRATIVO': { filial: '1', cc: 'ESCRITORIO' },
    'PINHEIROS': { filial: '7', cc: 'PINHEIROS' }, 'POKE PINHEIROS': { filial: '8', cc: 'POKE PINHEIROS' },
    'TATA HOUSE': { filial: '1', cc: 'TATA HOUSE' }, 'TATA HOUSE ITAIM': { filial: '1', cc: 'TATA HOUSE' },
    'TATA HOUSE PINHEIROS': { filial: '8', cc: 'TATA HOUSE' }   // usa o CNPJ da Poke (RH, 12/2026)
  };
  var VINCULOS = [{ v: '1', l: '1 · Celetista' }, { v: '5', l: '5 · Celetista, prazo determinado' }, { v: '50', l: '50 · Estagiário' },
    { v: '51', l: '51 · Contrato de experiência' }, { v: '53', l: '53 · Menor aprendiz' }, { v: '99', l: '99 · Celetista, tempo parcial' }];
  var NACIONALIDADES = [[10, 'Brasileiro'], [11, 'Naturalizado'], [12, 'Argentino'], [13, 'Boliviano'], [14, 'Chileno'], [15, 'Paraguaio'],
    [16, 'Uruguaio'], [17, 'Alemão'], [18, 'Belga'], [19, 'Britânico'], [20, 'Canadense'], [21, 'Espanhol'], [22, 'Norte-americano'],
    [23, 'Francês'], [24, 'Suíço'], [25, 'Italiano'], [26, 'Japonês'], [27, 'Chinês'], [28, 'Coreano'], [29, 'Português'],
    [30, 'Outros latino-americanos'], [31, 'Outros asiáticos'], [32, 'Outros']].map(function (x) { return { v: String(x[0]), l: x[0] + ' · ' + x[1] }; });
  var INDICATIVOS = [{ v: '1', l: '1 · Primeiro emprego' }, { v: '2', l: '2 · Normal' }, { v: '3', l: '3 · Ação fiscal' }, { v: '4', l: '4 · Decisão judicial' }];

  // tipo de endereço: palavra (ou abreviação) que abre o logradouro → código
  var TIPOS_END = { ALAMEDA: 2, AL: 2, AVENIDA: 4, AV: 4, CHACARA: 6, CONDOMINIO: 8, CONJUNTO: 9, ESTRADA: 13, EST: 13, ESTR: 13, FAZENDA: 15,
    JARDIM: 17, LADEIRA: 18, LARGO: 21, LOTEAMENTO: 22, MORRO: 23, PARQUE: 25, PASSARELA: 26, PATIO: 27, PRACA: 28, PCA: 28, QUADRA: 29,
    RESIDENCIAL: 31, RODOVIA: 32, ROD: 32, RUA: 33, R: 33, SITIO: 35, TRAVESSA: 36, TV: 36, TRAV: 36, VEREDA: 40, VIA: 41, VIADUTO: 42,
    VIELA: 43, VILA: 44 };
  var UFS = ' AC AL AP AM BA CE DF ES GO MA MT MS MG PA PB PR PE PI RJ RN RS RO RR SC SP SE TO ';

  function limpa(s) { return String(s == null ? '' : s).replace(/\s+/g, ' ').trim(); }
  function dig(s) { return String(s == null ? '' : s).replace(/\D/g, ''); }
  // E-mail em rascunho (.eml) para o Outlook clássico: X-Unsent abre a mensagem pronta para enviar.
  // m = { para, cc, assunto, html, anexos: [{ nome, dados: texto ou Uint8Array }] }
  function eml(m) {
    var b64 = function (t) {
      var by = typeof t === 'string' ? new TextEncoder().encode(t) : t, o = [];
      for (var i = 0; i < by.length; i += 8190) o.push(btoa(String.fromCharCode.apply(null, by.subarray(i, i + 8190))));   // múltiplo de 3: os pedaços se juntam sem "="
      return o.join('');
    };
    var linhas = function (t) { return b64(t).replace(/.{76}/g, '$&\r\n').replace(/\r\n$/, ''); };
    var assunto = (limpa(m.assunto).match(/[\s\S]{1,14}/gu) || ['']).map(function (t) { return '=?UTF-8?B?' + b64(t) + '?='; }).join('\r\n ');
    var sep = '=_tata_' + Math.random().toString(36).slice(2) + Date.now().toString(36);
    var L = ['To: ' + m.para].concat(m.cc ? 'Cc: ' + m.cc : [], ['Subject: ' + assunto, 'X-Unsent: 1', 'MIME-Version: 1.0', 'Content-Type: multipart/mixed; boundary="' + sep + '"', '',
      '--' + sep, 'Content-Type: text/html; charset=utf-8', 'Content-Transfer-Encoding: base64', '', linhas(m.html)]);
    (m.anexos || []).forEach(function (a) {
      // nome sem acento e conteúdo binário: o Outlook não mexe no arquivo
      var nome = a.nome.normalize('NFD').replace(/[^\x20-\x7e]/g, '').replace(/["\\]/g, '');
      L.push('--' + sep, 'Content-Type: application/octet-stream; name="' + nome + '"', 'Content-Transfer-Encoding: base64',
        'Content-Disposition: attachment; filename="' + nome + '"', '', linhas(a.dados));
    });
    return L.concat('--' + sep + '--', '').join('\r\n');
  }
  function norm(s) { return limpa(s).normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase().replace(/[^A-Z0-9]+/g, ' ').trim(); }
  function ufOk(s) { s = limpa(s).toUpperCase(); return s.length === 2 && UFS.indexOf(' ' + s + ' ') >= 0 ? s : ''; }
  function sim(s) { return /^s(im)?\b/i.test(limpa(s)); }

  function leitor(ficha) {
    var M = {};
    ((ficha && ficha.respostas) || []).forEach(function (x) { if (x.ordem == null) M[x.grupo + '.' + x.campo] = x.valor; });
    return function (k) { return limpa(M[k]); };
  }

  // "São Paulo/SP" (a ficha às vezes vem sem a barra: "São PauloSP")
  function cidadeUf(s) {
    s = limpa(s);
    var m = s.match(/^(.*?)\s*[\/,\-]\s*([A-Za-z]{2})$/) || s.match(/^(.*?)\s*([A-Z]{2})$/);
    return m && m[1] && ufOk(m[2]) ? { cidade: m[1], uf: ufOk(m[2]) } : { cidade: s, uf: '' };
  }
  function municipio(cod, cidade, uf) { return cidade && uf ? (cod.municipios[norm(cidade) + '|' + uf] || '') : ''; }

  // endereço em texto livre → logradouro, número (o campo só aceita inteiro) e complemento.
  // Sem número reconhecível, fica tudo no logradouro.
  function partesEndereco(s) {
    s = limpa(s);
    var N = '(?:n(?:[úu]mero)?\\s*[º°⁰o.]?\\s*)?(\\d+)([A-Za-z]?)(?![\\dA-Za-z])';
    var m = s.match(new RegExp('^(.*?[^\\d\\s,])\\s*,\\s*' + N + '(.*)$', 'i')) ||
      // "Rua 25 de Março 100": número seguido de "de" é nome da rua
      s.match(new RegExp('^(.*?[^\\d\\s,])\\s*[\\s,]\\s*' + N + '(?!\\s+de\\s)(.*)$', 'i'));
    if (!m || norm(m[1]).length < 3) return { rua: s, num: '', compl: '' };
    var resto = m[4].replace(/^[\s,.\-–]+|[\s,.\-–]+$/g, '');
    return { rua: m[1], num: m[2], compl: limpa(m[3] + ' ' + resto) };
  }
  function tipoEndereco(rua) { return rua ? String(TIPOS_END[norm(rua).split(' ')[0]] || 99) : ''; }

  // CTPS digital = CPF: número são os 7 primeiros dígitos e série os 4 últimos
  function ctps(s) {
    s = limpa(s);
    var d = dig(s), m;
    if (d.length === 11) return { num: d.slice(0, 7), serie: d.slice(7) };
    m = s.match(/^(\d+)\D+(\d+)/);
    return m ? { num: m[1], serie: m[2] } : { num: d, serie: '' };
  }

  // conta do Itaú: 5 números + dígito. Aceita "12345-6", "123456" e a agência repetida na frente
  // ("0123-123456", "0123123456"). ok = o dígito confere com a agência e a conta.
  function contaPartes(conta, agencia) {
    var d = dig(conta), ag = dig(agencia); if (ag) ag = ('0000' + ag).slice(-4);
    if (ag && d.length === 10 && d.indexOf(ag) === 0) d = d.slice(4);
    if (!d) return { conta: '', digito: '', ok: true };
    if (d.length < 6 && !/-\s*\d$/.test(limpa(conta))) return { conta: d, digito: '', ok: false };   // veio sem o dígito
    var c = d.slice(0, -1), dv = d.slice(-1), s = ag + ('00000' + c.replace(/^0+/, '')).slice(-5), t = 0;
    for (var i = 0; i < s.length; i++) { var n = +s[i] * (i % 2 ? 1 : 2); t += n > 9 ? n - 9 : n; }
    return { conta: c, digito: dv, ok: ag.length === 4 && c.replace(/^0+/, '').length <= 5 && (10 - t % 10) % 10 === +dv };
  }

  function grau(s) {
    var n = norm(s), inc = /INCOMPLET/.test(n);
    if (/ANALFAB/.test(n)) return '1';
    if (/DOUTOR/.test(n)) return '11';
    if (/MESTR/.test(n)) return '10';
    if (/POS GRAD|ESPECIALIZ/.test(n)) return '13';
    if (/SUPERIOR/.test(n)) return inc ? '8' : '9';
    if (/MEDIO/.test(n)) return inc ? '6' : '7';
    if (/FUNDAMENTAL/.test(n)) return inc ? '4' : '5';
    return '';
  }
  function cor(s) {
    var n = norm(s);
    return /INDIGENA/.test(n) ? '0' : /BRANCA/.test(n) ? '2' : /PRETA/.test(n) ? '4' : /AMARELA/.test(n) ? '6' : /PARDA/.test(n) ? '8' : /NAO/.test(n) ? '9' : '';
  }
  function civil(s) {
    var n = norm(s);
    return /SOLTEIR/.test(n) ? 'S' : /CASAD/.test(n) ? 'C' : /VIUV/.test(n) ? 'V' : /DIVORC/.test(n) ? 'D' : /SEPAR/.test(n) ? 'J' : /UNIAO/.test(n) ? 'U' : /CONCUB/.test(n) ? 'O' : '';
  }

  /* ── proposta (texto livre) ── */
  function hm(s) { var m = String(s).match(/(\d{1,2})[:h](\d{2})/i); return m ? +m[1] * 60 + +m[2] : null; }
  function proposta(txt) {
    txt = String(txt || '');
    var h = txt.match(/Hor[aá]rio:\s*(\d{1,2}:\d{2})\s*[àa]s\s*(\d{1,2}:\d{2})/i);
    var i = txt.match(/intervalo de\s*(\d+)\s*(hora|min)/i);
    var s = txt.match(/sal[áa]rio\s+fixo\s+de\s+R\$\s*([\d.]+,\d{2})/i);
    var e = txt.match(/Escala:\s*(\dx\d)/i), c = txt.match(/Contrato:\s*([^\n]*)/i);
    return { ini: h ? hm(h[1]) : null, fim: h ? hm(h[2]) : null, intervalo: i ? +i[1] * (/hora/i.test(i[2]) ? 60 : 1) : null,
      salario: s ? s[1] : '', escala: e ? e[1].toLowerCase() : '', contrato: norm(c ? c[1] : '') };
  }
  // jornada pelo início/fim (e intervalo, quando a jornada diz). Só vale se sobrar uma única.
  function jornadaDe(p, jornadas) {
    if (p.ini == null) return '';
    var exatas = [], semInt = [];
    jornadas.forEach(function (j) {
      var n = norm(j[1]).replace(/(\d{1,2}) (\d{2})\b/g, '$1:$2'), t = n.match(/\d{1,2}:\d{2}/g) || [];
      if (!/^\d/.test(n) || /\bSAB\b/.test(n) || hm(t[0]) !== p.ini || hm(t[1]) !== p.fim) return;   // "TER A DOM…" tem dias próprios: escolha manual
      var m, it = null;
      if (t.length >= 4) it = hm(t[3]) - hm(t[2]);
      else if ((m = n.match(/(\d+) ?MIN/))) it = +m[1];
      else if ((m = n.match(/(\d+) ?HR?S?\b/))) it = +m[1] * 60;
      if (it == null) semInt.push(j[0]); else if (it === p.intervalo) exatas.push(j[0]);
    });
    var r = exatas.length ? exatas : semInt;
    return r.length === 1 ? String(r[0]) : '';
  }

  function sugerir(ficha, cod, colab) {
    var g = leitor(ficha), a = (ficha && ficha.admissao) || {}, p = proposta(respostaCrua(ficha, 'trabalho', 'proposta')), dicas = {};
    var f = { vinculo: '1', indicativo: '2', seguro: '0', dias1: '14', dias2: '46' };
    colab = colab || {};

    // compara as palavras em qualquer ordem: "Cozinheiro - Refeitório PL" = "COZINHEIRO PL - REFEITORIO"
    var chave = function (t) { return norm(t).replace(/\b(DE|DA|DO)\b|-/g, ' ').trim().split(/ +/).sort().join(' '); };
    var alvo = chave(a.cargo);
    var iguais = cod.cargos.filter(function (c) { return chave(c[1]) === alvo; });
    var exatos = iguais.filter(function (c) { return norm(c[1]) === norm(a.cargo); });
    if (exatos.length) iguais = exatos;
    f.cargo = iguais.length === 1 ? String(iguais[0][0]) : '';
    if (iguais.length > 1) dicas.cargo = 'A Cadis tem mais de um código para esse cargo: ' + iguais.map(function (c) { return c[0]; }).join(', ') + '.';
    else if (!iguais.length) dicas.cargo = 'Não há cargo com o nome "' + limpa(a.cargo) + '" na lista da Cadis.';

    var u = UNIDADES[norm(a.unidade)] || { filial: '', cc: '' };
    f.filial = u.filial;
    var dep = norm(a.departamento); if (dep === 'RH') dep = 'RECURSOS HUMANOS';
    var cc = cod.deptos.filter(function (d) { return norm(d[1]) === dep && norm(d[3]) === u.cc; });
    f.depto = cc.length === 1 ? cc[0][0] + '|' + cc[0][2] : '';
    if (!f.depto) dicas.depto = 'Sem correspondência para "' + limpa(a.departamento) + ' / ' + limpa(a.unidade) + '" na lista da Cadis.';

    f.jornada = jornadaDe(p, cod.jornadas);
    var mp = String(respostaCrua(ficha, 'trabalho', 'proposta')).match(/Hor[aá]rio:[^\n]*/i);
    if (mp) dicas.jornada = 'Na proposta: ' + limpa(mp[0]) + (p.escala ? ' · escala ' + p.escala : '');

    var aprendiz = /APRENDIZ/.test(p.contrato) || /APRENDIZ/.test(norm(a.cargo)), estagio = /ESTAGI/.test(p.contrato) || /^ESTAGIARI/.test(norm(a.cargo));
    if (estagio) { f.vinculo = '50'; f.dias1 = f.dias2 = '0'; }
    else if (aprendiz) { f.vinculo = '53'; f.dias1 = f.dias2 = '0'; }
    var H = estagio || aprendiz ? ['', '', ''] : p.escala === '6x1' ? ['7,33', '44,00', '220,00'] : p.escala === '5x2' ? ['8,40', '42,00', '210,00'] : ['', '', ''];
    f.hDia = H[0]; f.hSemana = H[1]; f.hMes = H[2];

    f.salario = p.salario;
    f.admissao = /^\d{4}-\d{2}-\d{2}/.test(colab.admissao || '') ? colab.admissao.slice(0, 10) : '';
    f.matricula = dig(colab.matricula);
    if (!f.matricula) dicas.matricula = 'A pessoa ainda não tem matrícula no portal.' + (colab.ultima ? ' A última entre os ativos é ' + colab.ultima + '.' : '') + ' Use a próxima da sequência, confirmada com a Cadis.';

    var nac = norm(g('pessoais.nacionalidade'));
    f.nacionalidade = /NATURALIZ/.test(nac) ? '11' : /^BRASILEIR/.test(nac) ? '10' : '';
    if (!f.nacionalidade) dicas.nacionalidade = 'Na ficha: ' + (g('pessoais.nacionalidade') || 'não informada') + (g('pessoais.local_nascimento') ? ', nascimento em ' + g('pessoais.local_nascimento') : '') + '.';

    var ag = dig(g('bancario.agencia')); if (ag) ag = ('0000' + ag).slice(-4);
    var temConta = !!dig(g('bancario.conta'));
    f.banco = !temConta ? SEM_CONTA : ag && cod.itauAgencias[ag] ? String(cod.itauAgencias[ag]) : '';
    dicas.banco = !temConta ? 'A pessoa ainda não informou conta: vai como ' + SEM_CONTA + ' (sem conta) e pagamento em dinheiro, como no modelo da Cadis.' :
      (ag ? 'Itaú, agência ' + ag : 'Ficha sem agência') + (f.banco ? '.' : (ag ? ': não está na lista da Cadis' : '') + '. Peça o código à Cadis ou use ' + SEM_CONTA + ' para enviar sem a conta.');
    return { form: f, dicas: dicas };
  }
  function respostaCrua(ficha, grupo, campo) {
    var r = ((ficha && ficha.respostas) || []).filter(function (x) { return x.grupo === grupo && x.campo === campo; })[0];
    return (r && r.valor) || '';
  }

  // "2.070,32" | "2070,32" | "2070.32" → "2070.32"
  function decimal(s) {
    s = limpa(s).replace(/^R\$\s*/, '');
    if (/^\d{1,3}(\.\d{3})*(,\d{1,2})?$/.test(s) || /^\d+,\d{1,2}$/.test(s)) s = s.replace(/\./g, '').replace(',', '.');
    return /^\d+(\.\d{1,2})?$/.test(s) ? Number(s).toFixed(2) : '';
  }
  function somaDias(br, n) {
    var m = String(br).split('/'); if (m.length !== 3) return '';
    return dataBr(new Date(Date.UTC(+m[2], m[1] - 1, +m[0] + n)).toISOString());
  }
  // vencimento das férias: um ano menos um dia depois da admissão
  function vencFerias(br) {
    var m = String(br).split('/'); if (m.length !== 3) return '';
    return dataBr(new Date(Date.UTC(+m[2] + 1, m[1] - 1, +m[0] - 1)).toISOString());
  }
  function dataBr(s) {
    s = limpa(s);
    var m = s.match(/^(\d{4})-(\d{2})-(\d{2})/);
    if (m) return m[3] + '/' + m[2] + '/' + m[1];
    return /^\d{2}\/\d{2}\/\d{4}$/.test(s) ? s : '';
  }

  // Escreve a linha como o arquivo do Lugarh, que a Cadis importa (12/2026): separador ";", sem a posição 77,
  // datas DD/MM/AA (menos as do contrato de experiência, 109 a 111, com ano inteiro), horas sem o ponto (44.00 → 4400) e texto em maiúsculas sem acento.
  function linhaTxt(F) {
    return F.map(function (v, n) {
      if (n === 49 || n === 66 || n === 68) return v.replace('.', '');
      if (n < 109 || n > 111) v = v.replace(/^(\d\d\/\d\d\/)\d\d(\d\d)$/, '$1$2');
      return limpa(v.normalize('NFKD').replace(/[\u0300-\u036f]/g, '').replace(/[^\x20-\x7e]|;/g, ' ')).toUpperCase();
    }).filter(function (v, n) { return n > 0 && n !== 77; }).join(';');
  }

  function gerar(ficha, cod, x) {
    var g = leitor(ficha), a = (ficha && ficha.admissao) || {}, F = [], avisos = [];
    function pos(n, v, max, nome) {
      v = limpa(v);
      if (max && v.length > max) { avisos.push(nome + ' passou de ' + max + ' caracteres e foi cortado'); v = v.slice(0, max).trim(); }
      F[n] = v;
    }
    function falta(v, nome) { if (!v) avisos.push(nome + ' em branco'); return v; }

    var estagio = x.vinculo === '50', brasileiro = x.nacionalidade === '10' || x.nacionalidade === '11';
    var adm = dataBr(x.admissao), dc = String(x.depto || '').split('|');
    var end = partesEndereco(g('endereco.endereco')), cid = cidadeUf(g('endereco.cidade_estado')), nasc = cidadeUf(g('pessoais.local_nascimento'));
    if (!nasc.uf) nasc.uf = ufOk(g('pessoais.nasc_uf'));
    var ct = contaPartes(g('bancario.conta'), g('bancario.agencia')), pis = dig(g('pessoais.pis_numero')), cp = ctps(g('pessoais.ctps_numero'));
    var tel = dig(g('pessoais.telefone')); if (tel.length >= 12 && tel.indexOf('55') === 0) tel = tel.slice(2);
    var orgao = g('pessoais.rg_orgao');
    if (/^outro$/i.test(orgao)) orgao = g('pessoais.rg_orgao_outro'); else if (/^cnh/i.test(orgao)) orgao = 'DETRAN';
    var pai = g('pessoais.nome_pai'); if (/^n[ãa]o\s+consta/i.test(pai)) pai = '';
    var tipoConta = norm(g('bancario.tipo_conta'));
    var d1 = +x.dias1 || 0, d2 = +x.dias2 || 0, semConta = !ct.conta || x.banco === SEM_CONTA;

    pos(1, EMPRESA);
    pos(2, falta(dig(x.matricula), 'Matrícula'));                  // código do empregado = matrícula (Cadis, 12/2026)
    pos(3, falta(g('pessoais.nome') || a.nome, 'Nome'), 70, 'Nome');
    pos(4, falta(dig(g('pessoais.cpf') || a.cpf), 'CPF'));
    pos(5, x.filial); pos(6, x.filial);
    pos(7, x.cargo);
    pos(8, dc[0]); pos(9, dc[1]);
    pos(10, decimal(x.salario));
    pos(11, adm);
    pos(12, falta(pis, 'PIS'));                                   // matric_inss = PIS (Cadis, 11/2026)
    pos(13, x.vinculo);
    pos(14, estagio ? 'N' : 'S');
    pos(15, estagio ? '' : adm);
    pos(16, 1);                                                   // sem exposição a agente nocivo (como no exemplo)
    pos(17, falta(end.rua, 'Endereço'), 40, 'Endereço');
    pos(18, falta(end.num, 'Número do endereço'));
    pos(19, end.compl, 30, 'Complemento');
    pos(20, falta(g('endereco.bairro'), 'Bairro'), 40, 'Bairro');
    pos(21, falta(cid.cidade, 'Cidade'), 25, 'Cidade'); pos(22, falta(cid.uf, 'UF do endereço'));
    pos(23, falta(dig(g('endereco.cep')), 'CEP'));
    pos(24, falta(dataBr(g('pessoais.nascimento')), 'Data de nascimento'));
    // sem conta: 381, conta 0 e dinheiro, como no modelo. Banco vazio vira Bradesco na importação
    pos(25, semConta ? SEM_CONTA : falta(x.banco, 'Código do banco'));
    pos(26, semConta ? 0 : ct.conta, 15, 'Conta'); pos(27, semConta ? '' : ct.digito);
    pos(28, dig(g('pessoais.titulo_numero')).slice(0, 12));
    pos(29, 1); pos(30, 'X'); pos(31, CONVENCAO);            // i_sindicatos = convenção coletiva; o sindicato vai na 113
    pos(32, x.jornada);
    pos(33, 'N'); pos(34, 'N'); pos(35, 1); pos(36, 'S');
    pos(37, x.nacionalidade === '11' ? 'S' : 'N');
    pos(38, 'N'); pos(39, 'N'); pos(40, 0); pos(41, 0); pos(42, 0); pos(43, 'N'); pos(44, 1); pos(45, 2); pos(46, 1); pos(47, 1);
    pos(48, vencFerias(adm));
    pos(49, decimal(x.hDia));
    pos(50, 0); pos(51, 0); pos(52, 0); pos(53, 0); pos(54, 0);
    pos(55, 1);                                                   // mensalista
    pos(56, x.indicativo);
    pos(57, falta(grau(g('pessoais.escolaridade')), 'Escolaridade'));
    pos(58, 0); pos(59, 0);
    pos(60, sim(g('pessoais.deficiencia')) ? 1 : 0);
    pos(61, 0); pos(62, 0); pos(63, 0); pos(64, 0);
    pos(65, 1);
    pos(66, decimal(x.hSemana)); pos(67, semConta ? 'D' : 'C'); pos(68, decimal(x.hMes));
    pos(69, 1);
    pos(70, falta((g('pessoais.sexo').charAt(0).toUpperCase().match(/[MF]/) || [''])[0], 'Sexo'));
    pos(71, 0); pos(72, 0);
    pos(73, x.nacionalidade);
    pos(74, falta(cor(g('pessoais.raca_cor')), 'Raça/cor'));
    pos(75, falta(civil(g('pessoais.estado_civil')), 'Estado civil'));
    pos(76, x.seguro);
    pos(77, 1);                                                   // repete a posição 69 e não vai no arquivo (ver linhaTxt)
    pos(78, 0);
    pos(79, x.jornada);
    pos(80, '');                                                  // local de trabalho: em branco (Cadis)
    pos(81, dig(g('pessoais.titulo_zona'))); pos(82, dig(g('pessoais.titulo_secao')));
    pos(83, pai, 70, 'Nome do pai');
    pos(84, falta(g('pessoais.nome_mae'), 'Nome da mãe'), 70, 'Nome da mãe');
    pos(85, falta(cp.num, 'CTPS')); pos(86, falta(cp.serie, 'Série da CTPS'));
    pos(87, falta(tel, 'Telefone'), 15, 'Telefone');
    pos(88, pis);
    pos(89, dataBr(g('pessoais.ctps_emissao'))); pos(90, ufOk(g('pessoais.ctps_uf')));
    pos(91, tipoEndereco(end.rua));
    pos(92, falta(municipio(cod, cid.cidade, cid.uf), 'Código do município do endereço'));
    pos(93, brasileiro ? falta(municipio(cod, nasc.cidade, nasc.uf), 'Código do município de nascimento') : '');
    pos(94, BRASIL);
    pos(95, BRASIL);                                              // 30 também para estrangeiro (RH, 12/2026)
    pos(96, falta(g('pessoais.rg_numero'), 'RG'), 15, 'RG');
    pos(97, orgao, 10, 'Órgão do RG'); pos(98, ufOk(g('pessoais.rg_uf')));
    pos(99, falta(dataBr(g('pessoais.rg_expedicao')), 'Data de expedição do RG'));
    pos(100, ''); pos(101, '');
    pos(102, dig(x.matricula));
    pos(103, d1 ? 1 : 0); pos(104, d1 || ''); pos(105, d1 && d2 ? d2 : '');
    pos(106, ''); pos(107, dig(x.matricula));                       // matrícula do eSocial = código do empregado
    // 6 campos que o arquivo do Lugarh traz no fim e a planilha não lista. Significado deduzido dos valores e do
    // leiaute antigo do Domínio: data_base, ini_praz_det, fim_praz_det, pro_praz_det, PAIS_NACIONALIDADE, I_SINDICATOS_CADASTRO
    pos(108, adm);
    pos(109, d1 ? adm : ''); pos(110, d1 ? somaDias(adm, d1 - 1) : ''); pos(111, d1 && d2 ? somaDias(adm, d1 + d2 - 1) : '');   // início, fim do 1º período e fim da prorrogação (Cadis, 12/2026)
    pos(112, brasileiro ? BRASIL : falta('', 'País da nacionalidade (estrangeiro)'));
    pos(113, SINDICATO);

    if (semConta) avisos.push('Vai sem conta bancária (pagamento em dinheiro)');
    else if (!ct.ok) avisos.push('Confira a conta bancária da ficha: ' + (ct.digito ? 'o dígito não confere com a agência e a conta' : 'está sem o dígito'));
    if (!semConta && tipoConta && !/CORR|SALARIO/.test(tipoConta)) avisos.push('Tipo de conta "' + g('bancario.tipo_conta') + '" não tem campo no leiaute');
    return { linha: linhaTxt(F), campos: F, avisos: avisos };
  }

  var api = { TOTAL: TOTAL, FILIAIS: FILIAIS, VINCULOS: VINCULOS, NACIONALIDADES: NACIONALIDADES, INDICATIVOS: INDICATIVOS,
    sugerir: sugerir, gerar: gerar, eml: eml, decimal: decimal, partesEndereco: partesEndereco, cidadeUf: cidadeUf, jornadaDe: jornadaDe, proposta: proposta, ctps: ctps };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.DominioTxt = api;
})(typeof window !== 'undefined' ? window : this);
