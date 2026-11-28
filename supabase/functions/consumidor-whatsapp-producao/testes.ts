import assert from 'node:assert/strict'
import { criarConsumidorProducao } from './handler.ts'
import { prepararConviteProducao } from '../_shared/whatsapp-producao/convite.ts'

const id = '00000000-0000-4000-8000-000000000001'
const env: Record<string, string> = {
  SUPABASE_URL: 'https://fdnjhnzigveoypdkdwkq.supabase.co',
  SUPABASE_SERVICE_ROLE_KEY: 'fixture',
  WHATSAPP_CONSUMIDOR_PRODUCAO_SEGREDO: 's'.repeat(32),
  WHATSAPP_PRODUCAO_WABA_ID: '12345',
  WHATSAPP_PRODUCAO_PHONE_NUMBER_ID: '67890',
}
const chamadas: Array<{ url: string; corpo: unknown }> = []
const fetchSimulado: typeof fetch = async (input, init) => {
  chamadas.push({ url: String(input), corpo: JSON.parse(String(init?.body)) })
  return Response.json('processado')
}
const handler = () => criarConsumidorProducao({ get: (nome) => env[nome] }, fetchSimulado)
const req = (item = id, segredo = env.WHATSAPP_CONSUMIDOR_PRODUCAO_SEGREDO) =>
  new Request(`https://worker.invalid/consumir?item=${item}&p_waba=00000`, {
    method: 'POST', headers: { 'x-whatsapp-worker-secret': segredo },
  })

assert.equal((await handler()(req())).status, 503)
env.WHATSAPP_CONSUMIDOR_PRODUCAO_MANUAL = 'true'
const url = env.SUPABASE_URL
env.SUPABASE_URL = 'https://jgtctzqieyorhvqxjbpk.supabase.co'
assert.equal((await handler()(req())).status, 503)
env.SUPABASE_URL = url
assert.equal((await handler()(req(id, 'errado'))).status, 403)
assert.equal((await handler()(req('inválido'))).status, 400)
assert.equal(chamadas.length, 0)
assert.equal(await (await handler()(req())).json(), 'processado')
assert.deepEqual(chamadas, [{
  url: url + '/rest/v1/rpc/mensageria_consumir_webhook_producao',
  corpo: { p_item: id, p_waba: '12345', p_phone: '67890', p_reprocessar: false },
}])

const modelo = {
  name: 'kaza_confirmacao_agendamento', language: 'pt_BR', category: 'UTILITY', status: 'APPROVED',
  components: [
    { type: 'BODY', text: '{{1}} {{2}} {{3}} {{4}}' },
    { type: 'BUTTONS', buttons: [{ type: 'QUICK_REPLY', text: 'Confirmar' }, { type: 'QUICK_REPLY', text: 'Remarcar' }] },
  ],
}
const numero = '+5511987654321'
const valores = { tutor: 'Tutor', pet: 'Pet', data: '28/11', hora: '10:00' }
const convite = await prepararConviteProducao(modelo, numero, numero, valores)
assert.equal(convite.corpoApi.template.components.length, 3)
assert.notEqual(convite.hashConfirmar, convite.hashRemarcar)
await assert.rejects(prepararConviteProducao({ ...modelo, status: 'PENDING' }, numero, numero, valores))
await assert.rejects(prepararConviteProducao(modelo, numero, '+5511987654322', valores))
console.log('CONSUMIDOR E TEMPLATE DE PRODUÇÃO — PASS')
