// Regras da tela única do Remarcar (só lógica de tela; nenhuma regra de negócio nova).
export type ServicoDoAtendimento = { id: string; servicoId: string; nome: string; origem: 'solicitado' | 'dependencia'; contratado: boolean; adicionalPacote?: boolean }

export type AnaliseSelecao = {
  /** adicional de pacote que será incluído ('' se nenhum) */
  adicional: string
  /** linha (atendimento_servicos.id) do adicional que será retirado ('' se nenhum) */
  retirada: string
  /** serviços avulsos trocados (só fora de pacote) */
  troca: boolean
  taxiFinal: boolean
  removerTaxi: boolean
  erro: string | null
}

export function analisarSelecao(p: { ehPacote: boolean; taxiOriginal: boolean; servicos: ServicoDoAtendimento[]; ids: string[]; mantemTaxi: boolean }): AnaliseSelecao {
  const taxiFinal = p.taxiOriginal && p.mantemTaxi
  const removerTaxi = p.taxiOriginal && !p.mantemTaxi
  if (p.ehPacote) {
    const novos = p.ids.filter(id => !p.servicos.some(item => item.servicoId === id))
    const retirados = p.servicos.filter(item => item.adicionalPacote && !item.contratado && item.origem === 'solicitado' && !p.ids.includes(item.servicoId))
    let erro: string | null = null
    if (novos.length + retirados.length > 1) erro = 'Mude um adicional por vez: inclua ou retire só um adicional nesta remarcação.'
    else if (novos.length + retirados.length > 0 && removerTaxi) erro = 'Tire o TaxiDog e mude adicionais em remarcações separadas.'
    return { adicional: novos[0] ?? '', retirada: retirados[0]?.id ?? '', troca: false, taxiFinal, removerTaxi, erro }
  }
  const originais = p.servicos.filter(item => item.origem === 'solicitado').map(item => item.servicoId)
  const troca = p.ids.length !== originais.length || p.ids.some(id => !originais.includes(id))
  return { adicional: '', retirada: '', troca, taxiFinal, removerTaxi, erro: p.ids.length ? null : 'Escolha pelo menos um serviço.' }
}

/** Texto curto do que ainda falta para liberar o botão Confirmar ('' = pode confirmar). */
export function faltaParaConfirmar(p: { funcionarioId: string; taxiFinal: boolean; cicloId: string; dataEscolhida: boolean; carregando: boolean; temOpcao: boolean; temVersoes: boolean; calculandoValor: boolean }): string {
  if (!p.funcionarioId) return 'Escolha o funcionário.'
  if (p.taxiFinal && !p.cicloId) return 'Escolha o ciclo da coleta.'
  if (!p.taxiFinal && !p.dataEscolhida) return 'Escolha a nova data.'
  if (p.carregando && !p.temOpcao) return 'Consultando horários…'
  if (!p.temOpcao || !p.temVersoes) return p.taxiFinal ? 'Escolha o ciclo da coleta.' : 'Escolha o horário.'
  if (p.calculandoValor) return 'Calculando o valor…'
  return ''
}

/** Aviso amarelo: só quando o que já foi recebido é maior que o novo valor. */
export function avisoSaldo(p: { ehPacote: boolean; troca: boolean; novoTotal: number | null; recebido: number }): { recebido: number; novo: number; sobra: number } | null {
  if (p.ehPacote || !p.troca || p.novoTotal === null || !(p.recebido > p.novoTotal)) return null
  return { recebido: p.recebido, novo: p.novoTotal, sobra: Math.round((p.recebido - p.novoTotal) * 100) / 100 }
}

export function moeda(valor: number) { return valor.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' }) }
export function diaMes(data: string) { const [, m, d] = data.split('-'); return `${d}/${m}` }

export function textoAviso(a: { recebido: number; novo: number; sobra: number }) {
  return `O cliente já pagou ${moeda(a.recebido)} e o novo valor é ${moeda(a.novo)}. Sobram ${moeda(a.sobra)} para você resolver. Nada é devolvido sozinho.`
}

/** Resumo do rodapé em duas linhas: de → para, e só o que muda (transporte, serviços, valor). */
export function resumoRemarcacao(p: {
  antes: string; depois: string
  taxiOriginal: boolean; taxiFinal: boolean; cicloNome?: string
  ehPacote: boolean; troca: boolean
  servicosDepois: string[]; adicionalNome?: string; retiradaNome?: string; valorAdicional?: number | null
  valorAtual: number; valorNovo: number | null
  pulo?: { usa: number; limite: number } | null
}): { linha1: string; linha2: string } {
  const partes: string[] = []
  partes.push(p.pulo ? `Pulo de banho · usa ${p.pulo.usa} de ${p.pulo.limite}` : 'Remarcação')
  partes.push(p.taxiFinal ? `Com TaxiDog${p.cicloNome ? ' · ' + p.cicloNome : ''}` : p.taxiOriginal ? 'Sem TaxiDog (será tirado)' : 'Sem TaxiDog')
  if (p.adicionalNome) partes.push(`+ ${p.adicionalNome}${p.valorAdicional != null ? ' · ' + moeda(p.valorAdicional) : ''}`)
  if (p.retiradaNome) partes.push(`− ${p.retiradaNome}`)
  if (p.troca) partes.push(`Serviços: ${p.servicosDepois.join(' + ')}`)
  if (p.troca) partes.push(p.valorNovo === null ? 'valor calculando…' : p.valorNovo === p.valorAtual ? `valor ${moeda(p.valorAtual)} (não muda)` : `valor ${moeda(p.valorNovo)} (era ${moeda(p.valorAtual)})`)
  else if (!p.adicionalNome) partes.push(`valor ${moeda(p.valorAtual)} (não muda)`)
  return { linha1: `${p.antes} → ${p.depois}`, linha2: partes.join(' · ') }
}

/** Texto fixo abaixo do calendário (pacote): explica a regra da semana, o que o dia escolhido vai ser e quantos pulos sobram. */
export function avisoCalendario(p: { classe: 'remarcacao' | 'pulo' | 'anterior'; semanas: number; pulosUsados: number | null; limite: number }): string {
  const sobra = p.pulosUsados === null ? '' : ` Pulos do ciclo: ${p.pulosUsados} de ${p.limite} usados.`
  if (p.classe === 'pulo') return `Esta data é de outra semana: vira pulo de banho e usa ${p.semanas} de ${p.limite}.${sobra}`
  return `Mesma semana (seg a dom): remarcação. Outra semana vira pulo de banho (limite de ${p.limite} por ciclo).${sobra}`
}
