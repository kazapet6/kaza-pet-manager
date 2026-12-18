import assert from 'node:assert/strict'
import fs from 'node:fs'
import { criarHandlerAcoes } from '../../../supabase/functions/financeiro-acoes/handler.ts'
import { PAGINA_INICIAL, abertosPara, alternar, itemAtivo, localizar, montarMenu, paginaInicial, paginasDoMenu, textoBolinha } from '../menu/menuModelo.ts'
import { ROTULO_BOTAO, filtrarPorBusca, lerAReceber, lerPerdoadas, linkWhatsApp, textoLembrete, vencimentoTexto } from './aReceber.ts'
import { MENSAGEM_PREVIA, lerHistorico, lerPainel, oQueFalta, textoVaiSair } from './cobranca.ts'
import { cartoesDespesas, filtrarDespesas, lerSerie, textoSituacao } from './despesasTela.ts'
import { montarCsvDre } from './dreCsv.ts'
import { periodoDe } from './periodos.ts'
import { cincoMaisAntigos, cincoUltimasEntradas, faixaDeAvisos, filtrarEntradas, periodoPorExtenso, totalEntradas } from './resumo.ts'
import type { Dre } from './despesas.ts'
import type { Despesa } from './despesas.ts'
import type { Devedor, Entrada } from './periodos.ts'

let n = 0
const t = (nome: string, f: () => void | Promise<void>) => Promise.resolve(f()).then(() => { n++ }, e => { console.error('FALHOU:', nome); throw e })
const ler = (rel: string) => fs.readFileSync(new URL(rel, import.meta.url), 'utf8')
const U = '11111111-1111-4111-8111-111111111111'
const origens = new Set(['https://app.kazapetcare.com.br', 'https://hml.kazapetcare.com.br'])

