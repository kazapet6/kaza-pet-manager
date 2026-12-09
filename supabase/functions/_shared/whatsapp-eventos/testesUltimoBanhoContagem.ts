// Teste local da contagem do "Último banho do pacote" (só banhos nos números). Sem banco, sem Meta.
// Rodar: node --experimental-strip-types supabase/functions/_shared/whatsapp-eventos/testesUltimoBanhoContagem.ts
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { decidirUltimoBanhoContagem, type Credito, type EstadoCredito } from './ultimoBanhoContagem.ts'

const c = (servico: string, estado: EstadoCredito, atendimentoId: string | null): Credito => ({ servico, estado, atendimentoId })
const base = { atendimentoConcluido: true, eventoJaRegistrado: false }

// Caso real (contrato f8e9686b, ciclo d1e945df): 2 Banho + 1 Hidratação na 1ª visita. Deve dar 2 de 2, não 3 de 3.
const real = [c('Banho', 'consumido', 'v1'), c('Hidratação', 'consumido', 'v1'), c('Banho', 'consumido', 'v2')]
assert.deepEqual(decidirUltimoBanhoContagem({ ...base, creditosDoCiclo: real, atendimentoId: 'v2' }), { dispara: true, total: 2, utilizados: 2, restantes: 0 })

// Só banhos (serviços diferentes): conta todos.
const so = [c('Banho e tosa na maquina', 'consumido', 'a'), c('Banho e tosa bebê', 'consumido', 'b'), c('Banho e tosa na tesoura', 'consumido', 'c'), c('Banho', 'consumido', 'd')]
assert.deepEqual(decidirUltimoBanhoContagem({ ...base, creditosDoCiclo: so, atendimentoId: 'd' }), { dispara: true, total: 4, utilizados: 4, restantes: 0 })

// Banho + extra na mesma visita: o extra não entra nos números.
const mesma = [c('Banho', 'consumido', 'x1'), c('Carding', 'consumido', 'x1'), c('Corte de unhas', 'consumido', 'x1')]
assert.deepEqual(decidirUltimoBanhoContagem({ ...base, creditosDoCiclo: mesma, atendimentoId: 'x1' }), { dispara: true, total: 1, utilizados: 1, restantes: 0 })

// Extra em visita separada: o gatilho espera o extra (último atendimento do ciclo), mas os números seguem só de banho.
const separada = [c('Banho', 'consumido', 'y1'), c('Banho', 'consumido', 'y2'), c('Escovação de Dentes', 'reservado', null)]
assert.deepEqual(decidirUltimoBanhoContagem({ ...base, creditosDoCiclo: separada, atendimentoId: 'y2' }), { dispara: false, motivo: 'ainda_restam_sessoes' })
const separadaFim = [c('Banho', 'consumido', 'y1'), c('Banho', 'consumido', 'y2'), c('Escovação de Dentes', 'consumido', 'y3')]
assert.deepEqual(decidirUltimoBanhoContagem({ ...base, creditosDoCiclo: separadaFim, atendimentoId: 'y3' }), { dispara: true, total: 2, utilizados: 2, restantes: 0 })

// Pacote só de extras: não envia.
const extras = [c('Hidratação', 'consumido', 'e1'), c('Tosa na tesoura', 'consumido', 'e2')]
assert.deepEqual(decidirUltimoBanhoContagem({ ...base, creditosDoCiclo: extras, atendimentoId: 'e2' }), { dispara: false, motivo: 'sem_banho' })

// Perdido não conta (nem no total, nem como pendente); duplicado e não concluído continuam travados.
assert.deepEqual(decidirUltimoBanhoContagem({ ...base, creditosDoCiclo: [c('Banho', 'consumido', 'p1'), c('Banho', 'perdido', null), c('Hidratação', 'perdido', null)], atendimentoId: 'p1' }), { dispara: true, total: 1, utilizados: 1, restantes: 0 })
assert.equal(decidirUltimoBanhoContagem({ ...base, eventoJaRegistrado: true, creditosDoCiclo: real, atendimentoId: 'v2' }).dispara, false)
assert.equal(decidirUltimoBanhoContagem({ ...base, atendimentoConcluido: false, creditosDoCiclo: real, atendimentoId: 'v2' }).dispara, false)
// Serviço novo é fácil de classificar: basta entrar na lista.
const novo = [c('Spa Premium', 'consumido', 'n1')]
assert.equal(decidirUltimoBanhoContagem({ ...base, creditosDoCiclo: novo, atendimentoId: 'n1' }).dispara, false)
assert.equal(decidirUltimoBanhoContagem({ ...base, creditosDoCiclo: novo, atendimentoId: 'n1', servicosBanho: ['Spa Premium'] }).dispara, true)

// O rascunho de migration segue a mesma regra e não mexe em regra, modelo ou Resumo.
const sql = readFileSync(new URL('../../../candidatas/ultimo_banho_contagem_20261209.sql', import.meta.url), 'utf8')
const limpo = sql.replace(/--.*$/gm, '')
assert.match(limpo, /create table mensageria_interna\.whatsapp_servicos_banho/)
assert.match(limpo, /'Banho','Banho e tosa bebê','Banho e tosa na maquina','Banho e tosa na tesoura'/)
assert.match(limpo, /ct\.pendentes_ciclo=0 and ct\.total>0/)
assert.match(limpo, /filter \(where eh_banho and estado_comercial='consumido'\) consumidos/)
assert.match(limpo, /estado_comercial<>'perdido'/)
assert.ok(!/whatsapp_regras_evento|whatsapp_registrar_evento|RESUMO_USO_PACOTE|meta_corpo/.test(limpo), 'não pode mexer em regra, evento ou Resumo')
console.log('OK: contagem do último banho conferida.')
