import assert from 'node:assert/strict'
import { criarConsumidorEventos } from '../supabase/functions/mensageria-consumir-eventos/handler.ts'
import { criarConsultaTemplates } from '../supabase/functions/mensageria-templates-meta/handler.ts'
import { conferirTemplate, prepararCorpoMeta } from '../supabase/functions/_shared/whatsapp-eventos/templates.ts'

const empresa = '10000000-0000-0000-0000-000000000011'
const unidade = '10000000-0000-0000-0000-000000000021'
const reserva = '10000000-0000-0000-0000-000000000001'
const values = {
  SUPABASE_URL: 'https://fdnjhnzigveoypdkdwkq.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'fixture',
  SUPABASE_ANON_KEY: 'fixture', WHATSAPP_PRODUCAO_META_TOKEN: 'fixture', WHATSAPP_OUTBOX_EVENTOS_ATIVO: 'true',
  WHATSAPP_PRODUCAO_EMPRESA: empresa, WHATSAPP_PRODUCAO_UNIDADE: unidade, WHATSAPP_PRODUCAO_WABA_ID: '123456',
  WHATSAPP_PRODUCAO_PHONE_NUMBER_ID: '234567', WHATSAPP_OUTBOX_EVENTOS_SEGREDO: 'x'.repeat(32),
}
const fixture = { id: '345678', nome: 'novo_agendamento', idioma: 'pt_BR', corpo: 'Olá, {{1}}.', tags: ['NOME_TUTOR'] }
const meta = { id: fixture.id, name: fixture.nome, language: fixture.idioma, status: 'APPROVED', category: 'UTILITY',
  parameter_format: 'POSITIONAL', components: [{ type: 'BODY', text: fixture.corpo }] }

assert.deepEqual(prepararCorpoMeta('Olá, {{NOME_TUTOR}}.', ['NOME_TUTOR']), { corpo: fixture.corpo, tags: fixture.tags })
assert.throws(() => prepararCorpoMeta('{{PENDENTE}}', ['NOME_TUTOR']), /TAG_INCOMPATIVEL/)
assert.equal(conferirTemplate(meta, fixture), true)
assert.equal(conferirTemplate({ ...meta, parameter_format: 'NAMED' }, fixture), false)
assert.equal(conferirTemplate({ ...meta, components: [...meta.components, { type: 'BUTTONS' }] }, fixture), false)

async function rodar({ aprovado = true, autoriza = true, ativo = true, retorno = 'aceito', valor = 'Tutor sintético' } = {}) {
  const chamadas = []
  const env = { get: n => n === 'WHATSAPP_OUTBOX_EVENTOS_ATIVO' ? String(ativo) : values[n] }
  const handler = criarConsumidorEventos(env, async (url, opcoes) => {
    const u = new URL(url)
    if (u.hostname.includes('supabase')) {
      const p = JSON.parse(opcoes.body)
      chamadas.push(p.p_acao)
      if (p.p_acao === 'reservar') return Response.json({ reserva })
      if (p.p_acao === 'preparar') return Response.json({ ...fixture, reserva, to: '5511900000000',
        snapshot: { NOME_TUTOR: valor }, prova: 'prova-dados' })
      if (p.p_acao === 'autorizar') {
        assert.equal(p.p_wamid, 'prova-dados')
        return Response.json(autoriza ? { reserva } : null)
      }
      return Response.json(null)
    }
    if (u.pathname.endsWith('/message_templates')) {
      chamadas.push('meta:templates')
      return Response.json({ data: [{ ...meta, status: aprovado ? 'APPROVED' : 'PENDING' }] })
    }
    assert.ok(u.pathname.endsWith('/messages'))
    chamadas.push('meta:post')
    const body = JSON.parse(opcoes.body)
    assert.equal(body.biz_opaque_callback_data, 'kaza-evento:' + reserva)
    assert.equal(body.template.components[0].parameters[0].text, 'Tutor sintético')
    if (retorno === 'incerto') throw new DOMException('timeout', 'TimeoutError')
    if (retorno === 'limitada') return new Response(null, { status: 429 })
    return Response.json({ messaging_product: 'whatsapp', messages: [{ id: 'wamid.sintetico_teste' }] })
  })
  const r = await handler(new Request('https://fixture.invalid', { method: 'POST',
    headers: { 'x-whatsapp-worker-secret': values.WHATSAPP_OUTBOX_EVENTOS_SEGREDO } }))
  return { chamadas, estado: (await r.json()).estado }
}
assert.deepEqual((await rodar({ ativo: false })).chamadas, [])
for (const caso of [{ aprovado: false }, { autoriza: false }, { valor: null }]) {
  assert.ok(!(await rodar(caso)).chamadas.includes('meta:post'))
}
assert.deepEqual((await rodar()).chamadas.slice(-3), ['autorizar', 'meta:post', 'aceita'])
assert.equal((await rodar({ retorno: 'incerto' })).chamadas.at(-1), 'incerta')
assert.equal((await rodar({ retorno: 'limitada' })).chamadas.at(-1), 'limitada')

