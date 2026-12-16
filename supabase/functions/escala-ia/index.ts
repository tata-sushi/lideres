// escala-ia — lê os textos livres da elaboração de escala (preferências de pessoas,
// particularidades do período e dos extras) e devolve RESTRIÇÕES que o gerador da página
// (compliance/kpis/rh/escala-motor.js) sabe aplicar. A IA não monta a grade: só interpreta
// texto. Cada item volta com um resumo do que foi entendido, para o líder confirmar na tela.
//
// Provedor OpenAI-compatible (o mesmo do gerar-cardapio). Secrets:
//   ESCALA_LLM_API_KEY, ESCALA_LLM_API_URL, ESCALA_LLM_MODEL — chave, endereço e modelo só da escala
//   (cada um é opcional: o que faltar cai no do gerar-cardapio — LLM_API_KEY, LLM_API_URL, LLM_MODEL)
//
// POST { regra_id, inicio, fim, notas: [{ data, texto }] }
// POST { modo: 'importar', regra_id, inicio, fim, arquivo: { tipo: 'texto'|'pdf'|'imagem', nome, mime, conteudo } }
//   lê uma escala pronta (planilha já convertida em texto, PDF ou foto) e devolve, para cada pessoa do
//   departamento, o horário ou a folga de cada dia do período. O arquivo não é guardado.
// Acesso: o contexto é lido com o login de quem chama (tata_plus.escala_elab_contexto confere
// página, botão "Elaborar escala" e o time). Sem login ou sem permissão, não chega na IA.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
const json = (b: unknown, status = 200) =>
  new Response(JSON.stringify(b), { status, headers: { ...cors, 'Content-Type': 'application/json' } })

const DOW = ['domingo', 'segunda-feira', 'terça-feira', 'quarta-feira', 'quinta-feira', 'sexta-feira', 'sábado']

const SYSTEM = `Você interpreta observações escritas por líderes de um restaurante sobre a escala de trabalho
da equipe e as converte em restrições estruturadas. Um programa (não você) monta a escala depois, usando
só as restrições que você devolver. Por isso: converta apenas o que o texto realmente diz; não invente
datas, pessoas nem regras. Se um texto não couber em nenhum tipo abaixo, ou for ambíguo, devolva
"entendido": false com um resumo curto dizendo por quê — ele fica como lembrete para o líder.

TIPOS DE RESTRIÇÃO (use exatamente estes nomes e campos):
- {"tipo":"folga_dia_semana","matricula":"…","dow":0-6}      pessoa folga sempre nesse dia da semana (0=domingo … 6=sábado)
- {"tipo":"nao_folga_dia_semana","matricula":"…","dow":0-6}  pessoa trabalha sempre nesse dia da semana (não folga nele)
- {"tipo":"folga_data","matricula":"…","datas":["AAAA-MM-DD"]}     pessoa precisa folgar nessas datas
- {"tipo":"trabalha_data","matricula":"…","datas":["AAAA-MM-DD"]}  pessoa não pode folgar nessas datas
- {"tipo":"bch_data","matricula":"…","datas":["AAAA-MM-DD"]}        pessoa tira o dia por banco de horas (BCH) nessas datas
- {"tipo":"desligado_apos","matricula":"…","data":"AAAA-MM-DD"}       pessoa trabalha só até essa data (desligamento, fim de contrato); depois fica fora da escala
- {"tipo":"sem_ponto","matricula":"…"}                        pessoa sem controle de ponto/horário (liderança, PJ, cargo de confiança): trabalha, mas a escala não define horário para ela
- {"tipo":"nao_coincidir_folga","matriculas":["…","…"]}      essas pessoas não folgam no mesmo dia
- {"tipo":"fechado","datas":["AAAA-MM-DD"],"conta_folga":true|false}  loja fechada nessas datas (conta_folga só se o texto disser que o dia fechado vale como folga)
- {"tipo":"sem_extras","de":"AAAA-MM-DD","ate":"AAAA-MM-DD"}  intervalo em que não se pode contar com extras

REGRAS:
- Identifique pessoas pela lista PESSOAS e use a matrícula dela. Nome parcial ou apelido só vale se
  apontar para UMA pessoa da lista; se houver dúvida, "entendido": false.
- Em PREFERÊNCIA DE PESSOA, o texto fala do colaborador indicado no item ("ele", "ela", sem nome = esse colaborador).
- Em PARTICULARIDADE DO PERÍODO, a data do item é a data de referência do texto ("neste dia", sem data = essa data).
  Intervalos ("até 02/01", "de 24 a 31") viram todas as datas do intervalo, sempre dentro do PERÍODO.
- Todas as datas devem estar dentro do PERÍODO informado. Um item pode gerar mais de uma restrição.
- Restrições que o programa não sabe aplicar (ex.: trocar o turno de alguém, limite de horas, quantidade de
  pessoas num evento) não têm tipo: devolva "entendido": false.

SAÍDA: apenas JSON válido, sem texto fora dele, no formato
{"itens":[{"id":"<id do item>","entendido":true,"resumo":"frase curta em português do que será aplicado","restricoes":[…]}]}
Devolva um objeto para CADA item recebido, com o mesmo id.`

