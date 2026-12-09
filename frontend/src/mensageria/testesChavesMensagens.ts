import assert from 'node:assert/strict'
import { MENSAGENS_COM_CHAVE, pedidoDeConfirmacao, situacaoDaChave, type EntradaChave } from './chavesMensagens.ts'

const base: EntradaChave = { codigo: 'COMPROVANTE_AGENDAMENTO', modeloValido: true, ativacaoHabilitada: true, versaoPublicada: 3 }
const vinculada = { ativo: false, meta_template_id: '123', meta_nome: 'kaza_editor_x' }

// Ligada: só pode desligar.
let s = situacaoDaChave({ ...base, regra: { ...vinculada, ativo: true } })
assert.deepEqual([s.estado, s.podeLigar, s.podeDesligar], ['ligada', false, true])

// Desligada, vinculada, publicada, ativação liberada: pode ligar.
s = situacaoDaChave({ ...base, regra: vinculada })
assert.deepEqual([s.estado, s.podeLigar, s.podeDesligar], ['desligada', true, false])

// Sem regra ou sem modelo da Meta: nunca liga.
for (const regra of [undefined, { ativo: false, meta_template_id: null, meta_nome: null }, { ativo: false, meta_template_id: '1', meta_nome: null }]) {
  s = situacaoDaChave({ ...base, regra })
  assert.deepEqual([s.estado, s.podeLigar], ['sem_modelo', false])
}

// Cada condição que falta impede ligar.
for (const falta of [{ ativacaoHabilitada: null }, { ativacaoHabilitada: false }, { versaoPublicada: undefined }, { modeloValido: false }]) {
  s = situacaoDaChave({ ...base, ...falta, regra: vinculada })
  assert.deepEqual([s.estado, s.podeLigar], ['administrador', false], JSON.stringify(falta))
}

// Confirmação: o dono não liga; se estiver ligada, pode desligar.
s = situacaoDaChave({ ...base, codigo: 'CONFIRMACAO_AGENDAMENTO', regra: vinculada })
assert.deepEqual([s.estado, s.podeLigar, s.podeDesligar], ['administrador', false, false])
s = situacaoDaChave({ ...base, codigo: 'CONFIRMACAO_AGENDAMENTO', regra: { ...vinculada, ativo: true } })
assert.deepEqual([s.estado, s.podeLigar, s.podeDesligar], ['ligada', false, true])

// Fora do escopo: lembrete, check-in, cobrança, remarcar pelo cliente.
for (const fora of ['LEMBRETE_AGENDAMENTO', 'PET_PRONTO', 'CLIENTE_ENTROU_INADIMPLENCIA', 'REMARCACAO_SOLICITADA_WHATSAPP']) {
  assert.equal((MENSAGENS_COM_CHAVE as readonly string[]).includes(fora), false, fora)
}
assert.equal(MENSAGENS_COM_CHAVE.length, 9)

assert.match(pedidoDeConfirmacao('Pacote ativado', true), /clientes reais/)
assert.match(pedidoDeConfirmacao('Pacote ativado', false), /deixam de receber/)

console.log('OK: chaves ligar/desligar conferidas.')
