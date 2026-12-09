// Teste local da data do "Resumo de uso do pacote" (próximo atendimento / início do próximo ciclo).
// Sem banco, sem Meta, sem chaves.
// Rodar: node --experimental-strip-types supabase/functions/_shared/whatsapp-eventos/testesProximoCicloResumo.ts
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dataProximoBanhoDoResumo, dataProximoCiclo, type EntradaProximoCiclo } from './proximoCicloResumo.ts'
import { conferirTemplate, corpoDeEnvio, prepararCorpoMeta, type TemplateMeta, type VinculoTemplate } from './templates.ts'

// Pacote quinzenal real do teste de produção: 2 banhos, 09/12 e 23/12, renovação automática.
const quinzenal: EntradaProximoCiclo = {
  contratoAtivo: true, renovacaoAutomatica: true, cicloPago: true, creditosPendentes: 0, valorContratado: 200, cicloSeguinte: null,
  datasDoCiclo: ['2026-12-09', '2026-12-23'], ultimaDataDoCiclo: '2026-12-23', hoje: '2026-12-09', cadenciaBanhoDias: 14,
}

// 1) Com próximo atendimento agendado: nada muda (vale a data dele).
assert.equal(dataProximoBanhoDoResumo('2026-12-23', quinzenal, 2, 1), '2026-12-23')

// 2) Sem próximo agendado, com renovação: início previsto do próximo ciclo.
assert.equal(dataProximoCiclo(quinzenal), '2027-01-06')
assert.equal(dataProximoBanhoDoResumo(null, quinzenal, 2, 2), '2027-01-06')
// ...igual ao ciclo 2 que o sistema realmente criou para esse contrato (06/01/2027).
assert.equal(dataProximoCiclo({ ...quinzenal, cicloSeguinte: { estado: 'reservado', dataAncora: '2027-01-06' } }), '2027-01-06')

// 3) Sem próximo agendado e sem renovação: não promete ciclo novo (texto de antes).
const semRenovacao = { ...quinzenal, renovacaoAutomatica: false }
assert.equal(dataProximoCiclo(semRenovacao), null)
assert.equal(dataProximoBanhoDoResumo(null, { ...semRenovacao, creditosPendentes: 1 }, 2, 1), 'A definir')
assert.equal(dataProximoBanhoDoResumo(null, semRenovacao, 2, 2), 'Não há outro banho neste ciclo')

// 4) Contrato que não está ativo, ou ciclo não pago: não calcula.
assert.equal(dataProximoCiclo({ ...quinzenal, contratoAtivo: false }), null)
assert.equal(dataProximoCiclo({ ...quinzenal, cicloPago: false }), null)
assert.equal(dataProximoCiclo({ ...quinzenal, cicloPago: false, valorContratado: 0 }), '2027-01-06') // cortesia sem valor

// 5) Ciclo 2 em diante: usa as datas do próprio ciclo (06/01 e 20/01 → próximo 03/02).
const ciclo2 = { ...quinzenal, datasDoCiclo: ['2027-01-06', '2027-01-20'], ultimaDataDoCiclo: '2027-01-20', hoje: '2027-01-06' }
assert.equal(dataProximoCiclo(ciclo2), '2027-02-03')
// Já existe o ciclo seguinte pronto: vale a data dele. Ciclo seguinte que pede revisão ou cancelado: não promete data.
assert.equal(dataProximoCiclo({ ...ciclo2, cicloSeguinte: { estado: 'em_andamento', dataAncora: '2027-02-10' } }), '2027-02-10')
assert.equal(dataProximoCiclo({ ...ciclo2, cicloSeguinte: { estado: 'requer_revisao', dataAncora: '2027-02-03' } }), null)
assert.equal(dataProximoCiclo({ ...ciclo2, cicloSeguinte: { estado: 'cancelado', dataAncora: '2027-02-03' } }), null)

// 6) Cadência semanal e cadência sem 7/14 (usa o intervalo das datas; com uma só data, 7 dias).
assert.equal(dataProximoCiclo({ ...quinzenal, cadenciaBanhoDias: 7, datasDoCiclo: ['2026-12-09', '2026-12-16', '2026-12-23', '2026-12-30'], ultimaDataDoCiclo: '2026-12-30' }), '2027-01-06')
assert.equal(dataProximoCiclo({ ...quinzenal, cadenciaBanhoDias: null, datasDoCiclo: ['2026-12-09', '2026-12-23'] }), '2027-01-06')
assert.equal(dataProximoCiclo({ ...quinzenal, cadenciaBanhoDias: null, datasDoCiclo: ['2026-12-09'], ultimaDataDoCiclo: '2026-12-09' }), '2026-12-16')
// Atendimento atrasado (última data depois do planejado): o próximo ciclo anda junto, como na renovação.
assert.equal(dataProximoCiclo({ ...quinzenal, ultimaDataDoCiclo: '2027-01-08' }), '2027-01-20')
// Sem datas ou sem última data: não calcula.
assert.equal(dataProximoCiclo({ ...quinzenal, datasDoCiclo: [] }), null)
assert.equal(dataProximoCiclo({ ...quinzenal, ultimaDataDoCiclo: null }), null)

