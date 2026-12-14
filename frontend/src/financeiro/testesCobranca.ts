import assert from 'node:assert/strict'
import fs from 'node:fs'
import { criarHandlerAcoes } from '../../../supabase/functions/financeiro-acoes/handler.ts'
import { conferirTemplate, corpoDeEnvio, type TemplateMeta, type VinculoTemplate } from '../../../supabase/functions/_shared/whatsapp-eventos/templates.ts'
import { lerResumoFinanceiro } from './periodos.ts'

let n = 0
const t = (nome: string, f: () => void | Promise<void>) => Promise.resolve(f()).then(() => { n++ }, e => { console.error('FALHOU:', nome); throw e })
const ler = (rel: string) => fs.readFileSync(new URL(rel, import.meta.url), 'utf8')
const U = '11111111-1111-4111-8111-111111111111', ID = '22222222-2222-4222-8222-222222222222', CH = '33333333-3333-4333-8333-333333333333'
const origens = new Set(['https://app.kazapetcare.com.br', 'https://hml.kazapetcare.com.br'])

type Chamada = { rpc: string; args: Record<string, unknown> }
function montar(opts: { admin?: boolean; creditos?: boolean; senhaOk?: boolean; falha?: boolean } = {}) {
  const chamadas: Chamada[] = [], senhas: string[] = []
  const meta = { role: 'internal', whatsapp_admin: opts.admin ?? true, creditos_admin: opts.creditos ?? true }
  const h = criarHandlerAcoes({
    validarToken: async tk => tk === 'bom' ? { id: U, email: 'a@b.c', app_metadata: meta } : null,
    autorizarSenha: async (_u, s) => { senhas.push(s); return opts.senhaOk ?? true },
    executar: async (rpc, args) => { if (opts.falha) throw new Error('detalhe interno secreto'); chamadas.push({ rpc, args }); return { status: 'ok' } },
  }, origens)
  const pedir = (corpo: unknown, headers: Record<string, string> = { authorization: 'Bearer bom' }, method = 'POST') =>
    h(new Request('https://x.test/f', { method, headers: { 'content-type': 'application/json', ...headers }, body: method === 'POST' ? JSON.stringify(corpo) : undefined }))
  return { pedir, chamadas, senhas }
}
const perdao = { acao: 'perdoar', tipo: 'pacote', id: ID, motivo: 'cliente antigo, perdoado pelo dono', senha: 'segredo-do-teste', chaveIdempotencia: CH }

// ---- Perdão: senha, permissão, motivo
await t('perdão: sem login 401; não administrador 403; sem creditos_admin 403', async () => {
  assert.equal((await montar().pedir(perdao, {})).status, 401)
  assert.equal((await montar().pedir(perdao, { authorization: 'Bearer ruim' })).status, 401)
  assert.equal((await montar({ admin: false }).pedir(perdao)).status, 403)
  const m = montar({ creditos: false }); assert.equal((await m.pedir(perdao)).status, 403); assert.equal(m.chamadas.length, 0)
})
await t('perdão: senha errada não executa nada', async () => {
  const m = montar({ senhaOk: false }); const r = await m.pedir(perdao); const j = await r.json()
  assert.equal(j.codigo, 'AUTORIZACAO_INVALIDA'); assert.equal(m.chamadas.length, 0)
})
await t('perdão: motivo obrigatório, dados inválidos e senha ausente são recusados', async () => {
  const m = montar()
  assert.equal((await m.pedir({ ...perdao, motivo: 'ok' })).status, 400)
  assert.equal((await m.pedir({ ...perdao, motivo: '   ' })).status, 400)
  assert.equal((await m.pedir({ ...perdao, tipo: 'outro' })).status, 400)
  assert.equal((await m.pedir({ ...perdao, id: 'x' })).status, 400)
  assert.equal((await m.pedir({ ...perdao, chaveIdempotencia: 'x' })).status, 400)
  const sem = await m.pedir({ ...perdao, senha: '' }); assert.equal((await sem.json()).codigo, 'AUTORIZACAO_INVALIDA')
  assert.equal(m.chamadas.length, 0)
})
await t('perdão válido: chama a função do banco com o usuário, e a senha nunca vai para o banco nem para a resposta', async () => {
  const m = montar(); const r = await m.pedir(perdao); const texto = await r.text()
  assert.equal(r.status, 200); assert.equal(m.chamadas.length, 1)
  assert.deepEqual(m.chamadas[0], { rpc: 'financeiro_perdoar', args: { p_usuario: U, p_tipo: 'pacote', p_id: ID, p_motivo: perdao.motivo, p_chave: CH } })
  assert.equal(JSON.stringify(m.chamadas).includes('segredo-do-teste'), false); assert.equal(texto.includes('segredo-do-teste'), false)
  assert.deepEqual(m.senhas, ['segredo-do-teste'])
})
await t('retomar e resolver: precisam de identificador válido; erro interno não vaza', async () => {
  const m = montar()
  assert.equal((await m.pedir({ acao: 'retomar' })).status, 400)
  assert.equal((await m.pedir({ acao: 'retomar', avisoId: 'x' })).status, 400)
  assert.equal((await m.pedir({ acao: 'retomar', cicloId: ID })).status, 200)
  assert.equal((await m.pedir({ acao: 'resolver', avisoId: ID })).status, 200)
  assert.equal((await m.pedir({ acao: 'resolver' })).status, 400)
  assert.equal((await m.pedir({ acao: 'qualquer' })).status, 400)
  assert.deepEqual(m.chamadas.map(c => c.rpc), ['financeiro_retomar_cobranca', 'financeiro_aviso_resolver'])
  const f = montar({ falha: true }); const r = await f.pedir({ acao: 'resolver', avisoId: ID }); assert.equal(r.status, 500); assert.equal((await r.text()).includes('secreto'), false)
})
await t('CORS: HML e produção passam; origem desconhecida 403; método errado 405', async () => {
  const m = montar()
  assert.equal((await m.pedir({}, { origin: 'https://hml.kazapetcare.com.br' }, 'OPTIONS')).status, 204)
  assert.equal((await m.pedir({}, { origin: 'https://exemplo-invalido.com' }, 'OPTIONS')).status, 403)
  assert.equal((await m.pedir({}, { authorization: 'Bearer bom' }, 'GET')).status, 405)
})

