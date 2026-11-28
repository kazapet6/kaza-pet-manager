import assert from 'node:assert/strict'
import { criarEnvioProducao } from './handler.ts'
import { enviarMeta } from '../_shared/whatsapp-producao/transporte.ts'

const id = '00000000-0000-4000-8000-000000000001'
const env: Record<string,string> = {
  SUPABASE_URL: 'https://fdnjhnzigveoypdkdwkq.supabase.co',
  SUPABASE_SERVICE_ROLE_KEY: 'fixture',
  WHATSAPP_PRODUCAO_META_TOKEN: 'fixture',
  WHATSAPP_PRODUCAO_EMPRESA: id,
  WHATSAPP_PRODUCAO_UNIDADE: id,
  WHATSAPP_PRODUCAO_WABA_ID: '12345',
  WHATSAPP_PRODUCAO_PHONE_NUMBER_ID: '67890',
  WHATSAPP_PRODUCAO_TESTE_E164: '+5511987654321',
  WHATSAPP_ENVIO_PRODUCAO_SEGREDO: 'x'.repeat(32),
  WHATSAPP_ENVIO_PRODUCAO_EXPIRA_EM: new Date(Date.now() + 60_000).toISOString(),
}
let post = 0
let finalizacao: unknown
const rede: typeof fetch = async (input, init) => {
  const url = String(input)
  if (url.includes('/phone_numbers?')) return Response.json({ data: [{ id: '67890' }] })
  if (url.includes('/message_templates?')) return Response.json({ data: [{ name: 'kaza_confirmacao_agendamento', language: 'pt_BR' }] })
  if (url.endsWith('/mensageria_reservar_whatsapp_producao')) return Response.json({
    reserva: id, envio: { kind: 'agradecimento', to: '5511987654321', texto: 'Obrigado!', contexto: 'wamid.clique', expira: env.WHATSAPP_ENVIO_PRODUCAO_EXPIRA_EM },
  })
  if (url.endsWith('/messages')) {
    post++
    assert.equal(JSON.parse(String(init?.body)).biz_opaque_callback_data, id)
    assert.equal(JSON.parse(String(init?.body)).context.message_id, 'wamid.clique')
    return Response.json({ messaging_product: 'whatsapp', messages: [{ id: 'wamid.teste' }] })
  }
  if (url.endsWith('/mensageria_finalizar_whatsapp_producao')) finalizacao = JSON.parse(String(init?.body))
  return Response.json(true)
}
const request = () => new Request('https://fixture.invalid', { method: 'POST', headers: { 'x-whatsapp-worker-secret': env.WHATSAPP_ENVIO_PRODUCAO_SEGREDO } })
const handler = criarEnvioProducao({ get: k => env[k] }, rede)
assert.equal((await handler(request())).status,503)
assert.equal(post,0)
env.WHATSAPP_ENVIO_PRODUCAO_PILOTO = 'true'
assert.deepEqual(await (await handler(request())).json(), { estado: 'aceita' })
assert.equal(post,1)
assert.deepEqual(finalizacao,{ p_empresa:id,p_unidade:id,p_reserva:id,p_resultado:'aceita',p_wamid:'wamid.teste' })
assert.equal((await enviarMeta('https://fixture.invalid','fixture',{},async () => { throw new Error('timeout') })).estado,'incerta')
assert.equal((await enviarMeta('https://fixture.invalid','fixture',{},async () => Response.json({},{ status:400 }))).estado,'recusada')
assert.equal((await enviarMeta('https://fixture.invalid','fixture',{},async () => Response.json({},{ status:429 }))).estado,'limitada')
assert.equal((await enviarMeta('https://fixture.invalid','fixture',{},async () => Response.json({}))).estado,'incerta')
console.log('TRANSPORTE PROD PASS — rede simulada')