// 6b) Regra A do dono: a data do próximo ciclo só aparece com o ciclo TODO usado.
// Sobra crédito pendente sem agendamento: NÃO mostra a data do próximo ciclo (texto de antes).
const sobra = { ...quinzenal, creditosPendentes: 1 }
assert.equal(dataProximoCiclo(sobra), null)
assert.equal(dataProximoBanhoDoResumo(null, sobra, 2, 1), 'A definir')
// ...mesmo havendo ciclo seguinte já criado: enquanto sobra crédito, não mostra.
assert.equal(dataProximoCiclo({ ...sobra, cicloSeguinte: { estado: 'reservado', dataAncora: '2027-01-06' } }), null)
// Ciclo todo usado sem agendamento: mostra a previsão do próximo ciclo. (Crédito perdido não conta como pendente:
// no modelo ele já fica fora de creditosPendentes.)
assert.equal(dataProximoBanhoDoResumo(null, { ...quinzenal, creditosPendentes: 0 }, 2, 2), '2027-01-06')
// Ciclo todo usado com próximo atendimento já agendado: mostra o agendado.
assert.equal(dataProximoBanhoDoResumo('2027-01-06', { ...quinzenal, cicloSeguinte: { estado: 'reservado', dataAncora: '2027-01-06' } }, 2, 2), '2027-01-06')
assert.equal(dataProximoBanhoDoResumo('2027-01-08', quinzenal, 2, 2), '2027-01-08') // o agendado sempre vence

// 7) Texto final do modelo aprovado (kaza_editor_310212c1..., versão 1): data entra em dd/mm/aaaa, sem buraco.
const texto = 'Olá, {{NOME_TUTOR}}! 💚\n\nO atendimento de {{NOME_PET}} foi concluído com sucesso!\n\n📋 *Resumo do seu pacote*\n\n• Pacote: {{NOME_PACOTE}}\n• Total contratado: {{TOTAL_BANHOS_PACOTE}}\n• Banhos utilizados: {{BANHOS_UTILIZADOS}}\n• Banhos disponíveis: {{BANHOS_RESTANTES}}\n\n📅 *Próximo atendimento:* {{DATA_PROXIMO_BANHO}}\n\nAgradecemos pela confiança!'
const tags = ['NOME_TUTOR', 'NOME_PET', 'NOME_PACOTE', 'TOTAL_BANHOS_PACOTE', 'BANHOS_UTILIZADOS', 'BANHOS_RESTANTES', 'DATA_PROXIMO_BANHO']
const prep = prepararCorpoMeta(texto, tags)
assert.deepEqual(prep.tags, tags)
const vinculo: VinculoTemplate = { id: '1700776395031164', nome: 'kaza_editor_310212c1a80b4b578eeed3af8cf65cb5', idioma: 'pt_BR', corpo: prep.corpo, tags }
const meta: TemplateMeta = { id: vinculo.id, name: vinculo.nome, language: 'pt_BR', status: 'APPROVED', category: 'UTILITY',
  parameter_format: 'POSITIONAL', components: [{ type: 'BODY', text: prep.corpo }] }
assert.equal(conferirTemplate(meta, vinculo), true)
assert.ok(!tags.includes('HORARIO_PROXIMO_BANHO'), 'o modelo não usa horário: horário vazio não deixa buraco')
const montar = (data: string) => {
  const envio = corpoDeEnvio(vinculo, { NOME_TUTOR: 'Fabio', NOME_PET: 'Pipoca', NOME_PACOTE: 'Pacote quinzenal', TOTAL_BANHOS_PACOTE: 2, BANHOS_UTILIZADOS: 1, BANHOS_RESTANTES: 1, DATA_PROXIMO_BANHO: data }, '5531999990000', 'reserva')
  const p = envio.template.components![0].parameters.map(x => x.text)
  return prep.corpo.replace(/\{\{(\d+)\}\}/g, (_m, n) => p[Number(n) - 1])
}
const final = montar(dataProximoBanhoDoResumo(null, quinzenal, 2, 2))
assert.ok(final.includes('📅 *Próximo atendimento:* 06/01/2027\n'), final)
assert.ok(!/\{\{|undefined|null/.test(final))
assert.ok(montar('A definir').includes('*Próximo atendimento:* A definir\n')) // sem cálculo seguro: texto de antes

// 8) O rascunho de migration usa a mesma regra e não ativa nada.
const sql = readFileSync(new URL('../../../candidatas/resumo_proximo_ciclo_20261209.sql', import.meta.url), 'utf8')
const limpo = sql.replace(/--.*$/gm, '')
assert.match(limpo, /renovacao_automatica/)
assert.match(limpo, /numero=ci\.numero\+1/)
assert.match(limpo, /in \(7,14\)/)
assert.match(limpo, /estado_comercial not in \('consumido','perdido'\)\) then return null/) // regra A: sobra crédito, sem data
assert.match(limpo, /greatest\(ultima\+1,hoje\)/)
assert.match(limpo, /to_char\(mensageria_interna\.whatsapp_data_proximo_ciclo\(new\.ciclo_id\),'YYYY-MM-DD'\)/)
assert.match(limpo, /'A definir'/) // texto de antes continua como último recurso
assert.ok(!/\b(insert|update|delete)\s+(into|from)?\s*(public|mensageria_interna)\./i.test(limpo.replace(/perform [^;]*;/g, '')), 'não grava dados fora do evento')
assert.ok(!/whatsapp_regras_evento\s+set|ativo\s*=\s*true/i.test(limpo), 'não pode mexer em regra')
console.log('OK: data do resumo do pacote conferida.')
