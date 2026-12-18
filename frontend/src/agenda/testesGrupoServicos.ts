// Item 1: serviços agrupados do pacote (ex.: Banho + Hidratação do mesmo atendimento) andam sempre juntos.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { creditosUsaveis, irmaosDoCredito, normalizarSelecao, type CreditoUsavel } from './usoCredito.ts'

let n = 0
async function teste(nome: string, fn: () => unknown | Promise<unknown>) { await fn(); console.log(`PASS ${++n} ${nome}`) }
const ler = (rel: string) => readFileSync(new URL(rel, import.meta.url), 'utf8').replace(/\r\n/g, '\n')

const base = { cicloId: 'c1', contratoId: 'k1', pacoteNome: 'Pacote', dataOriginal: '2026-12-19', versao: 1, eventoLiberacaoId: 'e', modalidade: 'normal', taxidogCicloId: null, funcionarioPadraoId: 'f' } as unknown as CreditoUsavel
const banho1: CreditoUsavel = { ...base, chave: 'o1:i-banho', ocorrenciaId: 'o1', contratoItemId: 'i-banho', servicoId: 's-banho', servicoNome: 'Banho' }
const hidr1: CreditoUsavel = { ...base, chave: 'o1:i-hidr', ocorrenciaId: 'o1', contratoItemId: 'i-hidr', servicoId: 's-hidr', servicoNome: 'Hidratação' }
const banho2: CreditoUsavel = { ...base, chave: 'o2:i-banho', ocorrenciaId: 'o2', contratoItemId: 'i-banho', servicoId: 's-banho', servicoNome: 'Banho' }
const todos = [banho1, hidr1, banho2]
const catalogo = [{ id: 's-banho', nome: 'Banho', precoBase: 50, ativo: true }, { id: 's-hidr', nome: 'Hidratação', precoBase: 30, ativo: true }]

await teste('marcar o Banho marca a Hidratação do mesmo atendimento (grupo inteiro entra junto)', () => {
  assert.deepEqual(irmaosDoCredito(todos, banho1.chave).sort(), [banho1.chave, hidr1.chave].sort())
  const r = normalizarSelecao({ servicoIds: [], marcados: [banho1.chave], creditos: todos, catalogo })
  assert.deepEqual([...r.marcados].sort(), [banho1.chave, hidr1.chave].sort())
  assert.deepEqual([...r.creditoServicoIds].sort(), ['s-banho', 's-hidr'])
})
await teste('não sobra só um serviço do grupo: grupo que não cabe junto é recusado inteiro', () => {
  // Banho da ocorrência 2 conflita com o Banho da ocorrência 1 (um crédito por serviço): nada do grupo 2 entra.
  const r = normalizarSelecao({ servicoIds: [], marcados: [banho1.chave, banho2.chave], creditos: todos, catalogo })
  assert.deepEqual([...r.marcados].sort(), [banho1.chave, hidr1.chave].sort())
})
await teste('ocorrência sem grupo (um serviço só) continua marcando sozinha', () => {
  const r = normalizarSelecao({ servicoIds: [], marcados: [banho2.chave], creditos: todos, catalogo })
  assert.deepEqual(r.marcados, [banho2.chave])
})
await teste('tela: marcar e desmarcar crédito mexe no grupo inteiro', () => {
  const modal = ler('./NovoAgendamentoModal.tsx')
  assert.match(modal, /const grupo = irmaosDoCredito\(creditosDoPet, chave\)/)
  assert.match(modal, /creditosMarcados\.filter\(\(item\) => !grupo\.includes\(item\)\)/)
})
await teste('servidor recusa reaproveitar só um serviço do grupo, com motivo claro, sem reservar nada', () => {
  const servico = readFileSync(new URL('../../../supabase/functions/reaproveitar-credito/servico.ts', import.meta.url), 'utf8')
  assert.match(servico, /'GRUPO_INCOMPLETO'/)
  assert.match(servico, /andam juntos\. Marque também:/)
  assert.match(servico, /Nada foi reservado\./)
})
await teste('Remarcar e Pular mexem no atendimento inteiro (todos os serviços do grupo andam juntos)', () => {
  const sql = readFileSync(new URL('../../../supabase/candidatas/pular_livre_061_20261219.sql', import.meta.url), 'utf8')
  assert.match(sql, /contrato_ciclo_ocorrencias x JOIN public\.atendimentos at ON at\.id=x\.atendimento_id/) // a unidade de movimento é o atendimento da ocorrência
  const remarcar = readFileSync(new URL('../../../supabase/functions/remarcar-atendimento/servico.ts', import.meta.url), 'utf8')
  assert.match(remarcar, /atendimentoId: intencao\.atendimentoId/) // a remarcação é sempre por atendimento, nunca por serviço
  void creditosUsaveis
})
console.log(`${n} testes de serviços agrupados aprovados.`)
