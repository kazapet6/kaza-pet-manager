import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { adicionaisDePacoteVisiveis, confirmarComCredito, creditosUsaveis, mensagemRecusaCredito, montarLinhasRevisao, montarPedidoCredito, motivoNaoPodeMarcar, normalizarSelecao, type ServicoCatalogo } from './usoCredito.ts'
import { criarFluxo044 } from '../contratos/reaproveitamentoFluxo.ts'
import { executar044 } from '../../../supabase/functions/reaproveitar-credito/servico.ts'
import { lerIntencao044, type Intencao044, type Resposta044 } from '../../../supabase/functions/_shared/reaproveitamento-044.ts'

let n = 0
async function t(nome: string, f: () => void | Promise<void>) { await f(); n++; console.log('✓ ' + nome) }
const ler = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8')
const U = (x: string) => `00000000-0000-4000-8000-${x.padStart(12, '0')}`
const BANHO = U('b1'), TOSA = U('b2'), HIDRAT = U('b3'), CONTRATO = U('c1'), CICLO = U('c2'), OCOR = U('d1'), OCOR2 = U('d2'), FUNC = U('f1'), CHAVE = U('aa'), PET = 'PET-000358' // id real de pet em producao e texto, nao UUID
const catalogo: ServicoCatalogo[] = [
  { id: BANHO, nome: 'Banho', precoBase: 80, ativo: true, exigeCreditoDeServicoId: null },
  { id: TOSA, nome: 'Tosa na tesoura', precoBase: 60, ativo: true, exigeCreditoDeServicoId: BANHO },
  { id: HIDRAT, nome: 'Hidratação', precoBase: 40, ativo: true, exigeCreditoDeServicoId: null },
]
const unidade = (item: string, servicoId: string, nome: string, extra: Record<string, unknown> = {}) => ({ ocorrenciaId: OCOR, contratoItemId: item, servicoId, servicoNome: nome, data: '2026-12-01', versao: 3, eventoLiberacaoId: U('e' + item.slice(-1)), estadoComercial: 'disponivel', reaproveitavel: true, ...extra })
const ciclosPet = [{ contratoId: CONTRATO, cicloId: CICLO, pacoteNome: 'Pacote Mensal', funcionarioPadraoId: FUNC, modalidade: 'sem_transporte' as const, taxidogCicloId: null, unidades: [unidade(U('11'), BANHO, 'Banho'), unidade(U('12'), HIDRAT, 'Hidratação'), unidade(U('13'), BANHO, 'Banho', { ocorrenciaId: OCOR2 }), unidade(U('14'), HIDRAT, 'x', { reaproveitavel: false }), unidade(U('15'), HIDRAT, 'y', { estadoComercial: 'reservado' })] }]
const creditos = creditosUsaveis(ciclosPet)
const banho1 = creditos[0], hidr1 = creditos[1], banho2 = creditos[2]

