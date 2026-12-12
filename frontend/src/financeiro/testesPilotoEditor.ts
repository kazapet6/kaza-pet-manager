import assert from 'node:assert/strict'
import fs from 'node:fs'
import { criarHandlerAcoes } from '../../../supabase/functions/financeiro-acoes/handler.ts'
import { conferirTemplate, type TemplateMeta, type VinculoTemplate } from '../../../supabase/functions/_shared/whatsapp-eventos/templates.ts'
import { botoesDoModelo, modelosParaRevisao, montarSubmissaoModelo } from '../../../supabase/functions/_shared/whatsapp-eventos/modelosParaRevisao.ts'
import { rotulosDeBotoes } from '../../../supabase/functions/mensageria-templates-meta/modelosEditoriais.ts'
import { EVENTOS_META_EDITORIAIS, rotulosDosBotoes } from '../mensageria/modelosMetaEditorial.ts'

let n = 0
const t = (nome: string, f: () => void | Promise<void>) => Promise.resolve(f()).then(() => { n++ }, e => { console.error('FALHOU:', nome); throw e })
const ler = (rel: string) => fs.readFileSync(new URL(rel, import.meta.url), 'utf8')
const U = '11111111-1111-4111-8111-111111111111', AV = '22222222-2222-4222-8222-222222222222'
const origens = new Set(['https://app.kazapetcare.com.br', 'https://hml.kazapetcare.com.br'])

function montar(admin = true) {
  const chamadas: { rpc: string; args: Record<string, unknown> }[] = []
  const h = criarHandlerAcoes({
    validarToken: async tk => tk === 'bom' ? { id: U, email: 'a@b.c', app_metadata: { role: 'internal', whatsapp_admin: admin, creditos_admin: true } } : null,
    autorizarSenha: async () => true,
    executar: async (rpc, args) => { chamadas.push({ rpc, args }); return { status: 'ok' } },
  }, origens)
  const pedir = (corpo: unknown, headers: Record<string, string> = { authorization: 'Bearer bom' }) =>
    h(new Request('https://x.test/f', { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(corpo) }))
  return { pedir, chamadas }
}

// ---- Resolver aviso: retomar ou manter pausada
await t('resolver sem retomar / retomar=false só resolve; retomar=true retoma a cobrança', async () => {
  const a = montar(); await a.pedir({ acao: 'resolver', avisoId: AV }); await a.pedir({ acao: 'resolver', avisoId: AV, retomar: false })
  assert.deepEqual(a.chamadas.map(c => c.rpc), ['financeiro_aviso_resolver', 'financeiro_aviso_resolver'])
  const b = montar(); await b.pedir({ acao: 'resolver', avisoId: AV, retomar: true })
  assert.equal(b.chamadas[0].rpc, 'financeiro_retomar_cobranca'); assert.equal(b.chamadas[0].args.p_aviso, AV)
  const c = montar(); assert.equal((await c.pedir({ acao: 'resolver', avisoId: AV, retomar: 'sim' })).status, 400); assert.equal(c.chamadas.length, 0)
})
await t('tela pergunta "Resolver e retomar cobrança" ou "Resolver e manter pausada"', () => {
  const f = ler('./Financeiro.tsx')
  assert.ok(f.includes('Resolver e retomar cobrança') && f.includes('Resolver e manter pausada') && f.includes('retomar: true') && f.includes('retomar: false'))
})

