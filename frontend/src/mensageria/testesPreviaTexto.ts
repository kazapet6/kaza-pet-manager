import assert from 'node:assert/strict'
import { previaComExemplos } from './previaTexto.ts'

const tags = [{ codigo: 'NOME_TUTOR', exemplo: 'Fabio' }, { codigo: 'NOME_PET', exemplo: 'Pipoca' }, { codigo: 'SEM_EXEMPLO', exemplo: null }]
assert.equal(previaComExemplos('Olá, {{NOME_TUTOR}}! {{ NOME_PET }} está pronto.', tags), 'Olá, Fabio! Pipoca está pronto.')
assert.equal(previaComExemplos('{{NOME_PET}} e {{NOME_PET}}', tags), 'Pipoca e Pipoca')
assert.equal(previaComExemplos('Oi {{DESCONHECIDA}} {{SEM_EXEMPLO}}', tags), 'Oi [DESCONHECIDA] [SEM_EXEMPLO]')
assert.equal(previaComExemplos('Sem etiquetas 💚\n\nlinha 2', tags), 'Sem etiquetas 💚\n\nlinha 2')
console.log('OK: prévia com exemplos conferida.')
