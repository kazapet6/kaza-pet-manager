import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { analisarSelecao, avisoSaldo, faltaParaConfirmar, moeda, resumoRemarcacao, textoAviso, type ServicoDoAtendimento } from './remarcarUmaTela.ts'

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
  assert.match(modal, /<strong>Remarcar · \{atendimento\.petNome\}<\/strong>/)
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
  assert.match(modal, /\{taxiOriginal && <label className="rm-taxi">/)
  assert.match(modal, /role="switch" aria-checked=\{mantemTaxi\}/)
  assert.match(modal, /onClick=\{\(evento\) => \{ evento\.stopPropagation\(\); alterarSelecao\(servicoIdsSel, !mantemTaxi\) \}\}/)
  assert.match(readFileSync(new URL('../components/ui/Modal.tsx', import.meta.url), 'utf8'), /onClick=\{\(evento\) => evento\.stopPropagation\(\)\}/)
})
await teste('TaxiDog desligado esconde os ciclos e mostra horários; ligado mostra os ciclos no lugar da grade', () => {
  assert.equal(analisarSelecao({ ehPacote: false, taxiOriginal: true, servicos: avulsos, ids: ['s-banho', 's-tosa'], mantemTaxi: false }).taxiFinal, false)
  assert.equal(analisarSelecao({ ehPacote: false, taxiOriginal: true, servicos: avulsos, ids: ['s-banho', 's-tosa'], mantemTaxi: true }).taxiFinal, true)
  assert.match(modal, /\{taxiFinal\n?\s*\? <div className="rm-ciclos"[\s\S]*?: !dataEscolhida \? <p className="rm-vazio">Escolha a nova data no calendário\.<\/p>[\s\S]*?<div className="rm-horarios">/)
})
await teste('calendário: semana permitida destacada, outras datas apagadas e não clicáveis; legenda de uma linha', () => {
  assert.match(calendario, /disabled=\{!liberado\}/)
  assert.match(calendario, /liberado && destacarPermitidos \? 'semana'/)
  assert.match(modal, /permitido=\{ehPacote \? \(valor\) => mesmaSemanaContrato\(atendimento\.dataOperacional, valor\) : undefined\}/)
  assert.match(modal, /Semana permitida \(seg a dom\)\. Outra semana: use Pular banho\./)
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
  assert.equal(sp(soHorario.linha2), 'Sem TaxiDog · valor R$ 75,00 (não muda)')
  assert.match(resumoRemarcacao({ ...base, taxiOriginal: true, taxiFinal: true, cicloNome: 'Manhã' }).linha2, /^Com TaxiDog · Manhã · valor/)
  assert.match(resumoRemarcacao({ ...base, taxiOriginal: true, taxiFinal: false }).linha2, /^Sem TaxiDog \(será tirado\)/)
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
  assert.match(modal, /<Button disabled=\{Boolean\(falta\) \|\| carregando\} onClick=\{\(\) => void confirmar\(\)\}>\{confirmando \? 'Remarcando\.\.\.' : 'Confirmar remarcação'\}<\/Button>/)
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
console.log(`${n} testes da tela única do Remarcar aprovados.`)