// ---- Menu
const todos = { admin: true, mensageria: true }
await t('menu: 4 seções na ordem certa, com os itens combinados', () => {
  const m = montarMenu(todos)
  assert.deepEqual(m.map(s => s.titulo), ['Dia a dia', 'Vendas e dinheiro', 'Cadastros', 'Sistema'])
  const nomes = (id: string) => m.find(s => s.id === id)!.entradas.map(e => e.tipo === 'item' ? e.rotulo : `${e.rotulo}[${e.itens.map(i => i.rotulo).join(',')}]`)
  assert.deepEqual(nomes('dia-a-dia'), ['Visão geral', 'Agenda', 'Clientes[Clientes,Pets]'])
  assert.deepEqual(nomes('vendas'), ['Pacotes[Modelos de pacote,Contratos]', 'Financeiro[Resumo,A receber,Despesas,DRE,Cobrança automática]', 'Mensageria'])
  assert.deepEqual(nomes('cadastros'), ['Catálogo[Serviços]', 'Equipe e equipamentos[Funcionários,Equipamentos]'])
  assert.deepEqual(nomes('sistema'), ['Administração[Configurações,Importação de dados,Teste do Motor]'])
})
await t('menu: "Teste do Motor" e Financeiro só para administrador; Mensageria sem "laboratório"', () => {
  const sem = montarMenu({ admin: false, mensageria: false })
  const ids = sem.flatMap(s => s.entradas.flatMap(e => e.tipo === 'item' ? [e.id] : e.itens.map(i => i.id)))
  assert.ok(!ids.includes('teste-motor') && !ids.includes('financeiro-resumo') && !ids.includes('mensageria'))
  assert.ok(ids.includes('configuracoes') && ids.includes('importacao') && ids.includes('contratos') && ids.includes('pacotes'))
  assert.ok(!JSON.stringify(montarMenu(todos)).toLowerCase().includes('laborat'))
})
await t('menu: todas as telas que existiam continuam acessíveis', () => {
  const ids = paginasDoMenu(todos)
  for (const p of ['dashboard', 'agenda', 'clientes', 'pets', 'pacotes', 'contratos', 'mensageria', 'servicos', 'funcionarios', 'equipamentos', 'configuracoes', 'importacao', 'teste-motor', 'financeiro-resumo', 'financeiro-a-receber', 'financeiro-despesas', 'financeiro-dre', 'financeiro-cobranca']) assert.ok(ids.includes(p), p)
  assert.equal(itemAtivo('financeiro-entradas'), 'financeiro-resumo')
})
await t('menu: só a seção e o submenu da tela atual ficam abertos; "Dia a dia" começa aberto', () => {
  const m = montarMenu(todos)
  assert.deepEqual(abertosPara(m, 'agenda'), ['dia-a-dia'])
  assert.deepEqual(abertosPara(m, 'financeiro-dre'), ['vendas', 'financeiro-grupo'])
  assert.deepEqual(abertosPara(m, 'pets'), ['dia-a-dia', 'clientes-grupo'])
  assert.deepEqual(abertosPara(m, 'financeiro-entradas'), ['vendas', 'financeiro-grupo'])
  assert.deepEqual(localizar(m, 'servicos'), { secao: 'cadastros', submenu: 'catalogo-grupo' })
  assert.deepEqual(alternar(['a'], 'b'), ['a', 'b']); assert.deepEqual(alternar(['a', 'b'], 'a'), ['b'])
})
await t('menu: bolinha de "A receber" só com dívida vencida; 99+ para número grande', () => {
  assert.equal(textoBolinha(0), null); assert.equal(textoBolinha(null), null); assert.equal(textoBolinha(-2), null)
  assert.equal(textoBolinha(3), '3'); assert.equal(textoBolinha(250), '99+')
  const a = montarMenu(todos).flatMap(s => s.entradas).flatMap(e => e.tipo === 'submenu' ? e.itens : []).filter(i => i.badge)
  assert.deepEqual(a.map(i => i.id), ['financeiro-a-receber'])
})
await t('abertura: primeira tela é a Agenda (também no F5); link para tela específica é respeitado', () => {
  const v = paginasDoMenu(todos)
  assert.equal(PAGINA_INICIAL, 'agenda'); assert.equal(paginaInicial('', v), 'agenda'); assert.equal(paginaInicial('#', v), 'agenda')
  assert.equal(paginaInicial('#/financeiro-dre', v), 'financeiro-dre'); assert.equal(paginaInicial('#contratos', v), 'contratos')
  assert.equal(paginaInicial('#/tela-que-nao-existe', v), 'agenda'); assert.equal(paginaInicial('#/%E0%A4%A', v), 'agenda')
  const app = ler('../App.tsx')
  assert.ok(app.includes('paginaInicial(') && !app.includes("useState('dashboard')") && app.includes('setPaginaAtual(PAGINA_INICIAL)'))
})

// ---- A receber
const dev = (o: Record<string, unknown> = {}) => ({ origem: 'pacote', id: 'c1', cliente_id: 'CLI-1', cliente: 'Maria', pet: 'Rex', descricao: 'Pacote semanal · ciclo 3', saldo: 176, data_ref: '2026-12-01', dias: 11, contrato_id: 'k1', ciclo_id: 'c1', atendimento_id: null, pausada: false, whatsapp: '(11) 98888-7777', cobranca: 'ativa', ...o })
const base = { status: 'ok', hoje: '2026-12-12', devendoTotal: 176, aVencerTotal: 100, devedores: [dev()], aVencer: [{ origem: 'pacote', id: 'c2', cliente_id: 'CLI-2', cliente: 'Ana', pet: 'Mel', descricao: 'Pacote quinzenal · ciclo 1', valor: 100, data_vencimento: '2026-12-15', dias_para_vencer: 3, contrato_id: 'k2', ciclo_id: 'c2', whatsapp: null, lembrete_data: '2026-12-13' }],
  avisos: [{ id: 'a1', tipo: 'desconhece_cobranca', clienteId: 'CLI-1', cliente: 'Maria', valor: 176, dividas: 1, texto: 'x', criadoEm: '2026-12-11T15:30:00Z', whatsapp: '11988887777', pausada: true }] }
