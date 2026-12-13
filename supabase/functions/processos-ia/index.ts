// processos-ia — lê a consulta processual (PDF do Jusbrasil) de um candidato e devolve, para o recrutador
// conferir e salvar, a contagem de processos por tipo e o resumo no padrão da base.
// Recrutamento › Analítico › Fluxo de Etapas › Processos › "Ler PDF com IA".
//
// A IA não grava nada: a página preenche o formulário e quem salva é o recrutador (rec_processos_salvar).
// O PDF é lido e descartado; não é guardado nem registrado em log.
//
// Provedor OpenAI-compatible (o mesmo da escala-ia e do gerar-cardapio). Secrets, cada um opcional:
//   PROCESSOS_LLM_API_KEY / _API_URL / _MODEL  →  senão os da escala (ESCALA_LLM_*)  →  senão LLM_*
// O prompt e o limite de caracteres ficam no banco (dp_rh.rec_processos_ia_config), editáveis sem deploy.
//
// POST { id: <uuid da candidatura>, arquivo: { nome, conteudo: <base64 do PDF> } }
//  →   { ok, situacao: 'Sim'|'Nada consta', tipos: { trabalhista, civel, criminal, transito }, total, resumo, avisos, modelo }
// Acesso: o contexto é lido com o login de quem chama (public.rec_processos_ia_contexto confere a página e o
// botão "editar-candidato"). Sem login ou sem permissão, não chega na IA.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
const json = (b: unknown, status = 200) =>
  new Response(JSON.stringify(b), { status, headers: { ...cors, 'Content-Type': 'application/json' } })

const env = (k: string) => Deno.env.get('PROCESSOS_LLM_' + k) || Deno.env.get('ESCALA_LLM_' + k) || Deno.env.get('LLM_' + k) || ''
const TIPOS = ['trabalhista', 'civel', 'criminal', 'transito'] as const