let consulta = false
let permitido = false
const leitura = criarConsultaTemplates({ get: n => values[n] }, async (url, opcoes) => {
  if (url.includes('supabase.co')) return Response.json(permitido ? [{ empresa_id: empresa, unidade_id: unidade }] : [])
  consulta = true
  assert.equal(new URL(url).searchParams.get('after'), 'cursor_2')
  assert.equal(opcoes.method, undefined)
  return Response.json({ data: [meta], paging: { next: 'https://ignorado.invalid', cursors: { after: 'cursor_3' } } })
})
const req = (origin = 'https://app.kazapetcare.com.br') => new Request('https://fixture.invalid', {
  method: 'POST', headers: { origin, authorization: 'Bearer token.fixture' },
  body: JSON.stringify({ empresa, unidade, pagina: 'cursor_2' }),
})
assert.equal((await leitura(req('https://origem.invalid'))).status, 403)
assert.equal((await leitura(req())).status, 403)
assert.equal(consulta, false)
permitido = true
const data = await (await leitura(req())).json()
assert.equal(data.templates[0].status, 'APPROVED')
assert.equal(data.proxima, 'cursor_3')
console.log('PASS: templates Meta, escopo administrativo, gate fechado, consentimento antes do POST, aceitação, limite e transporte incerto')

const nomeCandidato = 'kaza_comprovante_agendamento_v1'
const reqSubmeter = (extras = {}) => new Request('https://fixture.invalid', {
  method: 'POST', headers: { origin: 'https://app.kazapetcare.com.br', authorization: 'Bearer token.fixture' },
  body: JSON.stringify({ empresa, unidade, acao: 'submeter', nome: nomeCandidato, revisado: true, ...extras }),
})
let existeModelo = false
let postagens = 0
const submissao = criarConsultaTemplates({ get: n => values[n] }, async (url, opcoes) => {
  if (url.includes('supabase.co')) return Response.json(permitido ? [{ empresa_id: empresa, unidade_id: unidade }] : [])
  const destino = new URL(url)
  assert.equal(destino.pathname, '/v27.0/123456/message_templates')
  if (opcoes.method !== 'POST') {
    assert.equal(destino.searchParams.get('name'), nomeCandidato)
    return Response.json({ data: existeModelo ? [{ ...meta, name: nomeCandidato }] : [] })
  }
  postagens++
  assert.deepEqual(JSON.parse(opcoes.body), {
    name: nomeCandidato, language: 'pt_BR', category: 'UTILITY', parameter_format: 'POSITIONAL',
    components: [{ type: 'BODY', text: 'Olá, {{1}}. Registramos o agendamento de {{2}} para {{3}}. Equipe Kaza Pet Care.',
      example: { body_text: [['Alex', 'Pipoca', '15/12/2026']] } }],
  })
  existeModelo = true
  return Response.json({ id: '1234567', status: 'PENDING' })
})
permitido = false
assert.equal((await submissao(reqSubmeter())).status, 403)
permitido = true
assert.equal((await submissao(reqSubmeter({ revisado: false }))).status, 400)
assert.equal((await submissao(reqSubmeter({ nome: 'kaza_confirmacao_agendamento' }))).status, 400)
assert.equal(postagens, 0)
const primeiro = await submissao(reqSubmeter())
assert.equal(primeiro.status, 201)
assert.equal((await primeiro.json()).template.status, 'PENDING')
const repeticao = await (await submissao(reqSubmeter())).json()
assert.equal(repeticao.existente, true)
assert.equal(repeticao.template.status, 'APPROVED')
assert.equal(postagens, 1)
console.log('PASS: revisão obrigatória, quatro modelos permitidos, POST de criação e consulta de repetição')