await t('a receber: lê a resposta e recusa formato estranho (nunca "ninguém deve")', () => {
  const r = lerAReceber(base)!
  assert.equal(r.devedores[0].cobranca, 'ativa'); assert.equal(r.avisos[0].pausada, true); assert.equal(r.aVencer[0].lembrete_data, '2026-12-13')
  assert.equal(lerAReceber({ ...base, devedores: [dev({ cobranca: 'qualquer' })] }), null)
  assert.equal(lerAReceber({ ...base, status: 'erro' }), null); assert.equal(lerAReceber(null), null); assert.equal(lerAReceber({ ...base, devendoTotal: 'x' }), null)
  assert.deepEqual(lerPerdoadas({ status: 'ok', itens: [{ id: '1', cliente: 'Maria', valor: 50, data: '2026-12-01', motivo: 'amiga', quem: 'a@b.c' }] })!.length, 1); assert.equal(lerPerdoadas({ status: 'ok' }), null)
})
await t('a receber: WhatsApp (wa.me), botão do aviso, lembrete e busca', () => {
  assert.equal(linkWhatsApp('(11) 98888-7777'), 'https://wa.me/5511988887777'); assert.equal(linkWhatsApp('5511988887777'), 'https://wa.me/5511988887777')
  assert.equal(linkWhatsApp('123'), null); assert.equal(linkWhatsApp(null), null)
  assert.equal(ROTULO_BOTAO.desconhece_cobranca, 'Desconheço esta cobrança'); assert.equal(ROTULO_BOTAO.quer_falar_equipe, 'Falar com a equipe')
  assert.equal(textoLembrete('2026-12-13', '2026-12-12'), 'vai em 13/12'); assert.match(textoLembrete('2026-12-10', '2026-12-12'), /já passou/)
  assert.equal(vencimentoTexto('2026-12-15', 3), '15/12/2026 · em 3 dias')
  const r = lerAReceber(base)!
  assert.equal(filtrarPorBusca(r.devedores, 'MÁRIA').length, 1); assert.equal(filtrarPorBusca(r.devedores, 'maria').length, 1); assert.equal(filtrarPorBusca(r.devedores, 'rex').length, 1)
})
await t('a receber: tela tem os 4 botões do detalhe, os 2 de resolver e o modal de perdão completo', () => {
  const a = ler('./AReceber.tsx'), p = ler('./PerdoarModal.tsx')
  for (const x of ['Abrir WhatsApp', 'Resolver e retomar cobrança', 'Resolver e manter pausada', 'Retomar cobrança', 'Perdoar dívida', 'Ver perdoadas', 'Abrir contrato']) assert.ok(a.includes(x), x)
  for (const x of ['A cobrança automática desse cliente para.', 'O valor entra como prejuízo no DRE.', 'Os banhos do pacote continuam valendo.', 'Pagamentos já recebidos não mudam.', 'Senha de administrador', 'Motivo (obrigatório)', 'Cancelar', 'Perdoar {moeda']) assert.ok(p.includes(x), x)
})

