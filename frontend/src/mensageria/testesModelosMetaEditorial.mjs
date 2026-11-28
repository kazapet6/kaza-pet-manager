import assert from 'node:assert/strict'
import { EVENTOS_META_EDITORIAIS, versaoPublicada, prepararRevisaoMeta } from './modelosMetaEditorial.ts'
const evento = 'COMPROVANTE_AGENDAMENTO'
const exemplo = { id:'00000000-0000-0000-0000-000000000001', evento, versao:2,
  texto:'Olá, {{NOME_TUTOR}}! 💚\n\nO horário de {{NOME_PET}} foi agendado com sucesso! 🐾\n\n📅 Data: {{DATA_AGENDAMENTO}}\n⏰ Horário: {{HORARIO_AGENDAMENTO}}\n🛁 Serviços: {{SERVICOS}}\n\nEstamos ansiosos esperando por vocês! 🧡',
  exemplos:{ NOME_TUTOR:'Mariana', NOME_PET:'Luna', DATA_AGENDAMENTO:'03/12/2026', HORARIO_AGENDAMENTO:'09:00', SERVICOS:'Banho e tosa' } }
assert.equal(EVENTOS_META_EDITORIAIS.length,4)
assert.equal(versaoPublicada({ publicacoes_internas:{[evento]:2}, rascunhos:[{versao:3}] },evento),2)
assert.equal(versaoPublicada({ publicacoes_internas:{} },evento),null)
assert.equal(versaoPublicada({ publicacoes_internas:{[evento]:'2'} },evento),null)
const r=prepararRevisaoMeta(exemplo,evento,2)
assert.equal(r.modelo.texto,exemplo.texto)
assert.deepEqual(r.parametros.map(p=>p.tag),['NOME_TUTOR','NOME_PET','DATA_AGENDAMENTO','HORARIO_AGENDAMENTO','SERVICOS'])
assert.match(r.corpo,/Olá, \{\{1\}\}!/)
assert.match(r.corpo,/Serviços: \{\{5\}\}/)
assert.equal(r.nomeMeta,'kaza_editor_00000000000000000000000000000001')
assert.throws(()=>prepararRevisaoMeta(exemplo,evento,1),/VERSAO_DIVERGENTE/)
assert.throws(()=>prepararRevisaoMeta(exemplo,'AGENDAMENTO_CANCELADO',2),/VERSAO_DIVERGENTE/)
assert.throws(()=>prepararRevisaoMeta({...exemplo,texto:'Olá {{DESCONHECIDA}}'},evento,2),/TAG_INCOMPATIVEL/)
assert.throws(()=>prepararRevisaoMeta({...exemplo,texto:'Olá {{NOME_TUTOR}'},evento,2),/CORPO_INVALIDO/)
assert.throws(()=>prepararRevisaoMeta({...exemplo,texto:'x'.repeat(1025)},evento,2),/CORPO_INVALIDO/)
assert.throws(()=>prepararRevisaoMeta(null,evento,2),/VERSAO_PUBLICADA_OBRIGATORIA/)
console.log('PASS — 13 verificações de versão, texto, ordem de parâmetros e bloqueios.')
