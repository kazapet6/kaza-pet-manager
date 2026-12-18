// Item 3: pacote sem pagamento antecipado (renovação, inadimplência pela data âncora, avisos).
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import {
  AVISO_PAGAMENTO_PENDENTE_AGENDA, AVISO_RENOVACAO_AGUARDANDO, BLOQUEAR_AGENDAMENTO_DE_INADIMPLENTE, LIMITE_CICLOS_ANTERIORES_EM_ATRASO,
  ciclosAnterioresEmAtraso, cicloEmAtraso, dividasComRenovacaoAguardando, renovacaoAguardandoPagamento,
} from './renovacaoSemPagamento.ts'

let n = 0
async function teste(nome: string, fn: () => unknown | Promise<unknown>) { await fn(); console.log(`PASS ${++n} ${nome}`) }
const ler = (rel: string) => readFileSync(new URL(rel, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const HOJE = '2026-12-20'

await teste('decisões assumidas ficam em constantes fáceis de mudar', () => {
  assert.equal(LIMITE_CICLOS_ANTERIORES_EM_ATRASO, 1)
  assert.equal(BLOQUEAR_AGENDAMENTO_DE_INADIMPLENTE, false)
  assert.equal(AVISO_RENOVACAO_AGUARDANDO, 'Renovação aguardando pagamento do ciclo anterior')
  assert.equal(AVISO_PAGAMENTO_PENDENTE_AGENDA, 'Cliente com pagamento pendente')
})
await teste('ciclo concluído com pagamento pendente: o próximo ciclo nasce (nenhum ciclo ANTERIOR em atraso)', () => {
  const ciclos = [{ numero: 1, situacaoFinanceira: 'pago', dataAncora: '2026-11-07' }, { numero: 2, situacaoFinanceira: 'pendente', dataAncora: '2026-12-05' }]
  assert.equal(ciclosAnterioresEmAtraso(ciclos, 2, HOJE), 0)
  assert.equal(renovacaoAguardandoPagamento(ciclos, 2, HOJE), false)
})
await teste('com 1 ciclo anterior já em atraso, a renovação aguarda o pagamento', () => {
  const ciclos = [{ numero: 1, situacaoFinanceira: 'pendente', dataAncora: '2026-11-07' }, { numero: 2, situacaoFinanceira: 'pendente', dataAncora: '2026-12-05' }]
  assert.equal(renovacaoAguardandoPagamento(ciclos, 2, HOJE), true)
  assert.equal(renovacaoAguardandoPagamento(ciclos, 2, HOJE, 2), false) // limite maior libera
})
await teste('pagou antes da data âncora: nunca fica inadimplente; não pagou até a âncora: fica', () => {
  assert.equal(cicloEmAtraso({ numero: 1, situacaoFinanceira: 'pago', dataAncora: '2026-12-01' }, HOJE), false)
  assert.equal(cicloEmAtraso({ numero: 1, situacaoFinanceira: 'pendente', dataAncora: '2026-12-25' }, HOJE), false) // ainda no prazo
  assert.equal(cicloEmAtraso({ numero: 1, situacaoFinanceira: 'pendente', dataAncora: '2026-12-20' }, HOJE), false) // no dia da âncora ainda não é atraso
  assert.equal(cicloEmAtraso({ numero: 1, situacaoFinanceira: 'pendente', dataAncora: '2026-12-19' }, HOJE), true)
  assert.equal(cicloEmAtraso({ numero: 1, situacaoFinanceira: 'parcial', dataAncora: '2026-12-01' }, HOJE), true)
})
await teste('perdão continua valendo: ciclo perdoado/isento não conta como atraso e a renovação nasce normal', () => {
  const ciclos = [{ numero: 1, situacaoFinanceira: 'perdoado', dataAncora: '2026-11-07' }, { numero: 2, situacaoFinanceira: 'pendente', dataAncora: '2026-12-05' }]
  assert.equal(cicloEmAtraso(ciclos[0], HOJE), false)
  assert.equal(renovacaoAguardandoPagamento(ciclos, 2, HOJE), false)
  assert.equal(cicloEmAtraso({ numero: 1, situacaoFinanceira: 'isento', dataAncora: '2026-11-07' }, HOJE), false)
})
await teste('pagar um ciclo quita só aquele ciclo (os outros continuam em atraso)', () => {
  const ciclos = [{ numero: 1, situacaoFinanceira: 'pendente', dataAncora: '2026-10-01' }, { numero: 2, situacaoFinanceira: 'pendente', dataAncora: '2026-11-01' }, { numero: 3, situacaoFinanceira: 'pendente', dataAncora: '2026-12-01' }]
  const depois = ciclos.map(c => c.numero === 2 ? { ...c, situacaoFinanceira: 'pago' } : c)
  assert.equal(ciclosAnterioresEmAtraso(depois, 3, HOJE), 1)
})
await teste('A receber: com mais de um ciclo do contrato em atraso, só o mais recente mostra "aguardando"', () => {
  const dev = [
    { origem: 'pacote', id: 'a', contrato_id: 'k1', data_ref: '2026-11-07' }, { origem: 'pacote', id: 'b', contrato_id: 'k1', data_ref: '2026-12-05' },
    { origem: 'pacote', id: 'c', contrato_id: 'k2', data_ref: '2026-12-01' }, { origem: 'avulso', id: 'd', contrato_id: null, data_ref: '2026-12-01' },
  ]
  assert.deepEqual([...dividasComRenovacaoAguardando(dev)], ['pacoteb'])
})
await teste('servidor: renovação automática não exige mais ciclo pago; confere o limite de ciclos anteriores em atraso', () => {
  const servico = ler('../../../supabase/functions/renovar-contrato/servico.ts')
  const pend = ler('../../../supabase/functions/renovar-contrato/pendencias.ts')
  assert.doesNotMatch(servico, /situacao_financeira !== 'pago'/)
  assert.doesNotMatch(pend, /situacao_financeira !== 'pago'/)
  assert.match(servico, /renovacaoAguardandoPagamento\(/)
})
await teste('banco: concluir serviço de pacote não exige mais pagamento integral; rollback devolve a regra antiga', () => {
  const sql = ler('../../../supabase/candidatas/pacote_sem_pagamento_antecipado_20261219.sql')
  const rb = ler('../../../supabase/candidatas/pacote_sem_pagamento_antecipado_20261219_rollback.sql')
  assert.match(sql, /return new;/); assert.doesNotMatch(sql, /errcode='P0045'/)
  assert.match(rb, /errcode='P0045'/)
})
await teste('mensagens: o texto e as variáveis do modelo aprovado do último banho não foram alteradas por este item', () => {
  const sql = ler('../../../supabase/candidatas/pacote_sem_pagamento_antecipado_20261219.sql')
  assert.doesNotMatch(sql, /ULTIMO_BANHO|template|whatsapp/i)
})
await teste('telas: aviso no contrato, em A receber e na Agenda (sem bloquear agendamento)', () => {
  assert.match(ler('./DetalheContrato.tsx'), /<AvisoRenovacaoAguardando contratoId=\{contrato\.id\} \/>/)
  assert.match(ler('../financeiro/AReceber.tsx'), /AVISO_RENOVACAO_AGUARDANDO/)
  assert.match(ler('../agenda/FinanceiroPacotePainel.tsx'), /AVISO_PAGAMENTO_PENDENTE_AGENDA/)
  assert.equal(BLOQUEAR_AGENDAMENTO_DE_INADIMPLENTE, false)
})
console.log(`${n} testes de pacote sem pagamento antecipado aprovados.`)