const SYSTEM_IMP = `Você lê a escala de trabalho de uma equipe de restaurante, montada por um líder numa planilha,
num PDF ou numa foto, e a transcreve em JSON. Um programa confere e usa o que você devolver; por isso
transcreva só o que está no arquivo. Não invente horário, folga nem pessoa. O que não der para ler com
segurança, marque como "?".

O QUE VOCÊ RECEBE: o PERÍODO, a lista de DATAS (na ordem), as PESSOAS do departamento (matrícula e nome),
os HORÁRIOS DA REGRA (chave e marcações de entrada e saída) e o ARQUIVO.

COMO TRANSCREVER:
- Cada linha de pessoa do arquivo vira um objeto. "nome" é o nome como está no arquivo. "matricula" é a
  matrícula da pessoa da lista PESSOAS que corresponde a esse nome; nome parcial ou apelido só vale se
  apontar para UMA pessoa da lista; na dúvida, use null.
- "dias" é uma lista com EXATAMENTE um código por data da lista DATAS, na mesma ordem.
- Código de um dia de trabalho: a chave do horário. Se as marcações do dia forem iguais às de um horário
  da regra, use a chave da regra. Se forem diferentes, crie uma chave nova (h1, h2, …) e declare em
  "horarios" as marcações, no formato [["HH:MM","HH:MM"], …] (um par entrada/saída por período, até 3).
- Códigos de dia sem trabalho: "F" folga · "FA" folga de aniversário · "CF" folga ou compensação de
  feriado · "BH" banco de horas · "FE" férias · "FX" loja fechada · "CU" curso.
- "?" quando o dia não aparece no arquivo ou não dá para ler.
- Se o arquivo trouxer só dias da semana ou só o dia do mês, alinhe com as DATAS do período. Se o arquivo
  for de outro período ou não for uma escala, devolva "pessoas": [] e explique em "avisos".
- Em "avisos", escreva em português, em frases curtas, o que o líder precisa conferir (trecho ilegível,
  nome em dúvida, horário estranho).

SAÍDA: apenas JSON válido, sem texto fora dele, no formato
{"horarios":{"h1":[["08:00","12:00"],["13:00","17:00"]]},"pessoas":[{"nome":"…","matricula":"…","dias":["manha","F","h1","?"]}],"avisos":["…"]}`

type Item = { id: string; origem: string; texto: string; matricula?: string; prioridade?: string; data?: string }

