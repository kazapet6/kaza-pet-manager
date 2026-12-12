import assert from 'node:assert/strict'
import fs from 'node:fs'
import { criarHandlerFinanceiro, dataValida } from '../../../supabase/functions/financeiro-resumo/handler.ts'
import { criarOrigensPermitidas } from '../../../supabase/functions/_shared/cors.ts'
import { destinoDaLinha, dataBR, hojeSaoPaulo, lerResumoFinanceiro, periodoDe, periodoValido, rotuloDias, rotuloVence } from './periodos.ts'
let n = 0
const t = (nome: string, f: () => void | Promise<void>) => Promise.resolve(f()).then(() => { n++ }, e => { console.error('FALHOU:', nome); throw e })
const ler = (rel: string) => fs.readFileSync(new URL(rel, import.meta.url), 'utf8')

// ---- Períodos e fuso (America/Sao_Paulo)
await t('hoje usa Sao Paulo: 02:00 UTC do dia 12 ainda é dia 11', () => {
  assert.equal(hojeSaoPaulo(new Date('2026-12-12T02:00:00Z')), '2026-12-11')
  assert.equal(hojeSaoPaulo(new Date('2026-12-12T03:00:00Z')), '2026-12-12')
})
await t('períodos: hoje, semana (segunda a domingo), mês e datas', () => {
  assert.deepEqual(periodoDe('hoje', '2026-12-12'), { inicio: '2026-12-12', fim: '2026-12-12' })
  assert.deepEqual(periodoDe('semana', '2026-12-12'), { inicio: '2026-12-07', fim: '2026-12-13' }) // sábado
  assert.deepEqual(periodoDe('semana', '2026-12-13'), { inicio: '2026-12-07', fim: '2026-12-13' }) // domingo
  assert.deepEqual(periodoDe('semana', '2026-12-07'), { inicio: '2026-12-07', fim: '2026-12-13' }) // segunda
  assert.deepEqual(periodoDe('mes', '2026-12-12'), { inicio: '2026-12-01', fim: '2026-12-31' })
  assert.deepEqual(periodoDe('mes', '2028-02-10'), { inicio: '2028-02-01', fim: '2028-02-29' })
  assert.deepEqual(periodoDe('datas', '2026-12-12', { inicio: '2026-11-01', fim: '2026-11-15' }), { inicio: '2026-11-01', fim: '2026-11-15' })
})
await t('período inválido é recusado', () => {
  assert.equal(periodoValido({ inicio: '2026-12-10', fim: '2026-12-09' }), false)
  assert.equal(periodoValido({ inicio: '2026-02-31', fim: '2026-03-01' }), false)
  assert.equal(periodoValido({ inicio: '2024-01-01', fim: '2026-01-01' }), false)
  assert.equal(periodoValido({ inicio: '2026-12-01', fim: '2026-12-31' }), true)
})
await t('textos: "há X dias", "vence em" e data brasileira', () => {
  assert.equal(rotuloDias(5), 'há 5 dias'); assert.equal(rotuloDias(1), 'há 1 dia'); assert.equal(rotuloDias(0), 'hoje'); assert.equal(rotuloDias(-3), 'hoje', 'nunca negativo')
  assert.equal(rotuloVence(14), 'vence em 14 dias'); assert.equal(rotuloVence(1), 'vence em 1 dia'); assert.equal(rotuloVence(0), 'vence hoje'); assert.equal(rotuloVence(-2), 'vence hoje')
  assert.equal(dataBR('2026-12-09'), '09/12/2026'); assert.equal(dataBR(null), '—')
})

// ---- Resposta do servidor
const ok = { status: 'ok', entrou: 953, pacotes: 728, avulsos: '225.00', devendo: 352, quantidadeDevedores: 2, aVencerTotal: 352, quantidadeAVencer: 1, aVencer: [{ origem: 'pacote', id: 'v1', cliente: 'C', pet: 'R', descricao: 'Pacote · ciclo 2', valor: 176, data_vencimento: '2026-12-26', dias_para_vencer: 14, contrato_id: 'c9' }], porForma: { pix: 953 }, entradas: [{ origem: 'pacote', id: 'e1', dia: '2026-12-01', valor: 100, forma: 'pix', cliente: 'A', pet: 'P', descricao: 'Pacote', contrato_id: 'c1', atendimento_id: null, data_atendimento: null }], devedores: [{ origem: 'avulso', id: 'a1', cliente: 'B', pet: 'Q', descricao: 'Banho', saldo: 40, data_ref: '2026-12-02', dias: 10, contrato_id: null, atendimento_id: 'a1' }] }
await t('resposta válida é lida; números em texto viram número', () => {
  const r = lerResumoFinanceiro(ok)!
  assert.equal(r.avulsos, 225); assert.equal(r.entradas[0].valor, 100); assert.equal(r.devedores[0].dias, 10)
  assert.equal(r.aVencerTotal, 352); assert.equal(r.aVencer[0].dias_para_vencer, 14)
  assert.equal(lerResumoFinanceiro({ ...ok, devedores: [{ ...ok.devedores[0], dias: -5 }] })!.devedores[0].dias, 0, 'dias de atraso nunca negativo')
})
await t('resposta ruim nunca vira zero: vira erro', () => {
  for (const ruim of [null, 'x', {}, { ...ok, status: 'invalido' }, { ...ok, entrou: null }, { ...ok, devendo: 'abc' }, { ...ok, entradas: 'x' }, { ...ok, aVencer: 'x' }, { ...ok, aVencerTotal: null }, { ...ok, porForma: { pix: 'zz' } }, { ...ok, entradas: [{ ...ok.entradas[0], valor: 'zz' }] }]) assert.equal(lerResumoFinanceiro(ruim), null)
})
await t('clique: pacote abre o contrato; avulso abre o atendimento na Agenda, na data do atendimento', () => {
  assert.deepEqual(destinoDaLinha(ok.entradas[0]), { tipo: 'contrato', contratoId: 'c1' })
  assert.deepEqual(destinoDaLinha({ origem: 'avulso', contrato_id: null, atendimento_id: 'a9', data_atendimento: '2026-11-20' }), { tipo: 'atendimento', atendimentoId: 'a9', data: '2026-11-20' })
  assert.deepEqual(destinoDaLinha(ok.devedores[0]), { tipo: 'atendimento', atendimentoId: 'a1', data: '2026-12-02' })
  assert.equal(destinoDaLinha({ origem: 'avulso', contrato_id: null, atendimento_id: null }), null)
})

