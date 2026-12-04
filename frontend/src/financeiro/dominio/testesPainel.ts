import assert from 'node:assert/strict'
import { formatarCentavos, validarPainel, hojeSaoPaulo, percentualBarra } from './painel.ts'
const fixture = {
 inicio:'2026-12-01',fim:'2026-12-03',abertura:'2026-12-03',dreParcial:true,
 bruto:'17600',taxas:'616',estornos:'0',devolucoes:'0',liquido:'16984',despesasPagas:'0',resultadoCaixa:'16984',saldoGerencial:'16984',receber:'0',atrasado:'0',pagar:'0',previsto30Dias:'0',creditoClientes:'0',adiantamentosClientes:'0',cartaoAConciliar:'16984',receitaCompetencia:'0',despesaCompetencia:'616',resultadoCompetencia:'-616',receitaDiferida:'17600',
 serie:[{mes:'2026-12',entradas:'17600',saidas:'0'}],categorias:[]
}
assert.deepEqual(validarPainel(fixture),fixture)
assert.equal(formatarCentavos('17600'),'R$ 176,00')
assert.equal(formatarCentavos('-616'),'− R$ 6,16')
assert.equal(formatarCentavos('900719925474099301'),'R$ 9.007.199.254.740.993,01')
assert.equal(hojeSaoPaulo(new Date('2026-12-04T01:00:00Z')),'2026-12-03')
assert.equal(percentualBarra('50',100n),50)
assert.equal(percentualBarra('200',100n),100)
assert.equal(percentualBarra('-1',100n),0)
assert.equal(percentualBarra('20',0n),0)
for (const bruto of [null,100,{},'1.2','NaN','1e5']) assert.throws(()=>validarPainel({...fixture,bruto}))
assert.throws(()=>validarPainel({...fixture,serie:[{mes:'2026-13',entradas:'1',saidas:'0'}]}))
assert.throws(()=>validarPainel({...fixture,categorias:[{categoria:'Insumos',centavos:42}]}))
assert.throws(()=>validarPainel({...fixture,dreParcial:null}))
console.log('PASS F08 domínio painel — 18 verificações')