// ---- Resumo e Entradas
const entrada = (id: string, dia: string, valor: number, origem: 'pacote' | 'avulso' = 'pacote', forma = 'pix'): Entrada => ({ origem, id, dia, valor, forma, cliente: 'C', pet: 'P', descricao: 'd', contrato_id: null, atendimento_id: null, data_atendimento: null })
await t('resumo: 5 mais antigos devedores, 5 últimas entradas, faixa de avisos, período por extenso', () => {
  const ds = Array.from({ length: 8 }, (_, i) => ({ origem: 'pacote', id: 'd' + i, data_ref: `2026-11-${String(20 - i).padStart(2, '0')}` }) as unknown as Devedor)
  assert.deepEqual(cincoMaisAntigos(ds).map(d => d.id), ['d7', 'd6', 'd5', 'd4', 'd3'])
  const es = Array.from({ length: 8 }, (_, i) => entrada('e' + i, `2026-12-${String(i + 1).padStart(2, '0')}`, 10))
  assert.deepEqual(cincoUltimasEntradas(es).map(e => e.id), ['e7', 'e6', 'e5', 'e4', 'e3'])
  assert.equal(faixaDeAvisos(0), null); assert.equal(faixaDeAvisos(1), '1 cliente respondeu à cobrança e precisa de você'); assert.equal(faixaDeAvisos(3), '3 clientes responderam à cobrança e precisam de você')
  assert.equal(periodoPorExtenso('hoje', periodoDe('hoje', '2026-12-12')), 'Hoje, 12 de dezembro de 2026')
  assert.equal(periodoPorExtenso('mes', periodoDe('mes', '2026-12-12')), 'De 1 a 31 de dezembro de 2026')
  assert.equal(periodoPorExtenso('datas', { inicio: '2026-12-28', fim: '2027-01-03' }), 'De 28 de dezembro de 2026 a 3 de janeiro de 2027')
})
await t('entradas: filtros de origem e forma e total no topo', () => {
  const es = [entrada('1', '2026-12-01', 100.1), entrada('2', '2026-12-02', 50.2, 'avulso', 'dinheiro'), entrada('3', '2026-12-03', 10, 'avulso', 'pix')]
  assert.equal(totalEntradas(es), 160.3); assert.equal(filtrarEntradas(es, { origem: 'avulso', forma: '' }).length, 2); assert.equal(filtrarEntradas(es, { origem: 'avulso', forma: 'pix' }).length, 1)
  assert.equal(filtrarEntradas(es, { origem: '', forma: '' }).length, 3)
})
await t('resumo: sem abas no topo; piloto e prévia saíram do Resumo; uma linha "Por forma"', () => {
  const r = ler('./Resumo.tsx'), f = ler('./Financeiro.tsx')
  assert.ok(r.includes('Por forma:') && r.includes('Ver todos ›') && r.includes('Ver todas ›') && r.includes('Ver avisos ›') && r.includes('Resultado do mês') && r.includes('ver na aba DRE'))
  assert.ok(!r.includes('PilotoBloco') && !r.includes('Prévia da cobrança') && !r.includes('financeiro-secoes'))
  assert.ok(!f.includes('useState') && f.includes('financeiro-entradas'))
})

