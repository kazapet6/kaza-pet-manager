import assert from 'node:assert/strict'
import { BOTOES_RAPIDOS_COBRANCA, EVENTOS_META_EDITORIAIS, EVENTOS_COM_BOTOES, rotulosDosBotoes, versaoPublicada, prepararRevisaoMeta } from './modelosMetaEditorial.ts'
import { rotulosDeBotoes } from '../../../supabase/functions/mensageria-templates-meta/modelosEditoriais.ts'
const evento = 'COMPROVANTE_AGENDAMENTO'
const exemplo = { id:'00000000-0000-0000-0000-000000000001', evento, versao:2,
  texto:'Olá, {{NOME_TUTOR}}! 💚\n\nO horário de {{NOME_PET}} foi agendado com sucesso! 🐾\n\n📅 Data: {{DATA_AGENDAMENTO}}\n⏰ Horário: {{HORARIO_AGENDAMENTO}}\n🛁 Serviços: {{SERVICOS}}\n\nEstamos ansiosos esperando por vocês! 🧡',
  exemplos:{ NOME_TUTOR:'Mariana', NOME_PET:'Luna', DATA_AGENDAMENTO:'03/12/2026', HORARIO_AGENDAMENTO:'09:00', SERVICOS:'Banho e tosa' } }
assert.equal(EVENTOS_META_EDITORIAIS.length,12)
assert.deepEqual(EVENTOS_COM_BOTOES, ['COBRANCA_DIVIDA_DIARIA', 'COBRANCA_PACOTE_LEMBRETE', 'COBRANCA_PACOTE_VENCIMENTO'])
assert.equal(BOTOES_RAPIDOS_COBRANCA.COBRANCA_DIVIDA_DIARIA.length, 2)
assert.equal(BOTOES_RAPIDOS_COBRANCA.COBRANCA_PACOTE_LEMBRETE.length, 1)
assert.equal(BOTOES_RAPIDOS_COBRANCA.COBRANCA_PACOTE_VENCIMENTO.length, 1)
assert.deepEqual(rotulosDosBotoes(['Desconheço esta cobrança', 'Falar com a equipe'], 2), ['Desconheço esta cobrança', 'Falar com a equipe'])
assert.deepEqual(rotulosDosBotoes(['Falar com a equipe'], 1), ['Falar com a equipe'])
assert.equal(rotulosDosBotoes(['', 'Falar com a equipe'], 2), null)
assert.equal(rotulosDosBotoes(['Falar com a equipe'], 2), null)
assert.deepEqual(rotulosDeBotoes('COBRANCA_DIVIDA_DIARIA', BOTOES_RAPIDOS_COBRANCA.COBRANCA_DIVIDA_DIARIA), ['Desconheço esta cobrança', 'Falar com a equipe'])
assert.deepEqual(rotulosDeBotoes('COBRANCA_PACOTE_LEMBRETE', BOTOES_RAPIDOS_COBRANCA.COBRANCA_PACOTE_LEMBRETE), ['Falar com a equipe'])
assert.deepEqual(rotulosDeBotoes('COBRANCA_PACOTE_VENCIMENTO', BOTOES_RAPIDOS_COBRANCA.COBRANCA_PACOTE_VENCIMENTO), ['Falar com a equipe'])
assert.equal(rotulosDeBotoes('COBRANCA_DIVIDA_DIARIA', []), null)
assert.equal(rotulosDeBotoes('COBRANCA_RESPOSTA_RECEBIDA', ['Falar com a equipe']), null)
const eventoTaxi = 'COMPROVANTE_AGENDAMENTO_TAXIDOG'
assert.ok(EVENTOS_META_EDITORIAIS.some(e=>e.codigo===eventoTaxi))
const taxi = {...exemplo, id:'00000000-0000-0000-0000-000000000002', evento:eventoTaxi, versao:1,
  texto:exemplo.texto.replace('⏰ Horário:', '🚗 Transporte:'),
  exemplos:{...exemplo.exemplos,HORARIO_AGENDAMENTO:'entre 09h e 09h30 (busca)'}}
