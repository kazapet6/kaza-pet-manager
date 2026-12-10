import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
const ler = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8')
const det = ler('./DetalheContrato.tsx'), app = ler('../App.tsx'), agenda = ler('../pages/Agenda.tsx'), lista = ler('./Contratos.tsx')
let n = 0; function t(nome: string, f: () => void) { f(); n++; console.log('✓ ' + nome) }
t('G01 cartão com agendamento é botão com aria-label e navega para a Agenda', () => {
  assert.match(det, /item\.atendimentoId && abrirAgendamento\) return <button type="button" className="contrato-credito-card" aria-label=\{`Abrir agendamento de \$\{dataCompleta\(item\.data\)\}`\}/)
  assert.match(det, /onClose\(\); onAbrirAgendamento\(item\.atendimentoId, item\.data\)/)
  assert.match(app, /setAgendamentoAlvo\(\{ id, data \}\); setPaginaAtual\('agenda'\)/)
})
t('G02 cartão sem agendamento não é botão nem tem seta', () => {
  assert.match(det, /<div className="contrato-credito-card sem-agendamento" key=\{chave\}>\{conteudo\}<\/div>/)
  assert.match(ler('../App.css'), /\.contrato-credito-card\.sem-agendamento \{ cursor: default/)
})
t('G03 Agenda abre por data e id; cancelado mostra aviso', () => {
  assert.match(agenda, /carregar\(alvo\.data\)/); assert.match(agenda, /Este agendamento foi cancelado\./); assert.match(agenda, /abrirDetalhe\(item\)/)
})
t('G04 funciona também pelo botão Ações (mesmo modal)', () => { assert.match(lista, /onAbrirAgendamento=\{onAbrirAgendamento\}/) })
console.log(`${n} testes ok`)
