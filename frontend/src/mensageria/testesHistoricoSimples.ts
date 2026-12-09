import assert from 'node:assert/strict'
import { dataSimples, estadoSimples, nomeDaMensagem, opcoesDeFiltro, rotuloEstado } from './historicoSimples.ts'

// Retorno da Meta prevalece sobre o estado interno.
assert.equal(estadoSimples('enviada', 'read'), 'lida')
assert.equal(estadoSimples('enviada', 'delivered'), 'entregue')
assert.equal(estadoSimples('enviada', 'sent'), 'enviada')
assert.equal(estadoSimples('enviada', 'failed'), 'falhou')
assert.equal(estadoSimples('enviada', null), 'enviada')
// Sem retorno da Meta, vale o estado interno.
assert.equal(estadoSimples('falhou', null), 'falhou')
assert.equal(estadoSimples('cancelada', null), 'falhou')
for (const s of ['pendente', 'processando', 'resultado_incerto', 'qualquer_coisa']) {
  assert.equal(estadoSimples(s, null), 'andamento', s)
}

assert.equal(rotuloEstado('entregue'), 'Entregue')
assert.deepEqual(opcoesDeFiltro().map(o => o.rotulo), ['Enviada', 'Entregue', 'Lida', 'Falhou', 'Em andamento'])

assert.equal(nomeDaMensagem('PACOTE_ATIVADO'), 'Pacote ativado')
assert.equal(nomeDaMensagem('COMPROVANTE_AGENDAMENTO_TAXIDOG'), 'Comprovante de agendamento (TaxiDog)')
assert.equal(nomeDaMensagem('CODIGO_DESCONHECIDO'), 'Outra mensagem')

assert.match(dataSimples('2026-12-08T15:30:00Z'), /08\/12\/2026.*12:30/)
assert.equal(dataSimples('lixo'), '—')

console.log('OK: histórico simples conferido.')
