// node git-claude/testes/dominio-txt.js — TXT da folha (Domínio). Dados fictícios.
const assert = require('assert'), path = require('path');
const dir = path.join(__dirname, '../../compliance/kpis/rh/');
const D = require(dir + 'dominio-txt.js'), cod = require(dir + 'dominio-codigos.json');
const ficha = (adm, r) => ({ admissao: Object.assign({ nome: 'Teste Silva', cpf: '123.456.789-09', cargo: 'Garçom JR', unidade: 'Pinheiros', departamento: 'Salão' }, adm),
  respostas: Object.entries(r).map(([k, valor]) => ({ grupo: k.split('.')[0], campo: k.split('.')[1], valor, ordem: null })) });
const base = { 'trabalho.proposta': '*Garçom JR*\nEscala: 6x1\nHorário: 09:00 às 17:20 (intervalo de 1 hora)\nRemuneração: Salário fixo de R$ 2.070,32 + prêmio\nContrato: CLT',
  'endereco.endereco': 'Rua Exemplo, n⁰ 10a, casa 2', 'endereco.bairro': 'Centro', 'endereco.cep': '01000-000', 'endereco.cidade_estado': 'São PauloSP',
  'pessoais.nascimento': '01/02/1990', 'pessoais.local_nascimento': 'Palmeira dos Índios/AL', 'pessoais.nacionalidade': 'Brasileira', 'pessoais.sexo': 'Feminino\n',
  'pessoais.escolaridade': 'Ensino Médio incompleto', 'pessoais.raca_cor': 'nao_informar', 'pessoais.estado_civil': 'União estável', 'pessoais.nome_pai': 'Não consta', 'pessoais.nome_mae': 'Mãe Teste',
  'pessoais.ctps_numero': '123.456.789-09', 'pessoais.rg_numero': '12.345.678-9', 'pessoais.rg_orgao': 'Outro', 'pessoais.rg_orgao_outro': 'IIRGD', 'pessoais.rg_expedicao': '01/01/2010', 'pessoais.pis_numero': '123.45678.90-1',
  'pessoais.telefone': '(11) 99999-0000', 'pessoais.deficiencia': 'Não', 'bancario.agencia': '8523', 'bancario.conta': '12345-6', 'bancario.tipo_conta': 'Corrente' };

let fi = ficha({}, base), s = D.sugerir(fi, cod, { matricula: '24999', admissao: '2026-12-22' });
assert.deepStrictEqual([s.form.cargo, s.form.filial, s.form.depto, s.form.jornada, s.form.salario, s.form.admissao, s.form.banco, s.form.hSemana], ['33', '7', '200|203', '549', '2.070,32', '2026-12-22', '3', '44,00']);
let r = D.gerar(fi, cod, s.form), c = r.campos;
// arquivo: ";", sem a posição 77, datas DD/MM/AA, horas sem ponto, maiúsculas sem acento
const l = r.linha.split(';'), noArq = n => l[n > 77 ? n - 2 : n - 1];
assert.strictEqual(l.length, 112);
for (const [n, v] of [[1, '8652'], [3, 'TESTE SILVA'], [10, '2070.32'], [11, '22/12/26'], [21, 'SAO PAULO'], [24, '01/02/90'], [39, 'N'], [49, '733'], [53, '0'], [61, '0'], [66, '4400'], [68, '22000'], [76, c[76]], [78, '0'], [79, '549'], [84, 'MAE TESTE'], [2, '24999'], [31, '6'], [48, '21/12/27'], [67, 'C'], [99, '01/01/10'], [105, '46'], [107, '24999'], [108, '22/12/26'], [109, '22/12/2026'], [110, '04/01/2027'], [111, '19/02/2027'], [112, '30'], [113, '4266']]) assert.strictEqual(noArq(n), v, 'arquivo, posição ' + n);
assert(/^[\x20-\x7e]*$/.test(r.linha));
assert.strictEqual(D.gerar(ficha({}, Object.assign({}, base, { 'endereco.bairro': 'Centro; nº 2' })), cod, s.form).linha.split(';').length, 112);
const esperado = { 1: '8652', 4: '12345678909', 5: '7', 6: '7', 7: '33', 8: '200', 9: '203', 10: '2070.32', 11: '22/12/2026', 12: '12345678901', 15: '22/12/2026', 17: 'Rua Exemplo', 18: '10', 19: 'a casa 2',
  21: 'São Paulo', 22: 'SP', 23: '01000000', 26: '12345', 27: '6', 31: '6', 48: '21/12/2027', 32: '549', 49: '7.33', 57: '6', 70: 'F', 73: '10', 74: '9', 75: 'U', 79: '549', 80: '', 83: '', 85: '1234567', 86: '8909', 87: '11999990000',
  91: '33', 92: '5345', 93: '89', 94: '30', 95: '30', 97: 'IIRGD', 99: '01/01/2010', 102: '24999', 103: '1', 104: '14', 105: '46' };
for (const k in esperado) assert.strictEqual(c[k], esperado[k], 'posição ' + k);
assert.deepStrictEqual(r.avisos, []);

