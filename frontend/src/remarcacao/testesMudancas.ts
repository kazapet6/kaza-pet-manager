import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { calcularHashRemarcacao, lerRemarcacaoIntent, validarRemarcacaoIntent, type RemarcacaoIntent } from './contrato.ts'
import { criarHandlerRemarcacao } from '../../../supabase/functions/remarcar-atendimento/handler.ts'

const u = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`
const base: RemarcacaoIntent = { chaveIdempotencia: u(1), atendimentoId: u(2), grupoAgendamentoIdEsperado: u(3), statusEsperado: 'agendado', inicioOperacionalEsperado: '2026-12-01T12:00:00Z', funcionarioResponsavelIdEsperado: u(4), funcionarioResponsavelId: u(4), data: '2026-12-01', horarioEscolhido: 540, modalidade: 'sem_transporte', cicloTaxidogId: null, versaoConfiguracaoConsultada: 1, versaoOcupacaoConsultada: 1 }
const semTaxi = { ...base, removerTaxidog: true as const }
const troca = { ...base, servicoIds: [u(10), u(11)], totalEsperado: 120 }
let n = 0
async function teste(nome: string, fn: () => unknown | Promise<unknown>) { await fn(); console.log(`PASS ${++n} ${nome}`) }
const ler = (rel: string) => readFileSync(new URL(rel, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const modal = ler('../agenda/RemarcarAtendimentoModal.tsx')
const edge = ler('../../../supabase/functions/remarcar-atendimento/servico.ts')
const sql = ler('../../../supabase/candidatas/remarcar_com_mudancas_20261218.sql')
const ensaio = ler('../../../supabase/testes/remarcar_com_mudancas_ensaio_rollback.sql')

// Contrato
await teste('remarcar sem TaxiDog: intenção válida', () => assert.deepEqual(lerRemarcacaoIntent(semTaxi), semTaxi))
await teste('sem TaxiDog só vale com modalidade sem_transporte', () => assert.equal(lerRemarcacaoIntent({ ...semTaxi, modalidade: 'taxidog', horarioEscolhido: null, cicloTaxidogId: u(7) }), null))
await teste('troca de serviços: intenção válida com valor esperado', () => assert.deepEqual(lerRemarcacaoIntent(troca), troca))
await teste('troca de serviços não mistura com adicional de pacote', () => { assert.equal(lerRemarcacaoIntent({ ...troca, removerAdicionalId: u(5) }), null); assert.equal(validarRemarcacaoIntent({ ...troca, adicional: { servicoId: u(6), valor: 1, original: 1 } }), false) })
await teste('serviços repetidos, vazios ou inválidos são recusados', () => { assert.equal(lerRemarcacaoIntent({ ...troca, servicoIds: [u(10), u(10)] }), null); assert.equal(lerRemarcacaoIntent({ ...troca, servicoIds: [] }), null); assert.equal(lerRemarcacaoIntent({ ...troca, servicoIds: ['x'] }), null) })
await teste('valor esperado só existe junto com a lista de serviços', () => { assert.equal(lerRemarcacaoIntent({ ...base, totalEsperado: 10 }), null); assert.equal(lerRemarcacaoIntent({ ...troca, totalEsperado: -1 }), null) })
await teste('removerTaxidog diferente de true é recusado', () => assert.equal(lerRemarcacaoIntent({ ...semTaxi, removerTaxidog: false }), null))
await teste('regressão: remarcação só de horário continua com o mesmo hash e sem campos novos', async () => {
  const lido = lerRemarcacaoIntent(base)!
  assert.deepEqual(Object.keys(lido).sort(), Object.keys(base).sort())
  assert.equal(await calcularHashRemarcacao(lido), await calcularHashRemarcacao(lerRemarcacaoIntent(JSON.parse(JSON.stringify(lido)))!))
  assert.notEqual(await calcularHashRemarcacao(lerRemarcacaoIntent(semTaxi)!), await calcularHashRemarcacao(lido))
})
// Servidor
let chamada: { item: RemarcacaoIntent; operadorId?: string } | undefined
const handler = criarHandlerRemarcacao({ validarToken: async (t) => t === 'interno' ? { id: u(99), app_metadata: { role: 'internal' } } : t === 'sem-id' ? { app_metadata: { role: 'internal' } } : null, remarcar: async (item, operadorId) => { chamada = { item, operadorId }; return { status: 'invalido', codigo: 'INTENCAO_INVALIDA', mensagem: 'x' } } }, new Set(['https://hml.kazapetcare.com.br']))
const pedido = (token: string, corpo: unknown) => handler(new Request('http://localhost', { method: 'POST', headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' }, body: JSON.stringify(corpo) }))
await teste('mudança de serviços/TaxiDog exige operador identificado', async () => { assert.equal((await pedido('sem-id', semTaxi)).status, 403); assert.equal((await pedido('sem-id', troca)).status, 403) })
await teste('operador autenticado segue para o servidor', async () => { assert.equal((await pedido('interno', semTaxi)).status, 200); assert.equal(chamada?.operadorId, u(99)); assert.equal(chamada?.item.removerTaxidog, true) })
await teste('remarcação comum não exige operador', async () => assert.equal((await pedido('sem-id', base)).status, 200))
await teste('servidor só aceita trocar de TaxiDog para sem transporte (nunca o contrário)', () => {
  assert.match(edge, /modalidadeAtual === 'taxidog' && intencao\.modalidade === 'sem_transporte'/)
  assert.match(edge, /A modalidade original deve ser preservada/)
})
await teste('servidor usa a função nova só quando há mudança; senão segue o caminho antigo', () => {
  assert.match(edge, /\(tiraTaxidog \|\| trocaServicos\)\s*\? await admin\.rpc\('remarcar_com_mudancas_060'/)
  assert.match(edge, /admin\.rpc\('remarcar_atendimento_transacional'/)
})
await teste('servidor recusa trocar serviço que depende de outro e mudanças misturadas', () => {
  assert.match(edge, /Este serviço depende de outro serviço/)
  assert.match(edge, /Faça uma mudança de cada vez/)
})
await teste('servidor devolve valor antes/depois, recebido e saldo', () => assert.match(edge, /saldoADevolver: Number\(item\.saldoADevolver\)/))
// Banco
await teste('função do banco nunca apaga nem altera pagamentos recebidos', () => {
  assert.doesNotMatch(sql, /(delete\s+from|update)\s+public\.atendimento_recebimentos/i)
  assert.match(sql, /saldo_a_devolver/)
  assert.match(sql, /grant execute on function public\.remarcar_com_mudancas_060\(jsonb, jsonb, uuid\[\], uuid\) to service_role/)
})
await teste('banco: pacote não troca serviço do pacote; crédito do pacote fica intacto', () => {
  assert.match(sql, /Em atendimento de pacote so e possivel mudar adicionais/)
  assert.doesNotMatch(sql, /contrato_ciclo_ocorrencia_itens|contrato_credito_eventos/)
})
await teste('banco: registra antes e depois (auditoria) e é idempotente', () => {
  assert.match(sql, /atendimento_remarcacao_mudancas_060\(chave_idempotencia, atendimento_id, mudou_transporte, mudou_servicos, antes, depois/)
  assert.match(sql, /reutilizadoPorIdempotencia/)
})
await teste('ensaio do banco cobre sem TaxiDog, pacote, troca com pagamento maior, valor diferente e repetição', () => {
  for (const marca of ['A ok', 'B ok', 'C ok', 'D ok', 'E ok', 'saldo registrado', 'pagamento de 80 intacto']) assert.ok(ensaio.includes(marca), marca)
  assert.match(ensaio, /raise exception 'ENSAIO_OK/)
})
// Tela
await teste('passo 1 reaproveita a escolha de serviços do Novo agendamento, já com o atendimento marcado', () => {
  assert.match(modal, /import \{[^}]*EtapaServicos[^}]*\} from '\.\/NovoAgendamentoModal\.tsx'/)
  assert.match(modal, /useState<string\[\]>\(\(\) => atendimento\.servicos\.map\(item => item\.servicoId\)\)/)
  assert.match(modal, /useState\(true\)/)
  assert.match(modal, /creditoServicoIds=\{contratadosIds\}/)
})
await teste('tela: TaxiDog marcado por padrão e dá para desmarcar; sem TaxiDog some o passo do ciclo', () => {
  assert.match(modal, /TaxiDog \(buscar e levar o pet\)/)
  assert.match(modal, /const \[mantemTaxi, setMantemTaxi\] = useState\(true\)/)
  assert.match(modal, /const taxiFinal = taxiOriginal && mantemTaxi/)
  assert.match(modal, /\{taxiFinal \? <div className="novo-ciclos">/)
  assert.match(modal, /modalidade: taxiFinal \? 'taxidog' : 'sem_transporte'/)
})
await teste('tela: só manda os campos novos quando houve mudança', () => {
  assert.match(modal, /\.\.\.\(removerTaxi \? \{ removerTaxidog: true as const \} : \{\}\)/)
  assert.match(modal, /\.\.\.\(trocaServicos \? \{ servicoIds: servicoIdsSel/)
})
await teste('tela: revisão mostra ANTES e DEPOIS (serviços, transporte, valor, quando, funcionário)', () => {
  for (const t of ['ANTES', 'DEPOIS', 'Serviços:', 'Transporte:', 'Valor:', 'Quando:', 'Funcionário:']) assert.ok(modal.includes(t), t)
})
await teste('tela: avisa quando já foi recebido mais que o novo valor, sem estorno automático', () => {
  assert.match(modal, /saldoPago > 0/)
  assert.match(modal, /não devolve nada sozinho/)
  assert.match(modal, /Os pagamentos já feitos não são alterados/)
})
await teste('tela: pacote muda só adicionais, um por vez, e não mistura com tirar TaxiDog', () => {
  assert.match(modal, /Mude um adicional por vez/)
  assert.match(modal, /Tire o TaxiDog e mude adicionais em remarcações separadas/)
})
await teste('há um único ponto de entrada do Remarcar (Agenda) e todos usam a mesma tela', () => {
  const agenda = ler('../pages/Agenda.tsx')
  assert.equal((agenda.match(/<RemarcarAtendimentoModal/g) ?? []).length, 1)
})
console.log(`${n} testes de remarcar com mudanças aprovados.`)