// Nada do que a IA devolve na importação é usado sem conferir: pessoa tem que ser da lista, o código do dia
// tem que ser um horário da regra, um horário declarado com marcações válidas ou um tipo de folga conhecido.
const FOLGAS_IMP = new Set(['F', 'FA', 'CF', 'BH', 'FE', 'FX', 'CU'])
export function conferirImportacao(lido: any, datas: string[], mats: Set<string>, turnosRegra: Set<string>) {
  const hhmm = (v: any) => typeof v === 'string' && /^([01]\d|2[0-3]):[0-5]\d$/.test(v)
  const horarios: Record<string, string[][]> = {}
  Object.keys(lido?.horarios || {}).slice(0, 60).forEach((k) => {
    const m = lido.horarios[k]
    if (Array.isArray(m) && m.length >= 1 && m.length <= 3 && m.every((p: any) => Array.isArray(p) && p.length === 2 && hhmm(p[0]) && hhmm(p[1]))) horarios[k] = m.map((p: any) => [p[0], p[1]])
  })
  const pessoas: any[] = [], nao: string[] = [], vistos = new Set<string>()
  ;(Array.isArray(lido?.pessoas) ? lido.pessoas : []).slice(0, 200).forEach((x: any) => {
    const nome = String(x?.nome ?? '').slice(0, 80), m = x?.matricula == null ? '' : String(x.matricula)
    if (!m || !mats.has(m) || vistos.has(m)) { if (nome) nao.push(nome); return }
    vistos.add(m)
    const dias: Record<string, any> = {}
    ;(Array.isArray(x.dias) ? x.dias : []).slice(0, datas.length).forEach((c: any, i: number) => {
      const cod = String(c ?? '')
      if (turnosRegra.has(cod)) dias[datas[i]] = { s: 'T', t: cod }
      else if (horarios[cod]) dias[datas[i]] = { s: 'T', m: horarios[cod] }
      else if (FOLGAS_IMP.has(cod)) dias[datas[i]] = { s: cod }
    })
    pessoas.push({ matricula: m, nome, dias })
  })
  const avisos = (Array.isArray(lido?.avisos) ? lido.avisos : []).slice(0, 12).map((t: any) => String(t).slice(0, 240)).filter(Boolean)
  return { pessoas, nao_encontrados: nao.slice(0, 40), avisos }
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  try {
    const body = await req.json().catch(() => ({}))
    const regraId = Number(body.regra_id)
    const inicio = String(body.inicio || ''), fim = String(body.fim || '')
    const notas: any[] = Array.isArray(body.notas) ? body.notas.slice(0, 60) : []
    if (!regraId || !/^\d{4}-\d{2}-\d{2}$/.test(inicio) || !/^\d{4}-\d{2}-\d{2}$/.test(fim)) return json({ error: 'informe regra_id, inicio e fim' }, 400)

    const auth = req.headers.get('authorization') || ''
    if (!auth.toLowerCase().startsWith('bearer ')) return json({ error: 'não autenticado' }, 401)
    const quem = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
      global: { headers: { Authorization: auth } }, db: { schema: 'tata_plus' },
    })
    // a porta: a própria RPC confere página, botão e time, e só devolve as pessoas que quem chama pode ver
    const { data: ctx, error: cerr } = await quem.rpc('escala_elab_contexto', { p_regra_id: regraId, p_inicio: inicio, p_fim: fim })
    if (cerr) return json({ error: cerr.message }, /sem acesso/i.test(cerr.message) ? 403 : 400)

    const R = (ctx as any)?.regra?.params || {}
    const pessoas: any[] = ((ctx as any)?.pessoas || []).filter((p: any) => p.equipe)
    const mats = new Set(pessoas.map((p) => String(p.matricula)))

    // ── modo importar: ler uma escala pronta ─────────────────────────────────────────────
    if (body.modo === 'importar') {
      const arq = body.arquivo || {}
      const tipo = String(arq.tipo || ''), conteudo = String(arq.conteudo || '')
      if (!['texto', 'pdf', 'imagem'].includes(tipo) || !conteudo) return json({ error: 'envie o arquivo da escala' }, 400)
      if (conteudo.length > 6_000_000) return json({ error: 'arquivo grande demais' }, 400)
      if (!pessoas.length) return json({ error: 'Nenhuma pessoa com equipe definida nesta regra.' }, 400)
      const datas: string[] = []
      for (let d = new Date(inicio + 'T12:00:00'); datas.length < 35; d.setDate(d.getDate() + 1)) { const iso = d.toISOString().slice(0, 10); if (iso > fim) break; datas.push(iso) }
      const dsem = (iso: string) => DOW[new Date(iso + 'T12:00:00').getDay()]
      const turnosRegra = Object.keys(R.turnos || {}).filter((k) => Array.isArray(R.turnos[k]?.marc) && R.turnos[k].marc.length)
      const texto = [
        `PERÍODO: de ${inicio} a ${fim} (${datas.length} dias).`,
        '', 'DATAS (nesta ordem):', datas.map((d, i) => `${i + 1}. ${d} (${dsem(d)})`).join('\n'),
        '', 'PESSOAS (matrícula | nome):', pessoas.map((p) => `- ${p.matricula} | ${p.nome}`).join('\n'),
        '', 'HORÁRIOS DA REGRA (chave | nome | marcações):',
        turnosRegra.map((k) => `- ${k} | ${R.turnos[k].nome || k} | ${JSON.stringify(R.turnos[k].marc)}`).join('\n'),
        '', tipo === 'texto' ? 'ARQUIVO (planilha convertida em texto, uma aba por bloco):\n' + conteudo.slice(0, 120000) : 'ARQUIVO: em anexo (' + String(arq.nome || 'escala').slice(0, 120) + ').',
      ].join('\n')
      const mime = String(arq.mime || (tipo === 'pdf' ? 'application/pdf' : 'image/jpeg'))
      const conteudoUser: any = tipo === 'texto' ? texto
        : tipo === 'pdf' ? [{ type: 'text', text: texto }, { type: 'file', file: { filename: String(arq.nome || 'escala.pdf').slice(0, 120), file_data: `data:${mime};base64,${conteudo}` } }]
        : [{ type: 'text', text: texto }, { type: 'image_url', image_url: { url: `data:${mime};base64,${conteudo}` } }]
      const pref = Deno.env.get('ESCALA_LLM_MODEL') || 'anthropic/claude-opus-5.5'
      const resv = Deno.env.get('LLM_MODEL') || 'openai/gpt-4o-mini'
      const chama = (modelo: string) => {
        const corpo: any = { model: modelo, max_tokens: 16000, messages: [{ role: 'system', content: SYSTEM_IMP }, { role: 'user', content: conteudoUser }] }
        if (!modelo.startsWith('anthropic/')) { corpo.temperature = 0; corpo.response_format = { type: 'json_object' } }
        return fetch(Deno.env.get('ESCALA_LLM_API_URL') || Deno.env.get('LLM_API_URL')!, {
          method: 'POST',
          headers: { Authorization: `Bearer ${Deno.env.get('ESCALA_LLM_API_KEY') || Deno.env.get('LLM_API_KEY')!}`, 'Content-Type': 'application/json', 'HTTP-Referer': 'https://plus.tatasushi.tech', 'X-Title': 'Tata Escala' },
          body: JSON.stringify(corpo),
        })
      }
      let mod = pref
      let ri = await chama(mod)
      if (!ri.ok && resv !== pref) { console.log(`escala-ia importar: modelo ${pref} recusado (${ri.status}): ${(await ri.text()).slice(0, 300)} — tentando ${resv}`); mod = resv; ri = await chama(mod) }
      if (!ri.ok) { console.log(`escala-ia importar: falhou com ${mod} (${ri.status})`); return json({ error: 'A IA não respondeu (' + ri.status + '). Tente de novo.' }, 502) }
      const oi = await ri.json()
      let lido: any
      try {
        const t = String(oi.choices?.[0]?.message?.content ?? '')
        const a = t.indexOf('{'), b = t.lastIndexOf('}')
        lido = JSON.parse(a >= 0 && b > a ? t.slice(a, b + 1) : t)
      } catch { return json({ error: 'A IA devolveu uma resposta que não deu para ler. Tente de novo.' }, 502) }
      const res = conferirImportacao(lido, datas, mats, new Set(turnosRegra))
      console.log(`escala-ia importar: respondeu ${oi.model || mod}, ${res.pessoas.length} pessoa(s), ${res.nao_encontrados.length} nome(s) sem cadastro, arquivo ${tipo}`)
      return json({ ok: true, modelo: oi.model || mod, ...res })
    }
    const nomeTurno = (p: any) => (R.turnos?.[R.equipes?.[p.equipe]?.normal]?.nome) || R.equipes?.[p.equipe]?.nome || p.equipe

    // itens de texto: preferências (só as de texto livre), período e extras
    const itens: Item[] = []
    ;(R.particularidades || []).forEach((x: any, i: number) => {
      if (x?.tipo === 'texto' && x.texto && mats.has(String(x.matricula))) itens.push({ id: 'p' + i, origem: 'pessoa', texto: String(x.texto).slice(0, 300), matricula: String(x.matricula), prioridade: x.prioridade || 'media' })
    })
    notas.forEach((n: any, i: number) => {
      if (n?.texto && /^\d{4}-\d{2}-\d{2}$/.test(String(n.data || '')) && n.data >= inicio && n.data <= fim) itens.push({ id: 'n' + i, origem: 'periodo', texto: String(n.texto).slice(0, 300), data: String(n.data) })
    })
    ;((R.extras || {}).notas || []).forEach((t: any, i: number) => { if (t) itens.push({ id: 'e' + i, origem: 'extras', texto: String(t).slice(0, 300) }) })
    if (!itens.length) return json({ ok: true, itens: [], modelo: null })

    const dia = (iso: string) => DOW[new Date(iso + 'T12:00:00').getDay()]
    const user = [
      `PERÍODO: de ${inicio} (${dia(inicio)}) a ${fim} (${dia(fim)}).`,
      '',
      'PESSOAS (matrícula | nome | turno | subequipe):',
      pessoas.map((p) => `- ${p.matricula} | ${p.nome} | ${nomeTurno(p)} | ${p.subequipe || '-'}`).join('\n'),
      '',
      'ITENS PARA INTERPRETAR:',
      itens.map((it) => {
        if (it.origem === 'pessoa') { const p = pessoas.find((q) => String(q.matricula) === it.matricula); return `- id ${it.id} — PREFERÊNCIA DE PESSOA — colaborador: ${p?.nome} (matrícula ${it.matricula}) — texto: "${it.texto}"` }
        if (it.origem === 'periodo') return `- id ${it.id} — PARTICULARIDADE DO PERÍODO — data: ${it.data} (${dia(it.data!)}) — texto: "${it.texto}"`
        return `- id ${it.id} — PARTICULARIDADE DOS EXTRAS — texto: "${it.texto}"`
      }).join('\n'),
    ].join('\n')

    // Modelo da escala: Claude Opus 5.5 pelo OpenRouter (ESCALA_LLM_MODEL troca sem mexer no código).
    // Se o provedor recusar o modelo, tenta de novo com o modelo do cardápio para a leitura não parar.
    const preferido = Deno.env.get('ESCALA_LLM_MODEL') || 'anthropic/claude-opus-5.5'
    const reserva = Deno.env.get('LLM_MODEL') || 'openai/gpt-4o-mini'
    const chamar = (modelo: string) => {
      const corpo: any = { model: modelo, messages: [{ role: 'system', content: SYSTEM }, { role: 'user', content: user }] }
      // os modelos atuais da Anthropic não aceitam temperature; nos demais, 0 deixa a leitura estável
      if (!modelo.startsWith('anthropic/')) { corpo.temperature = 0; corpo.response_format = { type: 'json_object' } }
      return fetch(Deno.env.get('ESCALA_LLM_API_URL') || Deno.env.get('LLM_API_URL')!, {
        method: 'POST',
        headers: { Authorization: `Bearer ${Deno.env.get('ESCALA_LLM_API_KEY') || Deno.env.get('LLM_API_KEY')!}`, 'Content-Type': 'application/json', 'HTTP-Referer': 'https://plus.tatasushi.tech', 'X-Title': 'Tata Escala' },
        body: JSON.stringify(corpo),
      })
    }
    let modelo = preferido
    let r = await chamar(modelo)
    if (!r.ok && reserva !== preferido) {
      console.log(`escala-ia: modelo ${preferido} recusado (${r.status}): ${(await r.text()).slice(0, 300)} — tentando ${reserva}`)
      modelo = reserva
      r = await chamar(modelo)
    }
    if (!r.ok) { console.log(`escala-ia: falhou com ${modelo} (${r.status})`); return json({ error: 'A IA não respondeu (' + r.status + '). Tente de novo.' }, 502) }
    const out = await r.json()
    console.log(`escala-ia: respondeu ${out.model || modelo}, ${itens.length} item(ns)`)
    let parsed: any
    try {
      const txt = String(out.choices?.[0]?.message?.content ?? '')
      const a = txt.indexOf('{'), b = txt.lastIndexOf('}')
      parsed = JSON.parse(a >= 0 && b > a ? txt.slice(a, b + 1) : txt)
    } catch { return json({ error: 'A IA devolveu uma resposta que não deu para ler. Tente de novo.' }, 502) }

    // nada do que a IA devolve é aplicado sem conferir: tipos conhecidos, pessoas da lista, datas do período
    const dataOk = (d: any) => typeof d === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(d) && d >= inicio && d <= fim
    const dowOk = (d: any) => Number.isInteger(d) && d >= 0 && d <= 6
    const limpar = (x: any, it: Item): any | null => {
      const m = String(x?.matricula ?? '')
      switch (x?.tipo) {
        case 'folga_dia_semana': case 'nao_folga_dia_semana':
          return mats.has(m) && dowOk(x.dow) ? { tipo: x.tipo, matricula: m, dow: x.dow, prioridade: it.prioridade || 'media' } : null
        case 'folga_data': case 'trabalha_data': case 'bch_data': {
          const ds = (Array.isArray(x.datas) ? x.datas : []).filter(dataOk)
          return mats.has(m) && ds.length ? { tipo: x.tipo, matricula: m, datas: [...new Set(ds)].sort() } : null
        }
        case 'sem_ponto':
          return mats.has(m) ? { tipo: 'sem_ponto', matricula: m } : null
        case 'desligado_apos':
          return mats.has(m) && dataOk(x.data) ? { tipo: x.tipo, matricula: m, data: x.data } : null
        case 'nao_coincidir_folga': {
          const ms = [...new Set((Array.isArray(x.matriculas) ? x.matriculas : []).map(String).filter((k: string) => mats.has(k)))]
          return ms.length >= 2 ? { tipo: x.tipo, matriculas: ms, prioridade: it.prioridade || 'alta' } : null
        }
        case 'fechado': {
          const ds = (Array.isArray(x.datas) ? x.datas : []).filter(dataOk)
          return it.origem === 'periodo' && ds.length ? { tipo: 'fechado', datas: [...new Set(ds)].sort(), conta_folga: x.conta_folga === true } : null
        }
        case 'sem_extras':
          return it.origem !== 'pessoa' && dataOk(x.de) && dataOk(x.ate) && x.ate >= x.de ? { tipo: 'sem_extras', de: x.de, ate: x.ate } : null
        default: return null
      }
    }
    const porId = new Map<string, any>((Array.isArray(parsed?.itens) ? parsed.itens : []).map((x: any) => [String(x?.id), x]))
    const saida = itens.map((it) => {
      const x = porId.get(it.id) || {}
      const rs = (Array.isArray(x.restricoes) ? x.restricoes : []).map((q: any) => limpar(q, it)).filter(Boolean)
      const ok = x.entendido === true && rs.length > 0
      return { id: it.id, origem: it.origem, texto: it.texto, matricula: it.matricula ?? null, data: it.data ?? null, entendido: ok,
        resumo: String(x.resumo || (ok ? '' : 'Não foi possível converter em regra; fica como lembrete.')).slice(0, 240), restricoes: ok ? rs : [] }
    })
    return json({ ok: true, itens: saida, modelo: out.model || modelo })
  } catch (e) {
    return json({ error: String((e as Error)?.message ?? e) }, 500)
  }
})
