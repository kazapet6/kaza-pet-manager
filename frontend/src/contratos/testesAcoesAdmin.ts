import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { acoesDisponiveis, ehAdministrador, lerIntencaoAcaoContrato, MENSAGEM_COM_HISTORICO, resumoDaAcao, rotuloStatusContrato, STATUS_CONTRATO_FILTRO } from '../../../supabase/functions/_shared/contrato-acoes-admin.ts'
import { criarHandlerAcoesContrato } from '../../../supabase/functions/contrato-acoes-admin/handler.ts'
const ler = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8')
const sql = ler('../../../supabase/candidatas/contratos_acoes_admin_20261209.sql'), rb = ler('../../../supabase/candidatas/contratos_acoes_admin_20261209_rollback.sql')
const ui = ler('./AcoesAdministrativas.tsx'), lista = ler('./Contratos.tsx'), det = ler('./DetalheContrato.tsx')
const id = '11111111-1111-4111-8111-111111111111', k = '22222222-2222-4222-8222-222222222222'
let n = 0; async function t(nome: string, f: () => void | Promise<void>) { await f(); n++; console.log('✓ ' + nome) }
const previa = { contratoId: id, status: 'ativo', petNome: 'Rex', renovacaoAutomatica: true, agendamentosFuturos: 2, agendamentosEmAbertoTotal: 2, agendamentosEmAndamento: 0, atendimentosConcluidos: 0, ciclos: 1, creditos: { pendentes: 3, consumidos: 0, perdidos: 0, revisaoHistorica: 0, aguardandoDecisao: 0 }, eventosWhatsappPendentes: 0, excluivel: true, bloqueiosExclusao: [] }
const base = { acao: 'pausar', contratoId: id, chaveIdempotencia: k }

await t('A01 pausar: motivo opcional, padrão manter agendamentos', () => { const i = lerIntencaoAcaoContrato(base); assert.equal(i?.agendamentos, 'manter'); assert.equal(i?.avisarCliente, false) })
await t('A02 retomar aceita data opcional e rejeita data malformada', () => { assert.ok(lerIntencaoAcaoContrato({ ...base, acao: 'retomar', dataProximoCiclo: '2027-01-06' })); assert.equal(lerIntencaoAcaoContrato({ ...base, acao: 'retomar', dataProximoCiclo: '06/01' }), null) })
await t('A03 cancelar exige motivo', () => { assert.equal(lerIntencaoAcaoContrato({ ...base, acao: 'cancelar' }), null); assert.equal(lerIntencaoAcaoContrato({ ...base, acao: 'cancelar', motivo: '  ' }), null); assert.equal(lerIntencaoAcaoContrato({ ...base, acao: 'cancelar', motivo: 'x' })?.avisarCliente, false) })
await t('A04 excluir exige motivo e nome do pet', () => { assert.equal(lerIntencaoAcaoContrato({ ...base, acao: 'excluir', motivo: 'x' }), null); assert.ok(lerIntencaoAcaoContrato({ ...base, acao: 'excluir', motivo: 'x', confirmacaoNomePet: 'Rex' })) })
await t('A05 rejeita ação, chave e contrato inválidos', () => { for (const b of [{ ...base, acao: 'apagar' }, { ...base, chaveIdempotencia: 'x' }, { ...base, contratoId: 'x' }, null, 'x']) assert.equal(lerIntencaoAcaoContrato(b), null) })
await t('A06 só administrador', () => { assert.equal(ehAdministrador({ role: 'internal', whatsapp_admin: true }), true); assert.equal(ehAdministrador({ role: 'internal' }), false); assert.equal(ehAdministrador({ whatsapp_admin: true }), false); assert.equal(ehAdministrador(undefined), false) })
await t('A07 botões liberados por estado', () => { assert.deepEqual(acoesDisponiveis('ativo'), { pausar: true, retomar: false, cancelar: true, excluir: true }); assert.equal(acoesDisponiveis('pausado').retomar, true); assert.equal(acoesDisponiveis('pausado').pausar, false); assert.equal(acoesDisponiveis('cancelado').cancelar, false) })
await t('A08 textos de confirmação em português', () => {
  assert.ok(resumoDaAcao('pausar', previa).some(l => l.includes('continuam marcados')))
  assert.ok(resumoDaAcao('pausar', previa, { agendamentos: 'cancelar' }).some(l => l.includes('serão cancelados')))
  assert.ok(resumoDaAcao('cancelar', previa).some(l => l.includes('3 créditos pendentes viram perdidos')))
  assert.ok(resumoDaAcao('retomar', previa).some(l => l.includes('Nenhum ciclo do período da pausa')))
  assert.deepEqual(resumoDaAcao('excluir', { ...previa, excluivel: false }), [MENSAGEM_COM_HISTORICO]); assert.equal(MENSAGEM_COM_HISTORICO, 'Este contrato já tem histórico. Use Cancelar.')
})
await t('A09 lista mostra Pausado e Cancelado no filtro e no selo', () => { assert.ok(STATUS_CONTRATO_FILTRO.includes('pausado') && STATUS_CONTRATO_FILTRO.includes('cancelado')); assert.equal(rotuloStatusContrato('pausado'), 'Pausado'); assert.match(lista, /STATUS_CONTRATO_FILTRO\.map/); assert.match(lista, /rotuloStatusContrato\(contrato\.status\)/) })
await t('A10 tela: quatro botões, confirmação, Voltar/Confirmar, nome do pet, aviso WhatsApp padrão Não', () => {
  for (const x of ['Ações administrativas', '>Pausar<', '>Retomar<', 'Cancelar contrato', 'Excluir contrato', 'Voltar', 'Confirmar', 'Avisar o cliente por WhatsApp sobre os agendamentos cancelados?', 'digite o nome do pet', 'Manter', 'Data de início do próximo ciclo']) assert.ok(ui.includes(x), x)
  assert.match(ui, /useState<'manter' \| 'cancelar'>\('manter'\)/); assert.match(ui, /setAvisar\(false\)/); assert.match(ui, /if \(!admin\) return null/); assert.match(ui, /MENSAGEM_COM_HISTORICO/); assert.match(ui, /crypto\.randomUUID\(\)/)
  assert.match(det, /<AcoesAdministrativas/); assert.match(lista, /admin && <button type="button" className="contrato-card-acoes" aria-label="Ações do contrato"/); assert.match(lista, /focarAcoes={focarAcoes}/) })
