import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { classificarMudancaData, motivoBloqueioData, semanasDeDistancia } from '../remarcacao/puloDiaEscolhido.ts'
import { analisarSelecao, avisoCalendario, avisoSaldo, faltaParaConfirmar, moeda, resumoRemarcacao, textoAviso, type ServicoDoAtendimento } from './remarcarUmaTela.ts'

let n = 0
async function teste(nome: string, fn: () => unknown | Promise<unknown>) { await fn(); console.log(`PASS ${++n} ${nome}`) }
const ler = (rel: string) => readFileSync(new URL(rel, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const modal = ler('./RemarcarAtendimentoModal.tsx')
const css = ler('../App.css')
const calendario = ler('./CalendarioRemarcar.tsx')
const sp = (v: string) => v.replace(/ /g, ' ')

const banho: ServicoDoAtendimento = { id: 'l1', servicoId: 's-banho', nome: 'Banho', origem: 'solicitado', contratado: true }
const hidrat: ServicoDoAtendimento = { id: 'l2', servicoId: 's-hidr', nome: 'Hidratação', origem: 'solicitado', contratado: false, adicionalPacote: true }
const pacote = [banho, hidrat]
const avulsos: ServicoDoAtendimento[] = [
  { id: 'a1', servicoId: 's-banho', nome: 'Banho', origem: 'solicitado', contratado: false },
  { id: 'a2', servicoId: 's-tosa', nome: 'Tosa', origem: 'solicitado', contratado: false },
]

await teste('janela única, sem passos nem tela de revisão', () => {
  assert.doesNotMatch(modal, /passoServicos|setRevisao|revisao\b|Continuar|Revisar remarcação/)
  assert.match(modal, /className="novo-agendamento-modal remarcar-janela"/)
  assert.match(modal, /maxWidth="min\(96vw, 860px\)"/)
})
await teste('cabeçalho: "Remarcar · pet" e linha pequena com tutor · pacote · ciclo', () => {
  assert.match(modal, /<strong>\{modoAd \? 'Adicionais' : 'Remarcar'\} · \{atendimento\.petNome\}<\/strong>/)
  assert.match(modal, /atendimento\.tutorNome, atendimento\.vinculoContrato \? atendimento\.vinculoContrato\.pacoteNome : '', atendimento\.vinculoContrato \? `ciclo \$\{atendimento\.vinculoContrato\.cicloNumero\}`/)
})
await teste('faixa Serviços: chips travados com cadeado no pacote, adicionais com "+" e borda pontilhada', () => {
  assert.match(modal, /className="rm-chip travado"[^>]*>\s*<span aria-hidden="true">🔒<\/span>/)
  assert.match(modal, /'rm-chip adicional'/)
  assert.match(css, /\.rm-chip\.adicional \{[^}]*border-style: dashed/)
  assert.match(modal, /\{marcado \? '✓' : '\+'\}/)
})
await teste('adicional: marca e desmarca, um por vez (pacote)', () => {
  const marcar = analisarSelecao({ ehPacote: true, taxiOriginal: false, servicos: [banho], ids: ['s-banho', 's-tosa'], mantemTaxi: true })
  assert.equal(marcar.adicional, 's-tosa'); assert.equal(marcar.erro, null)
  const desmarcar = analisarSelecao({ ehPacote: true, taxiOriginal: false, servicos: pacote, ids: ['s-banho'], mantemTaxi: true })
  assert.equal(desmarcar.retirada, 'l2'); assert.equal(desmarcar.erro, null)
  const dois = analisarSelecao({ ehPacote: true, taxiOriginal: false, servicos: pacote, ids: ['s-banho', 's-tosa'], mantemTaxi: true })
  assert.match(dois.erro ?? '', /um adicional por vez/)
  const comTaxi = analisarSelecao({ ehPacote: true, taxiOriginal: true, servicos: [banho], ids: ['s-banho', 's-tosa'], mantemTaxi: false })
  assert.match(comTaxi.erro ?? '', /Tire o TaxiDog e mude adicionais em remarcações separadas/)
})
await teste('serviço do pacote não pode ser trocado: não há botão para o contratado', () => {
  assert.match(modal, /ehPacote\n?\s*\? listaServicos\.map\(servico => <span key=\{servico\.id\} className="rm-chip travado"/)
})
await teste('TaxiDog: interruptor só aparece se o atendimento tem TaxiDog; clicar não fecha a janela', () => {
  assert.match(modal, /\{taxiOriginal && !modoAd && <label className="rm-taxi">/)
  assert.match(modal, /role="switch" aria-checked=\{mantemTaxi\}/)
  assert.match(modal, /onClick=\{\(evento\) => \{ evento\.stopPropagation\(\); alterarSelecao\(servicoIdsSel, !mantemTaxi\) \}\}/)
  assert.match(readFileSync(new URL('../components/ui/Modal.tsx', import.meta.url), 'utf8'), /onClick=\{\(evento\) => evento\.stopPropagation\(\)\}/)
})
await teste('TaxiDog desligado esconde os ciclos e mostra horários; ligado mostra os ciclos no lugar da grade', () => {
  assert.equal(analisarSelecao({ ehPacote: false, taxiOriginal: true, servicos: avulsos, ids: ['s-banho', 's-tosa'], mantemTaxi: false }).taxiFinal, false)
  assert.equal(analisarSelecao({ ehPacote: false, taxiOriginal: true, servicos: avulsos, ids: ['s-banho', 's-tosa'], mantemTaxi: true }).taxiFinal, true)
  assert.match(modal, /taxiFinal\n?\s*\? <div className="rm-ciclos"[\s\S]*?: !dataEscolhida \? <p className="rm-vazio">Escolha a nova data no calendário\.<\/p>[\s\S]*?<div className="rm-horarios">/)
})
await teste('calendário: semana permitida destacada, outras datas apagadas e não clicáveis; legenda de uma linha', () => {
  assert.match(calendario, /disabled=\{!liberado && !porque\}/)
  assert.match(calendario, /liberado && destacarPermitidos \? 'semana'/)
  assert.match(modal, /motivo=\{ehPacote \? motivoBloqueio : undefined\}/)
  assert.match(modal, /avisoCalendario\(/)
  assert.doesNotMatch(modal, /Semana permitida/)
  assert.doesNotMatch(modal, /Remarcação permitida dentro da mesma semana/)
  assert.match(css, /\.rm-colunas \{ display: grid; grid-template-columns: 230px minmax\(0, 1fr\)/)
})
await teste('horários: Manhã e Tarde em grade de 5 colunas; sem horário = uma linha curta', () => {
  assert.match(css, /\.rm-horarios section > div \{ display: grid; grid-template-columns: repeat\(5, minmax\(0, 1fr\)\)/)
  assert.match(modal, /<h4>Manhã<\/h4>/); assert.match(modal, /<h4>Tarde<\/h4>/)
  assert.match(modal, /<p className="rm-vazio">Sem horário nesta data<\/p>/)
})
await teste('resumo: só o que muda (só horário; tirando TaxiDog; trocando serviço; adicional)', () => {
  const base = { antes: '26/12 13:30', depois: '23/12 09:00', taxiOriginal: false, taxiFinal: false, ehPacote: false, troca: false, servicosDepois: ['Banho'], valorAtual: 75, valorNovo: 75 as number | null }
  const soHorario = resumoRemarcacao(base)
  assert.equal(soHorario.linha1, '26/12 13:30 → 23/12 09:00')
  assert.equal(sp(soHorario.linha2), 'Remarcação · Sem TaxiDog · valor R$ 75,00 (não muda)')
  assert.match(resumoRemarcacao({ ...base, taxiOriginal: true, taxiFinal: true, cicloNome: 'Manhã' }).linha2, /^Remarcação · Com TaxiDog · Manhã · valor/)
  assert.match(resumoRemarcacao({ ...base, taxiOriginal: true, taxiFinal: false }).linha2, /^Remarcação · Sem TaxiDog \(será tirado\)/)
  const troca = resumoRemarcacao({ ...base, troca: true, servicosDepois: ['Banho', 'Tosa'], valorNovo: 120 })
  assert.match(sp(troca.linha2), /Serviços: Banho \+ Tosa · valor R\$ 120,00 \(era R\$ 75,00\)/)
  assert.match(resumoRemarcacao({ ...base, troca: true, valorNovo: null }).linha2, /valor calculando/)
  const adic = resumoRemarcacao({ ...base, ehPacote: true, adicionalNome: 'Tosa na tesoura', valorAdicional: 60 })
  assert.match(sp(adic.linha2), /\+ Tosa na tesoura · R\$ 60,00/)
  assert.match(resumoRemarcacao({ ...base, ehPacote: true, retiradaNome: 'Hidratação' }).linha2, /− Hidratação/)
})
await teste('aviso amarelo só com recebido maior que o novo valor', () => {
  assert.equal(avisoSaldo({ ehPacote: false, troca: true, novoTotal: 100, recebido: 100 }), null)
  assert.equal(avisoSaldo({ ehPacote: false, troca: true, novoTotal: 100, recebido: 80 }), null)
  assert.equal(avisoSaldo({ ehPacote: false, troca: false, novoTotal: null, recebido: 200 }), null)
  assert.equal(avisoSaldo({ ehPacote: true, troca: false, novoTotal: null, recebido: 200 }), null)
  const a = avisoSaldo({ ehPacote: false, troca: true, novoTotal: 75, recebido: 110 })!
  assert.equal(sp(textoAviso(a)), 'O cliente já pagou R$ 110,00 e o novo valor é R$ 75,00. Sobram R$ 35,00 para você resolver. Nada é devolvido sozinho.')
  assert.match(modal, /\{aviso && <p className="rm-aviso" role="alert">\{textoAviso\(aviso\)\}<\/p>\}/)
  assert.match(css, /\.rm-aviso \{[^}]*background: #fff6d6/)
})
await teste('Confirmar só habilita com data/horário (e ciclo, se TaxiDog) e diz o que falta', () => {
  const ok = { funcionarioId: 'f1', taxiFinal: false, cicloId: '', dataEscolhida: true, carregando: false, temOpcao: true, temVersoes: true, calculandoValor: false }
  assert.equal(faltaParaConfirmar(ok), '')
  assert.equal(faltaParaConfirmar({ ...ok, funcionarioId: '' }), 'Escolha o funcionário.')
  assert.equal(faltaParaConfirmar({ ...ok, dataEscolhida: false, temOpcao: false, temVersoes: false }), 'Escolha a nova data.')
  assert.equal(faltaParaConfirmar({ ...ok, temOpcao: false }), 'Escolha o horário.')
  assert.equal(faltaParaConfirmar({ ...ok, taxiFinal: true, cicloId: '', temOpcao: false }), 'Escolha o ciclo da coleta.')
  assert.equal(faltaParaConfirmar({ ...ok, taxiFinal: true, cicloId: 'c1' }), '')
  assert.equal(faltaParaConfirmar({ ...ok, carregando: true, temOpcao: false }), 'Consultando horários…')
  assert.equal(faltaParaConfirmar({ ...ok, calculandoValor: true }), 'Calculando o valor…')
  assert.match(modal, /<Button disabled=\{Boolean\(falta\) \|\| carregando\} onClick=\{\(\) => void confirmar\(\)\}>\{confirmando \? \(modoAd \? 'Salvando\.\.\.' : 'Remarcando\.\.\.'\) : modoAd \? 'Salvar adicionais' : 'Confirmar remarcação'\}<\/Button>/)
})
await teste('regressão: só horário usa o caminho antigo (sem campos novos); mudanças usam a ação nova', () => {
  const soHorario = analisarSelecao({ ehPacote: false, taxiOriginal: false, servicos: avulsos, ids: ['s-banho', 's-tosa'], mantemTaxi: true })
  assert.equal(soHorario.troca, false); assert.equal(soHorario.removerTaxi, false); assert.equal(soHorario.adicional, '')
  assert.match(modal, /\.\.\.\(removerTaxi \? \{ removerTaxidog: true as const \} : \{\}\)/)
  assert.match(modal, /\.\.\.\(trocaServicos \? \{ servicoIds: servicoIdsSel/)
  assert.match(modal, /remarcarAtendimento\(intencao\)/)
})
await teste('regressão: tirar TaxiDog, trocar serviço e adicional com crédito de pacote', () => {
  assert.equal(analisarSelecao({ ehPacote: false, taxiOriginal: true, servicos: avulsos, ids: ['s-banho', 's-tosa'], mantemTaxi: false }).removerTaxi, true)
  const trocou = analisarSelecao({ ehPacote: false, taxiOriginal: false, servicos: avulsos, ids: ['s-banho'], mantemTaxi: true })
  assert.equal(trocou.troca, true)
  assert.match(analisarSelecao({ ehPacote: false, taxiOriginal: false, servicos: avulsos, ids: [], mantemTaxi: true }).erro ?? '', /pelo menos um serviço/)
  assert.match(modal, /adicionalComPrecoFixo = agenda\.servicos\.some\(item => item\.id === adicionalId && item\.exigeCreditoDeServicoId\)/)
  assert.match(modal, /\{ adicional: \{ servicoId: adicionalId, original: originalAdicional, valor \} \}/)
})
await teste('janela baixa/celular: só o meio rola, rodapé fixo, colunas empilham', () => {
  assert.match(css, /\.rm-meio \{[^}]*overflow-x: hidden; overflow-y: auto;/)
  assert.match(css, /\.rm-rodape \{ display: flex; flex: 0 0 auto;/)
  assert.match(css, /@media \(max-width: 640px\) \{\n  \.rm-colunas \{ grid-template-columns: minmax\(0, 1fr\); \}/)
  assert.match(css, /\.novo-agendamento-modal\.remarcar-janela \{ width: min\(96vw, 860px\) !important;/)
})
await teste('textos em português com acento', () => {
  for (const t of ['Confirmar remarcação', 'Não foi possível remarcar o atendimento', 'Funcionário', 'Manhã', 'Escolha a nova data no calendário']) assert.ok(modal.includes(t), t)
  for (const ruim of ['remarcacao</', 'Nao foi', '>Funcionario<', 'Manha<']) assert.ok(!modal.includes(ruim), ruim)
  assert.equal(sp(moeda(60)), 'R$ 60,00')
})
await teste('item 4: mesma semana = remarcação; outra semana = pulo; semana anterior bloqueada', () => {
  // Clivia: banho sábado 19/12/2026, destino terça 29/12 (semana de 28/12) = pulo de 1 semana depois da semana do banho (21/12)? 19/12 é da semana 14–20/12; 29/12 está 2 semanas depois.
  assert.equal(classificarMudancaData('2026-12-19', '2026-12-20'), 'remarcacao')
  assert.equal(classificarMudancaData('2026-12-19', '2026-12-14'), 'remarcacao')
  assert.equal(classificarMudancaData('2026-12-19', '2026-12-21'), 'pulo')
  assert.equal(semanasDeDistancia('2026-12-19', '2026-12-21'), 1)
  assert.equal(semanasDeDistancia('2026-12-19', '2026-12-29'), 2)
  assert.equal(classificarMudancaData('2026-12-19', '2026-12-13'), 'anterior')
})
await teste('item 4: limite de 2 pulos por ciclo com motivo claro, para todos', () => {
  const base = { original: '2026-12-19', houveMudancaDeServico: false }
  assert.equal(motivoBloqueioData({ ...base, destino: '2026-12-21', pulosJaUsados: 0 }), null)
  assert.equal(motivoBloqueioData({ ...base, destino: '2026-12-29', pulosJaUsados: 0 }), null)
  assert.equal(motivoBloqueioData({ ...base, destino: '2026-12-29', pulosJaUsados: 1 }), 'Bloqueado: passa do limite de pulos do ciclo (1 de 2 usados; esta data usaria 2).')
  assert.match(motivoBloqueioData({ ...base, destino: '2026-12-21', pulosJaUsados: 2 }) ?? '', /2 de 2 usados/)
  assert.match(motivoBloqueioData({ ...base, destino: '2027-01-05', pulosJaUsados: 0 }) ?? '', /Bloqueado: passa do limite/)
  assert.equal(motivoBloqueioData({ ...base, destino: '2026-12-17', pulosJaUsados: 2 }), null) // mesma semana nunca gasta pulo
  assert.match(motivoBloqueioData({ ...base, destino: '2026-12-21', pulosJaUsados: 0, houveMudancaDeServico: true }) ?? '', /só mudam data e horário/)
  assert.match(motivoBloqueioData({ ...base, destino: '2026-12-10', pulosJaUsados: 0 }) ?? '', /semana anterior/)
})
await teste('item 4: resumo do rodapé diz Remarcação ou Pulo de banho · usa N de 2 e a linha não fica cortada', () => {
  const b = { antes: '26/12 Ciclo da tarde', depois: '23/12 escolha o horário', taxiOriginal: true, taxiFinal: true, ehPacote: true, troca: false, servicosDepois: [], valorAtual: 75, valorNovo: 75 }
  assert.match(resumoRemarcacao(b).linha2, /^Remarcação · /)
  assert.match(resumoRemarcacao({ ...b, pulo: { usa: 2, limite: 2 } }).linha2, /^Pulo de banho · usa 2 de 2 · /)
  assert.equal(resumoRemarcacao(b).linha1, '26/12 Ciclo da tarde → 23/12 escolha o horário')
  assert.match(css, /\.rm-resumo strong \{[^}]*overflow-wrap: anywhere/)
  assert.ok(!modal.includes("'…'"))
})
await teste('item 4: aviso fixo do calendário muda conforme o dia e mostra os pulos usados', () => {
  assert.match(avisoCalendario({ classe: 'remarcacao', semanas: 0, pulosUsados: 1, limite: 2 }), /Mesma semana.*remarcação.*1 de 2 usados/)
  assert.match(avisoCalendario({ classe: 'pulo', semanas: 2, pulosUsados: 0, limite: 2 }), /vira pulo de banho e usa 2 de 2/)
})
await teste('item 4: calendário mostra o motivo no clique e na linha fixa; Valor do adicional continua', () => {
  assert.match(calendario, /bloqueadoClicado\?\.\(porque\)/)
  assert.match(modal, /className=\{'rm-legenda' \+ \(motivoDia \? ' bloqueio' : ''\)\}/)
  assert.match(modal, /Valor do adicional/)
  assert.match(modal, /motivoPulo: motivoPulo\.trim\(\)/)
  assert.match(modal, /ehPulo && motivoPulo\.trim\(\)\.length < 3/)
})
await teste('item 4: botão Pular banho abre a mesma janela e não existe mais regra de semana só para Remarcar', () => {
  const agenda = ler('../pages/Agenda.tsx')
  assert.match(agenda, /remarcar\(atendimento\) \}\}>Pular banho<\/AcaoModal>/)
  assert.doesNotMatch(modal, /mesmaSemanaContrato|use Pular banho/)
})
await teste('item 4: servidor classifica a data e usa as funções do pulo (061) com limite 2, sem senha', () => {
  const edge = readFileSync(new URL('../../../supabase/functions/remarcar-atendimento/servico.ts', import.meta.url), 'utf8')
  const pulo = readFileSync(new URL('../../../supabase/functions/alterar-status-atendimento/pulo-dia-escolhido.ts', import.meta.url), 'utf8')
  const sql = readFileSync(new URL('../../../supabase/candidatas/pular_livre_061_20261219.sql', import.meta.url), 'utf8')
  assert.match(edge, /classificarMudancaData\(dataAtual, intencao\.data\)/)
  assert.match(edge, /pularDiaEscolhido\(/)
  assert.match(edge, /if \(!ocorrencia\.data\?\.length\) return null/) // avulso segue a remarcação normal
  assert.match(pulo, /confirmar_pulo_dia_escolhido_061/)
  assert.match(sql, /IF n \+ semanas > 2 THEN/)
  assert.match(sql, /'PULO_LIMITE'/)
  assert.match(sql, /semanas := \(date_trunc\('week',p_data_escolhida/)
  assert.match(sql, /pg_advisory_xact_lock/)
  assert.ok(existsSync(new URL('../../../supabase/candidatas/pular_livre_061_20261219_rollback.sql', import.meta.url)))
})
await teste('item 2: Agenda tem botão Adicionais (só agendado/confirmado) que abre a mesma janela sem mudar dia, horário nem funcionário', () => {
  const agenda = ler('../pages/Agenda.tsx')
  assert.match(agenda, /\{podeRemarcar && <AcaoModal icone="observacoes" disabled=\{atualizando\} onClick=\{\(\) => adicionais\(atendimento\)\}>Adicionais<\/AcaoModal>\}/)
  assert.match(agenda, /<RemarcarAtendimentoModal modo="adicionais"/)
  assert.match(modal, /modo = 'remarcar'/)
  assert.match(modal, /useState\(modoAd\)/) // data já escolhida = a do atendimento
  assert.match(modal, /viaAdicionais: true as const/)
  assert.match(modal, /Marque ou retire um adicional\./)
  assert.match(modal, /rm-taxi.*|taxiOriginal && !modoAd/s)
  assert.match(modal, /item\.horarioApresentado === minutosAtuais/)
  assert.match(modal, /a duração aumenta e o horário atual não comporta\. Nada foi alterado\./)
})
await teste('item 2: pacote só aceita adicional do pacote, um por vez; avulso segue o cálculo do servidor; desconto/valor negociado recusado', () => {
  const sql = readFileSync(new URL('../../../supabase/candidatas/remarcar_com_mudancas_20261218.sql', import.meta.url), 'utf8')
  assert.match(modal, /listaAdicionais = ehPacote \? servicosDaEspecie\(agenda\.servicos\.filter\(item => item\.ativo && item\.exigeCreditoDeServicoId/)
  assert.match(sql, /so e possivel mudar adicionais, um por vez/)
  assert.match(sql, /tem valor negociado ou desconto/)
  assert.match(sql, /pagamentos ja recebidos NUNCA sao apagados/i)
  assert.match(sql, /saldo_a_devolver/)
})
await teste('item 2: servidor rotula o saldo como adicional e o parser aceita viaAdicionais', () => {
  const edge = readFileSync(new URL('../../../supabase/functions/remarcar-atendimento/servico.ts', import.meta.url), 'utf8')
  assert.match(edge, /update\(\{ origem: 'adicional' \}\)\.eq\('chave_idempotencia'/)
  const contrato = readFileSync(new URL('../remarcacao/contrato.ts', import.meta.url), 'utf8')
  assert.match(contrato, /viaAdicionais\?: true/)
  assert.ok(existsSync(new URL('../../../supabase/testes/adicionais_mesmo_horario_ensaio_rollback.sql', import.meta.url)))
})
console.log(`${n} testes da tela única do Remarcar aprovados.`)