// ---- Modelos com botões de resposta rápida
const corpo = 'Olá, {{1}}! Total {{2}}.'
const meta = (botoes: { type: string }[] | null): TemplateMeta => ({ id: '123456', name: 'cobranca_divida_diaria', language: 'pt_BR', status: 'APPROVED', category: 'UTILITY',
  components: [{ type: 'BODY', text: corpo }, ...(botoes ? [{ type: 'BUTTONS', buttons: botoes }] : [])] })
const vinc = (botoes?: string[]): VinculoTemplate => ({ id: '123456', nome: 'cobranca_divida_diaria', idioma: 'pt_BR', corpo, tags: ['NOME_CLIENTE', 'VALOR_TOTAL'], ...(botoes ? { botoes } : {}) })
await t('modelo com 2 botões de resposta rápida confere; quantidade ou tipo diferente não confere; modelo antigo (sem botões) continua igual', () => {
  assert.equal(conferirTemplate(meta([{ type: 'QUICK_REPLY' }, { type: 'QUICK_REPLY' }]), vinc(['a', 'b'])), true)
  assert.equal(conferirTemplate(meta([{ type: 'QUICK_REPLY' }]), vinc(['a', 'b'])), false)
  assert.equal(conferirTemplate(meta([{ type: 'URL' }, { type: 'QUICK_REPLY' }]), vinc(['a', 'b'])), false)
  assert.equal(conferirTemplate(meta(null), vinc(['a', 'b'])), false)
  assert.equal(conferirTemplate(meta(null), vinc()), true)
  assert.equal(conferirTemplate(meta([{ type: 'QUICK_REPLY' }]), vinc()), false, 'modelo com botão não pode ser usado por evento sem botão')
})
await t('corpo do envio leva os botões com o código do clique e formata valor e data', () => {
  const c = corpoDeEnvio(vinc(['KCOB1_' + ID + '_D', 'KCOB1_' + ID + '_E']), { NOME_CLIENTE: 'Maria', VALOR_TOTAL: 176 }, '5511999990001', CH) as { template: { components: Record<string, unknown>[] } }
  const comps = c.template.components
  assert.equal(comps.length, 3); assert.equal(comps[0].type, 'body')
  assert.deepEqual(comps[1], { type: 'button', sub_type: 'quick_reply', index: '0', parameters: [{ type: 'payload', payload: 'KCOB1_' + ID + '_D' }] })
  assert.equal(comps[2].index, '1')
  assert.match(JSON.stringify(comps[0]), /R\$\s?176,00/)
  assert.throws(() => corpoDeEnvio(vinc(['']), { NOME_CLIENTE: 'M', VALOR_TOTAL: 1 }, '5511999990001', CH))
})

