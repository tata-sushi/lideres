// processos-ia — DESATIVADA. O leitor de PDF com IA saiu do modal de Recrutamento › Processos.
// A consulta processual é automática (edge function processos-consulta, Escavador) e o recrutador
// ainda pode preencher a ficha à mão. Esta função só responde 410 até ser apagada no painel do Supabase.

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}

Deno.serve((req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  return new Response(JSON.stringify({ error: 'Leitor de PDF desativado.' }), {
    status: 410,
    headers: { ...cors, 'Content-Type': 'application/json' },
  })
})
