import assert from 'node:assert/strict'
import { dataSimples, estadoSimples, explicacaoDoEstado, nomeDaMensagem, opcoesDeFiltro, rotuloEstado } from './historicoSimples.ts'
import { montarNomes, primeiroNome, textoDeQuem } from './nomesHistorico.ts'

// Retorno da Meta prevalece sobre o estado interno.
assert.equal(estadoSimples('enviada', 'read'), 'lida')
assert.equal(estadoSimples('enviada', 'delivered'), 'entregue')
assert.equal(estadoSimples('enviada', 'sent'), 'enviada')
assert.equal(estadoSimples('enviada', 'failed'), 'falhou')
assert.equal(estadoSimples('enviada', null), 'enviada')
assert.equal(estadoSimples('falhou', null), 'falhou')

// "Em andamento" foi trocado por estados que dizem o que acontece de verdade.
assert.equal(estadoSimples('pendente', null), 'agendada')
assert.equal(estadoSimples('processando', null), 'enviando')
assert.equal(estadoSimples('resultado_incerto', null), 'sem_confirmacao')
assert.equal(estadoSimples('qualquer_coisa', null), 'agendada')
// Cancelada por mudança no agendamento NÃO é falha.
assert.equal(estadoSimples('cancelada', null), 'cancelada')
assert.equal(rotuloEstado('cancelada', 'agendamento_alterado'), 'Cancelada (agendamento alterado)')
assert.equal(rotuloEstado('cancelada', 'cancelado'), 'Cancelada (agendamento cancelado)')
assert.equal(rotuloEstado('cancelada', null), 'Cancelada')
assert.equal(rotuloEstado('agendada'), 'Agendada')
assert.ok(!opcoesDeFiltro().some(o => /andamento/i.test(o.rotulo)))
assert.match(explicacaoDoEstado('agendada') ?? '', /aguarda o horário/)
assert.equal(explicacaoDoEstado('lida'), null)

assert.equal(nomeDaMensagem('NOVO_AGENDAMENTO'), 'Solicitação de confirmação')
assert.equal(nomeDaMensagem('PACOTE_ATIVADO'), 'Pacote ativado')
assert.equal(nomeDaMensagem('CODIGO_DESCONHECIDO'), 'Outra mensagem')
assert.match(dataSimples('2026-12-08T15:30:00Z'), /08\/12\/2026.*12:30/)
assert.equal(dataSimples('lixo'), '—')

// Nomes: primeiro nome do tutor e nome do pet; nunca telefone.
assert.equal(primeiroNome('  Maria  da Silva '), 'Maria')
assert.equal(primeiroNome(''), null)
assert.equal(primeiroNome(null), null)
const nomes = montarNomes(
  [{ id: 'a1', grupo_agendamento_id: 'g1', pet_nome_snapshot: 'Pipoca', telefone: '5531999999999' }],
  [{ id: 'g1', cliente_id: 'c1' }],
  [{ id: 'c1', nome: 'Maria da Silva', telefone: '5531999999999' }],
)
assert.deepEqual(nomes.get('a1'), { tutor: 'Maria', pet: 'Pipoca' })
assert.equal(textoDeQuem(nomes.get('a1')), 'Maria · Pipoca')
assert.equal(JSON.stringify([...nomes]).includes('5531'), false)
assert.equal(textoDeQuem(undefined), null)
assert.equal(textoDeQuem({ tutor: null, pet: null }), null)
assert.equal(textoDeQuem({ tutor: null, pet: 'Thor' }), 'Thor')

console.log('OK: histórico simples conferido.')