// ---- Resposta do servidor com avisos e prévia
const base = { status: 'ok', entrou: 0, pacotes: 0, avulsos: 0, devendo: 0, quantidadeDevedores: 0, aVencerTotal: 0, quantidadeAVencer: 0, aVencer: [], porForma: {}, entradas: [], devedores: [] }
await t('avisos e prévia são lidos; aviso com valor estranho invalida a resposta; sem os campos novos vira lista vazia', () => {
  const r = lerResumoFinanceiro({ ...base, avisos: [{ id: ID, tipo: 'desconhece_cobranca', cliente_id: 'C1', cliente_nome: 'Ana', valor_total: '176.00', dividas: [{}], texto: 'Ana desconhece a cobrança', criado_em: '2026-12-12T10:00:00Z', resposta_estado: 'pendente' }],
    cobrancaHoje: { data: '2026-12-12', bloqueio: null, regraLigada: false, janela: '09:00 às 11:00', clientes: [{ clienteId: 'C1', cliente: 'Ana', valor: '176', quantidade: 1, maisAntigo: '2026-12-01' }], lembretes: [] } })!
  assert.equal(r.avisos[0].valor_total, 176); assert.equal(r.cobrancaHoje!.clientes[0].valor, 176)
  assert.equal(lerResumoFinanceiro({ ...base, avisos: [{ valor_total: 'abc' }] }), null)
  const antigo = lerResumoFinanceiro(base)!; assert.deepEqual(antigo.avisos, []); assert.equal(antigo.cobrancaHoje, null)
})