// ---- Piloto: lista de clientes liberados
await t('piloto: só administrador; sem login 401; ações chamam as funções certas', async () => {
  assert.equal((await montar().pedir({ acao: 'liberados_listar' }, {})).status, 401)
  const na = montar(false); assert.equal((await na.pedir({ acao: 'liberados_listar' })).status, 403); assert.equal(na.chamadas.length, 0)
  const m = montar()
  await m.pedir({ acao: 'liberados_listar' }); await m.pedir({ acao: 'clientes_buscar', texto: 'maria' })
  await m.pedir({ acao: 'liberado_adicionar', clienteId: 'CLI-1' }); await m.pedir({ acao: 'liberado_remover', clienteId: 'CLI-1' }); await m.pedir({ acao: 'piloto_definir', ligado: false })
  assert.deepEqual(m.chamadas.map(c => c.rpc), ['financeiro_liberados_listar', 'financeiro_clientes_buscar', 'financeiro_liberado_adicionar', 'financeiro_liberado_remover', 'financeiro_piloto_definir'])
  assert.equal(m.chamadas[2].args.p_usuario, U); assert.equal(m.chamadas[4].args.p_ligado, false)
})
await t('piloto: entradas inválidas são recusadas sem tocar no banco', async () => {
  const m = montar()
  for (const c of [{ acao: 'clientes_buscar', texto: 'a' }, { acao: 'clientes_buscar' }, { acao: 'liberado_adicionar' }, { acao: 'liberado_remover', clienteId: 5 }, { acao: 'piloto_definir', ligado: 'nao' }])
    assert.equal((await m.pedir(c)).status, 400)
  assert.equal(m.chamadas.length, 0)
})
await t('migração 2b: piloto nasce LIGADO, feriados 2026/2027, resposta nasce desligada, rollback com trava', () => {
  const s = ler('../../../supabase/candidatas/financeiro_etapa2b_ajustes_20261215.sql')
  assert.ok(/piloto_somente_liberados[\s\S]{0,60}true/.test(s))
  for (const d of ['2026-02-16', '2026-02-17', '2026-06-04', '2027-02-08', '2027-02-09', '2027-05-27']) assert.ok(s.includes(d), d)
  assert.ok(s.includes('COBRANCA_RESPOSTA_RECEBIDA') && s.includes('FORA_DO_PILOTO'))
  assert.ok(ler('../../../supabase/candidatas/financeiro_etapa2b_rollback_20261215.sql').includes('raise exception'))
})
await t('ciclo renovado após perdão nasce pendente (ensaio guardado + renovação insere sempre "pendente")', () => {
  const e = ler('../../../supabase/testes/financeiro_etapa2b_ensaio_rollback.sql')
  assert.ok(e.includes('ciclo_novo_apos_perdao_nasce_pendente_e_perdoado_nao_volta') && e.includes('renovacao_real_insere_sempre_pendente'))
})

// ---- 4º modelo da Meta: resposta ao clique, sem botões
const TEXTO_RESPOSTA = 'Olá, {{NOME_CLIENTE}}! Recebemos sua resposta sobre a cobrança. Nossa equipe vai entrar em contato com você.'
await t('4º modelo "cobranca_resposta_recebida": texto do dono, Utilidade, sem botões, não enviado à Meta', () => {
  const m = modelosParaRevisao.find(x => x.evento === 'COBRANCA_RESPOSTA_RECEBIDA')!
  assert.equal(m.texto, TEXTO_RESPOSTA); assert.equal(m.nome, 'cobranca_resposta_recebida'); assert.deepEqual(botoesDoModelo(m.nome), [])
  const sub = montarSubmissaoModelo(m.nome) as { category?: string; components: { type: string }[] } | null
  assert.ok(sub); assert.deepEqual(sub!.components.map(c => c.type), ['BODY'])
  assert.ok(ler('../../../documentos/financeiro/COBRANCA-ETAPA2-MODELOS-META-E-TESTES.md').includes('Recebemos sua resposta sobre a cobrança'))
})