const req = (b: unknown, auth = 'Bearer t') => new Request('http://x', { method: 'POST', headers: { authorization: auth }, body: JSON.stringify(b) })
const deps = (meta: Record<string, unknown>, calls: string[]) => ({ validarToken: async () => ({ id: id, app_metadata: meta }), executar: async (i: { acao: string }) => { calls.push(i.acao); return { status: 'atualizado' } }, previa: async () => previa as never })
await t('A11 servidor: não administrador recebe 403 e nada executa', async () => { const c: string[] = []; const h = criarHandlerAcoesContrato(deps({ role: 'internal' }, c), new Set()); assert.equal((await h(req(base))).status, 403); assert.deepEqual(c, []) })
await t('A12 servidor: administrador executa; sem token 401; entrada inválida 400', async () => { const c: string[] = []; const h = criarHandlerAcoesContrato(deps({ role: 'internal', whatsapp_admin: true }, c), new Set()); assert.equal((await h(req(base))).status, 200); assert.deepEqual(c, ['pausar']); assert.equal((await h(new Request('http://x', { method: 'POST', body: '{}' }))).status, 401); assert.equal((await h(req({ ...base, acao: 'cancelar' }))).status, 400); assert.equal((await h(req({ operacao: 'previa', contratoId: id }))).status, 200) })
await t('A13 banco: transação, idempotência, só service_role, auditoria, travas', () => {
  for (const x of ['begin;', 'commit;', 'pg_advisory_xact_lock', 'chave_idempotencia', 'revoke all on function public.contrato_acao_admin', 'grant execute on function public.contrato_acao_admin(jsonb) to service_role', 'contrato_acoes_admin_auditoria', 'MOTIVO_OBRIGATORIO', 'NOME_PET_DIVERGENTE', 'CONTRATO_COM_HISTORICO', "'perdido'", 'enable trigger']) assert.ok(sql.includes(x), x)
  assert.doesNotMatch(sql, /grant execute[^;]*(anon|authenticated)/i); assert.match(rb, /drop function/i) })
await t('A14 não mexe em modelos Meta nem regras de mensagem', () => { assert.doesNotMatch(sql, /whatsapp_regras|templates?_meta|mensageria_modelos/i) })
console.log(`${n} testes ok`)
