import assert from 'node:assert/strict'
import fs from 'node:fs'
import { criarHandlerAcoes } from '../../../supabase/functions/financeiro-acoes/handler.ts'
import { larguraBarra, lerDre, lerListaDespesas, lerValor, mesCheio, mesVizinho, rotuloMes, rotuloSituacao, variacao } from './despesas.ts'

let n = 0
const t = (nome: string, f: () => void | Promise<void>) => Promise.resolve(f()).then(() => { n++ }, e => { console.error('FALHOU:', nome); throw e })
const ler = (rel: string) => fs.readFileSync(new URL(rel, import.meta.url), 'utf8')
const U = '11111111-1111-4111-8111-111111111111', ID = '22222222-2222-4222-8222-222222222222'
const origens = new Set(['https://app.kazapetcare.com.br', 'https://hml.kazapetcare.com.br'])
function montar(admin = true) {
  const chamadas: { rpc: string; args: Record<string, unknown> }[] = []
  const h = criarHandlerAcoes({
    validarToken: async tk => tk === 'bom' ? { id: U, email: 'a@b.c', app_metadata: { role: 'internal', whatsapp_admin: admin } } : null,
    autorizarSenha: async () => true,
    executar: async (rpc, args) => { chamadas.push({ rpc, args }); return { status: 'ok' } },
  }, origens)
  const pedir = (corpo: unknown, headers: Record<string, string> = { authorization: 'Bearer bom' }) => h(new Request('https://x.test/f', { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(corpo) }))
  return { pedir, chamadas }
}