// ---- Regras do banco (leitura do código SQL candidato)
const p1 = ler('../../../supabase/candidatas/financeiro_etapa2_parte1_tabelas_20261213.sql')
const p2 = ler('../../../supabase/candidatas/financeiro_etapa2_parte2_funcoes_20261213.sql')
const p3 = ler('../../../supabase/candidatas/financeiro_etapa2_parte3_acoes_fila_20261213.sql')
const rb = ler('../../../supabase/candidatas/financeiro_etapa2_rollback_20261213.sql')
const sql = p1 + p2 + p3
await t('tudo nasce desligado: nenhuma regra é ligada e o teto nasce desligado', () => {
  assert.match(p1, /'COBRANCA_PACOTE_LEMBRETE'.*'COBRANCA_PACOTE_VENCIMENTO'.*'COBRANCA_DIVIDA_DIARIA'/s)
  assert.match(p1, /'09:00', '11:00', null/)
  assert.equal(/lote_ativo_desde\s*=\s*(?!null)/i.test(sql.replace(/lote_ativo_desde = null/gi, '')), false, 'nenhum script liga regra')
  assert.match(p1, /teto_mensagens_dia', 'null'/); assert.match(p1, /nao_cobrar_feriado_nacional', 'true'/)
})
await t('feriados nacionais 2026 e 2027 preenchidos', () => {
  for (const d of ['2026-01-01', '2026-04-03', '2026-04-21', '2026-05-01', '2026-09-07', '2026-10-12', '2026-11-02', '2026-11-15', '2026-11-20', '2026-12-25',
    '2027-01-01', '2027-03-26', '2027-04-21', '2027-05-01', '2027-09-07', '2027-10-12', '2027-11-02', '2027-11-15', '2027-11-20', '2027-12-25']) assert.ok(p1.includes(`('${d}'`), d)
})
await t('perdão usa estado próprio "perdoado" e nunca reutiliza "isento"', () => {
  assert.match(p1, /'isento','perdoado'/)
  const fn = p3.slice(p3.indexOf('function public.financeiro_perdoar'), p3.indexOf('function public.financeiro_retomar_cobranca'))
  assert.match(fn, /situacao_financeira = 'perdoado'/); assert.equal(/isento/.test(fn), false)
})
await t('envio reconfere tudo: saldo, perdão, pausa, domingo, feriado, janela, ocorrência de hoje, trava por cliente', () => {
  const av = p2.slice(p2.indexOf('function public.financeiro_cobranca_avaliar'), p2.indexOf('function mensageria_interna.whatsapp_cobranca_liberada'))
  for (const m of ['DOMINGO', 'FERIADO', 'OCORRENCIA_NAO_E_DE_HOJE', 'REGRA_DESLIGADA', 'FORA_DA_JANELA', 'TETO_DIARIO', 'SEM_SALDO_PERDOADO_OU_PAUSADO', 'INVALIDADO']) assert.ok(av.includes(m), m)
  assert.match(av, /pg_advisory_xact_lock/); assert.match(av, /not d\.pausada/); assert.match(av, /d\.cobrar_hoje/)
  assert.match(p3, /financeiro_cobranca_avaliar\(q\.id,agora\)/, 'reserva reconfere'); assert.match(p3, /whatsapp_cobranca_preparo\(p_empresa,p_unidade,e\.id,agora\)/, 'preparo reconfere')
})
await t('fila: guarda de versão (md5) e cada trecho trocado precisa existir uma única vez; rollback restaura o md5 anterior', () => {
  assert.match(p3, /8f93bf05c3d74258951129fd45e49537/); assert.match(p3, /troca_uma_vez/)
  assert.match(rb, /e7b94b04bdb86ceb3d77562755538c56/); assert.match(rb, /8f93bf05c3d74258951129fd45e49537/)
})
await t('rotina diária: só segunda a sábado (12:00 UTC = 09:00 SP), recusa domingo/feriado, uma mensagem por cliente por dia', () => {
  assert.match(p3, /'0 12 \* \* 1-6'/); assert.match(p2, /'domingo'/); assert.match(p2, /'feriado'/)
  assert.match(p2, /distinct on \(c\.cliente_id, c\.ocorrencia\)/); assert.match(p2, /'cobranca:cliente:' \|\| d\.cliente_id \|\| ':' \|\| p_hoje/)
  assert.match(p2, /r\.lote_ativo_desde is not null/); assert.match(p2, /on conflict \(empresa_id, unidade_id, evento_codigo, ocorrencia\) do nothing/)
})
await t('mensagem não leva nome de pet nem serviço; só nome, valor, quantidade e vencimento; 2 botões na dívida e 1 nos lembretes', () => {
  const pr = p2.slice(p2.indexOf('function mensageria_interna.whatsapp_cobranca_preparo'), p2.indexOf('create or replace function public.financeiro_resumo'))
  assert.equal(/pet|servico|descricao/i.test(pr.replace(/--.*$/gm, '')), false)
  for (const v of ['NOME_CLIENTE', 'VALOR_TOTAL', 'QTD_PENDENCIAS', 'DATA_VENCIMENTO_MAIS_ANTIGO']) assert.ok(pr.includes(v), v)
  assert.match(pr, /_D', 'KCOB1_' \|\| e\.id \|\| '_E'/); assert.match(pr, /jsonb_build_array\('KCOB1_' \|\| e\.id \|\| '_E'\)/)
})
await t('clique: confere remetente e mensagem original, pausa só aquelas dívidas, cria aviso, não repete', () => {
  const cl = p3.slice(p3.indexOf('function public.financeiro_processar_cliques'), p3.indexOf('revoke all on function public.financeiro_perdoar'))
  assert.match(cl, /KCOB1_/); assert.match(cl, /assinatura_validada_at is not null/); assert.match(cl, /t\.wamid = it\.mensagem->'context'->>'id'/)
  assert.match(cl, /financeiro_pausas_cobranca/); assert.match(cl, /financeiro_avisos/); assert.match(cl, /financeiro_cliques/)
  assert.match(cl, /desconhece_cobranca/); assert.match(cl, /quer_falar_equipe/)
})
await t('segurança: só o servidor executa; tabelas com RLS; sem acesso de anon', () => {
  assert.match(p1, /enable row level security/); assert.match(p1, /revoke all on public\.%I from public, anon, authenticated/)
  assert.match(p2, /revoke all on function %s from public, anon, authenticated/); assert.match(p3, /revoke all on function public\.financeiro_perdoar/)
  assert.match(p3, /grant execute on function public\.financeiro_perdoar\(uuid,text,uuid,text,uuid\) to service_role/)
  const edge = ler('../../../supabase/functions/financeiro-acoes/index.ts')
  assert.match(edge, /signInWithPassword/); assert.match(edge, /creditos_admin === true/); assert.equal(/console\./.test(edge), false, 'não registrar nada (senha)')
})
await t('tela: botão Perdoar com confirmação mostrando cliente e valor, senha escondida, nada guardado no navegador', () => {
  const tela = ler('./AReceber.tsx') + ler('./PerdoarModal.tsx')
  assert.match(tela, /Perdoar dívida/); assert.match(tela, /type="password"/); assert.match(tela, /devedor\.cliente/); assert.match(tela, /Perdoar \{moeda\(devedor\.saldo\)/)
  assert.equal(/localStorage|sessionStorage/.test(tela), false)
  assert.match(ler('./Cobranca.tsx'), /Prévia de hoje/); assert.match(tela, /Avisos dos clientes/); assert.match(tela, /Retomar cobrança/); assert.match(tela, /Resolver e retomar cobrança/)
})
await t('desenho antigo continua desligado: nada novo toca em CLIENTE_ENTROU_INADIMPLENCIA nem na config antiga', () => {
  assert.equal(/CLIENTE_ENTROU_INADIMPLENCIA|whatsapp_cobranca_config/.test(sql), false)
})
await t('modelos da Meta: 3 textos, botões certos e sem a frase PARAR', () => {
  const doc = ler('../../../documentos/financeiro/COBRANCA-ETAPA2-MODELOS-META-E-TESTES.md')
  for (const x of ['cobranca_divida_diaria', 'cobranca_pacote_lembrete', 'cobranca_pacote_vencimento', 'Desconheço esta cobrança', 'Falar com a equipe']) assert.ok(doc.includes(x), x)
  assert.equal(/responda\s+parar/i.test(doc), false)
})

console.log(`${n} testes da cobrança e do perdão aprovados.`)
