import assert from 'node:assert/strict'
import { centavos, interpretarReais, formatarReais, simularTransferencia, LIMITE_CENTAVOS } from './fundacao.ts'

assert.equal(interpretarReais('55'), 5500)
assert.equal(interpretarReais('55,5'), 5550)
assert.equal(interpretarReais('0,01'), 1)
assert.equal(interpretarReais(' 176,00 '), 17600)
assert.equal(interpretarReais('10000000000,00'), LIMITE_CENTAVOS)
assert.throws(() => interpretarReais('10000000000,01'))
for (const invalido of ['','1.000,00','1.23','1,234','-1','1e3','001','NaN','Infinity','1,','+2']) {
  assert.throws(() => interpretarReais(invalido), /FINANCEIRO_VALOR_INVALIDO/)
}
for (const invalido of [-1,0.1,NaN,Infinity,LIMITE_CENTAVOS+1]) {
  assert.throws(() => centavos(invalido), /FINANCEIRO_VALOR_INVALIDO/)
}
assert.equal(centavos(0),0)
assert.equal(formatarReais(centavos(17600)).replace(/\s/g,' '),'R$ 176,00')
assert.deepEqual(simularTransferencia(centavos(100000),centavos(0),centavos(25000)), {origem:75000,destino:25000,total:100000})
assert.deepEqual(simularTransferencia(centavos(1),centavos(0),centavos(2)), {origem:-1,destino:2,total:1})
assert.throws(() => simularTransferencia(centavos(1),centavos(0),centavos(0)))
console.log('PASS F01 domínio monetário — 27 verificações')
