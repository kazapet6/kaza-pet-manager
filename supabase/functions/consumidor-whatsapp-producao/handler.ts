const projeto = 'https://fdnjhnzigveoypdkdwkq.supabase.co'
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const idMeta = /^[0-9]{5,32}$/
const encoder = new TextEncoder()

async function confereSegredo(recebido: string, esperado: string) {
  const hashes = await Promise.all([recebido, esperado].map(
    (valor) => crypto.subtle.digest('SHA-256', encoder.encode(valor)),
  ))
  const [a, b] = hashes.map((hash) => new Uint8Array(hash))
  return a.reduce((dif, byte, i) => dif | (byte ^ b[i]), 0) === 0
}

export function criarConsumidorProducao(env: { get(nome: string): string | undefined }, fetchImpl = fetch) {
  const ativo = env.get('WHATSAPP_CONSUMIDOR_PRODUCAO_MANUAL') === 'true'
  const segredo = env.get('WHATSAPP_CONSUMIDOR_PRODUCAO_SEGREDO') ?? ''
  const chave = env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
  const waba = env.get('WHATSAPP_PRODUCAO_WABA_ID') ?? ''
  const phone = env.get('WHATSAPP_PRODUCAO_PHONE_NUMBER_ID') ?? ''
  const configurado = env.get('SUPABASE_URL') === projeto && segredo.length >= 32 &&
    chave.length > 0 && idMeta.test(waba) && idMeta.test(phone)

  return async (req: Request) => {
    if (!ativo || !configurado) return Response.json({ codigo: 'INDISPONIVEL' }, { status: 503 })
    if (req.method !== 'POST') return Response.json({ codigo: 'METODO' }, { status: 405 })
    const credencial = req.headers.get('x-whatsapp-worker-secret') ?? ''
    if (credencial.length > 256 || !await confereSegredo(credencial, segredo)) {
      return Response.json({ codigo: 'NAO_AUTORIZADO' }, { status: 403 })
    }

    // Um UUID na URL evita ler corpos arbitrários. WABA e telefone vêm da configuração.
    const params = new URL(req.url).searchParams
    const acao = params.get('acao') ?? 'processar'
    const item = params.get('item')
    if (!['processar', 'reprocessar', 'metricas'].includes(acao) ||
      (acao !== 'metricas' && (!item || !uuid.test(item)))) {
      return Response.json({ codigo: 'ENTRADA_INVALIDA' }, { status: 400 })
    }

    const metricas = acao === 'metricas'
    const rpc = metricas ? 'mensageria_metricas_webhook_producao' : 'mensageria_consumir_webhook_producao'
    try {
      const resposta = await fetchImpl(`${projeto}/rest/v1/rpc/${rpc}`, {
        method: 'POST',
        headers: { apikey: chave, Authorization: `Bearer ${chave}`, 'Content-Type': 'application/json' },
        body: JSON.stringify(metricas ? {} : { p_item: item, p_waba: waba, p_phone: phone, p_reprocessar: acao === 'reprocessar' }),
        signal: AbortSignal.timeout(8000),
      })
      if (resposta.ok) return Response.json(await resposta.json())
    } catch {
      // A resposta externa pode conter dados operacionais. Devolve apenas um código estável.
    }
    return Response.json({ codigo: 'CONSUMO_INDISPONIVEL' }, { status: 502 })
  }
}