// ---- Despesas e DRE
const desp = (o: Partial<Despesa>): Despesa => ({ id: 'x', descricao: 'd', categoria_id: 'c1', categoria: 'Aluguel', valor: 100, data_vencimento: '2026-12-20', data_pagamento: null, status: 'pendente', fornecedor: null, observacao: null, recorrencia_mensal: false, anulada_em: null, motivo_anulacao: null, ...o } as Despesa)
await t('despesas: cartões (pagas, a pagar, vencidas) ignoram anuladas; filtros; situação com data', () => {
  const l = [desp({ id: '1', status: 'pago', data_pagamento: '2026-12-05', valor: 300 }), desp({ id: '2', valor: 50 }), desp({ id: '3', data_vencimento: '2026-12-01', valor: 70 }), desp({ id: '4', anulada_em: '2026-12-02T00:00:00Z', valor: 999 })]
  assert.deepEqual(cartoesDespesas(l, '2026-12-12'), { pagas: 300, aPagar: 50, vencidas: 70 })
  assert.equal(filtrarDespesas(l, { categoria: '', situacao: '', anuladas: false }, '2026-12-12').length, 3); assert.equal(filtrarDespesas(l, { categoria: '', situacao: '', anuladas: true }, '2026-12-12').length, 4)
  assert.deepEqual(filtrarDespesas(l, { categoria: '', situacao: 'vencida', anuladas: false }, '2026-12-12').map(d => d.id), ['3']); assert.deepEqual(filtrarDespesas(l, { categoria: '', situacao: 'paga', anuladas: false }, '2026-12-12').map(d => d.id), ['1'])
  assert.equal(filtrarDespesas(l, { categoria: 'outra', situacao: '', anuladas: false }, '2026-12-12').length, 0)
  assert.equal(textoSituacao(l[0], '2026-12-12'), 'Paga 05/12'); assert.equal(textoSituacao(l[1], '2026-12-12'), 'A pagar'); assert.equal(textoSituacao(l[2], '2026-12-12'), 'Vencida')
})
await t('despesas: tela tem Marcar como paga na linha (com data), Já foi paga, Repetir todo mês, categorias em janela própria', () => {
  const d = ler('./Despesas.tsx')
  for (const x of ['Marcar como paga', 'Data do pagamento', 'Já foi paga', 'Repetir todo mês', 'Gerenciar categorias', '+ Nova despesa', 'Mostrar anuladas', 'Pagas no mês', 'Vencidas', 'Anular', 'Editar', 'despesa_pagar']) assert.ok(d.includes(x), x)
})
const dreP = (inicio: string, o: Record<string, number> = {}) => ({ inicio, fim: inicio, receita: 1000, pacotes: 700, avulsos: 300, perdas: 50, despesas: 400, resultado: 550, porCategoria: [{ categoriaId: 'c1', nome: 'Aluguel; "sede"', total: 400 }, { categoriaId: 'c2', nome: '=cmd', total: 0 }], ...o })
await t('DRE: planilha CSV com BOM, ponto e vírgula, vírgula decimal e proteção de fórmula', () => {
  const dre: Dre = { atual: dreP('2026-12-01'), anterior: dreP('2026-11-01', { resultado: -10.5, pacotes: 1234.5 }), aPagar: { total: 0, vencidas: 0, itens: [] } }
  const csv = montarCsvDre(dre)
  assert.ok(csv.startsWith('﻿')); const linhas = csv.replace('\uFEFF', '').split('\r\n')
  assert.equal(linhas[0], 'Demonstrativo (regime de caixa);dezembro de 2026;novembro de 2026')
  assert.equal(linhas[1], 'Receita de pacotes;700,00;1234,50'); assert.equal(linhas[6], 'Resultado;550,00;-10,50')
  assert.ok(csv.includes('"Aluguel; ""sede""";400,00')); assert.ok(csv.includes("'=cmd;0,00"))
  assert.ok(ler('./Despesas.tsx').includes('Baixar planilha') && ler('./Despesas.tsx').includes('text/csv;charset=utf-8'))
})
await t('DRE: série de 6 meses lida com segurança; tela tem demonstrativo expansível e "Fora do resultado"', () => {
  const s = lerSerie({ status: 'ok', meses: [{ inicio: '2026-07-01', resultado: 0 }, { inicio: '2026-08-01', resultado: '12.5' }] })!
  assert.equal(s.length, 2); assert.equal(s[1].resultado, 12.5); assert.equal(lerSerie({ status: 'ok', meses: [{ inicio: 1 }] }), null); assert.equal(lerSerie(null), null)
  const d = ler('./Despesas.tsx')
  for (const x of ['Fora do resultado', 'regime de caixa', 'Resultado dos últimos 6 meses', 'Despesas pagas por categoria', 'dre_serie', 'Perdas', 'Despesas pagas']) assert.ok(d.includes(x), x)
})

// ---- Cobrança automática
const painel = { status: 'ok', geral: false, piloto: true, liberados: 0, feriado: true, hoje: '2026-12-12',
  checklist: [{ codigo: 'COBRANCA_DIVIDA_DIARIA', rotulo: 'Cobrança diária', pronto: false, motivo: 'ainda não criada' }, { codigo: 'PILOTO', rotulo: 'Pelo menos 1 cliente liberado no piloto', pronto: true, motivo: null }],
  regras: [{ codigo: 'COBRANCA_DIVIDA_DIARIA', rotulo: 'Cobrança diária', quando: 'todo dia', ligada: false, pronta: false, motivo: 'x' }],
  previa: { data: '2026-12-12', bloqueio: null, janela: '09:00 às 11:00', linhas: [{ clienteId: 'C1', cliente: 'Maria', mensagem: 'divida', valor: 176, motivo: 'fora_do_piloto' }], receberiam: 0 } }