// tira acentos, caixa e palavras de ligação, para comparar o nome do candidato com o do PDF
const PARTICULAS = new Set(['de', 'da', 'do', 'das', 'dos', 'e'])
const tokens = (s: string) => String(s || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
  .split(/[^a-z]+/).filter((w) => w.length > 1 && !PARTICULAS.has(w))

// texto da IA → texto do campo: sem markdown, parágrafos com uma linha em branco entre eles
const limparTexto = (t: string) => String(t || '')
  .replace(/\r/g, '').replace(/\*\*|__/g, '').replace(/^#+\s*/gm, '')
  .split(/\n\s*\n/).map((p) => p.replace(/\s*\n\s*/g, ' ').replace(/[ \t]+/g, ' ').trim()).filter(Boolean).join('\n\n')

// último recurso quando o texto passa do limite: corta no fim da última frase que cabe
const cortar = (t: string, max: number) => {
  if (t.length <= max) return t
  const c = t.slice(0, max)
  const i = Math.max(c.lastIndexOf('. '), c.lastIndexOf('.\n'))
  return (i > max * 0.6 ? c.slice(0, i + 1) : c.replace(/\s+\S*$/, '') + '…').trim()
}

const lerJson = (txt: string) => {
  const a = txt.indexOf('{'), b = txt.lastIndexOf('}')
  return JSON.parse(a >= 0 && b > a ? txt.slice(a, b + 1) : txt)
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  try {
    const body = await req.json().catch(() => ({}))
    const id = String(body.id || '')
    const arq = body.arquivo || {}
    const conteudo = String(arq.conteudo || '')
    if (!/^[0-9a-f-]{36}$/i.test(id)) return json({ error: 'informe a candidatura' }, 400)
    if (!conteudo) return json({ error: 'envie o PDF da consulta' }, 400)
    if (conteudo.length > 6_000_000) return json({ error: 'arquivo grande demais (máximo 4 MB)' }, 400)
    if (!conteudo.startsWith('JVBER')) return json({ error: 'o arquivo não é um PDF' }, 400)   // "%PDF" em base64

    const auth = req.headers.get('authorization') || ''
    if (!auth.toLowerCase().startsWith('bearer ')) return json({ error: 'não autenticado' }, 401)
    const quem = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
      global: { headers: { Authorization: auth } },
    })
    // a porta: a RPC confere página + botão com o login de quem chama
    const { data: ctx, error: cerr } = await quem.rpc('rec_processos_ia_contexto', { p_id: id })
    if (cerr) return json({ error: cerr.message }, /autenticad|acesso|permiss/i.test(cerr.message) ? 403 : 400)
    const nome = String((ctx as any)?.nome || '')
    const max = Math.min(4000, Math.max(300, Number((ctx as any)?.max_chars) || 1200))
    const system = String((ctx as any)?.prompt || '').split('{MAX}').join(String(max))
    if (!system) return json({ error: 'prompt da leitura não configurado' }, 500)

    const url = env('API_URL'), chave = env('API_KEY')
    if (!url || !chave) return json({ error: 'IA não configurada no servidor' }, 500)
    const preferido = String((ctx as any)?.modelo || '') || Deno.env.get('PROCESSOS_LLM_MODEL') || Deno.env.get('ESCALA_LLM_MODEL') || 'anthropic/claude-opus-5.5'
    const reserva = Deno.env.get('LLM_MODEL') || 'openai/gpt-4o-mini'
    const chamar = (modelo: string, messages: unknown[], comoJson: boolean) => {
      const corpo: any = { model: modelo, max_tokens: 4000, messages }
      // os modelos atuais da Anthropic não aceitam temperature; nos demais, 0 deixa a leitura estável
      if (!modelo.startsWith('anthropic/')) { corpo.temperature = 0; if (comoJson) corpo.response_format = { type: 'json_object' } }
      return fetch(url, {
        method: 'POST',
        headers: { Authorization: `Bearer ${chave}`, 'Content-Type': 'application/json', 'HTTP-Referer': 'https://plus.tatasushi.tech', 'X-Title': 'Tata Recrutamento' },
        body: JSON.stringify(corpo),
      })
    }

    const nomeArq = (String(arq.nome || 'consulta.pdf').replace(/[^\w.\- ]+/g, '_').slice(0, 120)) || 'consulta.pdf'
    const leitura = [
      { role: 'system', content: system },
      { role: 'user', content: [
        { type: 'text', text: `CANDIDATO: ${nome}\nLIMITE DO RESUMO: ${max} caracteres.\nDOCUMENTO: em anexo.` },
        { type: 'file', file: { filename: nomeArq, file_data: `data:application/pdf;base64,${conteudo}` } },
      ] },
    ]
    let modelo = preferido
    let r = await chamar(modelo, leitura, true)
    if (!r.ok && reserva !== preferido) {
      console.log(`processos-ia: modelo ${preferido} recusado (${r.status}): ${(await r.text()).slice(0, 300)} — tentando ${reserva}`)
      modelo = reserva
      r = await chamar(modelo, leitura, true)
    }
    if (!r.ok) { console.log(`processos-ia: falhou com ${modelo} (${r.status})`); return json({ error: 'A IA não respondeu (' + r.status + '). Tente de novo.' }, 502) }
    const out = await r.json()
    const usado = String(out.model || modelo)   // o que o provedor diz que respondeu (só para log e tela)
    let lido: any
    try { lido = lerJson(String(out.choices?.[0]?.message?.content ?? '')) }
    catch { return json({ error: 'A IA devolveu uma resposta que não deu para ler. Tente de novo.' }, 502) }

    // nada do que a IA devolve vai para a tela sem conferir: contagens inteiras, texto limpo e dentro do limite
    const tipos: Record<string, number> = {}
    TIPOS.forEach((k) => { const n = Math.floor(Number(lido?.tipos?.[k])); tipos[k] = Number.isFinite(n) && n > 0 ? Math.min(n, 999) : 0 })
    const total = TIPOS.reduce((s, k) => s + tipos[k], 0)
    const avisos: string[] = (Array.isArray(lido?.avisos) ? lido.avisos : []).map((t: any) => String(t || '').trim().slice(0, 240)).filter(Boolean).slice(0, 6)
    const doc = String(lido?.nome_no_documento || '').trim().slice(0, 120)
    if (doc && nome) {
      const tc = tokens(nome), td = new Set(tokens(doc))
      if (tc.length && !td.has(tc[0])) avisos.unshift(`O nome no PDF (${doc}) não parece ser o do candidato. Confira se é o arquivo certo.`)
    }

    if (!total) {
      // sem processo: só vira "Nada consta" se a leitura não levantou dúvida (PDF errado, ilegível, outra pessoa)
      console.log(`processos-ia: ${usado}, nenhum processo${avisos.length ? ', com avisos' : ''}`)
      if (avisos.length) return json({ ok: true, situacao: null, tipos, total: 0, resumo: '', avisos, modelo: usado })
      return json({ ok: true, situacao: 'Nada consta', tipos, total: 0, resumo: 'Nada Consta', avisos, modelo: usado })
    }

    let resumo = limparTexto(lido?.resumo)
    if (!resumo) return json({ error: 'A IA não escreveu o resumo. Tente de novo.' }, 502)
    if (resumo.length > max * 1.05) {
      // passou do limite: uma reescrita só do texto (barata, sem o PDF) antes de cortar
      const curto = await chamar(modelo, [
        { role: 'system', content: `Reescreva o resumo abaixo com no máximo ${max} caracteres contando os espaços. Mantenha a abertura, a numeração dos processos e a "Conclusão:", e as informações mais importantes (processos em andamento, criminais e trabalhistas). Não acrescente nada que não esteja no texto. Devolva só o texto, sem markdown.` },
        { role: 'user', content: resumo },
      ], false).catch(() => null)
      if (curto && curto.ok) {
        const t = limparTexto(String((await curto.json()).choices?.[0]?.message?.content ?? ''))
        if (t && t.length < resumo.length) resumo = t
      }
      resumo = cortar(resumo, max)
    }
    console.log(`processos-ia: ${usado}, ${total} processo(s), resumo ${resumo.length} caracteres`)
    return json({ ok: true, situacao: 'Sim', tipos, total, resumo, avisos, modelo: usado })
  } catch (e) {
    return json({ error: String((e as Error)?.message ?? e) }, 500)
  }
})
