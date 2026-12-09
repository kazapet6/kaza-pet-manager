import assert from 'node:assert/strict'
import { CONFIRMACAO_FIXA, previaConfirmacaoFixa } from './confirmacaoFixa.ts'
import { prepararSolicitacaoTemplateMeta } from '../../../supabase/functions/mensageria-confirmacao-hml/solicitacaoTemplateMeta.ts'

// Igual ao modelo que está no Git: mesmo texto e mesmos botões, na mesma ordem.
const modelo = prepararSolicitacaoTemplateMeta()
const corpo = modelo.components.find(c => c.type === 'BODY')
const botoes = modelo.components.find(c => c.type === 'BUTTONS')
assert.equal(corpo?.type === 'BODY' && corpo.text, CONFIRMACAO_FIXA.corpo)
assert.deepEqual(botoes?.type === 'BUTTONS' && botoes.buttons.map(b => b.text), [...CONFIRMACAO_FIXA.botoes])
assert.deepEqual([...CONFIRMACAO_FIXA.botoes], ['Confirmar', 'Remarcar'])

const previa = previaConfirmacaoFixa()
assert.ok(!previa.includes('{{'))
assert.match(previa, /Olá, Mariana!.*banho de Thor.*24\/11\/2026 às 09:00 na KAZA PET.*Podemos confirmar esse horário\?/s)
console.log('OK: confirmação fixa conferida.')