const versaoEditorial = '10000000-0000-0000-0000-000000000101'
const idSubmissao = '10000000-0000-0000-0000-000000000201'
const nomeEditorial = 'kaza_editor_' + versaoEditorial.replaceAll('-', '')
let reservado = false
let metaResult = null
let postsEditoriais = 0
let ativacoes = 0
let comercialLiberado = false
const editorial = criarConsultaTemplates({
  get: n => ['WHATSAPP_OUTBOX_EVENTOS_ATIVO','WHATSAPP_OUTBOX_EVENTOS_LIBERAR_ADMIN'].includes(n) ? String(comercialLiberado) : values[n],
}, async (url, opcoes) => {
  const destino = new URL(url)
  if (destino.hostname.includes('supabase')) {
    const rpc = destino.pathname.split('/').at(-1)
    const p = JSON.parse(opcoes.body)
    if (rpc === 'mensageria_editor_unidades_producao') return Response.json([{ empresa_id: empresa, unidade_id: unidade }])
    if (rpc === 'mensageria_modelos_meta_leitura') {
      assert.equal(opcoes.headers.Authorization, 'Bearer token.fixture')
      return Response.json({ id: versaoEditorial, texto: 'Olá, {{NOME_TUTOR}}.', exemplos: { NOME_TUTOR: 'Alex' } })
    }
    if (rpc === 'mensageria_modelos_meta_gravar') {
      assert.equal(opcoes.headers.Authorization, 'Bearer fixture')
      if (p.p_acao === 'reservar') {
        const anterior = reservado
        reservado = true
        return Response.json({ id: idSubmissao, nome: nomeEditorial, reservada: !anterior })
      }
      if (p.p_acao === 'consultar') return Response.json({ id: idSubmissao, nome: nomeEditorial })
      return Response.json({ id: idSubmissao, estado: p.p_estado, meta_id: p.p_meta_id })
    }
    if (rpc === 'mensageria_ativar_modelo_verificado') {
      ativacoes++
      assert.equal(p.p_rascunho, versaoEditorial)
      return Response.json(true)
    }
    assert.equal(rpc, 'mensageria_admin_automacoes')
    assert.equal(p.p_dados.meta_nome, nomeEditorial)
    assert.equal(p.p_dados.versao, 1)
    return Response.json({ ativo: false })
  }
  assert.ok(destino.pathname.endsWith('/message_templates'))
  if (opcoes.method !== 'POST') return Response.json({ data: metaResult ? [metaResult] : [] })
  postsEditoriais++
  const corpo = JSON.parse(opcoes.body)
  assert.equal(corpo.name, nomeEditorial)
  assert.deepEqual(corpo.components[0].example.body_text, [['Alex']])
  throw new DOMException('Transporte simulado', 'TimeoutError')
})
const emitir = (acao, campos = {}) => editorial(reqSubmeter({ acao, evento: 'COMPROVANTE_AGENDAMENTO', versao: 1, ...campos }))
assert.equal((await emitir('ativar')).status, 403)
assert.equal((await emitir('submeter_versao')).status, 502)
assert.equal((await emitir('submeter_versao')).status, 409)
assert.equal(postsEditoriais, 1)
metaResult = { ...meta, id: '999999', name: nomeEditorial, status: 'PENDING' }
assert.equal((await (await emitir('sincronizar', { submissao: idSubmissao })).json()).submissao.estado, 'PENDING')
assert.equal((await emitir('vincular', { metaId: '999999', configuracao: {} })).status, 409)
metaResult.status = 'APPROVED'
assert.equal((await emitir('vincular', { metaId: '999999', configuracao: {} })).status, 200)
comercialLiberado = true
metaResult.components = [{ type: 'BODY', text: 'Versão modificada, {{1}}.' }]
assert.equal((await emitir('ativar', { metaId: '999999' })).status, 409)
metaResult.components = meta.components
assert.equal((await emitir('ativar', { metaId: '999999' })).status, 200)
assert.equal(ativacoes, 1)
console.log('PASS: edição publicada, incerteza sem novo POST, histórico, aprovação exata e trava de ativação')
