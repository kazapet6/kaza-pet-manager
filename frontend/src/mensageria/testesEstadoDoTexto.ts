import assert from 'node:assert/strict'
import { estadoDoTexto, type SubmissaoMeta } from './estadoDoTexto.ts'

const base = { evento: 'PACOTE_ATIVADO', temRascunho: true, versaoRascunho: 3, versaoPublicada: 3 }
const sub = (estado: string, versao = 3, evento = 'PACOTE_ATIVADO'): SubmissaoMeta[] =>
  [{ evento_codigo: evento, versao, estados: [{ estado }, { estado: 'RESERVADO' }] }]

assert.equal(estadoDoTexto({ ...base, temRascunho: false, versaoRascunho: 0, versaoPublicada: undefined, submissoes: [] }).estado, 'em_uso')
assert.equal(estadoDoTexto({ ...base, versaoPublicada: 2, submissoes: [] }).estado, 'rascunho')
assert.equal(estadoDoTexto({ ...base, versaoPublicada: undefined, submissoes: [] }).estado, 'rascunho')
assert.equal(estadoDoTexto({ ...base, submissoes: [] }).estado, 'publicado')
assert.equal(estadoDoTexto({ ...base, submissoes: null }).estado, 'desconhecido')

// O estado mais recente (primeiro da lista) é o que vale.
assert.equal(estadoDoTexto({ ...base, submissoes: sub('APPROVED') }).estado, 'aprovado')
for (const e of ['PENDING', 'RESERVADO', 'INCERTO', 'IN_APPEAL']) assert.equal(estadoDoTexto({ ...base, submissoes: sub(e) }).estado, 'aguardando', e)
for (const e of ['REJECTED', 'RECUSADO']) assert.equal(estadoDoTexto({ ...base, submissoes: sub(e) }).estado, 'recusado', e)
for (const e of ['PAUSED', 'DISABLED', 'DELETED']) assert.equal(estadoDoTexto({ ...base, submissoes: sub(e) }).estado, 'pausado', e)
assert.equal(estadoDoTexto({ ...base, submissoes: sub('UNKNOWN') }).estado, 'desconhecido')

// Envio de outra versão ou de outro evento não conta.
assert.equal(estadoDoTexto({ ...base, submissoes: sub('APPROVED', 2) }).estado, 'publicado')
assert.equal(estadoDoTexto({ ...base, submissoes: sub('APPROVED', 3, 'PACOTE_RENOVADO') }).estado, 'publicado')

// Enquanto não aprova, o texto antigo continua sendo dito.
assert.match(estadoDoTexto({ ...base, submissoes: sub('PENDING') }).texto, /texto antigo continua/)

console.log('OK: estado do texto conferido.')

import { avisoDoCartao } from './estadoDoTexto.ts'
for (const e of ['rascunho', 'publicado', 'aguardando'] as const) {
  assert.equal(avisoDoCartao(e), 'Aguardando aprovação da Meta. O texto antigo continua sendo enviado.', e)
}
assert.match(avisoDoCartao('recusado') ?? '', /Recusado/)
assert.match(avisoDoCartao('pausado') ?? '', /pausado/)
for (const e of ['em_uso', 'aprovado', 'desconhecido'] as const) assert.equal(avisoDoCartao(e), null, e)
console.log('OK: avisos do cartão conferidos.')