await t('cobrança: lê o painel, lista o que falta e traduz o "Vai sair?"', () => {
  const p = lerPainel(painel)!
  assert.equal(p.geral, false); assert.deepEqual(oQueFalta(p), ['Cobrança diária — ainda não criada']); assert.equal(lerPainel({ ...painel, geral: 'x' }), null); assert.equal(lerPainel({ ...painel, previa: {} }), null)
  assert.equal(textoVaiSair('sai'), 'Sim, às 09:00'); assert.equal(textoVaiSair('fora_do_piloto'), 'Não: fora do piloto'); assert.equal(textoVaiSair('pausada'), 'Não: pausada'); assert.equal(textoVaiSair('domingo'), 'Não: domingo'); assert.equal(textoVaiSair('feriado'), 'Não: feriado'); assert.equal(textoVaiSair('desligada'), 'Não: cobrança desligada')
  assert.equal(MENSAGEM_PREVIA.divida, 'Cobrança diária')
  assert.equal(lerHistorico({ status: 'ok', itens: [{ id: '1', quando: '2026-12-11T10:00:00Z', cliente: 'Maria', evento: 'COBRANCA_DIVIDA_DIARIA', resultado: 'lida' }] })!.length, 1); assert.equal(lerHistorico({ status: 'ok', itens: [{ id: 1 }] }), null)
})
await t('cobrança: tela tem chave geral com confirmação, checklist, 4 interruptores + feriado, piloto, prévia e histórico', () => {
  const c = ler('./Cobranca.tsx'), pl = ler('./Piloto.tsx')
  for (const x of ['Ligar cobrança', 'Desligar cobrança', 'Antes de ligar, precisa estar pronto', 'Confirmar e ligar', 'Prévia de hoje', 'Histórico de envios', 'Vai sair?', 'cobranca_regra', 'feriado_definir', 'Não cobrar em domingo (fixo) e feriado nacional', 'Últimos 30 dias', 'receberiam']) assert.ok(c.includes(x), x)
  for (const x of ['Desligar piloto', 'Quando o teste der certo, desligue o piloto para cobrar todos.', 'Liberar', 'Remover', 'perigo']) assert.ok(pl.includes(x), x)
  const cb = ler('./cobranca.ts'); assert.ok(cb.includes('Ligado: só clientes liberados'))
})