await t('só créditos disponíveis e reaproveitáveis aparecem, com serviço, data original e pacote', () => {
  assert.equal(creditos.length, 3)
  assert.deepEqual([banho1.servicoNome, banho1.dataOriginal, banho1.pacoteNome], ['Banho', '2026-12-01', 'Pacote Mensal'])
})
await t('crédito marcado põe o serviço do crédito na lista automaticamente', () => {
  const s = normalizarSelecao({ servicoIds: [], marcados: [banho1.chave], creditos, catalogo })
  // Item 1: Banho e Hidratação do mesmo atendimento do pacote andam juntos; o crédito marcado traz o grupo inteiro.
  assert.deepEqual(s.servicoIds, [BANHO, HIDRAT]); assert.deepEqual(s.creditoServicoIds, [BANHO, HIDRAT]); assert.deepEqual(s.adicionalIds, [])
})
await t('adicional (Tosa) não aparece sem crédito de Banho marcado e é removido se o crédito sai', () => {
  assert.deepEqual(adicionaisDePacoteVisiveis(catalogo, []), [])
  assert.deepEqual(adicionaisDePacoteVisiveis(catalogo, [BANHO]).map(s => s.id), [TOSA])
  const sem = normalizarSelecao({ servicoIds: [BANHO, TOSA], marcados: [], creditos, catalogo })
  assert.deepEqual(sem.servicoIds, [BANHO])
  const com = normalizarSelecao({ servicoIds: [TOSA], marcados: [banho1.chave], creditos, catalogo })
  assert.deepEqual(com.servicoIds.sort(), [BANHO, TOSA, HIDRAT].sort()); assert.deepEqual(com.adicionalIds, [TOSA]) // Hidratação vem junto com o Banho (item 1)
})
await t('um crédito por serviço e só da mesma ocorrência', () => {
  assert.match(motivoNaoPodeMarcar(creditos, [banho1.chave], banho2) ?? '', /um crédito por serviço/i)
  assert.match(motivoNaoPodeMarcar(creditos, [banho1.chave], { ...hidr1, ocorrenciaId: OCOR2 }) ?? '', /mesma ocorrência/i)
  assert.equal(motivoNaoPodeMarcar(creditos, [banho1.chave], hidr1), null)
  const s = normalizarSelecao({ servicoIds: [], marcados: [banho1.chave, banho2.chave, hidr1.chave], creditos, catalogo })
  assert.deepEqual(s.marcados, [banho1.chave, hidr1.chave])
})
await t('servidor sem suporte a extras: só os serviços com crédito permanecem', () => {
  const s = normalizarSelecao({ servicoIds: [HIDRAT, TOSA], marcados: [banho1.chave], creditos, catalogo, somenteCreditos: true })
  assert.deepEqual(s.servicoIds.sort(), [BANHO, HIDRAT].sort()) // Hidratação é do grupo do Banho (item 1); o extra TOSA sai
})
await t('revisão: crédito = R$ 0,00 pago pelo pacote; adicional entra pelo preço base; total só do cobrado', () => {
  const r = montarLinhasRevisao({ solicitados: [{ id: BANHO, nome: 'Banho' }, { id: TOSA, nome: 'Tosa na tesoura' }], valoresCalculados: [{ servicoId: BANHO, valorCalculado: 90 }, { servicoId: TOSA, valorCalculado: 75 }], creditoServicoIds: [BANHO], catalogo })
  assert.deepEqual(r.linhas.map(l => [l.tipo, l.valor]), [['credito', 0], ['adicional_pacote', 60]])
  assert.equal(r.linhas[0].rotulo, 'Incluso no pacote (crédito)'); assert.equal(r.total, 60); assert.equal(r.nadaACobrar, false)
})
await t('revisão: só crédito = "Nada a cobrar"; avulso usa o valor calculado', () => {
  const so = montarLinhasRevisao({ solicitados: [{ id: BANHO, nome: 'Banho' }], valoresCalculados: [], creditoServicoIds: [BANHO], catalogo })
  assert.equal(so.total, 0); assert.equal(so.nadaACobrar, true)
  const av = montarLinhasRevisao({ solicitados: [{ id: BANHO, nome: 'Banho' }, { id: HIDRAT, nome: 'Hidratação' }], valoresCalculados: [{ servicoId: HIDRAT, valorCalculado: 45.5 }], creditoServicoIds: [BANHO], catalogo })
  assert.equal(av.total, 45.5)
  const fonte = ler('./NovoAgendamentoModal.tsx')
  assert.ok(fonte.includes('Nada a cobrar neste atendimento.') && fonte.includes('Pago pelo pacote') && fonte.includes('Incluso no pacote (crédito)'))
})
await t('pedido: com adicionais leva a lista ordenada; sem adicionais NÃO muda nada (igual ao Reaproveitar de hoje)', () => {
  const base = { marcados: [banho1], data: '2026-12-20', horario: '09:00', funcionarioResponsavelId: FUNC }
  const sem = montarPedidoCredito({ ...base, adicionalIds: [] })
  assert.equal('adicionais' in sem, false); assert.deepEqual(sem.creditos, [{ ocorrenciaId: OCOR, contratoItemId: banho1.contratoItemId, versaoEsperada: 3, eventoLiberacaoId: banho1.eventoLiberacaoId }])
  assert.deepEqual(montarPedidoCredito({ ...base, adicionalIds: [TOSA] }).adicionais, [TOSA])
})