const revisaoTaxi = prepararRevisaoMeta(taxi,eventoTaxi,1)
assert.equal(revisaoTaxi.parametros[3].exemplo,'entre 09h e 09h30 (busca)')
assert.match(revisaoTaxi.corpo,/🚗 Transporte: \{\{4\}\}/u)
assert.throws(()=>prepararRevisaoMeta(taxi,evento,1),/VERSAO_DIVERGENTE/)
assert.equal(versaoPublicada({publicacoes_internas:{[evento]:2,[eventoTaxi]:1}},eventoTaxi),1)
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
console.log('PASS — versão, texto, botões, ordem de parâmetros e bloqueios.')

const propostasPacotes = [
  {
    "evento": "PACOTE_ATIVADO",
    "nome": "Pacote ativado",
    "texto": "Olá, {{NOME_TUTOR}}! 💚\n\nO pacote {{NOME_PACOTE}} de {{NOME_PET}} foi ativado com pagamento confirmado.\n\n📅 Início do ciclo: {{DATA_INICIO_CICLO}}.\n\nAgradecemos pela confiança!",
    "exemplos": {
      "NOME_TUTOR": "Mariana",
      "NOME_PACOTE": "Banho semanal",
      "NOME_PET": "Luna",
      "DATA_INICIO_CICLO": "04/12/2026"
    }
  },
  {
    "evento": "PACOTE_RENOVADO",
    "nome": "Pacote renovado",
    "texto": "Olá, {{NOME_TUTOR}}! 💚\n\nO pacote {{NOME_PACOTE}} de {{NOME_PET}} foi renovado com pagamento confirmado.\n\n📅 Início do novo ciclo: {{DATA_INICIO_CICLO}}.\n\nAgradecemos pela confiança!",
    "exemplos": {
      "NOME_TUTOR": "Mariana",
      "NOME_PACOTE": "Banho semanal",
      "NOME_PET": "Luna",
      "DATA_INICIO_CICLO": "04/12/2026"
    }
  },
  {
    "evento": "ULTIMO_BANHO_PACOTE",
    "nome": "Último banho do pacote",
    "texto": "Olá, {{NOME_TUTOR}}! 💚\n\nO último banho do pacote de {{NOME_PET}} foi concluído!\n\n📋 *Resumo do pacote*\n• Pacote: {{NOME_PACOTE}}\n• Banhos utilizados: {{BANHOS_UTILIZADOS}} de {{TOTAL_BANHOS_PACOTE}}\n• Banhos restantes: {{BANHOS_RESTANTES}}\n\nAgradecemos pela confiança!",
    "exemplos": {
      "NOME_TUTOR": "Ana",
      "NOME_PET": "Thor",
      "NOME_PACOTE": "Banho semanal",
      "BANHOS_UTILIZADOS": "4",
      "TOTAL_BANHOS_PACOTE": "4",
      "BANHOS_RESTANTES": "0"
    }
  }
]
for (const [i, proposta] of propostasPacotes.entries()) {
  assert.ok(EVENTOS_META_EDITORIAIS.some(e => e.codigo === proposta.evento))
  const m = { id: '00000000-0000-0000-0000-00000000000' + (i+3), evento: proposta.evento, versao: 1, texto: proposta.texto, exemplos: proposta.exemplos }
  const revisao = prepararRevisaoMeta(m, proposta.evento, 1)
  assert.deepEqual(revisao.parametros.map(p => p.tag), [...proposta.texto.matchAll(/\{\{([A-Z_]+)\}\}/g)].map(x=>x[1]))
  assert.equal(revisao.parametros[0].tag, 'NOME_TUTOR')
  assert.ok(revisao.parametros.every(p => p.exemplo.trim()))
  assert.throws(() => prepararRevisaoMeta({...m, exemplos:{}}, proposta.evento, 1), /TAG_INCOMPATIVEL/)
}
console.log('PASS — três novos modelos e ordem de parâmetros.')
