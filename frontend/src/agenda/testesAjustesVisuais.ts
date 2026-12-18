import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { abertosPara, alternarSecao, montarMenu } from '../menu/menuModelo.ts'

let n = 0
async function teste(nome: string, fn: () => unknown | Promise<unknown>) { await fn(); console.log(`PASS ${++n} ${nome}`) }
const ler = (rel: string) => readFileSync(new URL(rel, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const css = ler('../App.css')
const modal = ler('./RemarcarAtendimentoModal.tsx')
const menu = montarMenu({ admin: true, mensageria: true, rotuloMensageria: 'Mensageria' })

await teste('menu: sem rolagem horizontal (overflow-x escondido, nada estoura a largura)', () => {
  assert.match(css, /\.sidebar > \.nav-list\.menu-lista \{ overflow-x: hidden; overflow-y: auto;/)
  assert.match(css, /\.menu-lista, \.menu-lista \* \{ min-width: 0; box-sizing: border-box; \}/)
  assert.match(css, /\.sidebar \.menu-lista \.nav-item \{[^}]*white-space: normal; overflow-wrap: anywhere;/)
})
await teste('menu: rolagem vertical discreta (barra fina) só quando a janela for baixa', () => {
  assert.match(css, /scrollbar-width: thin/)
  assert.match(css, /\.menu-lista::-webkit-scrollbar \{ width: 6px; height: 0; \}/)
})
await teste('menu: itens compactos e ícones alinhados (Catálogo e Equipe e equipamentos incluídos)', () => {
  assert.match(css, /\.sidebar \.menu-lista \.nav-icon \{ flex: 0 0 28px; width: 28px; height: 28px;/)
  const grupos = menu.flatMap(s => s.entradas.filter(e => e.tipo !== 'item').map(e => e.rotulo))
  assert.ok(grupos.includes('Catálogo') && grupos.includes('Equipe e equipamentos'))
})
await teste('menu: abrir um grupo fecha os outros e só o grupo da tela atual fica aberto', () => {
  const inicial = abertosPara(menu, 'agenda')
  const outro = menu.find(s => !inicial.includes(s.id))!
  const depois = alternarSecao(inicial, outro.id, menu)
  assert.ok(depois.includes(outro.id))
  for (const s of menu.filter(x => x.id !== outro.id)) assert.ok(!depois.includes(s.id), `${s.id} deveria fechar`)
  assert.deepEqual(alternarSecao(depois, outro.id, menu).filter(id => id === outro.id), [])
})
await teste('menu: o título do grupo continua alinhado à esquerda e em uma linha', () => {
  assert.match(css, /\.menu-secao-titulo \{ justify-content: flex-start; text-align: left; gap: 8px; white-space: nowrap;/)
})
await teste('remarcar: janela própria, mais larga que a do Novo agendamento (nada cortado)', () => {
  assert.match(modal, /className="novo-agendamento-modal remarcar-janela"/)
  assert.match(css, /\.novo-agendamento-modal\.remarcar-janela \{ width: min\(96vw, 1050px\) !important;/)
  assert.match(css, /\.remarcar-janela \.remarcacao-modal > \.novo-data-horarios \{ grid-template-columns: minmax\(0, \.9fr\) minmax\(0, 1\.1fr\);/)
})
await teste('remarcar: janela estreita empilha calendário e coluna da direita', () => {
  assert.match(css, /@media \(max-width: 900px\) \{ \.remarcar-janela \.remarcacao-modal > \.novo-data-horarios \{ grid-template-columns: minmax\(0, 1fr\);/)
})
await teste('remarcar passo 1: conteúdo rola acima do rodapé fixo e a lista não estica (sem espaço vazio)', () => {
  assert.match(css, /\.remarcacao-passo-servicos, [^{]*\{ min-height: 0; overflow-y: auto; overflow-x: hidden; \}/)
  assert.match(css, /\.remarcar-janela \.remarcacao-passo-servicos \.novo-agendamento-conteudo \{ min-height: 0; align-content: start; \}/)
})
await teste('remarcar passo 1: quadro do TaxiDog logo abaixo dos serviços, com ou sem pacote', () => {
  const i = modal.indexOf('<EtapaServicos'), t = modal.indexOf('TaxiDog (buscar e levar o pet)'), nota = modal.indexOf('Serviço do pacote não pode ser trocado')
  assert.ok(i > 0 && t > i && nota > t, 'ordem: serviços, TaxiDog, nota')
  assert.match(modal, /\{taxiOriginal && <label className=\{'remarcacao-taxidog'/)
  assert.match(modal, /\{ehPacote && <p className="agenda-sugestao-contexto">/)
  assert.doesNotMatch(modal.slice(i, t), /ehPacote \? .*taxiOriginal/)
})
await teste('remarcar passo 1: clicar no quadro do TaxiDog não fecha a janela', () => {
  assert.match(modal, /className=\{'remarcacao-taxidog'[^>]*onClick=\{\(evento\) => evento\.stopPropagation\(\)\}/)
  const base = ler('../components/ui/Modal.tsx')
  assert.match(base, /onClick=\{\(evento\) => evento\.stopPropagation\(\)\}/)
})
await teste('remarcar: textos com acento ("Revisar remarcação", "Horários disponíveis", "Não foi possível")', () => {
  assert.ok(modal.includes('Revisar remarcação') && modal.includes('Confirmar remarcação') && modal.includes('Horários disponíveis'))
  assert.ok(modal.includes('Não foi possível remarcar o atendimento'))
  for (const ruim of ['Revisar remarcacao', 'Confirmar remarcacao', 'Horarios disponiveis', 'Nao foi possivel']) assert.ok(!modal.includes(ruim), ruim)
})
console.log(`${n} testes de ajustes visuais aprovados.`)
