import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { criarHandlerAcoes } from '../../../supabase/functions/financeiro-acoes/handler.ts'
import { lerSaldos } from './aReceber.ts'

let n = 0
async function teste(nome: string, fn: () => unknown | Promise<unknown>) { await fn(); console.log(`PASS ${++n} ${nome}`) }
const ler = (rel: string) => readFileSync(new URL(rel, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const ID = '11111111-1111-4111-8111-111111111111'
const sql = ler('../../../supabase/candidatas/saldos_a_resolver_20261219.sql')
const tela = ler('./AReceber.tsx')

function handler(admin = true) {
  const chamadas: { rpc: string; args: Record<string, unknown> }[] = []
  const h = criarHandlerAcoes({
    validarToken: async () => ({ id: 'u1', app_metadata: admin ? { role: 'internal', whatsapp_admin: true, creditos_admin: true } : { role: 'internal' } }),
    autorizarSenha: async () => true,
    executar: async (rpc, args) => { chamadas.push({ rpc, args }); return { status: 'ok' } },
  }, new Set(['https://hml.kazapetcare.com.br']))
  const chamar = (corpo: unknown) => h(new Request('https://x/f', { method: 'POST', headers: { authorization: 'Bearer t', 'content-type': 'application/json' }, body: JSON.stringify(corpo) }))
  return { chamar, chamadas }
}

await teste('leitura de saldos: formato válido, total e origem', () => {
  const r = lerSaldos({ status: 'ok', total: '40', itens: [{ id: ID, atendimentoId: ID, cliente: 'Ana', pet: 'Thor', origem: 'troca_servico', saldo: '40', recebido: '100', valorDepois: '60', data: '2026-12-19T10:00:00Z' }] })
  assert.ok(r); assert.equal(r!.total, 40); assert.equal(r!.itens[0].origem, 'troca_servico')
})
await teste('leitura de saldos: formato estranho vira null (nunca "sem saldos")', () => {
  assert.equal(lerSaldos(null), null)
  assert.equal(lerSaldos({ status: 'erro' }), null)
  assert.equal(lerSaldos({ status: 'ok', total: 'x', itens: [] }), null)
  assert.equal(lerSaldos({ status: 'ok', total: 1, itens: [{ id: ID, origem: 'outra' }] }), null)
})
await teste('servidor: listar saldos chama a função de leitura (só administrador)', async () => {
  const a = handler(); const r = await a.chamar({ acao: 'saldos_a_resolver' })
  assert.equal(r.status, 200); assert.equal(a.chamadas[0].rpc, 'financeiro_saldos_a_resolver')
  const b = handler(false); assert.equal((await b.chamar({ acao: 'saldos_a_resolver' })).status, 403)
})
await teste('servidor: marcar como resolvido exige id e observação e é auditado pela função', async () => {
  const a = handler()
  assert.equal((await a.chamar({ acao: 'saldo_resolver', id: 'x', observacao: 'ok ok' })).status, 400)
  const sem = await a.chamar({ acao: 'saldo_resolver', id: ID, observacao: ' ab ' })
  assert.equal(sem.status, 400); assert.equal((await sem.json()).codigo, 'OBSERVACAO_OBRIGATORIA')
  assert.equal((await a.chamar({ acao: 'saldo_resolver', id: ID, observacao: 'x'.repeat(501) })).status, 400)
  const ok = await a.chamar({ acao: 'saldo_resolver', id: ID, observacao: '  Devolvi em dinheiro  ' })
  assert.equal(ok.status, 200)
  const c = a.chamadas.at(-1)!
  assert.equal(c.rpc, 'financeiro_saldo_resolver'); assert.equal(c.args.p_observacao, 'Devolvi em dinheiro'); assert.equal(c.args.p_usuario, 'u1')
  assert.equal((await handler(false).chamar({ acao: 'saldo_resolver', id: ID, observacao: 'abc' })).status, 403)
})
await teste('banco: só lê a tabela da 060, não toca pagamento, devendo nem DRE', () => {
  assert.match(sql, /from public\.atendimento_remarcacao_mudancas_060 m/)
  assert.match(sql, /where m\.situacao = 'pendente' and m\.saldo_a_devolver > 0/)
  assert.doesNotMatch(sql, /atendimento_recebimentos|financeiro_dividas|financeiro_dre|delete from|truncate/i)
  assert.match(sql, /resolvido_em = now\(\), resolvido_por = p_usuario, observacao_resolucao = obs/)
  assert.match(sql, /grant execute on function public\.financeiro_saldo_resolver\(uuid,uuid,text\) to service_role/)
  assert.doesNotMatch(sql, /to (anon|authenticated)/)
})
await teste('banco: idempotente (resolver duas vezes não duplica) e com arquivo de desfazer e ensaio', () => {
  assert.match(sql, /if m\.situacao = 'resolvido' then return jsonb_build_object\('status','resolvido','reutilizado',true/)
  assert.match(ler('../../../supabase/candidatas/saldos_a_resolver_20261219_rollback.sql'), /drop function if exists public\.financeiro_saldo_resolver/)
  assert.match(ler('../../../supabase/testes/saldos_a_resolver_ensaio_rollback.sql'), /raise exception 'ENSAIO_OK/)
})
await teste('tela: seção "Saldos a resolver", total no topo e ação com observação; fora de "Está devendo"', () => {
  assert.match(tela, /<h2>Saldos a resolver/)
  assert.match(tela, /Saldos a resolver \{moeda\(saldos\.total\)\}/)
  assert.match(tela, /acao: 'saldo_resolver', id: resolvendo\.id, observacao/)
  assert.match(tela, /Nenhum dinheiro é movido e os pagamentos não mudam/)
  assert.match(tela, /disabled=\{ocupado \|\| observacao\.trim\(\)\.length < 3\}/)
  assert.doesNotMatch(tela.slice(tela.indexOf('devendoTotal'), tela.indexOf('devendoTotal') + 40), /saldos/)
})
console.log(`${n} testes de saldos a resolver aprovados.`)
