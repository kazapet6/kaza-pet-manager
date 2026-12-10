import assert from 'node:assert/strict'
import fs from 'node:fs'
import { opcoesServicoBase, rotuloAdicional, validarAdicionalDePacote } from './adicionalPacote.ts'
const cat = [
  { id: 'banho', nome: 'Banho', ativo: true },
  { id: 'tosa', nome: 'Tosa na tesoura', ativo: true, exigeCreditoDeServicoId: 'banho' },
  { id: 'hidra', nome: 'Hidratação', ativo: true },
  { id: 'velho', nome: 'Antigo', ativo: false },
]
assert.equal(rotuloAdicional(cat[1], cat), 'Adicional de Banho')
assert.equal(rotuloAdicional(cat[0], cat), null)
assert.deepEqual(opcoesServicoBase('hidra', cat).map(s => s.id), ['banho'])
assert.deepEqual(opcoesServicoBase(null, cat).map(s => s.id), ['banho', 'hidra'])
assert.equal(validarAdicionalDePacote({ servicoId: 'hidra', adicional: false, baseId: '', catalogo: cat }), null)
assert.match(validarAdicionalDePacote({ servicoId: 'hidra', adicional: true, baseId: '', catalogo: cat })!, /Escolha/)
assert.match(validarAdicionalDePacote({ servicoId: 'hidra', adicional: true, baseId: 'hidra', catalogo: cat })!, /próprio/)
assert.match(validarAdicionalDePacote({ servicoId: 'hidra', adicional: true, baseId: 'tosa', catalogo: cat })!, /outro adicional/)
assert.match(validarAdicionalDePacote({ servicoId: 'banho', adicional: true, baseId: 'hidra', catalogo: cat })!, /base do adicional/)
assert.equal(validarAdicionalDePacote({ servicoId: 'hidra', adicional: true, baseId: 'banho', catalogo: cat }), null)
assert.equal(validarAdicionalDePacote({ servicoId: null, adicional: true, baseId: 'banho', catalogo: cat }), null)
const tela = fs.readFileSync(new URL('./Servicos.tsx', import.meta.url), 'utf8')
assert.ok(tela.includes('Este serviço é adicional de pacote?') && tela.includes('exigeCreditoDeServicoId: adicionalPacote ? baseCreditoId : null') && tela.includes('rotuloAdicional('))
const dados = fs.readFileSync(new URL('../data/configuracaoAgenda.ts', import.meta.url), 'utf8')
assert.ok(dados.includes('exige_credito_de_servico_id: dados.exigeCreditoDeServicoId ?? null'))
console.log('Testes de adicional de pacote (cadastro) aprovados.')