await t('função: só administrador logado usa despesas e DRE', async () => {
  const sem = montar(); assert.equal((await sem.pedir({ acao: 'dre', inicio: '2026-12-01', fim: '2026-12-31' }, {})).status, 401)
  const nao = montar(false); assert.equal((await nao.pedir({ acao: 'dre', inicio: '2026-12-01', fim: '2026-12-31' })).status, 403); assert.equal(nao.chamadas.length, 0)
})
await t('função: DRE e lista só aceitam datas válidas e situação conhecida', async () => {
  const m = montar()
  assert.equal((await m.pedir({ acao: 'dre', inicio: '2026-12-01', fim: '2026-12-31' })).status, 200)
  assert.equal((await m.pedir({ acao: 'dre', inicio: 'ontem', fim: '2026-12-31' })).status, 400)
  assert.equal((await m.pedir({ acao: 'despesas_listar', inicio: '2026-12-01', fim: '2026-12-31', situacao: 'tudo' })).status, 400)
  assert.equal((await m.pedir({ acao: 'despesas_listar', inicio: '2026-12-01', fim: '2026-12-31', situacao: 'pago', incluirAnuladas: true })).status, 200)
  assert.deepEqual(m.chamadas.map(c => c.rpc), ['financeiro_dre', 'financeiro_despesas_listar'])
  assert.equal(m.chamadas[1].args.p_incluir_anuladas, true)
})
await t('função: lançar/editar/pagar/anular passam o usuário do token, nunca o do corpo', async () => {
  const m = montar()
  await m.pedir({ acao: 'despesa_lancar', dados: { descricao: 'x' }, usuario: 'outro' })
  await m.pedir({ acao: 'despesa_editar', id: ID, dados: { valor: 5 } })
  await m.pedir({ acao: 'despesa_pagar', id: ID, dataPagamento: '2026-12-11' })
  await m.pedir({ acao: 'despesa_anular', id: ID, motivo: 'duplicada' })
  assert.equal(m.chamadas.length, 4)
  for (const c of m.chamadas) assert.equal(c.args.p_usuario, U)
})
await t('função: anular exige motivo; id e dados inválidos são recusados', async () => {
  const m = montar()
  assert.equal((await m.pedir({ acao: 'despesa_anular', id: ID, motivo: ' ab ' })).status, 400)
  assert.equal((await m.pedir({ acao: 'despesa_anular', id: 'nao-uuid', motivo: 'duplicada' })).status, 400)
  assert.equal((await m.pedir({ acao: 'despesa_pagar', id: ID, dataPagamento: '11/12/2026' })).status, 400)
  assert.equal((await m.pedir({ acao: 'despesa_lancar', dados: [] })).status, 400)
  assert.equal((await m.pedir({ acao: 'categoria_salvar', nome: 5 })).status, 400)
  assert.equal(m.chamadas.length, 0)
})
await t('leitura: lista de despesas conferida; formato estranho vira erro (nunca zero)', () => {
  const ok = { status: 'ok', categorias: [{ id: 'c1', nome: 'Aluguel', ativa: true, ordem: 10 }], despesas: [{ id: 'd1', descricao: 'Aluguel', categoria_id: 'c1', categoria: 'Aluguel', valor: '1000.00', data_vencimento: '2026-12-05', data_pagamento: '2026-12-05', status: 'pago', fornecedor: null, observacao: null, recorrencia_mensal: false, anulada_em: null, motivo_anulacao: null }] }
  assert.equal(lerListaDespesas(ok)?.despesas[0].valor, 1000)
  assert.equal(lerListaDespesas({ ...ok, status: 'invalido' }), null)
  assert.equal(lerListaDespesas({ ...ok, despesas: [{ ...ok.despesas[0], valor: 'abc' }] }), null)
  assert.equal(lerListaDespesas({ ...ok, despesas: [{ ...ok.despesas[0], status: 'talvez' }] }), null)
  assert.equal(lerListaDespesas(null), null)
})
const per = (inicio: string, fim: string, resultado: number) => ({ inicio, fim, receita: '100', pacotes: '60', avulsos: '40', perdas: '0', despesas: '0', resultado: String(resultado), porCategoria: [{ categoriaId: 'c1', nome: 'Aluguel', total: '10' }] })
await t('leitura: DRE conferido e recusa resposta incompleta', () => {
  const ok = { status: 'ok', atual: per('2026-12-01', '2026-12-31', -1376), anterior: per('2026-11-01', '2026-11-30', 5), aPagar: { total: '300', vencidas: '0', itens: [{ id: 'x', descricao: 'Energia', categoria: 'Energia', valor: '300', data_vencimento: '2026-12-20', fornecedor: null, vencida: false }] } }
  const d = lerDre(ok); assert.equal(d?.atual.resultado, -1376); assert.equal(d?.aPagar.total, 300); assert.equal(d?.aPagar.itens.length, 1)
  assert.equal(lerDre({ ...ok, anterior: undefined }), null)
  assert.equal(lerDre({ ...ok, aPagar: { total: '1' } }), null)
  assert.equal(lerDre({ ...ok, atual: { ...per('2026-12-01', '2026-12-31', 1), resultado: 'x' } }), null)
})
await t('meses: virada de ano, bissexto e rótulo', () => {
  assert.deepEqual(mesCheio('2026-12-12'), { inicio: '2026-12-01', fim: '2026-12-31' })
  assert.deepEqual(mesVizinho('2026-12-12', 1), { inicio: '2027-01-01', fim: '2027-01-31' })
  assert.deepEqual(mesVizinho('2027-01-31', -1), { inicio: '2026-12-01', fim: '2026-12-31' })
  assert.deepEqual(mesCheio('2028-02-10'), { inicio: '2028-02-01', fim: '2028-02-29' })
  assert.deepEqual(mesVizinho('2027-03-31', -1), { inicio: '2027-02-01', fim: '2027-02-28' })
  assert.equal(rotuloMes('2026-03-01'), 'março de 2026')
})
await t('variação: sem base não inventa percentual; barras e valores', () => {
  assert.equal(variacao(150, 100), '+50% vs. mês anterior'); assert.equal(variacao(50, 100), '-50% vs. mês anterior')
  assert.equal(variacao(10, 0), 'sem mês anterior para comparar'); assert.equal(variacao(0, 0), 'sem mudança'); assert.equal(variacao(100, 100), 'igual ao mês anterior')
  assert.equal(variacao(-50, -100), '+50% vs. mês anterior')
  assert.equal(larguraBarra(50, 100), 50); assert.equal(larguraBarra(0, 100), 0); assert.equal(larguraBarra(1, 1000), 2); assert.equal(larguraBarra(5, 0), 0)
  assert.equal(lerValor('1.234,56'), 1234.56); assert.equal(lerValor('12,5'), 12.5); assert.equal(lerValor('12.50'), 12.5); assert.equal(lerValor('R$ 80'), 80)
  assert.equal(lerValor('0'), null); assert.equal(lerValor('-5'), null); assert.equal(lerValor('abc'), null); assert.equal(lerValor(''), null)
})
await t('situação da despesa: anulada, paga, vencida e a pagar', () => {
  const base = { status: 'pendente' as const, anulada_em: null, data_vencimento: '2026-12-10' }
  assert.equal(rotuloSituacao(base, '2026-12-12'), 'Vencida'); assert.equal(rotuloSituacao(base, '2026-12-10'), 'A pagar')
  assert.equal(rotuloSituacao({ ...base, status: 'pago' }, '2026-12-12'), 'Paga'); assert.equal(rotuloSituacao({ ...base, anulada_em: 'x' }, '2026-12-12'), 'Anulada')
})
await t('migration: nunca apaga, só o servidor acessa, DRE usa a mesma fonte e o rollback protege lançamentos', () => {
  const sql = ler('../../../supabase/candidatas/financeiro_etapa3_despesas_dre_20261214.sql'), rb = ler('../../../supabase/candidatas/financeiro_etapa3_rollback_20261214.sql')
  assert.match(sql, /before delete on public\.financeiro_despesas/); assert.match(sql, /enable row level security/)
  assert.match(sql, /revoke all on public\.financeiro_categorias_despesa, public\.financeiro_despesas from public, anon, authenticated/)
  assert.match(sql, /financeiro_perdas/); assert.match(sql, /pagamento_integral_ciclo/); assert.match(sql, /anulada_em is null/)
  assert.doesNotMatch(sql, /grant[^;]*to (anon|authenticated)/i)
  assert.match(rb, /exists \(select 1 from public\.financeiro_despesas\)/)
})
await t('telas: abas Despesas e DRE existem e a visão geral continua', () => {
  const f = ler('./Financeiro.tsx'), d = ler('./Despesas.tsx')
  assert.match(ler('./Resumo.tsx'), /Resultado do mês/); assert.match(f, /DespesasTela/); assert.match(f, /DreTela/)
  assert.match(d, /Marcar como paga/); assert.match(d, /Anular/); assert.match(d, /Fora do resultado/); assert.match(d, /Mostrar anuladas/)
  assert.doesNotMatch(d, /\.delete\(|from\('financeiro_/)
})
console.log(`${n} testes de despesas e DRE aprovados.`)
