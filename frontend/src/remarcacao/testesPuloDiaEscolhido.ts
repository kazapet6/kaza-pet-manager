import assert from 'node:assert/strict'
import { mesmaSemanaContrato } from './semanaContrato.ts'
import {
  dataNaSemanaSeguinte, diasDaSemanaSeguinte, diaDaSemana, formatarDiaMes, mensagemConflitoPulo,
  planejarPuloDiaEscolhido, textoPreviaPulo, type OcorrenciaPulo,
} from './puloDiaEscolhido.ts'

const QUINTA = 4
const semanal: OcorrenciaPulo[] = [
  { ordem: 1, data: '2026-12-17', horario: '09:00' }, { ordem: 2, data: '2026-12-24', horario: '09:00' },
  { ordem: 3, data: '2026-12-31', horario: '09:00' }, { ordem: 4, data: '2027-01-07', horario: '09:00' },
]
const base = { diaSemanaFixo: QUINTA, pulosJaUsados: 0, administrador: false }
const datas = (p: ReturnType<typeof planejarPuloDiaEscolhido>) => { assert.equal(p.ok, true); return p.ok ? p.alvos.map(a => `${a.dataNova} ${a.horarioNovo}`) : [] }

// 1. Exemplo semanal do dono: pula 17/12 escolhendo terça 22/12 10h.
{
  assert.equal(diaDaSemana('2026-12-17'), QUINTA)
  const p = planejarPuloDiaEscolhido({ ...base, ocorrencias: semanal, ordemPulada: 1, dataEscolhida: '2026-12-22', horarioEscolhido: '10:00' })
  assert.deepEqual(datas(p), ['2026-12-22 10:00', '2026-12-31 09:00', '2027-01-07 09:00', '2027-01-14 09:00'])
  if (p.ok) { assert.equal(p.cicloTermina, '2027-01-14'); assert.equal(p.pulosUsados, 1); assert.equal(p.alvos[0].escolhido, true); assert.equal(p.alvos.filter(a => a.escolhido).length, 1) }
}
// 2. Quinzenal: o pulado vai para o dia escolhido; os seguintes andam +7 e mantêm os 14 dias entre eles.
{
  const q: OcorrenciaPulo[] = [{ ordem: 1, data: '2026-12-17', horario: '09:00' }, { ordem: 2, data: '2026-12-31', horario: '09:00' }, { ordem: 3, data: '2027-01-14', horario: '09:00' }]
  const p = planejarPuloDiaEscolhido({ ...base, ocorrencias: q, ordemPulada: 1, dataEscolhida: '2026-12-23', horarioEscolhido: '14:30' })
  assert.deepEqual(datas(p), ['2026-12-23 14:30', '2027-01-07 09:00', '2027-01-21 09:00'])
  if (p.ok) assert.equal(new Date(p.alvos[2].dataNova).getTime() - new Date(p.alvos[1].dataNova).getTime(), 14 * 86_400_000)
}
// 3. Pular depois de remarcar (quinta -> quarta dentro da semana): os seguintes voltam ao dia fixo da rotina.
{
  const r = semanal.map(o => o.ordem === 2 ? { ...o, data: '2026-12-23' } : o) // 24/12 remarcado para quarta 23/12
  const p = planejarPuloDiaEscolhido({ ...base, ocorrencias: r, ordemPulada: 1, dataEscolhida: '2026-12-21', horarioEscolhido: '08:00' })
  assert.deepEqual(datas(p), ['2026-12-21 08:00', '2026-12-31 09:00', '2027-01-07 09:00', '2027-01-14 09:00'])
}
// 4. Ocorrência intermediária: as anteriores ficam fora do plano (intactas) e contam para o fim do ciclo.
{
  const p = planejarPuloDiaEscolhido({ ...base, ocorrencias: semanal, ordemPulada: 3, dataEscolhida: '2027-01-05', horarioEscolhido: '11:00' })
  assert.deepEqual(datas(p), ['2027-01-05 11:00', '2027-01-14 09:00'])
  if (p.ok) { assert.deepEqual(p.alvos.map(a => a.ordem), [3, 4]); assert.equal(p.cicloTermina, '2027-01-14') }
}
// 5. Data fora da semana seguinte é recusada (mesma semana, duas semanas depois, e dia anterior).
for (const ruim of ['2026-12-17', '2026-12-20', '2026-12-28', '2026-12-31', '2026-12-14']) {
  const p = planejarPuloDiaEscolhido({ ...base, ocorrencias: semanal, ordemPulada: 1, dataEscolhida: ruim, horarioEscolhido: '10:00' })
  assert.equal(p.ok, false); assert.equal(p.ok ? '' : p.codigo, 'DATA_FORA_DA_SEMANA_SEGUINTE')
}
assert.deepEqual(diasDaSemanaSeguinte('2026-12-17'), ['2026-12-21', '2026-12-22', '2026-12-23', '2026-12-24', '2026-12-25', '2026-12-26', '2026-12-27'])
assert.equal(dataNaSemanaSeguinte('2026-12-17', '2026-12-27'), true)   // domingo ainda é a semana seguinte
assert.equal(dataNaSemanaSeguinte('2026-12-20', '2026-12-21'), true)   // domingo: a semana seguinte começa amanhã
assert.equal(dataNaSemanaSeguinte('2026-12-17', 'lixo'), false)
// 6. Terceiro pulo exige administrador; negado não gera plano nenhum.
{
  const negado = planejarPuloDiaEscolhido({ ...base, pulosJaUsados: 2, ocorrencias: semanal, ordemPulada: 1, dataEscolhida: '2026-12-22', horarioEscolhido: '10:00' })
  assert.equal(negado.ok, false); assert.equal(negado.ok ? '' : negado.codigo, 'PULO_EXIGE_ADMIN')
  const liberado = planejarPuloDiaEscolhido({ ...base, pulosJaUsados: 2, administrador: true, ocorrencias: semanal, ordemPulada: 1, dataEscolhida: '2026-12-22', horarioEscolhido: '10:00' })
  assert.equal(liberado.ok, true)
  const segundo = planejarPuloDiaEscolhido({ ...base, pulosJaUsados: 1, ocorrencias: semanal, ordemPulada: 1, dataEscolhida: '2026-12-22', horarioEscolhido: '10:00' })
  assert.equal(segundo.ok, true); if (segundo.ok) assert.equal(segundo.pulosUsados, 2)
}
// 7. Horário inválido, ocorrência inexistente, banho já realizado no meio.
assert.equal(planejarPuloDiaEscolhido({ ...base, ocorrencias: semanal, ordemPulada: 1, dataEscolhida: '2026-12-22', horarioEscolhido: '25:00' }).ok, false)
assert.equal(planejarPuloDiaEscolhido({ ...base, ocorrencias: semanal, ordemPulada: 9, dataEscolhida: '2026-12-22', horarioEscolhido: '10:00' }).ok, false)
assert.equal(planejarPuloDiaEscolhido({ ...base, ocorrencias: semanal.map(o => o.ordem === 2 ? { ...o, estado: 'concluido' } : o), ordemPulada: 1, dataEscolhida: '2026-12-22', horarioEscolhido: '10:00' }).ok, false)
// 8. Nunca dois banhos na mesma semana e o plano não cria nem remove banhos (quantidade preservada).
{
  const p = planejarPuloDiaEscolhido({ ...base, ocorrencias: semanal, ordemPulada: 1, dataEscolhida: '2026-12-27', horarioEscolhido: '10:00' })
  assert.equal(p.ok, true)
  if (p.ok) {
    assert.equal(p.alvos.length, 4)
    const semanas = p.alvos.map(a => diasDaSemanaSeguinte(a.dataNova)[0])
    assert.equal(new Set(semanas).size, 4)
  }
}
// 9. Prévia e mensagem de conflito em português simples.
assert.equal(textoPreviaPulo({ dataEscolhida: '2026-12-22', horario: '10:00', proximas: ['2026-12-31', '2027-01-07', '2027-01-14'], cicloTermina: '2027-01-14', pulosUsados: 1 }),
  'Este banho: 22/12 10:00. Próximos: 31/12, 07/01, 14/01. Ciclo termina em 14/01. Pulos usados: 1 de 2.')
assert.equal(mensagemConflitoPulo('2027-01-07'), 'Não há horário livre em 07/01/2027. Nada foi alterado.')
assert.equal(formatarDiaMes('2026-12-05'), '05/12')
// 10. Remarcar (regra existente, só pacote): dentro da mesma semana civil; fora dela o operador é mandado ao Pular banho.
assert.equal(mesmaSemanaContrato('2026-12-17', '2026-12-21'), false)   // segunda seguinte: fora
assert.equal(mesmaSemanaContrato('2026-12-17', '2026-12-14'), true)    // segunda da mesma semana
assert.equal(mesmaSemanaContrato('2026-12-17', '2026-12-20'), true)    // domingo da mesma semana
assert.equal(mesmaSemanaContrato('2026-12-20', '2026-12-21'), false)   // domingo -> segunda é outra semana
console.log('Pulo com dia escolhido e regra de Remarcar: OK')