// estágio, estrangeiro, cargo da lista do RH e unidade no CNPJ da Poke
fi = ficha({ cargo: 'Sushiman PL', unidade: 'Tatá House Pinheiros' }, { 'trabalho.proposta': 'Contrato: Estágio', 'pessoais.nacionalidade': 'Estrangeira', 'pessoais.local_nascimento': 'Benin' });
s = D.sugerir(fi, cod);
assert.deepStrictEqual([s.form.cargo, s.form.filial, s.form.vinculo, s.form.dias1, s.form.nacionalidade], ['26', '8', '50', '0', '']);
assert.strictEqual(s.dicas.cargo, undefined);
c = D.gerar(fi, cod, Object.assign(s.form, { nacionalidade: '32' })).campos;
assert.deepStrictEqual([c[14], c[15], c[93], c[95], c[103], c[104]], ['N', '', '', '30', '0', '']);
assert.deepStrictEqual([c[109], c[110], c[111], c[112]], ['', '', '', '']);
// 30 + 60 dias a partir de 23/12/2026: a última data é o fim da prorrogação (o arquivo do Lugarh trazia o começo)
c = D.gerar(ficha({}, base), cod, Object.assign({}, D.sugerir(ficha({}, base), cod).form, { admissao: '2026-12-23', dias1: '30', dias2: '60', matricula: '227' }));
assert.strictEqual(c.linha.split(';').slice(-10).join(';'), '1;30;60;;227;23/12/26;23/12/2026;21/01/2027;22/03/2027;30;4266'.split(';').slice(-10).join(';'));

// conta bancária: sem conta = modelo da Cadis (381, 0, dinheiro); com conta, separa e confere o dígito
const banco = (r, x) => { const F = ficha({}, Object.assign({}, base, r)), s = D.sugerir(F, cod, { ultima: '24829' }), g = D.gerar(F, cod, Object.assign(s.form, { matricula: '24830', admissao: '2026-12-19' }, x)); return [g.campos[25], g.campos[26], g.campos[27], g.campos[67], g.avisos.length, s.dicas.matricula.includes('24829'), g.campos[48]].join('|'); };
const f = '|true|18/12/2027';
assert.strictEqual(banco({ 'bancario.agencia': '', 'bancario.conta': '', 'bancario.tipo_conta': '' }), '381|0||D|1' + f);
for (const c of ['12345-6', '123456', '8523-123456', '8523123456']) assert.strictEqual(banco({ 'bancario.conta': c }), '3|12345|6|C|0' + f, c);
assert.strictEqual(banco({ 'bancario.conta': '12345-7' }), '3|12345|7|C|1' + f);
assert.strictEqual(banco({ 'bancario.conta': '12345' }), '3|12345||C|1' + f);
assert.strictEqual(banco({}, { banco: '381' }), '381|0||D|1' + f);
assert.strictEqual(D.sugerir(ficha({}, Object.assign({}, base, { 'bancario.agencia': '0000' })), cod).form.banco, '');

const cargo = n => D.sugerir(ficha({ cargo: n }, base), cod).form.cargo;
for (const [n, k] of [['Cozinheiro - Refeitório PL', '238'], ['Cozinheiro JR', '132'], ['Auxiliar de Serviços Gerais PL', '216'], ['Estagiário de Nutrição', '289'], ['Analista de A&B', '']]) assert.strictEqual(cargo(n), k, n);

const e = x => { const p = D.partesEndereco(x); return [p.rua, p.num, p.compl].join('|'); };
assert.strictEqual(e('Rua 25 de Março 100'), 'Rua 25 de Março|100|');
assert.strictEqual(e('Est Mirandas dos 100, BL 20 Ap 30.'), 'Est Mirandas dos|100|BL 20 Ap 30');
assert.strictEqual(e('Rua sao jose do goiabal n10'), 'Rua sao jose do goiabal|10|');
assert.strictEqual(e('N 10 marioto ferreira casa'), 'N 10 marioto ferreira casa||');
assert.strictEqual(e('Bueno de Andrade'), 'Bueno de Andrade||');
for (const [i, o] of [['2.070,32', '2070.32'], ['2070.32', '2070.32'], ['2.070', '2070.00'], ['7,33', '7.33'], ['abc', ''], ['', '']]) assert.strictEqual(D.decimal(i), o, i);
// e-mail .eml: rascunho com o TXT anexado, byte a byte
const bin = Uint8Array.from({ length: 20001 }, (_, i) => i * 7 % 256);
const m = D.eml({ para: 'dp@exemplo.com', cc: 'rh@exemplo.com', assunto: 'Admissão — Conceição Teste 🍣 com um assunto bem comprido', html: '<p>Olá, ção</p>', anexos: [{ nome: 'Conceição - Folha.txt', dados: 'a\tção\r\n' }, { nome: 'foto.jpg', dados: bin }] });
assert(/^To: dp@exemplo\.com\r\nCc: rh@exemplo\.com\r\nSubject/.test(m) && /\r\nX-Unsent: 1\r\n/.test(m) && m.split('\r\n').every(l => l.length <= 100));
assert(m.includes('filename="Conceicao - Folha.txt"') && m.includes(Buffer.from('a\tção\r\n').toString('base64')));
assert(m.replace(/\r\n/g, '').includes(Buffer.from(bin).toString('base64')));
assert(!/attachment|Cc:/.test(D.eml({ para: 'x@y.z', assunto: 'a', html: 'b' })));
console.log('dominio-txt ok');