// ---- Função de servidor: só administrador, só leitura
const origens = criarOrigensPermitidas(undefined)
const chamadas: string[][] = []
const handler = criarHandlerFinanceiro({
  validarToken: async tk => tk === 'admin' ? { id: 'u1', app_metadata: { role: 'internal', whatsapp_admin: true } } : tk === 'comum' ? { id: 'u2', app_metadata: { role: 'internal' } } : null,
  resumir: async (i, f) => { chamadas.push([i, f]); return ok },
}, origens)
const req = (tk: string | null, corpo: unknown, metodo = 'POST') => new Request('https://x/financeiro-resumo', { method: metodo, headers: { 'content-type': 'application/json', ...(tk ? { authorization: 'Bearer ' + tk } : {}) }, body: metodo === 'POST' ? JSON.stringify(corpo) : undefined })
await t('servidor: sem token 401, token ruim 401, não-admin 403, admin 200', async () => {
  assert.equal((await handler(req(null, {}))).status, 401)
  assert.equal((await handler(req('xx', { inicio: '2026-12-01', fim: '2026-12-31' }))).status, 401)
  assert.equal((await handler(req('comum', { inicio: '2026-12-01', fim: '2026-12-31' }))).status, 403)
  assert.equal(chamadas.length, 0, 'não-admin nunca chega ao banco')
  const r = await handler(req('admin', { inicio: '2026-12-01', fim: '2026-12-31' })); assert.equal(r.status, 200); assert.deepEqual(chamadas, [['2026-12-01', '2026-12-31']])
})
await t('servidor: datas inválidas 400 e método errado 405', async () => {
  for (const c of [{}, { inicio: '2026-12-01' }, { inicio: '2026-02-31', fim: '2026-03-01' }, { inicio: '2026-12-31', fim: '2026-12-01' }, { inicio: "2026-12-01'; drop", fim: '2026-12-31' }]) assert.equal((await handler(req('admin', c))).status, 400)
  assert.equal((await handler(req('admin', null, 'GET'))).status, 405)
  assert.equal(dataValida('2028-02-29'), true); assert.equal(dataValida('2027-02-29'), false)
})
await t('servidor: erro interno não vaza detalhe', async () => {
  const h = criarHandlerFinanceiro({ validarToken: async () => ({ id: 'u', app_metadata: { role: 'internal', whatsapp_admin: true } }), resumir: async () => { throw new Error('segredo do banco') } }, origens)
  const r = await h(req('admin', { inicio: '2026-12-01', fim: '2026-12-31' })); assert.equal(r.status, 500); assert.ok(!(await r.text()).includes('segredo'))
})

// ---- Somente leitura e segurança (leitura do código)
await t('somente leitura: nada grava; banco só aceita o serviço; tela substitui "em construção"', () => {
  const sql = ler('../../../supabase/candidatas/financeiro_resumo_20261212.sql'), rollback = ler('../../../supabase/candidatas/financeiro_resumo_20261212_rollback.sql')
  assert.ok(!/\b(insert|update|delete|truncate|alter|drop)\b/i.test(sql.replace(/--.*$/gm, '')), 'migration só lê')
  assert.ok(sql.includes('stable') && sql.includes('security definer') && sql.includes("set search_path to ''"))
  assert.ok(sql.includes('revoke all on function public.financeiro_resumo(date, date) from public, anon, authenticated;') && sql.includes('grant execute on function public.financeiro_resumo(date, date) to service_role;'))
  assert.ok(sql.includes("e.tipo = 'pagamento_integral_ciclo'") && sql.includes('rn = 1') && sql.includes("'America/Sao_Paulo'"))
  assert.ok(sql.includes('c.data_ancora_pretendida <= v_hoje') && sql.includes('c.data_ancora_pretendida > v_hoje') && sql.includes('greatest(v_hoje - x.data_ref, 0)'), 'a vencer fora de devendo; atraso nunca negativo')
  assert.ok(sql.includes("c.situacao_financeira = 'pendente' and ct.status = 'ativo'") && sql.includes("coalesce(af.isento, false) = false") && sql.includes("a.status = 'concluido'"))
  assert.ok(/drop function if exists public\.financeiro_resumo\(date, date\)/.test(rollback))
  for (const f of ['../../../supabase/functions/financeiro-resumo/handler.ts', '../../../supabase/functions/financeiro-resumo/index.ts', './clienteFinanceiro.ts', './Financeiro.tsx']) assert.ok(!/\.\s*(insert|update|delete|upsert)\s*\(/.test(ler(f)), f)
  assert.ok(!ler('../App.tsx').includes('está em construção') && ler('../App.tsx').includes('<Financeiro onAbrir'))
})
console.log(`${n} testes do Financeiro aprovados.`)
