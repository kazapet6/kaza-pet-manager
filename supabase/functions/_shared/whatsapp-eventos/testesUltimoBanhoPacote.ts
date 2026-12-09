// Teste local do "Último banho do pacote" sem serviço fixo. Sem banco, sem Meta, sem chaves.
// Rodar: node --experimental-strip-types supabase/functions/_shared/whatsapp-eventos/testesUltimoBanhoPacote.ts
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { decidirUltimoBanho, type Credito, type EstadoCredito } from './ultimoBanhoPacote.ts'
import { conferirTemplate, corpoDeEnvio, prepararCorpoMeta, type TemplateMeta, type VinculoTemplate } from './templates.ts'

const c = (servico: string, estado: EstadoCredito, atendimentoId: string | null): Credito => ({ servico, estado, atendimentoId })
const base = { atendimentoConcluido: true, eventoJaRegistrado: false }

// 1) Pacote só com banho na máquina: o último concluído dispara.
const maquina = [c('maquina', 'consumido', 'a1'), c('maquina', 'consumido', 'a2'), c('maquina', 'consumido', 'a3'), c('maquina', 'consumido', 'a4')]
assert.deepEqual(decidirUltimoBanho({ ...base, creditosDoCiclo: maquina, atendimentoId: 'a4' }), { dispara: true, total: 4, utilizados: 4, restantes: 0 })

// 2) Pacote só com tesoura: também dispara (nenhum serviço é fixo).
const tesoura = [c('tesoura', 'consumido', 'b1'), c('tesoura', 'consumido', 'b2')]
assert.equal(decidirUltimoBanho({ ...base, creditosDoCiclo: tesoura, atendimentoId: 'b2' }).dispara, true)

// 3) Pacote misto: o último pode ser de qualquer serviço; o total conta todos.
const misto = [c('maquina', 'consumido', 'm1'), c('tesoura', 'consumido', 'm2'), c('bebe', 'consumido', 'm3')]
assert.deepEqual(decidirUltimoBanho({ ...base, creditosDoCiclo: misto, atendimentoId: 'm3' }), { dispara: true, total: 3, utilizados: 3, restantes: 0 })
// ...e se o último for outro serviço, ainda dispara só quando ele fecha o ciclo.
assert.equal(decidirUltimoBanho({ ...base, creditosDoCiclo: [c('maquina', 'consumido', 'x1'), c('tesoura', 'reservado', 'x2')], atendimentoId: 'x1' }).dispara, false)

// 4) Serviço avulso fora do pacote: não tem crédito, não dispara e não impede o disparo.
const avulso = decidirUltimoBanho({ ...base, creditosDoCiclo: misto, atendimentoId: 'avulso-1' })
assert.deepEqual(avulso, { dispara: false, motivo: 'nao_e_do_pacote' })
assert.equal(decidirUltimoBanho({ ...base, creditosDoCiclo: misto, atendimentoId: 'm3' }).dispara, true) // o avulso não atrapalha

// 5) Atendimento cancelado/não concluído: não dispara.
assert.deepEqual(decidirUltimoBanho({ ...base, atendimentoConcluido: false, creditosDoCiclo: maquina, atendimentoId: 'a4' }),
  { dispara: false, motivo: 'atendimento_nao_concluido' })
// Crédito de atendimento cancelado volta a ficar pendente: ainda restam sessões.
assert.equal(decidirUltimoBanho({ ...base, creditosDoCiclo: [c('maquina', 'consumido', 'y1'), c('maquina', 'aguardando_decisao', null)], atendimentoId: 'y1' }).dispara, false)

// 6) Duplicado / reaberto e concluído de novo: não reenvia.
assert.deepEqual(decidirUltimoBanho({ ...base, eventoJaRegistrado: true, creditosDoCiclo: maquina, atendimentoId: 'a4' }),
  { dispara: false, motivo: 'ja_registrado' })

// 7) Ainda restam sessões (qualquer estado pendente): não dispara.
for (const pendente of ['reservado', 'disponivel', 'aguardando_decisao', 'revisao_legado'] as const) {
  assert.deepEqual(decidirUltimoBanho({ ...base, creditosDoCiclo: [c('maquina', 'consumido', 'z1'), c('maquina', pendente, null)], atendimentoId: 'z1' }),
    { dispara: false, motivo: 'ainda_restam_sessoes' }, pendente)
}
// Sessão perdida não conta como pendente nem entra no total.
assert.deepEqual(decidirUltimoBanho({ ...base, creditosDoCiclo: [c('maquina', 'consumido', 'p1'), c('maquina', 'consumido', 'p2'), c('maquina', 'perdido', null)], atendimentoId: 'p2' }),
  { dispara: true, total: 2, utilizados: 2, restantes: 0 })