// ---- Ajustes visuais (A1 e A2)
await t('A1: telas do Financeiro começam direto no título (sem "Painel • … / Olá, e-mail / data")', () => {
  const app = ler('../App.tsx').replace(/\r\n/g, '\n')
  assert.ok(app.includes("const ehTelaFinanceiro = paginaAtual.startsWith('financeiro')"))
  assert.ok(app.includes(": ehTelaFinanceiro ? null : ("), 'o bloco do "Olá" não pode aparecer no Financeiro')
  assert.ok(app.includes("className={ehTelaFinanceiro ? 'topbar topbar-compacta' : 'topbar'}"))
  for (const tela of ['Resumo', 'AReceber', 'Despesas', 'Cobranca', 'Entradas']) assert.ok(!/Olá,\s*\{/.test(ler('./' + tela + '.tsx')), tela + ' não deve ter saudação')
  assert.ok(menuPaginasFinanceiro().every(id => id.startsWith('financeiro')))
})
await t('A2: nome do grupo do menu em uma linha só, alinhado à esquerda (inclui "Vendas e dinheiro")', () => {
  const css = ler('../App.css').replace(/\r\n/g, '\n')
  const bloco = css.slice(css.lastIndexOf('.menu-secao-titulo { justify-content'))
  assert.ok(/justify-content: flex-start/.test(bloco) && /text-align: left/.test(bloco) && /white-space: nowrap/.test(bloco))
  assert.ok(montarMenu(todos).some(s => s.titulo === 'Vendas e dinheiro'))
})
function menuPaginasFinanceiro() { return paginasDoMenu(todos).filter(id => id.includes('financeiro')) }

// ---- Servidor (handler) das ações novas
function montar(admin = true) {
  const chamadas: { rpc: string; args: Record<string, unknown> }[] = []
  const h = criarHandlerAcoes({
    validarToken: async tk => tk === 'bom' ? { id: U, email: 'a@b.c', app_metadata: { role: 'internal', whatsapp_admin: admin, creditos_admin: true } } : null,
    autorizarSenha: async () => true,
    executar: async (rpc, args) => { chamadas.push({ rpc, args }); return { status: 'ok' } },
  }, origens)
  const pedir = (corpo: unknown, headers: Record<string, string> = { authorization: 'Bearer bom' }) =>
    h(new Request('https://x.test/f', { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(corpo) }))
  return { pedir, chamadas }
}
await t('servidor: leituras novas só para administrador, chamam a função certa', async () => {
  const m = montar()
  for (const a of ['devendo_contagem', 'a_receber', 'perdoadas', 'cobranca_painel']) await m.pedir({ acao: a })
  await m.pedir({ acao: 'dre_serie', mes: '2026-12-01' }); await m.pedir({ acao: 'cobranca_historico', dias: 7, resultado: 'lida' }); await m.pedir({ acao: 'cobranca_historico' })
  assert.deepEqual(m.chamadas.map(c => c.rpc), ['financeiro_devendo_contagem', 'financeiro_a_receber', 'financeiro_perdoadas', 'financeiro_cobranca_painel', 'financeiro_dre_serie', 'financeiro_cobranca_historico', 'financeiro_cobranca_historico'])
  const na = montar(false); assert.equal((await na.pedir({ acao: 'a_receber' })).status, 403); assert.equal((await na.pedir({ acao: 'cobranca_geral', ligado: true })).status, 403); assert.equal(na.chamadas.length, 0)
  assert.equal((await montar().pedir({ acao: 'a_receber' }, {})).status, 401)
})
await t('servidor: chave geral, regras e feriado validam os dados e registram o usuário', async () => {
  const m = montar()
  await m.pedir({ acao: 'cobranca_geral', ligado: true }); await m.pedir({ acao: 'cobranca_regra', evento: 'COBRANCA_DIVIDA_DIARIA', ligada: true }); await m.pedir({ acao: 'feriado_definir', ligado: false })
  assert.deepEqual(m.chamadas.map(c => c.rpc), ['financeiro_cobranca_geral_definir', 'financeiro_cobranca_regra_definir', 'financeiro_feriado_definir']); assert.ok(m.chamadas.every(c => c.args.p_usuario === U))
  const r = montar()
  for (const c of [{ acao: 'cobranca_geral', ligado: 'sim' }, { acao: 'cobranca_regra', evento: 'PACOTE_ATIVADO', ligada: true }, { acao: 'cobranca_regra', evento: 'COBRANCA_DIVIDA_DIARIA', ligada: 1 }, { acao: 'feriado_definir' },
    { acao: 'dre_serie', mes: 'ontem' }, { acao: 'cobranca_historico', dias: 0 }, { acao: 'cobranca_historico', resultado: 'qualquer' }]) assert.equal((await r.pedir(c)).status, 400)
  assert.equal(r.chamadas.length, 0)
})
await t('migração do redesenho: chave geral nasce desligada, bloqueia geração e envio; interruptor usa a ativação conferida', () => {
  const s = ler('../../../supabase/candidatas/financeiro_redesenho_parte1_cobranca_painel_20261216.sql')
  assert.ok(/cobranca_geral_ligada', 'false'/.test(s) && s.includes('COBRANCA_GERAL_DESLIGADA') && s.includes("'status', 'desligada'"))
  assert.ok(s.includes('whatsapp_ativar_modelo_verificado') && s.includes('PRE_REQUISITO') && s.includes('revoke all') && s.includes('to service_role'))
  assert.ok(!/grant execute[^;]*to (anon|authenticated)/i.test(s))
})
console.log(`OK: ${n} testes do redesenho (menu, abertura, Financeiro em 5 telas)`)