// ---- Botões no editor
await t('modelos de cobrança com botões geram componente BUTTONS de resposta rápida', () => {
  const sub = montarSubmissaoModelo('cobranca_divida_diaria') as { components: { type: string; buttons?: { type: string; text: string }[] }[] }
  assert.deepEqual(sub.components.map(c => c.type), ['BODY', 'BUTTONS'])
  assert.deepEqual(sub.components[1].buttons, [{ type: 'QUICK_REPLY', text: 'Desconheço esta cobrança' }, { type: 'QUICK_REPLY', text: 'Falar com a equipe' }])
  assert.deepEqual(botoesDoModelo('cobranca_pacote_lembrete'), ['Falar com a equipe'])
})
await t('rótulos de botões: 1 a 3, até 25 letras, só em eventos de cobrança (não na resposta)', () => {
  assert.deepEqual(rotulosDeBotoes('COBRANCA_DIVIDA_DIARIA', [' Sim ', 'Não']), ['Sim', 'Não'])
  assert.deepEqual(rotulosDeBotoes('PACOTE_ATIVADO', undefined), [])
  for (const [ev, b] of [['COBRANCA_DIVIDA_DIARIA', ['a', 'b', 'c', 'd']], ['COBRANCA_DIVIDA_DIARIA', ['x'.repeat(26)]], ['COBRANCA_DIVIDA_DIARIA', ['']], ['COBRANCA_RESPOSTA_RECEBIDA', ['ok']], ['PACOTE_ATIVADO', ['ok']], ['COBRANCA_DIVIDA_DIARIA', 'abc']] as const)
    assert.equal(rotulosDeBotoes(ev, b), null)
  assert.deepEqual(rotulosDosBotoes(['A', ' ', '']), ['A']); assert.equal(rotulosDosBotoes(['x'.repeat(26)]), null)
})
const aprovado = (extra: Partial<TemplateMeta> = {}, botoes: { type: string; text: string }[] | null = null): TemplateMeta => ({
  id: '1', name: 'm', language: 'pt_BR', status: 'APPROVED', category: 'UTILITY',
  components: [{ type: 'BODY', text: 'Olá, {{1}}!' }, ...(botoes ? [{ type: 'BUTTONS', buttons: botoes }] : [])], ...extra,
} as unknown as TemplateMeta)
const vinc = (v: Partial<VinculoTemplate> = {}): VinculoTemplate => ({ id: '1', nome: 'm', idioma: 'pt_BR', corpo: 'Olá, {{1}}!', tags: ['NOME_CLIENTE'], ...v } as VinculoTemplate)
await t('conferir modelo aprovado: com rótulos exige os mesmos botões; sem rótulos continua como antes', () => {
  const dois = [{ type: 'QUICK_REPLY', text: 'Desconheço esta cobrança' }, { type: 'QUICK_REPLY', text: 'Falar com a equipe' }]
  const r = vinc({ rotulosBotoes: ['Desconheço esta cobrança', 'Falar com a equipe'] })
  assert.equal(conferirTemplate(aprovado({}, dois), r), true)
  assert.equal(conferirTemplate(aprovado({}, [dois[0]]), r), false)
  assert.equal(conferirTemplate(aprovado({}, [dois[0], { type: 'QUICK_REPLY', text: 'Outro' }]), r), false)
  assert.equal(conferirTemplate(aprovado({}, [dois[0], { type: 'URL', text: 'Falar com a equipe' }]), r), false)
  assert.equal(conferirTemplate(aprovado({}, null), r), false)
  // regressão: eventos que já existiam (sem botões) seguem iguais
  assert.equal(conferirTemplate(aprovado({}, null), vinc()), true)
  assert.equal(conferirTemplate(aprovado({}, dois), vinc()), false)
})

// ---- Regressão: os 8 eventos que já existiam
await t('regressão: os 8 eventos do editor e os 4 modelos preparados continuam iguais, sem botões', () => {
  assert.deepEqual(EVENTOS_META_EDITORIAIS.slice(0, 8).map(e => e.codigo), ['COMPROVANTE_AGENDAMENTO', 'COMPROVANTE_AGENDAMENTO_TAXIDOG', 'RESUMO_USO_PACOTE', 'PACOTE_ATIVADO', 'PACOTE_RENOVADO', 'ULTIMO_BANHO_PACOTE', 'AGENDAMENTO_REMARCADO', 'AGENDAMENTO_CANCELADO'])
  for (const nome of ['comprovante_agendamento', 'resumo_uso_pacote', 'agendamento_remarcado', 'agendamento_cancelado']) {
    const m = modelosParaRevisao.find(x => x.nome === nome); if (!m) continue
    assert.deepEqual(botoesDoModelo(nome), []); const sub = montarSubmissaoModelo(nome) as { components: { type: string }[] }
    assert.deepEqual(sub.components.map(c => c.type), ['BODY'])
  }
  const sql = ler('../../../supabase/candidatas/financeiro_etapa2c_editor_botoes_20261215.sql')
  for (const e of ['COMPROVANTE_AGENDAMENTO', 'AGENDAMENTO_CANCELADO', 'PACOTE_RENOVADO']) assert.ok(sql.includes(`'${e}'`))
  assert.ok(sql.includes('whatsapp_regras_evento_meta_botoes_check') && sql.includes('p_botoes text[] default null'))
})
console.log(`OK: ${n} testes do piloto, resolver e editor com botões`)