// Ciclo sem nenhuma sessão: não dispara.
assert.equal(decidirUltimoBanho({ ...base, creditosDoCiclo: [], atendimentoId: 'q1' }).dispara, false)

// 8) Variáveis do modelo aprovado (kaza_editor_ceb3745c...): as 6 existem no resumo do ciclo.
const texto = 'Olá, {{NOME_TUTOR}}! 💚\n\nHoje concluímos o último banho do pacote de {{NOME_PET}}! 🐾\n\n📋 *Resumo do pacote*\n• Pacote: {{NOME_PACOTE}}\n• Banhos realizados: {{BANHOS_UTILIZADOS}} de {{TOTAL_BANHOS_PACOTE}}\n• Banhos restantes: {{BANHOS_RESTANTES}}\n\nAgradecemos pela confiança e pelo carinho com a nossa equipe!\n\n*KAZA PET* 💚'
const forneceOCiclo = ['NOME_TUTOR', 'NOME_PET', 'NOME_PACOTE', 'BANHOS_UTILIZADOS', 'TOTAL_BANHOS_PACOTE', 'BANHOS_RESTANTES']
const { corpo, tags } = prepararCorpoMeta(texto, forneceOCiclo)
assert.deepEqual(tags, forneceOCiclo)
const vinculo: VinculoTemplate = { id: '1463219435791929', nome: 'kaza_editor_ceb3745c83fe401a9f7c139ae45deb99', idioma: 'pt_BR', corpo, tags }
const meta: TemplateMeta = { id: '1463219435791929', name: vinculo.nome, language: 'pt_BR', status: 'APPROVED', category: 'UTILITY',
  parameter_format: 'POSITIONAL', components: [{ type: 'BODY', text: corpo }] }
assert.equal(conferirTemplate(meta, vinculo), true)
const r = decidirUltimoBanho({ ...base, creditosDoCiclo: misto, atendimentoId: 'm3' })
assert.ok(r.dispara)
const dados = { NOME_TUTOR: 'Fabio', NOME_PET: 'Pipoca', NOME_PACOTE: 'Banho Misto', BANHOS_UTILIZADOS: r.utilizados, TOTAL_BANHOS_PACOTE: r.total, BANHOS_RESTANTES: r.restantes }
const envio = corpoDeEnvio(vinculo, dados, '5531999990000', 'reserva-teste')
assert.equal(envio.template.name, vinculo.nome)
assert.deepEqual(envio.template.components![0].parameters.map(p => p.text), ['Fabio', 'Pipoca', 'Banho Misto', '3', '3', '0'])

// 9) O rascunho de migration não depende mais de serviço fixo para o último banho.
const sql = readFileSync(new URL('../../../candidatas/ultimo_banho_do_pacote_20261209.sql', import.meta.url), 'utf8')
const bloco = (nome: string) => { const i = sql.indexOf('FUNCTION mensageria_interna.' + nome); assert.ok(i > 0, nome); return sql.slice(i, sql.indexOf('$function$;', sql.indexOf('AS $function$', i)) ) }
for (const nome of ['whatsapp_snapshot_ultimo_do_pacote', 'whatsapp_registrar_ultimo_banho_validado', 'whatsapp_capturar_ultimo_banho']) {
  assert.ok(!/r\.servico_banho_id|servico_id=|i\.servico_id/.test(bloco(nome).replace(/--.*$/gm, '')), nome + ' ainda usa serviço fixo')
}
assert.match(bloco('whatsapp_snapshot_ultimo_do_pacote'), /estado_comercial<>'perdido'/)
assert.match(bloco('whatsapp_snapshot_ultimo_do_pacote'), /ct\.pendentes=0/)
assert.match(sql, /evento='RESUMO_USO_PACOTE' and not exists/) // só o resumo exige serviço
assert.match(sql, /p_evento<>'RESUMO_USO_PACOTE' or exists/)
assert.match(sql, /e\.evento_codigo='ULTIMO_BANHO_PACOTE' and a\.status='concluido'/)
assert.ok(!/ativo\s*=\s*true|lote_ativo_desde\s*=\s*(now|clock)/i.test(sql.replace(/--.*$/gm, '').replace(/\$function\$[\s\S]*?\$function\$/g, '')), 'não pode ativar regra')
console.log('OK: último banho do pacote conferido.')