// ---- mesmo caminho do Reaproveitar: preparar + confirmar assinados, repetição sem duplicar
function fluxoFalso(respostaConfirmar: () => Resposta044) {
  const memoria = new Map<string, string>(); const chamadas: string[] = []
  const f = criarFluxo044({ ator: async () => 'u1', uuid: () => CHAVE, storage: { getItem: k => memoria.get(k) ?? null, setItem: (k, v) => void memoria.set(k, v), removeItem: k => void memoria.delete(k) },
    invoke: async (i: Intencao044) => { chamadas.push(i.operacao); if (i.operacao === 'preparar') return { status: 'preparado', preparo: { versao: 1, conteudo: JSON.stringify({ i }), assinatura: 'a'.repeat(64) }, mensagem: 'ok' } as Resposta044; return respostaConfirmar() } })
  return { f, chamadas, memoria }
}
const reservado = (): Resposta044 => ({ status: 'reservado', contratoId: CONTRATO, cicloId: CICLO, atendimentoId: U('a1'), chaveIdempotencia: CHAVE, mensagem: 'ok', desfecho: 'sucesso_confirmado', desfechoPersistido: true, versaoDesfecho: 2, reciboId: CHAVE })
const pedido = montarPedidoCredito({ marcados: [banho1], adicionalIds: [TOSA], data: '2026-12-20', horario: '09:00', funcionarioResponsavelId: FUNC })
await t('confirmar com crédito usa preparar + confirmar assinados e devolve o atendimento reservado', async () => {
  const { f, chamadas } = fluxoFalso(reservado)
  const r = await confirmarComCredito(f, pedido)
  assert.equal(r.status, 'reservado'); assert.deepEqual(chamadas, ['preparar', 'confirmar'])
})
await t('repetir a confirmação (clique duplo / recarregou) não duplica: só uma confirmação enviada', async () => {
  const { f, chamadas } = fluxoFalso(reservado)
  await confirmarComCredito(f, pedido); await confirmarComCredito(f, pedido)
  assert.equal(chamadas.filter(c => c === 'confirmar').length, 1); assert.equal(chamadas.filter(c => c === 'preparar').length, 1)
})
await t('crédito que mudou de versão é recusado com mensagem clara e nada é considerado criado', async () => {
  const { f } = fluxoFalso(() => ({ status: 'recusado', codigo: 'CREDITO_NAO_DISPONIVEL', mensagem: 'x', contratoId: CONTRATO, cicloId: CICLO, chaveIdempotencia: CHAVE, desfecho: 'recusa_definitiva', desfechoPersistido: true, versaoDesfecho: 2, reciboId: CHAVE }))
  await assert.rejects(confirmarComCredito(f, pedido), /mudou e não está mais disponível/)
  assert.match(mensagemRecusaCredito({ status: 'conflito', codigo: 'ADICIONAL_NAO_PERMITIDO', mensagem: 'z' }), /Nada foi criado/)
})
await t('tentativa recusada permite nova tentativa com outra chave', async () => {
  let k = 0
  const memoria = new Map<string, string>()
  const f = criarFluxo044({ ator: async () => 'u1', uuid: () => U('a' + (k++).toString(16)), storage: { getItem: x => memoria.get(x) ?? null, setItem: (x, v) => void memoria.set(x, v), removeItem: x => void memoria.delete(x) },
    invoke: async (i: Intencao044) => { if (i.operacao === 'preparar') return { status: 'preparado', preparo: { versao: 1, conteudo: JSON.stringify({ chave: i.chaveIdempotencia }), assinatura: 'a'.repeat(64) }, mensagem: 'ok' } as Resposta044
      const chave = JSON.parse((i as { preparo: { conteudo: string } }).preparo.conteudo).chave as string
      return chave === U('a0') ? { status: 'recusado', codigo: 'DISPONIBILIDADE_ALTERADA', mensagem: 'x', contratoId: CONTRATO, cicloId: CICLO, chaveIdempotencia: chave, desfecho: 'recusa_definitiva', desfechoPersistido: true, versaoDesfecho: 2, reciboId: chave } as Resposta044 : { ...reservado(), chaveIdempotencia: chave, reciboId: chave } as Resposta044 } })
  await assert.rejects(confirmarComCredito(f, pedido), /Agenda mudou/)
  const r = await confirmarComCredito(f, pedido); assert.equal(r.status, 'reservado'); assert.equal(r.chaveIdempotencia, U('a1'))
})

