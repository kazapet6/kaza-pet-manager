import { setTimeout as esperar } from 'node:timers/promises'

const env = process.env
const base = 'https://fdnjhnzigveoypdkdwkq.supabase.co/functions/v1/'
const consumo = env.WHATSAPP_WORKER_CONSUMO === 'true'
const despacho = env.WHATSAPP_WORKER_DESPACHO_PILOTO === 'true'
const jwt = env.WHATSAPP_WORKER_GATEWAY_JWT ?? ''
const segredoConsumo = env.WHATSAPP_CONSUMIDOR_PRODUCAO_SEGREDO ?? ''
const segredoDespacho = env.WHATSAPP_ENVIO_PRODUCAO_SEGREDO ?? ''
if (!consumo && !despacho) {
  console.log('Worker WhatsApp desativado.')
  process.exit(0)
}
if (!jwt || (consumo && segredoConsumo.length < 32) || (despacho && segredoDespacho.length < 32)) {
  throw new Error('Configuração do worker incompleta.')
}

const abortar = new AbortController()
process.once('SIGTERM', () => abortar.abort())
process.once('SIGINT', () => abortar.abort())

async function chamar(rota, segredo) {
  try {
    const resposta = await fetch(base + rota, {
      method: 'POST', redirect: 'error',
      signal: AbortSignal.any([abortar.signal, AbortSignal.timeout(35000)]),
      headers: { Authorization: 'Bearer ' + jwt, 'x-whatsapp-worker-secret': segredo },
    })
    console.log(JSON.stringify({ etapa: rota.split('?')[0], status: resposta.status, em: new Date().toISOString() }))
    await resposta.body?.cancel()
    return resposta.ok
  } catch {
    if (!abortar.signal.aborted) console.error('Ciclo do worker indisponível.')
    return false
  }
}

while (!abortar.signal.aborted) {
  const lido = !consumo || await chamar('consumidor-whatsapp-producao?acao=lote', segredoConsumo)
  const enviado = !despacho || (lido && await chamar('enviar-whatsapp-producao', segredoDespacho))
  try { await esperar(lido && enviado ? 5000 : 30000, undefined, { signal: abortar.signal }) } catch { break }
}
