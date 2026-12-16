/* escala-motor.js — motor de elaboração de escala (Controle de Escala › Elaboração).
 *
 * Puro: não lê banco nem tela. Recebe o contexto (regra do departamento + pessoas +
 * período) e devolve a grade do período e a conferência. Nada de dado de pessoa aqui:
 * tudo chega pelo contexto que a página busca no banco (escala_elab_contexto).
 *
 *   EscalaMotor.gerar(ctx, {semente, iteracoes})  → grade
 *   EscalaMotor.avaliar(ctx, grade)               → conferência (horas, quadro, extras, alertas)
 *
 * Grade:  { cel: { <matricula>: { 'YYYY-MM-DD': {s, t} } } }
 *   s = T (trabalha, t = chave do turno) · F folga · FA folga de aniversário ·
 *       CF compensação de feriado · FX loja fechada · FE férias · NA não admitido · DL desligado
 * As vagas de extra não ficam na grade: saem da conferência (quantos faltam por dia).
 */
(function (root) {
  'use strict';

  var DIA_MS = 86400000;
  var OFF = { F: 1, FA: 1, CF: 1, FX: 1, BH: 1 };          // dia de descanso (quebra sequência de trabalho)
  var FORA = { FE: 1, NA: 1, DL: 1 };               // fora da escala (não conta como folga)

  function pad(n) { return (n < 10 ? '0' : '') + n; }
  function iso(d) { return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()); }
  function dt(s) { var p = String(s).slice(0, 10).split('-'); return new Date(+p[0], +p[1] - 1, +p[2]); }
  function mins(t) { var p = String(t).split(':'); return (+p[0]) * 60 + (+(p[1] || 0)); }
  function fmtH(h) {
    var m = Math.round(h * 60), neg = m < 0; m = Math.abs(m);
    return (neg ? '-' : '') + Math.floor(m / 60) + ':' + pad(m % 60);
  }
  function rng(seed) {                               // mulberry32: mesma semente → mesma escala
    var a = seed >>> 0;
    return function () {
      a = (a + 0x6D2B79F5) | 0;
      var t = Math.imul(a ^ (a >>> 15), 1 | a);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }

  /* ── Preparação: transforma o contexto em tabelas rápidas ─────────────────── */
  function preparar(ctx) {
    var R = ctx.regra || {};
    var ini = dt(ctx.inicio), fim = dt(ctx.fim);
    var D = Math.round((fim - ini) / DIA_MS) + 1;
    var dias = [], dow = [];
    for (var i = 0; i < D; i++) { var d = new Date(ini.getFullYear(), ini.getMonth(), ini.getDate() + i); dias.push(iso(d)); dow.push(d.getDay()); }
    var idx = {}; dias.forEach(function (s, k) { idx[s] = k; });

    // semanas de segunda a domingo (a 1ª pode ser parcial se o período não começar na segunda)
    var semDe = [], semanas = [];
    for (i = 0; i < D; i++) {
      if (i === 0 || dow[i] === 1) semanas.push({ ini: i, fim: i });   // a semana da escala vai de segunda a domingo
      semanas[semanas.length - 1].fim = i; semDe.push(semanas.length - 1);
    }
    var domingos = []; for (i = 0; i < D; i++) if (dow[i] === 0) domingos.push(i);

    var fechado = []; for (i = 0; i < D; i++) fechado.push(false);
    (ctx.fechados || []).forEach(function (s) { if (idx[s] != null) fechado[idx[s]] = true; });
    var semExtra = []; for (i = 0; i < D; i++) semExtra.push(false);
    (ctx.sem_extras || []).forEach(function (f) {
      for (var k = 0; k < D; k++) if (dias[k] >= f.de && dias[k] <= f.ate) semExtra[k] = true;
    });
    // extras da regra: se a regra não usa extras, todo dia é "sem extras"
    var EX = R.extras || {};
    if (EX.usa === false) for (i = 0; i < D; i++) semExtra[i] = true;
    var fortes = {}; (R.dias_fortes || []).forEach(function (w) { fortes[w] = 1; });
    // dia forte por data: o padrão vem do dia da semana; ctx.dias_tipo['AAAA-MM-DD'] = 'F' (forte) ou 'N' (normal) troca só aquele dia
    var feriado = []; for (i = 0; i < D; i++) feriado.push(false);
    (ctx.feriados || []).forEach(function (s) { if (idx[s] != null) feriado[idx[s]] = true; });
    var forteD = [], dt9 = ctx.dias_tipo || {};
    for (i = 0; i < D; i++) forteD.push(dt9[dias[i]] === 'F' ? true : dt9[dias[i]] === 'N' ? false : !!fortes[dow[i]]);

    // turnos: horas e cobertura de cada ponto do quadro
    var quadro = (R.quadro || []).map(function (q) { return { id: q.id, rotulo: q.rotulo, hora: q.hora, m: mins(q.hora), modo: q.modo || 'presente', min: +q.min || 0, max: +q.max || 0 }; });
    var turnos = {}, tk = Object.keys(R.turnos || {});
    function mkTurno(k, t) {
      var h = 0, cob = [];
      var pares = (t.marc || []).map(function (p) { var a = mins(p[0]), b = mins(p[1]); if (b <= a) b += 1440; h += (b - a) / 60; return [a, b]; });
      quadro.forEach(function (q) {
        var c = false;
        pares.forEach(function (p) {
          if (q.modo === 'sai_apos') { if (p[1] > q.m) c = true; }
          else if (p[0] <= q.m && p[1] > q.m) c = true;
        });
        cob.push(c);
      });
      // início e fim do dia de trabalho e os intervalos entre os períodos (em minutos)
      var seq = [], base = 0, ant = -1;
      (t.marc || []).forEach(function (p) { var a = mins(p[0]) + base; if (ant >= 0 && a < ant) { a += 1440; base += 1440; } var b = mins(p[1]) + base; if (b <= a) { b += 1440; base += 1440; } seq.push([a, b]); ant = b; });
      var gaps = []; for (var gi = 1; gi < seq.length; gi++) gaps.push(seq[gi][0] - seq[gi - 1][1]);
      return { chave: k, nome: t.nome || k, marc: t.marc || [], horas: h, cob: cob, dobra: !!t.dobra,
               ini: seq.length ? seq[0][0] : null, fim: seq.length ? seq[seq.length - 1][1] : null, gaps: gaps };
    }
    tk.forEach(function (k) { turnos[k] = mkTurno(k, R.turnos[k]); });
    // horário livre de uma célula ({ s:'T', m:[[entrada,saída],…] }): vira um horário só daquela marcação
    function livre(marc) { var k = 'm:' + JSON.stringify(marc); if (!turnos[k]) turnos[k] = mkTurno(k, { nome: 'Horário livre', marc: marc }); return turnos[k]; }
    var equipes = R.equipes || {};
    var eqK = Object.keys(equipes);

    // pessoas: só quem tem equipe cadastrada na regra entra no motor
    var pessoas = [];
    (ctx.pessoas || []).forEach(function (p) {
      if (!p.equipe || !equipes[p.equipe]) return;
      var st = [];
      for (var k = 0; k < D; k++) {
        var s = null, dia = dias[k];
        if (p.admissao && dia < p.admissao) s = 'NA';
        else if (p.demissao && dia > p.demissao) s = 'DL';
        else (p.ferias || []).forEach(function (f) { if (dia >= f[0] && dia <= f[1]) s = 'FE'; });
        st.push(s);
      }
      // jornada da pessoa (R.jornadas): horas por semana, com ou sem controle de horas, cíclica ou em dias fixos,
      // horário próprio (p.turno) e dia de curso (p.curso = dia da semana)
      // formato dos dias: o da jornada da pessoa; se ela não tem (ou é "cíclica"), vale o formato da regra (R.jornada.dias)
      var pj = (p.jornada && (R.jornadas || {})[p.jornada]) || null, fmt = (pj && pj.dias && pj.dias !== 'ciclica') ? pj.dias : ((R.jornada || {}).dias || 'ciclica');
      var cic = !(fmt === 'seg_sex' || fmt === 'seg_sab' || fmt === 'fixos'), dw = {};
      // dias de folga fixos da pessoa (p.folgas_dow): ela trabalha nos outros dias
      var fd = p.folgas_dow || [], sabT = (p.sab_turno && turnos[p.sab_turno]) ? p.sab_turno : '';
      if (fd.length) { cic = false; [0, 1, 2, 3, 4, 5, 6].forEach(function (w9) { if (fd.indexOf(w9) < 0) dw[w9] = 1; }); }
      else if (!cic) (fmt === 'seg_sex' ? [1, 2, 3, 4, 5] : fmt === 'seg_sab' ? [1, 2, 3, 4, 5, 6] : ((pj && pj.dow) || [1, 2, 3, 4, 5])).forEach(function (w9) { dw[+w9] = 1; });
      if (!cic && sabT && fd.indexOf(6) < 0) dw[6] = 1;   // sábado meio período: trabalha no sábado
      pessoas.push({
        sabT: sabT, jor: pj ? p.jornada : '', jorNome: pj ? (pj.nome || '') : '', cic: cic, dowT: dw, semFer: fmt === 'seg_sex' || fmt === 'seg_sab',
        ctrl: !(pj && pj.controle === false), jSem: (pj && +p.jsem > 0) ? +p.jsem : (pj && pj.semanal != null && pj.semanal !== '' && +pj.semanal > 0) ? +pj.semanal : (+(R.jornada || {}).semanal || 42),
        tn: (p.turno && turnos[p.turno]) ? p.turno : equipes[p.equipe].normal, proprio: !!(p.turno && turnos[p.turno]),
        curso: (pj && p.curso != null && p.curso !== '') ? +p.curso : -1,
        mat: String(p.matricula), nome: p.nome || '', equipe: p.equipe, sub: p.subequipe || '',
        fora: st, aniv: (p.aniv_folga && idx[p.aniv_folga] != null) ? idx[p.aniv_folga] : -1,
        comp: +p.comp_feriado || 0,
        compFixo: (p.comp_datas || []).map(function (x) { return idx[x]; }).filter(function (x) { return x != null; })
      });
    });
    pessoas.sort(function (a, b) {
      return (eqK.indexOf(a.equipe) - eqK.indexOf(b.equipe)) || a.sub.localeCompare(b.sub) || a.nome.localeCompare(b.nome);
    });
    var pIdx = {}; pessoas.forEach(function (p, k) { pIdx[p.mat] = k; p.folgaFixa = {}; p.trabFixo = {}; p.bchFixo = {}; });
    // datas fixas por pessoa (vêm das particularidades lidas pela IA): folga_data = folga certa no dia; trabalha_data = não pode folgar
    (R.particularidades || []).forEach(function (x) {
      var pe = pessoas[pIdx[x.matricula]]; if (!pe) return;
      if (x.tipo === 'folga_data') (x.datas || []).forEach(function (dd) { if (idx[dd] != null) pe.folgaFixa[idx[dd]] = 1; });
      // desligamento combinado: a pessoa trabalha só até a data; depois fica fora da escala
      if (x.tipo === 'desligado_apos' && idx[x.data] != null) for (var kd = idx[x.data] + 1; kd < D; kd++) if (!pe.fora[kd]) pe.fora[kd] = 'DL';
      if (x.tipo === 'bch_data') (x.datas || []).forEach(function (dd) { if (idx[dd] != null) pe.bchFixo[idx[dd]] = 1; });   // dia de banco de horas (BCH)
      if (x.tipo === 'trabalha_data') (x.datas || []).forEach(function (dd) { if (idx[dd] != null) pe.trabFixo[idx[dd]] = 1; });
    });
    // carga menor que a da regra, sem horário próprio: cada dia de trabalho conta as horas da semana divididas pelos dias trabalhados
    var jReg = +(R.jornada || {}).semanal || 42, fReg = (R.folgas || {}).por_semana == null ? 2 : +R.folgas.por_semana;
    pessoas.forEach(function (pe) { var nd = pe.cic ? 7 - fReg : Object.keys(pe.dowT).length; pe.hDia = (!pe.proprio && !pe.sabT && pe.ctrl && pe.jSem < jReg - 1e-9 && nd > 0) ? pe.jSem / nd : null; });
    // sem controle de horas (liderança): não tem compensação de feriado nem banco de horas
    pessoas.forEach(function (pe) { if (!pe.ctrl) { pe.comp = 0; pe.compFixo = []; pe.bchFixo = {}; } });

    var J = R.jornada || {}, F = R.folgas || {};
    return {
      R: R, D: D, dias: dias, dow: dow, idx: idx, semanas: semanas, semDe: semDe, domingos: domingos,
      livre: livre, fechado: fechado, feriado: feriado, semExtra: semExtra, fortes: fortes, forteD: forteD, quadro: quadro, turnos: turnos,
      equipes: equipes, eqK: eqK, pessoas: pessoas, pIdx: pIdx,
      intraMin: J.intra_min == null ? null : +J.intra_min * 60, intraMax: J.intra_max == null ? null : +J.intra_max * 60,
      interMin: J.inter_min == null ? null : +J.inter_min * 60,
      jSem: +J.semanal || 42, jMes: +J.mensal || 210, tol: J.tolerancia == null ? 1 : +J.tolerancia,
      maxTrab: +J.max_dias_seguidos || 5, hFer: J.feriado_horas == null ? 8.4 : +J.feriado_horas,
      fSem: F.por_semana == null ? 2 : +F.por_semana, domCada: +F.domingo_cada || 4,
      maxOff: +F.max_seguidas || 2, fxFolga: !!F.fechado_conta_folga,
      hFx: J.fechado_horas == null ? (J.feriado_horas == null ? 8.4 : +J.feriado_horas) : +J.fechado_horas, casada: F.casada_janela == null ? 15 : (+F.casada_janela || 0), maxSub: +F.max_sub || 2,
      dobrasSem: R.dobras_semana == null ? 1 : +R.dobras_semana, umDeFolga: !!F.um_de_folga_por_dia,
      exMax: (EX.max_dia == null || EX.max_dia === '') ? null : +EX.max_dia, exTurnos: (EX.turnos && EX.turnos.length) ? EX.turnos : null, exNotas: EX.notas || [],
      part: R.particularidades || []
    };
  }
  // descanso (min) entre o fim do turno de um dia e o início do turno do dia seguinte
function descanso(P, ta, tb) {
  var a = P.turnos[ta], b = P.turnos[tb];
  if (!a || !b || a.fim == null || b.ini == null) return null;
  return 1440 - a.fim + b.ini;
}
function req(P, q, d) { return P.forteD[d] ? q.max : q.min; }

  /* ── Geração: distribui as folgas (recozimento simulado) ──────────────────── */
  function gerar(ctx, opt) {
    opt = opt || {};
    var P = preparar(ctx), N = P.pessoas.length, D = P.D, S = P.semanas.length, Q = P.quadro.length;
    var rnd = rng(opt.semente == null ? 20261129 : opt.semente);
    var IT = opt.iteracoes || 9000;
    if (!N || !D) return { cel: {}, semente: opt.semente || 0 };

    // domingo de folga: resto do ciclo por pessoa, equilibrado por equipe (e espalhado na subequipe)
    var dom = new Int8Array(N), cont = {};
    // cada equipe começa o rodízio num domingo diferente, para equipes pequenas não folgarem todas no mesmo domingo
    var eqOrd = {}, nEq = 0;
    P.pessoas.forEach(function (p, i) { if (!p.cic) { dom[i] = -1; return; }
      if (eqOrd[p.equipe] == null) eqOrd[p.equipe] = nEq++;
      cont[p.equipe] = cont[p.equipe] || 0; dom[i] = (eqOrd[p.equipe] + cont[p.equipe]++) % P.domCada; });

    // disponibilidade e cota de folgas por pessoa × semana
    var disp = [], cota = [];
    for (var i = 0; i < N; i++) {
      disp.push([]); cota.push([]);
      for (var w = 0; w < S; w++) {
        var n = 0, tam = P.semanas[w].fim - P.semanas[w].ini + 1;
        for (var d = P.semanas[w].ini; d <= P.semanas[w].fim; d++) if (!P.pessoas[i].fora[d]) n++;
        disp[i].push(n);
        if (!P.pessoas[i].cic) { cota[i].push(0); continue; }   // dias fixos: as folgas são os dias em que a pessoa não trabalha
        cota[i].push(tam < 7 ? Math.round(P.fSem * n / 7) : (n >= 6 ? P.fSem : n >= 3 ? Math.max(0, P.fSem - 1) : 0));
      }
    }

    // estado: livres[i][w] = dias de folga escolhidos; cf[i] = dia da compensação de feriado
    var livres = [], cf = new Int16Array(N);
    function fixos(i, w) {                             // folgas que não se escolhem: fechado, aniversário, domingo do ciclo
      var p = P.pessoas[i], out = [], sw = P.semanas[w];
      if (!p.cic) return out;
      if (P.fxFolga) for (var d = sw.ini; d <= sw.fim; d++) if (!p.fora[d] && P.fechado[d]) out.push(d);
      if (p.aniv >= sw.ini && p.aniv <= sw.fim && !p.fora[p.aniv]) out.push(p.aniv);
      for (var df = sw.ini; df <= sw.fim; df++) if (p.folgaFixa[df] && !p.fora[df] && out.indexOf(df) < 0) out.push(df);
      // o domingo é o último dia da semana (segunda a domingo); semana cortada antes do domingo não tem folga de domingo
      var sd = P.dow[sw.fim] === 0 ? sw.fim : -1;
      if (sd >= 0 && !p.fora[sd] && !p.trabFixo[sd] && out.indexOf(sd) < 0) {
        var k = P.domingos.indexOf(sd);
        if (k % P.domCada === dom[i] && out.length < Math.max(1, cota[i][w])) out.push(sd);
      }
      return out;
    }
    function candidatos(i, w, fx) {
      var p = P.pessoas[i], out = [], sw = P.semanas[w];
      // o banco de horas (BCH) NÃO tira o dia da lista: as folgas da semana são escolhidas como se ele não existisse
      // e o BCH entra depois, só nos dias que sobraram como trabalho
      for (var d = sw.ini; d <= sw.fim; d++) if (!p.fora[d] && !p.trabFixo[d] && p.compFixo.indexOf(d) < 0 && P.dow[d] !== 0 && P.dow[d] !== p.curso && fx.indexOf(d) < 0) out.push(d);
      return out;
    }
    function sortear(i, w) {
      var fx = fixos(i, w), n = Math.max(0, cota[i][w] - fx.length), c = candidatos(i, w, fx), out = [];
      while (out.length < n && c.length) out.push(c.splice(Math.floor(rnd() * c.length), 1)[0]);
      return out;
    }
    for (i = 0; i < N; i++) {
      livres.push([]);
      for (w = 0; w < S; w++) livres[i].push(sortear(i, w));
      cf[i] = -1;
      if (P.pessoas[i].comp > 0 && opt.compensar !== false) {
        var c0 = []; for (d = 0; d < D; d++) if (!P.pessoas[i].fora[d] && !P.fechado[d] && !P.pessoas[i].trabFixo[d] && P.dow[d] !== 0) c0.push(d);
        if (c0.length) cf[i] = c0[Math.floor(rnd() * c0.length)];
      }
    }

    // particularidades em índices
    var prefDow = [], prefTrab = [], naoCoinc = [];
    P.part.forEach(function (x) {
      if (x.tipo === 'nao_folga_dia_semana' && P.pIdx[x.matricula] != null) prefTrab.push({ i: P.pIdx[x.matricula], dow: +x.dow, peso: x.prioridade === 'alta' ? 200 : x.prioridade === 'baixa' ? 20 : 60 });
      if (x.tipo === 'folga_dia_semana' && P.pIdx[x.matricula] != null) prefDow.push({ i: P.pIdx[x.matricula], dow: +x.dow, peso: x.prioridade === 'alta' ? 200 : x.prioridade === 'baixa' ? 20 : 60 });
      if (x.tipo === 'nao_coincidir_folga') {
        var ms = (x.matriculas || []).map(function (m) { return P.pIdx[m]; }).filter(function (v) { return v != null; });
        if (ms.length > 1) naoCoinc.push(ms);
      }
    });

    // monta a grade (códigos inteiros) a partir do estado, escolhendo as dobras
    var ST = new Int8Array(N * D), TU = new Array(N * D), cnt = new Int16Array(D * Q), dobraFalta = 0, cfRuim = 0, SD = new Float32Array(N * S);   // SD = saldo de horas ao fim de cada semana
    var C_T = 1, C_F = 2, C_FA = 3, C_CF = 4, C_FX = 5, C_FORA = 6, C_BH = 7, C_CU = 8;
    function montar() {
      var i, d, w, q, k;
      dobraFalta = 0; cfRuim = 0;
      for (k = 0; k < D * Q; k++) cnt[k] = 0;
      for (i = 0; i < N; i++) {
        var p = P.pessoas[i], eq = P.equipes[p.equipe], tn = P.turnos[p.tn];
        // dias fixos: trabalha só nos dias da semana da jornada (segunda a sexta também não trabalha em feriado)
        for (d = 0; d < D; d++) ST[i * D + d] = p.fora[d] ? C_FORA : (p.cic || (p.dowT[P.dow[d]] && !(p.semFer && P.feriado[d]))) ? C_T : C_F;
        // dia de curso: conta como jornada do dia, mas a pessoa não está na casa
        if (p.curso >= 0) for (d = 0; d < D; d++) if (P.dow[d] === p.curso && !p.fora[d] && !(p.semFer && P.feriado[d])) ST[i * D + d] = C_CU;
        if (p.aniv >= 0 && ST[i * D + p.aniv] === C_T) ST[i * D + p.aniv] = C_FA;
        for (w = 0; w < S; w++) {
          var fx = fixos(i, w);
          for (k = 0; k < fx.length; k++) if (ST[i * D + fx[k]] === C_T) ST[i * D + fx[k]] = C_F;
          var lv = livres[i][w];
          for (k = 0; k < lv.length; k++) if (ST[i * D + lv[k]] === C_T) ST[i * D + lv[k]] = C_F;
        }
        // loja fechada entra DEPOIS das folgas: quem já folgava nesse dia fica com a folga (não ganha outra);
        // para os demais o dia vira "Fechado". Compensação e BCH vêm por último, só em dia de trabalho.
        // compensação de feriado com data marcada entra antes do "Fechado": se a data cair num dia de loja fechada,
        // a célula mostra a compensação (é nesse dia que a pessoa está compensando), e não "Fechado"
        for (k = 0; k < p.compFixo.length; k++) if (ST[i * D + p.compFixo[k]] === C_T) ST[i * D + p.compFixo[k]] = C_CF;
        for (d = 0; d < D; d++) if (P.fechado[d] && ST[i * D + d] === C_T) ST[i * D + d] = C_FX;
        for (d = 0; d < D; d++) if (p.bchFixo[d] && ST[i * D + d] === C_T) ST[i * D + d] = C_BH;
        if (cf[i] >= 0) { if (ST[i * D + cf[i]] === C_T) ST[i * D + cf[i]] = C_CF; else cfRuim++; }
        for (d = 0; d < D; d++) {
          if (ST[i * D + d] === C_CU) TU[i * D + d] = p.tn;
          if (ST[i * D + d] !== C_T) continue;
          var t9 = (p.sabT && P.dow[d] === 6) ? P.turnos[p.sabT] : tn;   // sábado meio período
          TU[i * D + d] = t9 ? t9.chave : p.tn;
          if (t9) for (q = 0; q < Q; q++) if (t9.cob[q]) cnt[d * Q + q]++;
        }
      }
      // Dobras e compensação de horas. A compensação é de uma semana para a outra: quem passa da jornada numa semana
      // faz menos na seguinte. Por isso o número de dobras de cada semana (de 0 até "dobras por semana") é o que
      // deixa o saldo de horas mais perto de zero; os dias são os vizinhos de folga que mais ajudam o quadro.
      for (i = 0; i < N; i++) {
        p = P.pessoas[i]; eq = P.equipes[p.equipe];
        // dobra só para quem está na jornada cíclica, com controle de horas e no horário da equipe
        var td = (p.cic && p.ctrl && !p.proprio && p.hDia == null) ? P.turnos[eq.dobra] : null; tn = P.turnos[p.tn];
        var antes = eq.dobra_quando !== 'depois_folga', livre = eq.dobra_quando === 'livre', saldo = 0;   // livre = dobra em qualquer dia de trabalho, sem vínculo com a folga
        if (!p.ctrl) { for (w = 0; w < S; w++) SD[i * S + w] = NaN; continue; }
        for (w = 0; w < S; w++) {
          var sw = P.semanas[w], cheia = (sw.fim - sw.ini) === 6, hb = 0;
          for (d = sw.ini; d <= sw.fim; d++) {
            var s0 = ST[i * D + d];
            if (s0 === C_FORA) cheia = false;
            else if (s0 === C_T || s0 === C_BH || s0 === C_CU) hb += p.hDia != null ? p.hDia : (s0 === C_T && p.sabT && P.dow[d] === 6) ? P.turnos[p.sabT].horas : (tn ? tn.horas : 0);
            else if (s0 === C_CF) hb += P.hFer;
            else if (s0 === C_FX && !P.fxFolga) hb += P.hFx;
          }
          var feitas = 0;
          if (td && tn && P.dobrasSem) {
            var cand = [];
            for (d = sw.ini; d <= sw.fim; d++) {
              if (ST[i * D + d] !== C_T || TU[i * D + d] !== p.tn) continue;
              if (livre) { cand.push(d); continue; }
              var viz = antes ? d + 1 : d - 1;
              if (viz < 0 || viz >= D) continue;
              var sv = ST[i * D + viz];
              if (sv === C_F || sv === C_FA || sv === C_FX || sv === C_CF) cand.push(d);
            }
            var kMax = Math.min(P.dobrasSem, cand.length), alvo = kMax, delta = td.horas - tn.horas;
            if (cheia) {          // quantas dobras fecham melhor a conta (empate: fica com mais dobras)
              var melhorDev = 1e9;
              for (k = kMax; k >= 0; k--) { var dev = Math.abs(saldo + hb + k * delta - p.jSem); if (dev < melhorDev - 1e-9) { melhorDev = dev; alvo = k; } }
            }
            for (var vez = 0; vez < alvo; vez++) {
              var best = -1, bs = -1e9;
              for (k = 0; k < cand.length; k++) {
                d = cand[k]; if (TU[i * D + d] === eq.dobra) continue;
                if (livre && P.interMin != null) {       // dobra livre: não pode quebrar o descanso entre jornadas com o dia anterior nem com o seguinte
                  var sa9 = d > 0 ? ST[i * D + d - 1] : 0, sp9 = d + 1 < D ? ST[i * D + d + 1] : 0, ds9;
                  if (sa9 === C_T || sa9 === C_CU) { ds9 = descanso(P, TU[i * D + d - 1], eq.dobra); if (ds9 != null && ds9 < P.interMin) continue; }
                  if (sp9 === C_T || sp9 === C_CU) { ds9 = descanso(P, eq.dobra, TU[i * D + d + 1] || p.tn); if (ds9 != null && ds9 < P.interMin) continue; }
                }
                var sc = 0;
                for (q = 0; q < Q; q++) {
                  var r = req(P, P.quadro[q], d), c = cnt[d * Q + q];
                  if (td.cob[q] && !tn.cob[q]) sc += c < r ? 3 : 0.2;
                  if (!td.cob[q] && tn.cob[q]) sc -= c - 1 < r ? 3 : 0.2;
                }
                if (sc > bs) { bs = sc; best = d; }
              }
              if (best < 0) break;
              TU[i * D + best] = eq.dobra; feitas++;
              for (q = 0; q < Q; q++) { if (tn.cob[q]) cnt[best * Q + q]--; if (td.cob[q]) cnt[best * Q + q]++; }
            }
            hb += feitas * delta;
          }
          if (cheia) { saldo += hb - p.jSem; SD[i * S + w] = saldo; } else { saldo = 0; SD[i * S + w] = NaN; }
        }
      }
    }

    function custo() {
      montar();
      var c = dobraFalta * 80 + cfRuim * 500, i, d, q, k;
      // compensação de uma semana para a outra: saldo que continua fora da tolerância na semana seguinte
      for (i = 0; i < N; i++) for (var w2 = 1; w2 < S; w2++) {
        var sa = SD[i * S + w2 - 1], sb = SD[i * S + w2];
        if (sa === sa && sb === sb && Math.abs(sa) > P.tol && Math.abs(sb) > P.tol && (sa > 0) === (sb > 0)) c += 40 * Math.min(Math.abs(sa), Math.abs(sb));
      }
      for (i = 0; i < N; i++) {
        var seqT = 0, seqO = 0, base = i * D, ultCasada = -1, temFora = false;
        if (!P.pessoas[i].cic) continue;                 // dias fixos: sequência e folga casada não se aplicam
        for (d = 0; d < D; d++) {
          var s = ST[base + d];
          if (s === C_T || s === C_CU) { seqT++; if (seqT > P.maxTrab) c += 1000; seqO = 0;
            if (P.interMin != null && d > 0 && (ST[base + d - 1] === C_T || ST[base + d - 1] === C_CU)) { var ds = descanso(P, TU[base + d - 1], TU[base + d]); if (ds != null && ds < P.interMin) c += 1000; } }
          else if (s === C_FORA) { seqT = 0; seqO = 0; temFora = true; ultCasada = d; }
          else { seqO++; seqT = 0; if (seqO > P.maxOff) c += 1000; if (seqO >= 2) ultCasada = d; }
          // folga casada: nenhuma janela de N dias sem 2 folgas seguidas
          if (P.casada > 7 && d >= P.casada - 1 && ultCasada < d - P.casada + 2) c += 150;
        }
      }
      // folga casada toda semana: cada semana cheia precisa de 2 folgas seguidas
      if (P.casada > 0 && P.casada <= 7) for (i = 0; i < N; i++) for (var w = 0; w < S; w++) {
        var sw = P.semanas[w]; if (sw.fim - sw.ini !== 6 || !P.pessoas[i].cic) continue;
        var par = false, fora = false;
        for (d = sw.ini; d <= sw.fim; d++) { var a = ST[i * D + d]; if (a === C_FORA) fora = true; if (d > sw.ini && a !== C_T && a !== C_CU && a !== C_FORA) { var b = ST[i * D + d - 1]; if (b !== C_T && b !== C_CU && b !== C_FORA) par = true; } }
        if (!par && !fora) c += 150;
      }
      // subequipe: folgas simultâneas
      for (d = 0; d < D; d++) {
        if (P.fechado[d]) continue;
        var sub = {}, offEq = {};
        for (i = 0; i < N; i++) {
          s = ST[i * D + d];
          if ((s === C_F || s === C_FA || s === C_CF) && P.pessoas[i].cic) {
            var pp = P.pessoas[i];
            if (pp.sub) { k = pp.equipe + '|' + pp.sub; sub[k] = (sub[k] || 0) + 1; if (sub[k] > P.maxSub) c += 300 * (sub[k] - P.maxSub); }
            offEq[pp.equipe] = 1;
          }
        }
        if (P.umDeFolga) for (k = 0; k < P.eqK.length; k++) if (!offEq[P.eqK[k]]) c += 25;
        // quadro por horário: o que falta vira extra (ou furo, se o período não aceita extra)
        for (q = 0; q < Q; q++) {
          var falta = req(P, P.quadro[q], d) - cnt[d * Q + q];
          if (falta > 0) c += falta * (P.semExtra[d] ? 250 : 12);
        }
      }
      for (k = 0; k < naoCoinc.length; k++) for (d = 0; d < D; d++) {
        if (P.fechado[d]) continue;
        var n = 0; naoCoinc[k].forEach(function (ii) { var s2 = ST[ii * D + d]; if (s2 === C_F || s2 === C_FA || s2 === C_CF) n++; });
        if (n > 1) c += 300 * (n - 1);
      }
      for (k = 0; k < prefTrab.length; k++) for (d = 0; d < D; d++) {
        var st2 = ST[prefTrab[k].i * D + d];
        if (P.dow[d] === prefTrab[k].dow && (st2 === C_F || st2 === C_CF)) c += prefTrab[k].peso;
      }
      for (k = 0; k < prefDow.length; k++) for (d = 0; d < D; d++) {
        if (P.dow[d] === prefDow[k].dow && ST[prefDow[k].i * D + d] === C_T) c += prefDow[k].peso;
      }
      return c;
    }

    // recozimento simulado
    var atual = custo(), melhor = atual, snap = null;
    function salvar() { snap = { livres: livres.map(function (a) { return a.map(function (b) { return b.slice(); }); }), cf: Array.prototype.slice.call(cf), dom: Array.prototype.slice.call(dom) }; }
    salvar();
    for (var it = 0; it < IT && melhor > 0; it++) {
      var T = 200 * Math.pow(0.004, it / IT), tipo = rnd(), desfaz = null;
      i = Math.floor(rnd() * N);
      if (tipo < 0.72) {
        w = Math.floor(rnd() * S);
        if (!livres[i][w].length) continue;
        var fx2 = fixos(i, w), cand = candidatos(i, w, fx2).filter(function (x) { return livres[i][w].indexOf(x) < 0; });
        if (!cand.length) continue;
        var pos = Math.floor(rnd() * livres[i][w].length), ant = livres[i][w][pos];
        livres[i][w][pos] = cand[Math.floor(rnd() * cand.length)];
        desfaz = (function (a, b, c2, v) { return function () { livres[a][b][c2] = v; }; })(i, w, pos, ant);
      } else if (tipo < 0.86) {
        var j = Math.floor(rnd() * N);
        if (j === i || P.pessoas[j].equipe !== P.pessoas[i].equipe || dom[i] === dom[j] || !P.pessoas[i].cic || !P.pessoas[j].cic) continue;
        var li = livres[i].map(function (a) { return a.slice(); }), lj = livres[j].map(function (a) { return a.slice(); }), di = dom[i], dj = dom[j];
        dom[i] = dj; dom[j] = di;
        for (w = 0; w < S; w++) { livres[i][w] = sortear(i, w); livres[j][w] = sortear(j, w); }
        desfaz = (function (a, b, la, lb, da, db) { return function () { dom[a] = da; dom[b] = db; livres[a] = la; livres[b] = lb; }; })(i, j, li, lj, di, dj);
      } else {
        if (cf[i] < 0) continue;
        var c1 = []; for (d = 0; d < D; d++) if (!P.pessoas[i].fora[d] && !P.fechado[d] && !P.pessoas[i].trabFixo[d] && P.dow[d] !== 0 && d !== cf[i]) c1.push(d);
        if (!c1.length) continue;
        var cfa = cf[i]; cf[i] = c1[Math.floor(rnd() * c1.length)];
        desfaz = (function (a, v) { return function () { cf[a] = v; }; })(i, cfa);
      }
      var novo = custo();
      if (novo <= atual || rnd() < Math.exp((atual - novo) / T)) {
        atual = novo;
        if (novo < melhor) { melhor = novo; salvar(); }
      } else desfaz();
    }
    livres = snap.livres; for (i = 0; i < N; i++) { cf[i] = snap.cf[i]; dom[i] = snap.dom[i]; }
    montar();

    var cod = { 2: 'F', 3: 'FA', 4: 'CF', 5: 'FX', 7: 'BH', 8: 'CU' }, cel = {};
    for (i = 0; i < N; i++) {
      var linha = {}, pe = P.pessoas[i];
      for (d = 0; d < D; d++) {
        var s3 = ST[i * D + d];
        linha[P.dias[d]] = s3 === C_T ? { s: 'T', t: TU[i * D + d] } : s3 === C_FORA ? { s: pe.fora[d] } : { s: cod[s3] };
      }
      cel[pe.mat] = linha;
    }
    return { cel: cel, semente: opt.semente == null ? 20261129 : opt.semente, custo: melhor };
  }

  /* ── Conferência: lê uma grade (gerada ou editada à mão) e devolve os números ── */
  function avaliar(ctx, grade) {
    var P = preparar(ctx), D = P.D, Q = P.quadro.length, S = P.semanas.length;
    var cel = (grade && grade.cel) || {}, alertas = [], exTroca = (grade && grade.extras) || {};
    function al(nivel, msg, mat, dia) { alertas.push({ nivel: nivel, msg: msg, mat: mat || null, dia: dia || null }); }
    function c(mat, d) { var l = cel[mat]; return (l && l[P.dias[d]]) || null; }

    var outD = [], d, q;
    for (d = 0; d < D; d++) {
      var o = { dia: P.dias[d], dow: P.dow[d], tipo: P.fechado[d] ? 'FECHADO' : (P.forteD[d] ? 'FORTE' : 'NORMAL'), trab: {}, folga: {}, quadro: [], extras: {}, extrasTotal: 0, semExtra: P.semExtra[d] };
      P.eqK.forEach(function (k) { o.trab[k] = 0; o.folga[k] = 0; o.extras[k] = 0; });
      for (q = 0; q < Q; q++) o.quadro.push({ n: 0, req: P.fechado[d] ? 0 : req(P, P.quadro[q], d), falta: 0 });
      outD.push(o);
    }

    var outP = {}, usados = {};
    P.pessoas.forEach(function (p) {
      var r = { semanas: [], total: 0, dias: 0, folgas: 0, domingos: [], seqMax: 0, dobras: [], comp: [] };
      for (var w = 0; w < S; w++) { r.semanas.push(0); r.dobras.push(0); r.comp.push(0); }
      var seqT = 0, seqO = 0, ultCasada = -1, casadaFalhou = false, antT = null, proxT = null;
      for (var d2 = 0; d2 < D; d2++) {
        antT = proxT; proxT = null;
        var x = c(p.mat, d2) || { s: p.fora[d2] || 'T' }, w2 = P.semDe[d2], od = outD[d2];
        if (x.s === 'SP') x = { s: 'T', t: p.tn };   // sem controle de ponto: dia de trabalho no horário habitual (conta no quadro)
        if (x.s === 'T') {
          var t = (x.m && x.m.length) ? P.livre(x.m) : (P.turnos[x.t] || P.turnos[p.tn]);
          var h = p.hDia != null ? p.hDia : (t ? t.horas : 0); proxT = t ? t.chave : null;
          r.semanas[w2] += h; r.total += h; r.dias++; od.trab[p.equipe]++;
          if (t) { for (var q2 = 0; q2 < Q; q2++) if (t.cob[q2]) od.quadro[q2].n++; if (t.dobra) r.dobras[w2]++; }
          seqT++; seqO = 0; if (seqT > r.seqMax) r.seqMax = seqT;
          if (P.interMin != null && antT) { var ds = descanso(P, antT, t ? t.chave : x.t); if (ds != null && ds < P.interMin) al('erro', 'Só ' + fmtH(ds / 60) + ' de descanso desde o dia anterior (mínimo ' + fmtH(P.interMin / 60) + ')', p.mat, P.dias[d2]); }
          if (t) usados[t.chave] = 1;
          if (p.cic && seqT === P.maxTrab + 1) al('erro', 'Mais de ' + P.maxTrab + ' dias seguidos de trabalho', p.mat, P.dias[d2]);
        } else if (x.s === 'CU') {   // dia de curso: soma a jornada do dia, não entra no quadro
          var tc = P.turnos[p.tn], hc = p.hDia != null ? p.hDia : (tc ? tc.horas : 0); proxT = tc ? tc.chave : null;
          r.semanas[w2] += hc; r.total += hc; r.dias++; r.curso = (r.curso || 0) + 1;
          seqT++; seqO = 0; if (seqT > r.seqMax) r.seqMax = seqT;
          if (p.cic && seqT === P.maxTrab + 1) al('erro', 'Mais de ' + P.maxTrab + ' dias seguidos de trabalho', p.mat, P.dias[d2]);
        } else if (FORA[x.s]) { seqT = 0; seqO = 0; ultCasada = d2; }
        else {
          // compensação de feriado não é hora trabalhada: não soma na semana; ela abate a meta da semana (r.comp)
          if (x.s === 'CF') { r.comp[w2] += P.hFer; }
          else if (x.s === 'BH') {   // banco de horas (BCH): o dia sai do banco, então soma as horas do turno normal da pessoa
            var tb = P.turnos[p.tn], hb = p.hDia != null ? p.hDia : (tb ? tb.horas : 0); r.semanas[w2] += hb; r.total += hb; r.bch = (r.bch || 0) + hb;
          }
          else if (x.s === 'FX' && !P.fxFolga) { r.semanas[w2] += P.hFx; r.total += P.hFx; }
          else r.folgas++;
          if (x.s !== 'FX') od.folga[p.equipe]++;
          if (P.dow[d2] === 0 && x.s !== 'FX') r.domingos.push(P.domingos.indexOf(d2) + 1);
          seqO++; seqT = 0; if (seqO >= 2) ultCasada = d2;
          if (p.cic && seqO === P.maxOff + 1) al('erro', 'Mais de ' + P.maxOff + ' folgas seguidas', p.mat, P.dias[d2]);
        }
        if (p.cic && P.casada > 7 && d2 >= P.casada - 1 && ultCasada < d2 - P.casada + 2 && !casadaFalhou) { casadaFalhou = true; al('erro', 'Sem folga casada em ' + P.casada + ' dias', p.mat, P.dias[d2]); }
      }
      // folgas por semana e jornada
      for (w = 0; w < S; w++) {
        var sw = P.semanas[w], nf = 0, nd = 0, cheia = (sw.fim - sw.ini) === 6;
        for (d2 = sw.ini; d2 <= sw.fim; d2++) { var y = c(p.mat, d2); if (y && (y.s === 'F' || y.s === 'FA' || (y.s === 'FX' && P.fxFolga))) nf++; if (y && !FORA[y.s]) nd++; }
        if (p.cic && cheia && nd === 7 && P.casada > 0 && P.casada <= 7) {
          var par = false;
          for (d2 = sw.ini + 1; d2 <= sw.fim; d2++) { var y1 = c(p.mat, d2), y0 = c(p.mat, d2 - 1); if (y1 && y0 && OFF[y1.s] && OFF[y0.s]) par = true; }
          if (!par) al('erro', 'Semana ' + (w + 1) + ' sem folga casada', p.mat, P.dias[sw.ini]);
        }
        if (p.cic && cheia && nd === 7) {
          if (nf > P.fSem) al('aviso', 'Semana ' + (w + 1) + ' com ' + nf + ' folgas', p.mat, P.dias[sw.ini]);
          if (nf < P.fSem) al('erro', 'Semana ' + (w + 1) + ' com só ' + nf + ' folga(s)', p.mat, P.dias[sw.ini]);
          if (P.dobrasSem && r.dobras[w] > P.dobrasSem) al('aviso', 'Semana ' + (w + 1) + ' com ' + r.dobras[w] + ' dobras', p.mat, P.dias[sw.ini]);
        }
      }
      // compensação de uma semana para a outra: saldo acumulado das semanas cheias; a semana fica marcada quando
      // o saldo já estava fora da tolerância na semana anterior e continua fora (não houve compensação)
      r.saldo = []; r.semRuim = [];
      var sal = 0, antFora = false;
      for (w = 0; w < S; w++) {
        var sw9 = P.semanas[w], ch9 = (sw9.fim - sw9.ini) === 6;
        if (ch9) for (d2 = sw9.ini; d2 <= sw9.fim; d2++) { var y9b = c(p.mat, d2); if (!y9b || FORA[y9b.s]) ch9 = false; }
        if (!ch9 || !p.ctrl) { sal = 0; antFora = false; r.saldo.push(null); r.semRuim.push(false); continue; }
        var antes9 = sal; sal += r.semanas[w] + r.comp[w] - p.jSem;
        var fora9 = Math.abs(sal) > P.tol + 1e-9, ruim9 = fora9 && antFora && (sal > 0) === (antes9 > 0);
        r.saldo.push(sal); r.semRuim.push(ruim9);
        if (ruim9) al('aviso', 'Horas da semana ' + w + ' não foram compensadas na semana ' + (w + 1) + ' (saldo ' + (sal > 0 ? '+' : '') + fmtH(sal) + ')', p.mat, P.dias[sw9.ini]);
        antFora = fora9;
      }
      r.metaSem = r.comp.map(function (h9) { return p.jSem - h9; });
      r.ctrl = p.ctrl; r.jor = p.jor; r.jorNome = p.jorNome; r.jSem = p.jSem; r.cic = p.cic;   // meta de horas trabalhadas de cada semana
      r.cheio = !p.fora.some(function (v) { return !!v; });
      if (r.cheio && p.ctrl && S * 7 === D) {
        var meta = p.jSem * S - r.comp.reduce(function (a, b) { return a + b; }, 0);
        r.meta = meta; r.dif = r.total - meta;
        if (Math.abs(r.dif) > P.tol * S + 1e-9) al('aviso', 'Total do período ' + fmtH(r.total) + ' (meta ' + fmtH(meta) + ')', p.mat, null);
      }
      outP[p.mat] = r;
    });

    // intervalo dentro da jornada: confere cada turno usado na escala
    Object.keys(usados).forEach(function (k) {
      var t = P.turnos[k];
      (t.gaps || []).forEach(function (g) {
        if (P.intraMin != null && g < P.intraMin) al('erro', 'Turno ' + t.nome + ': intervalo de ' + fmtH(g / 60) + ' (mínimo ' + fmtH(P.intraMin / 60) + ')', null, null);
        if (P.intraMax != null && g > P.intraMax) al('aviso', 'Turno ' + t.nome + ': intervalo de ' + fmtH(g / 60) + ' (máximo ' + fmtH(P.intraMax / 60) + ')', null, null);
      });
    });

    // particularidades e subequipes
    var porMat = {}; P.pessoas.forEach(function (p) { porMat[p.mat] = p; });
    function off(mat, d3) { var x = c(mat, d3); return !!(x && (x.s === 'F' || x.s === 'FA' || x.s === 'CF' || x.s === 'BH')); }
    for (d = 0; d < D; d++) {
      if (P.fechado[d]) continue;
      var sub = {};
      P.pessoas.forEach(function (p) { if (p.cic && p.sub && off(p.mat, d)) { var k = p.equipe + '|' + p.sub; sub[k] = (sub[k] || 0) + 1; } });
      Object.keys(sub).forEach(function (k) { if (sub[k] > P.maxSub) al('erro', sub[k] + ' folgas juntas na subequipe ' + k.split('|')[1], null, P.dias[d]); });
      if (P.umDeFolga) P.eqK.forEach(function (k) { if (!outD[d].folga[k] && outD[d].trab[k]) al('info', 'Ninguém de folga na equipe ' + ((P.equipes[k] || {}).nome || k), null, P.dias[d]); });
    }
    P.part.forEach(function (x) {
      if (x.tipo === 'nao_coincidir_folga') {
        var ms = (x.matriculas || []).filter(function (m) { return porMat[m]; });
        for (var d4 = 0; d4 < D; d4++) if (!P.fechado[d4] && ms.filter(function (m) { return off(m, d4); }).length > 1) al('erro', 'Folgas coincidindo: ' + ms.map(function (m) { return porMat[m].nome.split(' ')[0]; }).join(' e '), null, P.dias[d4]);
      }
      // preferência escrita em texto livre: o motor não interpreta, só lembra na conferência
      if (x.tipo === 'texto' && porMat[x.matricula] && x.texto) al('info', 'Preferência (prioridade ' + (x.prioridade === 'alta' ? 'alta' : x.prioridade === 'baixa' ? 'baixa' : 'média') + '): ' + x.texto, x.matricula, null);
      if (x.tipo === 'nao_folga_dia_semana' && porMat[x.matricula]) {
        for (var d6 = 0; d6 < D; d6++) { var y6 = c(x.matricula, d6); if (P.dow[d6] === +x.dow && y6 && (y6.s === 'F' || y6.s === 'CF')) al('info', 'Preferência de trabalhar neste dia da semana não atendida', x.matricula, P.dias[d6]); }
      }
      if (x.tipo === 'folga_data' && porMat[x.matricula]) (x.datas || []).forEach(function (dd) {
        var y7 = P.idx[dd] == null ? null : c(x.matricula, P.idx[dd]); if (y7 && y7.s === 'T') al('aviso', 'Folga pedida para este dia não atendida', x.matricula, dd);
      });
      // BCH não substitui folga: se o dia pedido já era folga (ou a pessoa está fora), o BCH não é lançado e a conferência avisa
      if (x.tipo === 'bch_data' && porMat[x.matricula]) (x.datas || []).forEach(function (dd) {
        var y9 = P.idx[dd] == null ? null : c(x.matricula, P.idx[dd]); if (y9 && y9.s !== 'BH') al(y9.s === 'T' ? 'aviso' : 'info', y9.s === 'T' ? 'BCH pedido para este dia, mas a pessoa está escalada para trabalhar' : 'BCH não lançado neste dia: já é folga ou ausência (a folga da semana vem primeiro)', x.matricula, dd);
      });
      if (x.tipo === 'trabalha_data' && porMat[x.matricula]) (x.datas || []).forEach(function (dd) {
        var y8 = P.idx[dd] == null ? null : c(x.matricula, P.idx[dd]); if (y8 && (y8.s === 'F' || y8.s === 'CF')) al('aviso', 'Está de folga num dia em que deveria trabalhar', x.matricula, dd);
      });
      if (x.tipo === 'folga_dia_semana' && porMat[x.matricula]) {
        for (var d5 = 0; d5 < D; d5++) { var y = c(x.matricula, d5); if (P.dow[d5] === +x.dow && y && y.s === 'T') al('info', 'Preferência de folga não atendida', x.matricula, P.dias[d5]); }
      }
    });

    P.exNotas.forEach(function (t) { if (t) al('info', 'Extras: ' + t, null, null); });

    // extras: quantas vagas faltam por equipe em cada dia para fechar o quadro
    var resumo = { diarias: 0, diasComExtra: 0, maxNoDia: 0, furos: 0, seqMax: 0 };
    for (d = 0; d < D; d++) {
      var od2 = outD[d];
      if (od2.tipo === 'FECHADO') continue;
      var base = od2.quadro.map(function (z) { return z.n; });
      od2.auto = {}; od2.vagas = {};
      if (!P.semExtra[d]) {
        // 1) vagas calculadas: o que falta no quadro, equipe por equipe
        P.eqK.forEach(function (k) {
          var tn = P.turnos[(P.equipes[k] || {}).normal]; if (!tn || !P.pessoas.some(function (x) { return x.equipe === k; })) return;
          od2.auto[k] = 0;
          if (P.exTurnos && P.exTurnos.indexOf((P.equipes[k] || {}).normal) < 0) return;   // turno em que o extra não entra
          var precisa = 0;
          for (q = 0; q < Q; q++) if (tn.cob[q]) precisa = Math.max(precisa, od2.quadro[q].req - od2.quadro[q].n);
          if (P.exMax != null) precisa = Math.min(precisa, Math.max(0, P.exMax - od2.extrasTotal));   // teto de extras no dia
          if (precisa > 0) { od2.auto[k] = precisa; od2.extrasTotal += precisa; for (q = 0; q < Q; q++) if (tn.cob[q]) od2.quadro[q].n += precisa; }
        });
        // 2) ajustes feitos à mão (grade.extras['equipe|n|dia']): '-' tira a vaga calculada; um turno troca o horário
        //    da vaga ou cria uma vaga onde o cálculo não pedia. A cobertura do quadro acompanha.
        od2.extrasTotal = 0;
        Object.keys(od2.auto).forEach(function (k) {
          var normal = (P.equipes[k] || {}).normal, tn = P.turnos[normal], pre = k + '|', suf = '|' + P.dias[d], maxN = od2.auto[k];
          Object.keys(exTroca).forEach(function (ch) { if (ch.indexOf(pre) === 0 && ch.slice(-suf.length) === suf) { var nn = +ch.slice(pre.length, ch.length - suf.length); if (nn > maxN && P.turnos[exTroca[ch]]) maxN = nn; } });
          var lista = [];
          for (var ne = 1; ne <= maxN; ne++) {
            var ov = exTroca[pre + ne + suf], auto = ne <= od2.auto[k], val = auto ? normal : null;
            if (ov === '-') val = null; else if (ov && P.turnos[ov]) val = ov;
            if (auto) for (q = 0; q < Q; q++) if (tn.cob[q]) od2.quadro[q].n--;        // desfaz a vaga calculada…
            if (val) { var tv = P.turnos[val]; for (q = 0; q < Q; q++) if (tv.cob[q]) od2.quadro[q].n++; }   // …e conta a que ficou
            lista.push(val);
          }
          while (lista.length && !lista[lista.length - 1]) lista.pop();
          od2.vagas[k] = lista;
          od2.extras[k] = lista.filter(Boolean).length; od2.extrasTotal += od2.extras[k];
        });
      }
      for (q = 0; q < Q; q++) {
        od2.quadro[q].fixos = base[q];
        od2.quadro[q].falta = Math.max(0, od2.quadro[q].req - od2.quadro[q].n);
        if (od2.quadro[q].falta > 0) { resumo.furos++; al('erro', P.quadro[q].rotulo + ': faltam ' + od2.quadro[q].falta + (P.semExtra[d] ? ' (período sem extras)' : ''), null, P.dias[d]); }
      }
      resumo.diarias += od2.extrasTotal; if (od2.extrasTotal) resumo.diasComExtra++;
      if (od2.extrasTotal > resumo.maxNoDia) resumo.maxNoDia = od2.extrasTotal;
    }
    Object.keys(outP).forEach(function (m) { if (outP[m].seqMax > resumo.seqMax) resumo.seqMax = outP[m].seqMax; });
    resumo.erros = alertas.filter(function (a) { return a.nivel === 'erro'; }).length;
    resumo.avisos = alertas.filter(function (a) { return a.nivel === 'aviso'; }).length;

    var eqIni = function (k) { var t = P.turnos[(P.equipes[k] || {}).normal]; return t && t.ini != null ? t.ini : 9999; };
    var eqVis = P.eqK.slice().sort(function (a, b) { return (eqIni(a) - eqIni(b)) || (P.eqK.indexOf(a) - P.eqK.indexOf(b)); });
    return {
      dias: outD, pessoas: outP, alertas: alertas, resumo: resumo,
      semanas: P.semanas.map(function (s, k) { return { n: k + 1, ini: P.dias[s.ini], fim: P.dias[s.fim] }; }),
      domingos: P.domingos.map(function (x) { return P.dias[x]; }),
      quadro: P.quadro,
      // ordem de exibição: as equipes pela hora em que começam (manhã, intermediário, jantar) e, dentro de cada
      // uma, as pessoas em ordem alfabética (a ordem interna do gerador não muda)
      ordem: P.pessoas.slice().sort(function (a, b) { return (eqVis.indexOf(a.equipe) - eqVis.indexOf(b.equipe)) || a.nome.localeCompare(b.nome, 'pt', { sensitivity: 'base' }); }).map(function (p) { return p.mat; }),
      equipes: eqVis.filter(function (k) { return P.pessoas.some(function (x) { return x.equipe === k; }); }).map(function (k) { return { chave: k, nome: (P.equipes[k] || {}).nome || k }; })
    };
  }

  var api = { gerar: gerar, avaliar: avaliar, preparar: preparar, fmtH: fmtH };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.EscalaMotor = api;
})(typeof window !== 'undefined' ? window : this);