// ---- Edge: mesma função do Reaproveitar, agora com adicionais
const cicloLinha = { id: CICLO, contrato_id: CONTRATO, funcionario_responsavel_padrao_id: FUNC, modalidade_transporte_pretendida: null, taxidog_ciclo_id_pretendido: null, contratos: { pet_id: PET } }
function adminFalso(cfg: { suporta?: boolean; unidades?: unknown[]; rpcConfirmar?: unknown } = {}) {
  const rpcs: string[] = []
  const unidades = cfg.unidades ?? [unidade(U('11'), BANHO, 'Banho')]
  const cadeia = (data: unknown) => { const c: Record<string, unknown> = { select: () => c, eq: () => c, order: () => c, single: async () => ({ data, error: null }), then: (ok: (v: unknown) => unknown) => ok({ data, error: null }) }; return c }
  const admin = { from: (tabela: string) => cadeia(tabela === 'contrato_ciclos' ? cicloLinha : tabela === 'funcionarios' ? [{ id: FUNC, nome: 'Ana' }] : [{ id: CONTRATO, pacote_nome_snapshot: 'Pacote Mensal', contrato_ciclos: [{ id: CICLO, numero: 1, estado: 'em_andamento', funcionario_responsavel_padrao_id: FUNC, modalidade_transporte_pretendida: null, taxidog_ciclo_id_pretendido: null }] }]),
    rpc: async (nome: string) => { rpcs.push(nome); if (nome === 'contexto_creditos_ciclo_044') return { data: unidades, error: null }; if (nome === 'suporta_adicionais_reaproveitamento_062') return cfg.suporta === false ? { data: null, error: { code: '42883' } } : { data: true, error: null }; return { data: cfg.rpcConfirmar, error: null } } }
  return { admin: admin as never, rpcs }
}
const assinador = { assinar: async (p: Record<string, unknown>) => ({ versao: 1 as const, conteudo: JSON.stringify(p), assinatura: 'a'.repeat(64) }), verificar: async () => true }
const preparar = (extra: Record<string, unknown> = {}, ref = { versaoEsperada: 3 }) => lerIntencao044({ operacao: 'preparar', contratoId: CONTRATO, cicloId: CICLO, chaveIdempotencia: CHAVE, funcionarioResponsavelId: FUNC, data: '2026-12-20', horario: '09:00', motivo: 'm', creditos: [{ ocorrenciaId: OCOR, contratoItemId: U('11'), eventoLiberacaoId: U('e1'), ...ref }], ...extra }) as Intencao044
const planejarFalso = (visto: { ids?: string[] }) => async (_i: unknown, _p: string, _c: unknown, ids: string[]) => { visto.ids = ids; return { plano: { servicos: ids.map(id => ({ servico_id: id, origem: 'solicitado' })) }, ocupacaoAgendaVersao: 7 } }
await t('Edge: crédito de Banho + Tosa planeja os dois serviços e assina a lista de adicionais', async () => {
  const { admin } = adminFalso(); const visto: { ids?: string[] } = {}
  const r = await executar044(preparar({ adicionais: [TOSA] }), 'u1', admin, assinador, planejarFalso(visto) as never)
  assert.equal(r.status, 'preparado'); assert.deepEqual(visto.ids, [BANHO, TOSA])
  assert.deepEqual(JSON.parse((r as { preparo: { conteudo: string } }).preparo.conteudo).intencao.adicionais, [TOSA])
})
await t('Edge: sem adicionais o preparo é idêntico ao de hoje (nenhum campo novo)', async () => {
  const { admin, rpcs } = adminFalso(); const visto: { ids?: string[] } = {}
  const r = await executar044(preparar(), 'u1', admin, assinador, planejarFalso(visto) as never)
  assert.deepEqual(visto.ids, [BANHO]); assert.equal('adicionais' in JSON.parse((r as { preparo: { conteudo: string } }).preparo.conteudo).intencao, false)
  assert.equal(rpcs.includes('suporta_adicionais_reaproveitamento_062'), false)
})
await t('Edge: crédito que mudou de versão é recusado sem planejar nem reservar nada', async () => {
  const { admin, rpcs } = adminFalso(); let planejou = false
  const r = await executar044(preparar({ adicionais: [TOSA] }, { versaoEsperada: 2 }), 'u1', admin, assinador, (async () => { planejou = true; return null }) as never)
  assert.equal(r.status, 'conflito'); assert.equal((r as { codigo: string }).codigo, 'CREDITO_NAO_ELEGIVEL'); assert.equal(planejou, false); assert.equal(rpcs.some(x => x.startsWith('reaproveitar')), false)
})
await t('Edge: banco ainda sem a migration -> adicionais recusados antes de planejar (nada criado)', async () => {
  const { admin } = adminFalso({ suporta: false }); let planejou = false
  const r = await executar044(preparar({ adicionais: [TOSA] }), 'u1', admin, assinador, (async () => { planejou = true; return null }) as never)
  assert.equal((r as { codigo: string }).codigo, 'ADICIONAIS_INDISPONIVEIS'); assert.equal(planejou, false)
})
await t('Edge: serviço com crédito não pode ser repetido como adicional', async () => {
  const { admin } = adminFalso()
  const r = await executar044(preparar({ adicionais: [BANHO] }), 'u1', admin, assinador, (async () => null) as never)
  assert.equal((r as { codigo: string }).codigo, 'SERVICO_REPETIDO')
})
await t('Edge: falha no adicional (trava 054) volta como recusa e sem atendimento', async () => {
  const { admin } = adminFalso({ rpcConfirmar: { status: 'conflito', codigo: 'ADICIONAL_NAO_PERMITIDO', desfechoPersistido: false, contratoId: CONTRATO, cicloId: CICLO, chaveIdempotencia: CHAVE } })
  const prep = await executar044(preparar({ adicionais: [TOSA] }), 'u1', admin, assinador, planejarFalso({}) as never) as unknown as { preparo: never }
  const r = await executar044({ operacao: 'confirmar', preparo: prep.preparo }, 'u1', admin, assinador)
  assert.equal(r.status, 'conflito'); assert.equal('atendimentoId' in r, false)
})
await t('Edge: listar_pet devolve só créditos reaproveitáveis do ciclo vigente e informa se adicionais estão liberados', async () => {
  const { admin } = adminFalso({ unidades: ciclosPet[0].unidades })
  const r = await executar044({ operacao: 'listar_pet', petId: PET }, 'u1', admin, assinador) as Extract<Resposta044, { status: 'carregado_pet' }>
  assert.equal(r.status, 'carregado_pet'); assert.equal(r.adicionaisSuportados, true); assert.equal(r.ciclos[0].unidades.length, 3); assert.equal(r.ciclos[0].pacoteNome, 'Pacote Mensal')
  const velho = await executar044({ operacao: 'listar_pet', petId: PET }, 'u1', adminFalso({ suporta: false, unidades: ciclosPet[0].unidades }).admin, assinador) as Extract<Resposta044, { status: 'carregado_pet' }>
  assert.equal(velho.adicionaisSuportados, false)
})
await t('contrato de entrada: adicionais inválidos/duplicados são recusados; listar_pet exige id', () => {
  assert.deepEqual(lerIntencao044({ operacao: 'listar_pet', petId: 'PET-000358' }), { operacao: 'listar_pet', petId: 'PET-000358' })
  assert.deepEqual(lerIntencao044({ operacao: 'listar_pet', petId: 'pet_1.a-B' }), { operacao: 'listar_pet', petId: 'pet_1.a-B' })
  for (const ruim of ['', ' ', 'PET 000358', 'PET-000358;drop', "PET'--", 'PET/../x', 'PET-é', 'a'.repeat(65), 123, null, undefined, {}]) assert.equal(lerIntencao044({ operacao: 'listar_pet', petId: ruim }), null, 'deveria recusar ' + String(ruim))
  assert.equal(lerIntencao044({ operacao: 'listar_pet' }), null)
  assert.equal(lerIntencao044({ operacao: 'preparar', contratoId: CONTRATO, cicloId: CICLO, chaveIdempotencia: CHAVE, funcionarioResponsavelId: FUNC, data: '2026-12-20', horario: '09:00', motivo: 'm', adicionais: [TOSA, TOSA], creditos: [{ ocorrenciaId: OCOR, contratoItemId: U('11'), eventoLiberacaoId: U('e1'), versaoEsperada: 3 }] }), null)
})

