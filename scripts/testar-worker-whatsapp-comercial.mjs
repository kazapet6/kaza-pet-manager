import assert from 'node:assert/strict'

globalThis.Deno = { serve() {}, env: { get() {} } }
const { criarWorkerComercial } = await import('../supabase/functions/whatsapp-comercial-worker/index.ts')
const ambiente = {
  SUPABASE_URL: 'https://fdnjhnzigveoypdkdwkq.supabase.co',
  SUPABASE_SERVICE_ROLE_KEY: 'simulada',
  WHATSAPP_PRODUCAO_META_TOKEN: 'simulado',
  WHATSAPP_PRODUCAO_EMPRESA: '10000000-0000-0000-0000-000000000001',
  WHATSAPP_PRODUCAO_UNIDADE: '10000000-0000-0000-0000-000000000002',
  WHATSAPP_PRODUCAO_OPERADOR: '10000000-0000-0000-0000-000000000003',
  WHATSAPP_PRODUCAO_WABA_ID: '123456',
  WHATSAPP_PRODUCAO_PHONE_NUMBER_ID: '234567',
}
const ticket = '10000000-0000-0000-0000-000000000004'
const reserva = '10000000-0000-0000-0000-000000000005'
const agradecimento = {
  kind: 'agradecimento', to: '5511900000000', waba: '123456', phone: '234567',
  texto: 'Obrigado!', contexto: 'wamid.sintetico', expira: new Date(Date.now() + 120_000).toISOString(),
}
const request = () => new Request('https://fixture.invalid', { method: 'POST', body: JSON.stringify({ ticket }) })

async function rodar({ autorizarTicket = true, revalidar = true, envio = agradecimento, respostaMeta = 'aceita' } = {}) {
  const chamadas = []
  let resultadoBanco
  const worker = criarWorkerComercial({ get: n => ambiente[n] }, async (url, opcoes) => {
    const rota = new URL(url).pathname.split('/').at(-1)
    chamadas.push(rota)
    if (rota === 'mensageria_comercial_reivindicar') return Response.json(autorizarTicket)
    if (rota === 'mensageria_comercial_reservar') return Response.json({ reserva, envio })
    if (rota === 'mensageria_comercial_revalidar') return Response.json(revalidar)
    if (rota === 'mensageria_finalizar_whatsapp_producao') {
      resultadoBanco = JSON.parse(opcoes.body).p_resultado
      return Response.json(true)
    }
    if (rota === 'messages') {
      if (respostaMeta === 'timeout') throw new DOMException('simulado', 'TimeoutError')
      return Response.json({ messaging_product: 'whatsapp', messages: [{ id: 'wamid.sintetico_enviado' }] })
    }
    assert.ok(['mensageria_reconciliar_whatsapp_producao', 'mensageria_processar_cliques_producao',
      'mensageria_lote_inbox_producao', 'mensageria_recuperar_whatsapp_producao'].includes(rota))
    return Response.json(null)
  })
  const resultado = await worker(request())
  return { status: resultado.status, chamadas, resultadoBanco }
}

const negado = await rodar({ autorizarTicket: false })
assert.equal(negado.status, 403)
assert.deepEqual(negado.chamadas, ['mensageria_comercial_reivindicar'])

const revogado = await rodar({ revalidar: false })
assert.equal(revogado.resultadoBanco, 'recusada')
assert.ok(revogado.chamadas.includes('mensageria_comercial_revalidar'))
assert.ok(!revogado.chamadas.includes('messages'))

const cobranca = await rodar({ envio: { ...agradecimento, kind: 'cobranca' } })
assert.equal(cobranca.resultadoBanco, 'recusada')
assert.ok(!cobranca.chamadas.includes('messages'))

const aceito = await rodar()
assert.equal(aceito.resultadoBanco, 'aceita')
assert.equal(aceito.chamadas.at(-3), 'mensageria_comercial_revalidar')
assert.equal(aceito.chamadas.at(-2), 'messages')

const incerto = await rodar({ respostaMeta: 'timeout' })
assert.equal(incerto.resultadoBanco, 'incerta')
console.log('PASS: ticket, revogação, ausência de cobrança, agradecimento simulado e transporte incerto')
