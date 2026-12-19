// Serviços por espécie (cão/gato): regra única, filtro das telas e validação do servidor.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { mensagemServicoIncompativel, pacoteAtendeEspecie, servicoAtendeEspecie, servicosDaEspecie, textoServicoIncompativel } from './servicoEspecie.ts'
import { lerIntencaoGerenciarPacote } from '../pacotes/contrato.ts'

let n = 0
async function teste(nome: string, fn: () => unknown | Promise<unknown>) { await fn(); console.log(`PASS ${++n} ${nome}`) }
const ler = (rel: string) => readFileSync(new URL(rel, import.meta.url), 'utf8').replace(/\r\n/g, '\n')

const linhas = [
  { servicoId: 'tosa', especie: 'cao' as const, ativo: true },
  { servicoId: 'hidr', especie: 'cao' as const, ativo: true }, { servicoId: 'hidr', especie: 'gato' as const, ativo: true },
  { servicoId: 'banho', especie: 'cao' as const, ativo: true }, { servicoId: 'banho', especie: 'gato' as const, ativo: false },
]
const catalogo = [{ id: 'tosa', nome: 'Tosa na tesoura' }, { id: 'hidr', nome: 'Hidratação' }, { id: 'banho', nome: 'Banho' }, { id: 'ficticio', nome: 'Sem linha' }]

await teste('só-cão não aparece para gato; serviço dos dois aparece', () => {
  assert.deepEqual(servicosDaEspecie(catalogo, 'gato', linhas).map(s => s.id), ['hidr'])
  assert.deepEqual(servicosDaEspecie(catalogo, 'cao', linhas).map(s => s.id), ['tosa', 'hidr', 'banho'])
})
await teste('serviço SEM linha não atende ninguém e linha inativa não atende', () => {
  assert.equal(servicoAtendeEspecie('ficticio', 'cao', linhas), false)
  assert.equal(servicoAtendeEspecie('ficticio', 'gato', linhas), false)
  assert.equal(servicoAtendeEspecie('banho', 'gato', linhas), false)
})
await teste('pet sem espécie cadastrada vê todos (o servidor exige completar o cadastro)', () => {
  assert.equal(servicosDaEspecie(catalogo, null, linhas).length, 4)
})
await teste('serviço que já está no atendimento continua visível ao editar', () => {
  assert.deepEqual(servicosDaEspecie(catalogo, 'gato', linhas, ['tosa']).map(s => s.id), ['tosa', 'hidr'])
})
await teste('mensagem clara', () => {
  assert.equal(mensagemServicoIncompativel('Tosa na tesoura', 'gato'), 'O serviço Tosa na tesoura não atende gato. Nada foi alterado.')
  assert.equal(textoServicoIncompativel('Banho', 'cao'), 'O serviço Banho não atende cão.')
})
await teste('pacote antigo sem espécie vale para qualquer pet; com espécie só para ela', () => {
  assert.equal(pacoteAtendeEspecie(null, 'gato'), true)
  assert.equal(pacoteAtendeEspecie('cao', 'gato'), false)
  assert.equal(pacoteAtendeEspecie('gato', 'gato'), true)
  assert.equal(pacoteAtendeEspecie('cao', null), true)
})
const item = { servicoId: '11111111-1111-4111-8111-111111111111', ordem: 1, quantidadePorCiclo: 1, intervaloQuantidade: 1, intervaloUnidade: 'semana', offsetInicialQuantidade: 0, offsetInicialUnidade: 'dia', descontoPercentual: 0 }
const base = { operacao: 'criar', chaveIdempotencia: '22222222-2222-4222-8222-222222222222', nome: 'X', ativo: true, servicos: [item] }
await teste('contrato de salvar pacote leva a espécie e recusa valor inválido', () => {
  assert.equal(lerIntencaoGerenciarPacote({ ...base, especieElegivel: 'gato' })?.especieElegivel, 'gato')
  assert.equal(lerIntencaoGerenciarPacote(base)?.especieElegivel, undefined)
  assert.equal(lerIntencaoGerenciarPacote({ ...base, especieElegivel: 'passaro' }), null)
})
await teste('telas usam o filtro e o motor usa a mensagem padrão', () => {
  assert.match(ler('./NovoAgendamentoModal.tsx'), /servicosDaEspecie\(agenda\.servicos\.filter\(\(item\) => item\.ativo && !item\.exigeCreditoDeServicoId\), pet\?\.especie, agenda\.servicoEspecies\)/)
  const remarcar = ler('./RemarcarAtendimentoModal.tsx')
  assert.match(remarcar, /const listaServicos = ehPacote\n    \? agenda\.servicos\.filter\(item => contratadosIds\.includes\(item\.id\)\)\n    : servicosDaEspecie\(/)
  assert.match(remarcar, /const listaAdicionais = ehPacote \? servicosDaEspecie\(/)
  assert.match(ler('../../../supabase/functions/_shared/motor/regras.ts'), /textoServicoIncompativel\(servico\.nome, pet\.especie\)/)
})
await teste('editor de pacote exige espécie, filtra serviços e pacote antigo reativado abre o editor', () => {
  const p = ler('../pages/Pacotes.tsx')
  assert.match(p, /Escolha a espécie do pacote \(cão ou gato\)\./)
  assert.match(p, /servicoAtendeEspecie\(s\.id,especie,especies\)/)
  assert.match(p, /if\(!p\.ativo&&!p\.especieElegivel\)\{setEditor\(p\);return\}/)
  assert.match(p, /especieElegivel:especie/)
})
await teste('venda de contrato só oferece pacotes da espécie do pet', () => {
  assert.match(ler('../contratos/Contratos.tsx'), /pacoteAtendeEspecie\(p\.especieElegivel, pet\?\.especie\)/)
})
await teste('banco: gatilhos em itens NOVOS, sem revalidar o antigo, e rollback presente', () => {
  const sql = ler('../../../supabase/candidatas/servicos_por_especie_20261219.sql')
  assert.match(sql, /before insert or update of servico_id on public\.atendimento_servicos/)
  assert.match(sql, /before insert or update of servico_id on public\.contrato_itens/)
  assert.match(sql, /before insert or update of servico_id on public\.pacote_servicos/)
  assert.match(sql, /if tg_op = 'UPDATE' and new\.servico_id is not distinct from old\.servico_id then return new; end if;/)
  assert.doesNotMatch(sql, /update public\.(atendimentos|contratos|atendimento_servicos|contrato_itens) set/)
  assert.match(ler('../../../supabase/candidatas/servicos_por_especie_20261219_rollback.sql'), /drop trigger if exists a000_validar_servico_especie on public\.atendimento_servicos/)
})
console.log(`${n} testes de serviços por espécie aprovados.`)
