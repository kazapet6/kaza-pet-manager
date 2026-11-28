import assert from 'node:assert/strict'
import { criarEnvioProducao } from './handler.ts'

const id = '00000000-0000-4000-8000-000000000001'
const vars: Record<string, string> = {
  SUPABASE_URL: 'https://fdnjhnzigveoypdkdwkq.supabase.co',
  SUPABASE_SERVICE_ROLE_KEY: 'fixture',
  WHATSAPP_PRODUCAO_META_TOKEN: 'fixture',
  WHATSAPP_PRODUCAO_EMPRESA: id, WHATSAPP_PRODUCAO_UNIDADE: id,
  WHATSAPP_PRODUCAO_WABA_ID: '12345', WHATSAPP_PRODUCAO_PHONE_NUMBER_ID: '67890',
  WHATSAPP_PRODUCAO_TESTE_E164: '+5511987654321', WHATSAPP_ENVIO_PRODUCAO_SEGREDO: 'k'.repeat(32),
  WHATSAPP_ENVIO_PRODUCAO_EXPIRA_EM: new Date(Date.now() + 60000).toISOString(),
  WHATSAPP_ENVIO_PRODUCAO_PILOTO: 'true', WHATSAPP_COBRANCA_PRODUCAO_PILOTO: 'true',
}
const eventos: string[] = []
let quitada = true
let aprovado = true
let quitarDepoisDaLeitura = false
const simulado: typeof fetch = async (input, init) => {
  const url = String(input)
  if (url.includes('phone_numbers?')) return Response.json({ data: [{ id: '67890' }] })
  if (url.includes('name=kaza_confirmacao_agendamento&')) return Response.json({
    data: [{ name: 'kaza_confirmacao_agendamento', language: 'pt_BR' }],
  })
  if (url.includes('name=kaza_aviso&')) return Response.json({
    data: [{ name: 'kaza_aviso', language: 'pt_BR', status: aprovado ? 'APPROVED' : 'PENDING', category: 'UTILITY',
      components: [{ type: 'BODY', text: 'Saldo {{1}} para {{2}}.' }] }],
  })
  if (url.endsWith('/mensageria_reservar_whatsapp_producao')) {
    return Response.json({ reserva: id, envio: { kind: 'cobranca', to: '5511987654321', template: 'kaza_aviso' } })
  }
  if (url.endsWith('/mensageria_revalidar_cobranca_producao')) {
    eventos.push('saldo')
    const leitura = Response.json(quitada ? null : { template: 'kaza_aviso', modelo: 'Saldo {{VALOR_EM_ABERTO}} para {{NOME_TUTOR}}.',
      variaveis: { VALOR_EM_ABERTO: 'R$ 60,00', NOME_TUTOR: 'Tutor' } })
    if (quitarDepoisDaLeitura) { quitada = true; eventos.push('pagamento') }
    return leitura
  }
  if (url.endsWith('/mensageria_cancelar_cobranca_producao')) eventos.push('cancelar')
  if (url.endsWith('/messages')) {
    eventos.push('post')
    assert.deepEqual(JSON.parse(String(init?.body)).template.components[0].parameters,
      [{ type: 'text', text: 'R$ 60,00' }, { type: 'text', text: 'Tutor' }])
    return Response.json({ messaging_product: 'whatsapp', messages: [{ id: 'wamid.aceita' }] })
  }
  return Response.json(true)
}
const executar = () => criarEnvioProducao({ get: k => vars[k] }, simulado)(
  new Request('https://fixture.invalid', { method: 'POST', headers: { 'x-whatsapp-worker-secret': vars.WHATSAPP_ENVIO_PRODUCAO_SEGREDO } }),
)
assert.equal((await (await executar()).json()).estado, 'cancelada')
assert.deepEqual(eventos.splice(0), ['saldo','cancelar'])
quitada = false
aprovado = false
assert.equal((await (await executar()).json()).estado, 'recusada')
assert.deepEqual(eventos.splice(0), [])
aprovado = true
assert.equal((await (await executar()).json()).estado, 'aceita')
assert.deepEqual(eventos.splice(0), ['saldo','post'])
quitarDepoisDaLeitura = true
assert.equal((await (await executar()).json()).estado, 'aceita')
assert.deepEqual(eventos, ['saldo','pagamento','post'])
console.log('CORRIDA REPRODUZIDA — pagamento após a leitura pode preceder o POST simulado')
console.log('COBRANÇA EDGE PASS — template Meta, saldo e supressão; rede simulada')