// ---- Tela e banco (leitura do código-fonte)
await t('tela: bloco de crédito, adicionais só com crédito marcado, mesmo caminho do Reaproveitar, avulso intacto', () => {
  const m = ler('./NovoAgendamentoModal.tsx')
  assert.ok(m.includes('Este pet tem crédito de pacote disponível') && m.includes('Usar este crédito neste agendamento'))
  assert.ok(m.includes('confirmarComCredito(fluxo044') && m.includes('(usandoCredito ? confirmarCredito() : confirmar())'))
  assert.ok(m.includes('adicionaisDePacoteVisiveis(agenda.servicos, selecaoCredito.creditoServicoIds)'))
  assert.ok(!m.includes('Adicionais do pacote'), 'sem bloco separado de adicionais')
  assert.ok(m.includes('Adicional · {moeda(servico.precoBase)}') && m.includes('...props.adicionaisDePacote.map'), 'adicionais dentro da mesma lista, com etiqueta')
  assert.ok(!m.includes('Inclusos sem cobrança adicional: ' + '{'), 'texto de inclusos nao repete em cada cartao')
  assert.ok(m.includes('const servicos = agenda.servicos.filter((item) => item.ativo && !item.exigeCreditoDeServicoId)'), 'lista avulsa continua escondendo adicionais')
  assert.ok(m.includes('await confirmacaoAgendamentoClient.confirmar(montada.intencao)'), 'caminho avulso continua')
})
await t('regressão do cartão de crédito: disponível volta a oferecer Reaproveitar; cancelado oferece as duas ações', () => {
  const d = ler('../contratos/DetalheContrato.tsx')
  assert.match(d, /item\.estadoComercial === 'disponivel' && item\.atendimentoId && abrirAgendamento\) return <div className="contrato-credito-card contrato-credito-duplo"/)
  assert.match(d, />Reaproveitar<\/button><button type="button" aria-label=/)
  assert.match(d, /Ver agendamento cancelado na Agenda/)
  assert.match(d, /item\.estadoComercial === 'disponivel'\) return <button type="button" className="contrato-credito-card" onClick=\{\(\) => void abrirCredito\(item\)\}/)
  assert.match(d, /if \(item\.atendimentoId && abrirAgendamento\) return <button/, 'cartões com agendamento continuam abrindo a Agenda')
  assert.match(d, /\^\(\\d\{4\}\)-\(\\d\{2\}\)-\(\\d\{2\}\)/, 'data do rótulo corrigida')
  assert.ok(ler('../contratos/ReaproveitarCredito.tsx').includes("fluxo044.preparar"), 'Reaproveitar atual intacto')
})
await t('migration candidata: mesma transação, trava reaplicada, rollback e nada de cobrança fora do preço base', () => {
  const sql = ler('../../../supabase/candidatas/novo_agendamento_credito_adicional_20261210.sql')
  assert.ok(sql.includes("set_config('kaza.adicional_diferido_054','off',true)") && sql.includes("errcode='P4401'") && sql.includes('ADICIONAL_NAO_PERMITIDO'))
  assert.ok(sql.includes('valor_final=case when sv.exige_credito_de_servico_id is not null then sv.preco_base'))
  assert.ok(sql.includes('suporta_adicionais_reaproveitamento_062'))
  assert.ok(ler('../../../supabase/candidatas/novo_agendamento_credito_adicional_20261210_rollback.sql').includes('executar_reaproveitamento_i1_044'))
})
await t('id de pet em texto (PET-000358): a resposta da Edge tambem e aceita pela tela, sem exigir UUID', () => {
  const cli = ler('../contratos/clienteReaproveitamento.ts')
  assert.ok(cli.includes('idTextoSeguro044(data.petId)')); assert.ok(!/uuid\(data\.petId\)/.test(cli))
  assert.ok(!/uuid\(v\.petId\)/.test(ler('../../../supabase/functions/_shared/reaproveitamento-044.ts')))
})
console.log(`${n} testes ok`)
