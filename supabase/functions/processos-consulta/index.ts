// processos-consulta — consulta os processos de um candidato pelo CPF na API v2 do Escavador, conta por tipo
// (Trabalhista, Cível, Criminal, Trânsito) e escreve o resumo no padrão da base, com o mesmo prompt do
// processos-ia (dp_rh.rec_processos_ia_config). Tudo é gravado em dp_rh.rec_processos_consultas.
//
// Chamada só pelo banco (pg_net), como as outras rotinas: POST …/processos-consulta?k=<portal_secret>
//   { id: <uuid da candidatura>, origem?: 'teste' | 'automatico', reusar?: true }
// automatico (gatilho trg_rec_processos_consulta, entrevista → "Aprovado para teste"): só roda com a ficha
//   "Não consultado"/vazia e grava o resultado nela (rec_processos_consulta_aplicar, marca 'escavador').
//   Se houver consulta do mesmo candidato nos últimos 60 dias, reaproveita (sem custo).
// teste: só registra em rec_processos_consultas; a ficha não é alterada.
// reusar: refaz contagem e resumo com os processos da última consulta gravada, sem chamar o Escavador
// (sem custo de crédito) — para quando a IA falhou ou o prompt mudou.
// Secrets: ESCAVADOR_API_TOKEN (token da API do Escavador); IA = os mesmos do processos-ia
//   (PROCESSOS_LLM_* → ESCALA_LLM_* → LLM_*).
import { createClient } from 'jsr:@supabase/supabase-js@2'

const supa = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
  auth: { persistSession: false },
})
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { 'Content-Type': 'application/json' } })
const env = (k: string) => Deno.env.get('PROCESSOS_LLM_' + k) || Deno.env.get('ESCALA_LLM_' + k) || Deno.env.get('LLM_' + k) || ''

const ESC = 'https://api.escavador.com/api/v2'
const MAX_PAGINAS = 3                        // 100 processos por página: até 300 por candidato
const TIPOS = ['trabalhista', 'civel', 'criminal', 'transito'] as const
type Tipo = typeof TIPOS[number]
const ROTULO: Record<Tipo, string> = { trabalhista: 'Trabalhista', civel: 'Cível', criminal: 'Criminal', transito: 'Trânsito' }

