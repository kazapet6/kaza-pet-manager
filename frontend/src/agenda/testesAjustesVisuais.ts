import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { abertosPara, alternarSecao, montarMenu } from '../menu/menuModelo.ts'

let n = 0
async function teste(nome: string, fn: () => unknown | Promise<unknown>) { await fn(); console.log(`PASS ${++n} ${nome}`) }
const ler = (rel: string) => readFileSync(new URL(rel, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const css = ler('../App.css')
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
console.log(`${n} testes de ajustes visuais aprovados.`)