const sem = (s: unknown) => String(s ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase()
const PARTICULAS = new Set(['DE', 'DA', 'DO', 'DAS', 'DOS', 'E'])
const tokens = (s: string) => sem(s).split(/[^A-Z]+/).filter((w) => w.length > 1 && !PARTICULAS.has(w))
const mesmoNome = (a: string, b: string) => { const x = tokens(a).join(' '), y = tokens(b).join(' '); return !!x && x === y }

// tipo do processo pela capa: tribunal do trabalho → trabalhista; penal → criminal (crime de trânsito → trânsito); resto → cível
function tipoDe(f: any): Tipo {
  const capa = f?.capa || {}
  const sigla = sem(f?.sigla || f?.tribunal?.sigla)
  const txt = sem([capa.area, capa.classe, capa.classe_raiz?.nome, capa.classe_normalizada?.path_completo, capa.assunto,
    ...(capa.materias || []).map((m: any) => m?.nome), ...(capa.assuntos_normalizados || []).map((a: any) => a?.path_completo)].join(' | '))
  if (/TRANSITO/.test(txt) && /PENAL|CRIME|CRIMINAL/.test(txt)) return 'transito'
  if (/PENAL|CRIMINAL|CRIME|INQUERITO|TERMO CIRCUNSTANCIADO|CONTRAVEN/.test(txt)) return 'criminal'
  if (/^(TRT|TST)/.test(sigla) || /DIREITO DO TRABALHO|TRABALHISTA/.test(txt)) return 'trabalhista'
  return 'civel'
}

// CPF com os dígitos verificadores certos (pega erro de digitação antes de gastar crédito)
function cpfValido(c: string) {
  if (!/^\d{11}$/.test(c) || /^(\d)\1{10}$/.test(c)) return false
  const dv = (n: number) => { let s = 0; for (let i = 0; i < n; i++) s += Number(c[i]) * (n + 1 - i); const r = (s * 10) % 11; return r === 10 ? 0 : r }
  return dv(9) === Number(c[9]) && dv(10) === Number(c[10])
}

// o CPF é mesmo do candidato? compara com o nome que o Escavador achou para o CPF (e os outros nomes dele).
// Confere se o primeiro nome bate, ou se há 2 nomes em comum, ou 1 que não seja sobrenome muito comum
// (cobre nome social e cadastro abreviado). Sem nome para comparar, não bloqueia.
const SOBRENOMES_COMUNS = new Set(['SILVA', 'SANTOS', 'OLIVEIRA', 'SOUZA', 'SOUSA', 'RODRIGUES', 'FERREIRA', 'ALVES', 'PEREIRA',
  'LIMA', 'GOMES', 'COSTA', 'RIBEIRO', 'MARTINS', 'CARVALHO', 'ALMEIDA', 'LOPES', 'SOARES', 'FERNANDES', 'VIEIRA', 'BARBOSA',
  'ROCHA', 'DIAS', 'NASCIMENTO', 'ANDRADE', 'MOREIRA', 'NUNES', 'MARQUES', 'MACHADO', 'MENDES', 'FREITAS', 'CARDOSO', 'RAMOS',
  'GONCALVES', 'SANTANA', 'TEIXEIRA', 'ARAUJO', 'JESUS', 'MOURA', 'CAVALCANTE', 'CAVALCANTI', 'BATISTA', 'MONTEIRO'])
function nomeConfere(nome: string, variantes: string[]) {
  const a = tokens(nome)
  const vs = variantes.map(tokens).filter((b) => b.length)
  if (!a.length || !vs.length) return true
  return vs.some((b) => {
    if (a[0] === b[0]) return true
    const comuns = a.filter((t) => b.includes(t))
    return comuns.length >= 2 || (comuns.length === 1 && !SOBRENOMES_COMUNS.has(comuns[0]))
  })
}

// o candidato no processo: pelo CPF; sem CPF no tribunal, pelo nome completo
function participacao(it: any, cpf: string, nome: string) {
  const todos = (it?.fontes || []).flatMap((f: any) => f?.envolvidos || [])
  return todos.find((e: any) => String(e?.cpf || '').replace(/\D/g, '') === cpf)
    || todos.find((e: any) => e?.tipo_pessoa === 'FISICA' && e?.polo !== 'ADVOGADO' && mesmoNome(e?.nome, nome))
    || null
}

// alguns processos antigos vêm com ano de início impossível (ex.: 1000): vira "não informado"
const anoValido = (a: unknown) => { const n = Number(a); return n >= 1900 && n <= new Date().getFullYear() + 1 ? n : null }

// processo em forma enxuta: o que a IA precisa, sem número do processo, documentos nem nomes de pessoas físicas
function enxuto(it: any, cpf: string, nome: string) {
  const f = (it?.fontes || [])[0] || {}
  const capa = f.capa || {}
  const eu = participacao(it, cpf, nome)
  const papel = eu?.polo === 'ATIVO' ? 'parte autora' : eu?.polo === 'PASSIVO' ? 'parte ré' : eu ? 'outro (' + (eu.tipo_normalizado || eu.tipo || '?') + ')' : 'não identificado'
  const outros = (it?.fontes || []).flatMap((x: any) => x?.envolvidos || [])
    .filter((e: any) => e && e !== eu && e.polo !== 'ADVOGADO' && e.polo !== eu?.polo && (e.polo === 'ATIVO' || e.polo === 'PASSIVO'))
    .map((e: any) => e.tipo_pessoa === 'JURIDICA' ? String(e.nome || '').slice(0, 80) : 'uma pessoa física')
  const inativo = f.status_predito === 'INATIVO' || it?.fontes_tribunais_estao_arquivadas === true || !!capa.data_arquivamento
    || /BAIXAD|ARQUIVAD|EXTINT|ENCERRAD|TRANSITAD/.test(sem(capa.situacao))
  return {
    ano: anoValido(it?.ano_inicio),
    tribunal: f.sigla || f.tribunal?.sigla || null,
    grau: f.grau_formatado || null,
    tipo: tipoDe(f),
    classe: capa.classe_normalizada?.nome || capa.classe || null,
    assunto: capa.assunto_principal_normalizado?.nome || capa.assunto || null,
    papel,
    outra_parte: [...new Set(outros)].slice(0, 3),
    situacao: capa.situacao || null,
    status: f.status_predito === 'ATIVO' && !inativo ? 'em andamento' : inativo ? 'encerrado' : 'não informado',
    arquivado_em: capa.data_arquivamento || null,
    ultima_movimentacao: it?.data_ultima_movimentacao || null,
    valor_causa: capa.valor_causa?.valor_formatado || null,
    vinculo: it?.match_documento_por || null,
  }
}

async function escavador(url: string) {
  const r = await fetch(url, { headers: { Authorization: `Bearer ${Deno.env.get('ESCAVADOR_API_TOKEN')}`, 'X-Requested-With': 'XMLHttpRequest', Accept: 'application/json' } })
  const cred = Number(r.headers.get('Creditos-Utilizados') || 0) || 0
  let body: any = null
  try { body = await r.json() } catch { /* sem corpo */ }
  return { status: r.status, cred, body }
}

const limparTexto = (t: string) => String(t || '')
  .replace(/\r/g, '').replace(/\*\*|__/g, '').replace(/^#+\s*/gm, '')
  .split(/\n\s*\n/).map((p) => p.replace(/\s*\n\s*/g, ' ').replace(/[ \t]+/g, ' ').trim()).filter(Boolean).join('\n\n')
const cortar = (t: string, max: number) => {
  if (t.length <= max) return t
  const c = t.slice(0, max), i = Math.max(c.lastIndexOf('. '), c.lastIndexOf('.\n'))
  return (i > max * 0.6 ? c.slice(0, i + 1) : c.replace(/\s+\S*$/, '') + '…').trim()
}

async function resumir(ctx: any, nome: string, lista: any[], cont: Record<Tipo, number>, polos: { re: number; autora: number }) {
  const url = env('API_URL'), chave = env('API_KEY')
  if (!url || !chave) throw new Error('IA não configurada no servidor')
  const max = Math.min(4000, Math.max(300, Number(ctx?.max_chars) || 1200))
  // o prompt é o mesmo do leitor de PDF; aqui a fonte é o Escavador
  const system = String(ctx?.prompt || '').split('{MAX}').join(String(max)).replace(/Jusbrasil/g, 'Escavador')
  const total = TIPOS.reduce((s, k) => s + cont[k], 0)
  const user = [
    `CANDIDATO: ${nome}`,
    `LIMITE DO RESUMO: ${max} caracteres.`,
    'FONTE: consulta processual do Escavador pelo CPF, em dados estruturados (sem o texto das decisões).',
    `CONTAGEM JÁ FEITA (use exatamente estes números): total ${total}; trabalhista ${cont.trabalhista}, cível ${cont.civel}, criminal ${cont.criminal}, trânsito ${cont.transito}; ${polos.re} como parte ré e ${polos.autora} como parte autora.`,
    'ATENÇÃO: os dados não trazem o desfecho das decisões. Use "status", "situacao" e "arquivado_em" para dizer se está em andamento ou encerrado e não invente acordo, condenação, absolvição nem valores pagos. Processos com papel "outro" ou "não identificado" não entram na contagem; cite-os só se forem relevantes.',
    'DOCUMENTO (JSON, um item por processo):',
    JSON.stringify(lista),
    'FORMATO DA RESPOSTA (vale no lugar do formato JSON pedido acima, porque a contagem já está feita): responda só com o texto do resumo, em parágrafos separados por linha em branco, sem JSON, sem markdown e sem nenhum comentário antes ou depois.',
  ].join('\n')
  const preferido = String(ctx?.modelo || '') || Deno.env.get('PROCESSOS_LLM_MODEL') || Deno.env.get('ESCALA_LLM_MODEL') || 'anthropic/claude-opus-5.5'
  const reserva = Deno.env.get('LLM_MODEL') || 'openai/gpt-4o-mini'
  const chamar = (modelo: string) => {
    // os dados já vêm estruturados: raciocínio "low" deixa a maior parte dos tokens para o texto
    // (sem isso o modelo gastou o limite inteiro raciocinando num caso de 12 processos)
    const corpo: any = { model: modelo, max_tokens: 4000, reasoning: { effort: 'low' }, messages: [{ role: 'system', content: system }, { role: 'user', content: user }] }
    if (!modelo.startsWith('anthropic/')) { corpo.temperature = 0; delete corpo.reasoning }
    return fetch(url, {
      method: 'POST',
      headers: { Authorization: `Bearer ${chave}`, 'Content-Type': 'application/json', 'HTTP-Referer': 'https://plus.tatasushi.tech', 'X-Title': 'Tata Recrutamento' },
      body: JSON.stringify(corpo),
    })
  }
  let modelo = preferido
  let r = await chamar(modelo)
  if (!r.ok && reserva !== preferido) {
    console.log(`processos-consulta: modelo ${preferido} recusado (${r.status}): ${(await r.text()).slice(0, 300)} — tentando ${reserva}`)
    modelo = reserva
    r = await chamar(modelo)
  }
  if (!r.ok) throw new Error(`IA respondeu ${r.status} (${modelo}): ${(await r.text()).slice(0, 300)}`)
  const out = await r.json()
  const escolha = out.choices?.[0] || {}
  const fim = String(escolha.finish_reason || '')
  let txt = textoDoResumo(String(escolha.message?.content ?? ''))
  const usoIa = `tokens: ${out.usage?.completion_tokens ?? '?'}, raciocínio: ${out.usage?.completion_tokens_details?.reasoning_tokens ?? '?'}`
  console.log(`processos-consulta: IA ${modelo}, fim ${fim || '?'}, ${usoIa}`)
  if (!txt) throw new Error(`IA sem texto (fim: ${fim || '?'}, ${usoIa}, modelo: ${modelo})`)
  if (fim === 'length') { const i = txt.lastIndexOf('.'); if (i > 0) txt = txt.slice(0, i + 1) }   // cortado pelo limite: fecha na última frase
  let resumo = limparTexto(txt)
  if (resumo.length > max * 1.05) {
    // passou do limite: uma reescrita só do texto (barata) antes de cortar, para não perder a "Conclusão:"
    const curto = await fetch(url, {
      method: 'POST',
      headers: { Authorization: `Bearer ${chave}`, 'Content-Type': 'application/json', 'HTTP-Referer': 'https://plus.tatasushi.tech', 'X-Title': 'Tata Recrutamento' },
      body: JSON.stringify({
        model: modelo, max_tokens: 2000, ...(modelo.startsWith('anthropic/') ? { reasoning: { effort: 'low' } } : { temperature: 0 }),
        messages: [
          { role: 'system', content: `Reescreva o resumo abaixo com no máximo ${max} caracteres contando os espaços. Mantenha a abertura, a numeração dos processos e a "Conclusão:", e as informações mais importantes (processos em andamento, criminais e trabalhistas). Não acrescente nada que não esteja no texto. Devolva só o texto, sem markdown.` },
          { role: 'user', content: resumo },
        ],
      }),
    }).then((x) => x.ok ? x.json() : null).catch(() => null)
    const novo = limparTexto(String(curto?.choices?.[0]?.message?.content ?? ''))
    if (novo && novo.length < resumo.length) resumo = novo
  }
  return { resumo: cortar(resumo, max), modelo: String(out.model || modelo) }
}

// a resposta deve ser só o texto; se o modelo mandar o JSON do prompt mesmo assim, tira o campo "resumo"
function textoDoResumo(bruto: string) {
  const t = bruto.trim().replace(/^```(?:json|text)?\s*/i, '').replace(/\s*```$/, '').trim()
  if (!t.startsWith('{')) return t
  try { return String(JSON.parse(t.slice(0, t.lastIndexOf('}') + 1))?.resumo || '') } catch { /* JSON quebrado */ }
  const m = t.match(/"resumo"\s*:\s*"([\s\S]*?)"\s*(?:,\s*"[a-z_]+"\s*:|\}\s*$)/)
  return m ? m[1].replace(/\\n/g, '\n').replace(/\\"/g, '"') : ''
}

// impressão do CPF (não o CPF): a consulta só é reaproveitada se for do mesmo CPF
async function refCpf(cpf: string) {
  const h = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode('processos:' + cpf)))
  return Array.from(h.slice(0, 8)).map((b) => b.toString(16).padStart(2, '0')).join('')
}

Deno.serve(async (req) => {
  const k = new URL(req.url).searchParams.get('k')
  const { data: segredo } = await supa.schema('tata_plus').rpc('agente_segredo', { p_chave: 'portal_secret' })
  if (!segredo || k !== segredo) return json({ ok: false, erro: 'nao_autorizado' }, 401)

  const body = await req.json().catch(() => ({}))
  const id = String(body?.id || '')
  const origem = body?.origem === 'automatico' ? 'automatico' : 'teste'
  const automatico = origem === 'automatico'
  if (!/^[0-9a-f-]{36}$/i.test(id)) return json({ ok: false, erro: 'informe a candidatura' }, 400)
  const reg: any = { candidatura_id: id, origem, ok: false }
  const gravar = async () => {
    const { data, error } = await supa.rpc('rec_processos_consulta_gravar', { p: reg })
    if (error) console.log('processos-consulta: falha ao gravar', error.message)
    return data
  }
  // não deu para consultar/preencher: registra e, na automática, deixa o motivo no resumo da ficha ("Não consultado")
  const falhou = async (erro: string, motivo: string, status = 200) => {
    reg.ok = false; reg.erro = erro
    if (automatico) {
      const { error: merr } = await supa.rpc('rec_processos_consulta_motivo', { p_id: id, p_motivo: motivo })
      if (merr) console.log('processos-consulta: falha ao gravar o motivo', merr.message)
    }
    await gravar()
    console.log(`processos-consulta: ${origem}, não concluída: ${erro.slice(0, 120)}`)
    return json({ ok: false, erro }, status)
  }

  try {
    const { data: ctx, error: cerr } = await supa.rpc('rec_processos_consulta_dados', { p_id: id })
    if (cerr) { reg.erro = cerr.message; await gravar(); return json({ ok: false, erro: cerr.message }, 400) }
    // o RH preencheu a ficha antes da consulta começar: nada a fazer (e nada a pagar)
    if (automatico && ctx?.sem_consulta !== true) return json({ ok: false, pulado: 'ficha já preenchida' })
    const nome = String(ctx?.nome || ''), cpf = String(ctx?.cpf || '')
    if (!cpf) return falhou('CPF ausente', 'Sem CPF: a consulta automática não foi feita. Cadastre o CPF e salve que ela roda de novo.')
    if (!cpfValido(cpf)) return falhou('CPF inválido', 'CPF inválido: a consulta automática não foi feita. Corrija o CPF e salve que ela roda de novo.')
    const ref = await refCpf(cpf)

    let lista: any[], lidos: number, quantidade: number | null, creditos = 0, paginas = 0
    const ultima = ctx?.ultima
    const temDados = Array.isArray(ultima?.dados?.processos)
    const recente = !!ultima?.criado_em && Date.now() - Date.parse(ultima.criado_em) < 60 * 864e5
    // automática: reaproveita só consulta recente do MESMO CPF (CPF corrigido = consulta nova)
    const reusar = temDados && (body?.reusar === true || (automatico && recente && ultima?.dados?.cpf_ref === ref))
    if (body?.reusar === true && !temDados) { reg.erro = 'nenhuma consulta anterior para reaproveitar'; await gravar(); return json({ ok: false, erro: reg.erro }) }
    if (reusar) {
      // sem nova consulta: os processos da última consulta paga, com a contagem e o resumo refeitos
      lista = ultima.dados.processos.map((p: any) => ({ ...p, ano: anoValido(p?.ano) }))
      lidos = lista.length; quantidade = ultima.quantidade_api ?? lidos
      reg.creditos_centavos = 0; reg.quantidade_api = quantidade
    } else {
      if (!Deno.env.get('ESCAVADOR_API_TOKEN')) return falhou('ESCAVADOR_API_TOKEN não configurado', 'Falha na consulta automática: o Escavador não está configurado. Consulte pelo Jusbrasil.', 500)
      // consulta pelo CPF, seguindo as páginas (cursor em links.next)
      let url: string | null = `${ESC}/envolvido/processos?` + new URLSearchParams({ cpf_cnpj: cpf, limit: '100' })
      const itens: any[] = []
      let status = 0
      quantidade = null
      while (url && paginas < MAX_PAGINAS) {
        const r = await escavador(url); paginas++; creditos += r.cred; status = r.status
        if (r.status === 404) { quantidade = 0; break }            // envolvido não encontrado = nenhum processo
        if (r.status !== 200) {
          reg.http_status = r.status; reg.creditos_centavos = creditos
          return falhou('Escavador respondeu ' + r.status + ': ' + JSON.stringify(r.body).slice(0, 300),
            'Falha na consulta automática: ' + (r.status === 402 ? 'Escavador sem saldo' : r.status === 422 ? 'o Escavador recusou o CPF' : 'o Escavador não respondeu (' + r.status + ')') + '. Consulte pelo Jusbrasil.')
        }
        const enc = r.body?.envolvido_encontrado
        if (paginas === 1 && enc) {
          // CPF de outra pessoa (erro de digitação que passou nos dígitos): não lança processos de terceiros na ficha
          const variantes = [enc.nome, ...((enc.outros_nomes || []) as any[]).map((o) => typeof o === 'string' ? o : o?.nome)].filter(Boolean).map(String)
          if (!nomeConfere(nome, variantes)) {
            reg.http_status = r.status; reg.creditos_centavos = creditos; reg.quantidade_api = enc.quantidade_processos ?? null
            reg.dados = { divergente: true, cpf_ref: ref, paginas }          // sem os processos: são de outra pessoa
            return falhou('CPF divergente: o nome do CPF no Escavador não confere com o do candidato',
              'CPF divergente: no Escavador este CPF é de outra pessoa, por isso os processos não foram lançados. Confira o CPF e salve que a consulta roda de novo.')
          }
        }
        quantidade = enc?.quantidade_processos ?? quantidade
        itens.push(...(r.body?.items || []))
        url = r.body?.links?.next || null
      }
      reg.http_status = status; reg.creditos_centavos = creditos; reg.quantidade_api = quantidade ?? itens.length
      lista = itens.map((it) => enxuto(it, cpf, nome))
      lidos = itens.length
    }

    const cont: Record<Tipo, number> = { trabalhista: 0, civel: 0, criminal: 0, transito: 0 }
    const polos = { re: 0, autora: 0 }
    lista.forEach((p) => {
      if (p.papel !== 'parte autora' && p.papel !== 'parte ré') return
      cont[p.tipo]++
      if (p.papel === 'parte ré') polos.re++; else polos.autora++
    })
    const total = TIPOS.reduce((s, t) => s + cont[t], 0)
    reg.tipos = cont
    // gravado antes da IA: se ela falhar, a próxima tentativa reaproveita sem pagar de novo
    reg.dados = reusar
      ? { ...ultima.dados, reuso_de: ultima.id, processos: lista }
      : { paginas, cpf_ref: ref, nao_lidos: Math.max(0, (quantidade ?? 0) - lidos), processos: lista }

    if (!total) {
      reg.processos = 'Nada consta'; reg.resumo = 'Nada Consta'; reg.ok = true
    } else {
      reg.processos = 'Sim: ' + TIPOS.filter((t) => cont[t] > 0).map((t) => `${ROTULO[t]} (${cont[t]})`).join(', ')
      const ia = await resumir(ctx, nome, lista, cont, polos)
      reg.resumo = ia.resumo; reg.modelo = ia.modelo; reg.ok = !!ia.resumo
      if (!ia.resumo) throw new Error('IA sem texto')
    }
    if (automatico) {
      // grava na ficha só se ela continua sem consulta (o banco confere de novo)
      const { data: ap, error: aerr } = await supa.rpc('rec_processos_consulta_aplicar', { p_id: id, p_processos: reg.processos, p_resumo: reg.resumo })
      reg.aplicado = ap === true
      if (aerr) reg.erro = 'falha ao gravar na ficha: ' + aerr.message
      else if (!reg.aplicado) reg.erro = 'ficha preenchida pelo RH durante a consulta: resultado não aplicado'
    }
    const linha = await gravar()
    console.log(`processos-consulta: ${origem}${reusar ? ' (reuso)' : ''}, ${lidos} processo(s) lidos, ${total} contados, ${creditos} centavos, aplicado: ${!!reg.aplicado}`)
    return json({ ok: reg.ok, linha, processos: reg.processos, creditos, aplicado: !!reg.aplicado })
  } catch (e) {
    const msg = String((e as Error)?.message ?? e)
    return falhou(msg, 'Falha na consulta automática: ' + (/^IA /.test(msg) ? 'a IA não escreveu o resumo' : 'erro no sistema') +
      '. Marque de novo "Aprovado para teste" para tentar outra vez (sem novo custo) ou consulte pelo Jusbrasil.', 500)
  }
})
