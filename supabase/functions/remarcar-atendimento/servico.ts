import type { SupabaseClient } from 'npm:@supabase/supabase-js@2.112.2'
import { calcularDisponibilidade, calcularDisponibilidadeNoHorario } from '../../../frontend/src/motorDisponibilidade/motor.ts'
import { carregarDadosDisponibilidadeComCliente } from '../../../frontend/src/motorDisponibilidade/supabase.ts'
import { calcularHashRemarcacao, type RemarcacaoIntent, type RemarcacaoResposta } from '../../../frontend/src/remarcacao/contrato.ts'
import { montarPlanoRemarcacaoRpc } from '../../../frontend/src/remarcacao/plano.ts'
import { carregarDadosPrecificacaoComCliente } from '../_shared/motor/precificacaoSupabase.ts'
import { calcularPrecificacao } from '../_shared/motor/precificacao.ts'
import { ErroCadastroPetIncompleto } from '../_shared/motor/cadastroPet.ts'
import { classificarMudancaData } from '../../../frontend/src/remarcacao/puloDiaEscolhido.ts'
import { pularDiaEscolhido } from '../alterar-status-atendimento/pulo-dia-escolhido.ts'

type Linha = Record<string, unknown>
/**
 * Item 4: uma ação só. Pacote + data de OUTRA semana (depois da semana do banho) = pulo de banho,
 * executado pelas mesmas funções do pulo (confirmar_pulo_dia_escolhido_061). Mesma semana = remarcação normal.
 * Devolve null quando não é pulo (segue a remarcação normal).
 */
async function tentarPulo(intencao: RemarcacaoIntent, admin: SupabaseClient, operadorId?: string): Promise<RemarcacaoResposta | null> {
  const ocorrencia = await admin.from('contrato_ciclo_ocorrencias').select('id').eq('atendimento_id', intencao.atendimentoId).limit(1)
  if (ocorrencia.error) throw ocorrencia.error
  if (!ocorrencia.data?.length) return null // atendimento avulso: qualquer data vale como remarcação
  const atual = await admin.from('atendimentos').select('grupos_agendamento(data_operacional)').eq('id', intencao.atendimentoId).maybeSingle()
  if (atual.error) throw atual.error
  const g = (atual.data as { grupos_agendamento?: { data_operacional?: string } | { data_operacional?: string }[] } | null)?.grupos_agendamento
  const dataAtual = (Array.isArray(g) ? g[0] : g)?.data_operacional
  if (!dataAtual) return null
  const classe = classificarMudancaData(dataAtual, intencao.data)
  if (classe === 'remarcacao') return null
  if (classe === 'anterior') return invalida('Bloqueado: esta data é de uma semana anterior ao banho. Escolha esta semana ou as seguintes.')
  if (!operadorId) return invalida('Operador não identificado.')
  if (!intencao.motivoPulo) return invalida('Informe o motivo do pulo de banho.')
  if (intencao.removerAdicionalId || intencao.adicional || intencao.servicoIds || intencao.removerTaxidog) {
    return invalida('Para outra semana (pulo de banho) só mudam data e horário. Faça a troca de serviço em outra remarcação.')
  }
  let horario = intencao.horarioEscolhido
  if (horario === null && intencao.modalidade === 'taxidog' && intencao.cicloTaxidogId) {
    const ciclo = await admin.from('taxidog_ciclos').select('coleta_inicio').eq('id', intencao.cicloTaxidogId).maybeSingle()
    if (ciclo.error) throw ciclo.error
    const [h, m] = String(ciclo.data?.coleta_inicio ?? '').split(':').map(Number)
    if (Number.isFinite(h) && Number.isFinite(m)) horario = h * 60 + m
  }
  if (horario === null || !Number.isFinite(horario)) return invalida('Escolha o horário do banho.')
  const hhmm = String(Math.floor(horario / 60)).padStart(2, '0') + ':' + String(horario % 60).padStart(2, '0')
  const resposta = await pularDiaEscolhido({ atendimentoId: intencao.atendimentoId, statusEsperado: intencao.statusEsperado, acao: 'pular_banho', motivo: intencao.motivoPulo,
    inicioOperacionalEsperado: intencao.inicioOperacionalEsperado, dataEscolhida: intencao.data, horarioEscolhido: hhmm }, operadorId, false, admin)
  if (resposta.status === 'atualizado') {
    return { status: 'remarcado', codigo: 'REMARCADO', tipo: 'pulo', atendimentoId: intencao.atendimentoId, grupoAgendamentoId: intencao.grupoAgendamentoIdEsperado,
      funcionarioResponsavelId: intencao.funcionarioResponsavelId, dataOperacional: intencao.data, horarioConfirmado: horario, conclusaoPrevista: horario, versaoOcupacao: 0, reutilizadoPorIdempotencia: resposta.reutilizado }
  }
  if (resposta.status === 'conflito') return { status: 'conflito', codigo: 'ATENDIMENTO_ALTERADO', mensagem: resposta.mensagem }
  return { status: 'invalido', codigo: 'INTENCAO_INVALIDA', mensagem: resposta.mensagem }
}
export async function remarcarComBackendConfiavel(intencao: RemarcacaoIntent, admin: SupabaseClient, operadorId?: string): Promise<RemarcacaoResposta> {
  const pulo = await tentarPulo(intencao, admin, operadorId)
  if (pulo) return pulo
  const hash = await calcularHashRemarcacao(intencao)
  const idempotencia = await admin.from('atendimento_remarcacoes').select('hash_requisicao, resposta').eq('chave_idempotencia', intencao.chaveIdempotencia).maybeSingle()
  if (idempotencia.error) throw idempotencia.error
  if (idempotencia.data) {
    if (idempotencia.data.hash_requisicao !== hash) return { status: 'conflito', codigo: 'IDEMPOTENCIA_CONFLITANTE', mensagem: 'A chave ja foi usada em outra remarcacao.' }
    return traduzir({ ...(idempotencia.data.resposta as Linha), reutilizadoPorIdempotencia: true }, null, intencao.modalidade)
  }
  const [configuracao, ocupacao, atendimentoResposta, funcionarioResposta] = await Promise.all([
    admin.from('agenda_versao_configuracao').select('versao').eq('id', true).single(),
    admin.from('agenda_versao_ocupacao').select('versao').eq('id', true).single(),
    admin.from('atendimentos').select('id, grupo_agendamento_id, pet_id, status, inicio_operacional_planejado, funcionario_responsavel_id, grupo:grupos_agendamento!inner(id, modalidade)').eq('id', intencao.atendimentoId).single(),
    admin.from('funcionarios').select('id, ativo').eq('id', intencao.funcionarioResponsavelId).eq('ativo', true).maybeSingle(),
  ])
  if (configuracao.error) throw configuracao.error
  if (ocupacao.error) throw ocupacao.error
  if (atendimentoResposta.error) return invalida('Atendimento nao encontrado.')
  if (funcionarioResposta.error || !funcionarioResposta.data) return invalida('Escolha um funcionário responsável ativo.')
  const versaoConfiguracao = Number(configuracao.data.versao); const versaoOcupacao = Number(ocupacao.data.versao)
  if (intencao.versaoConfiguracaoConsultada !== versaoConfiguracao) return { status: 'configuracao_alterada', codigo: 'CONFIGURACAO_ALTERADA', mensagem: 'A configuracao da agenda mudou. Consulte novamente.', versaoConfiguracaoAtual: versaoConfiguracao }
  const atendimento = atendimentoResposta.data as unknown as Linha
  if (!['agendado', 'confirmado'].includes(String(atendimento.status))) return { status: 'invalido', codigo: 'STATUS_NAO_PERMITE_REMARCACAO', mensagem: 'O status atual nao permite remarcacao.' }
  const grupo = (Array.isArray(atendimento.grupo) ? atendimento.grupo[0] : atendimento.grupo) as Linha
  if (String(atendimento.grupo_agendamento_id) !== intencao.grupoAgendamentoIdEsperado
    || String(atendimento.status) !== intencao.statusEsperado
    || new Date(String(atendimento.inicio_operacional_planejado)).toISOString() !== new Date(intencao.inicioOperacionalEsperado).toISOString()
    || nuloOuTexto(atendimento.funcionario_responsavel_id) !== intencao.funcionarioResponsavelIdEsperado) {
    return { status: 'conflito', codigo: 'ATENDIMENTO_ALTERADO', mensagem: 'O atendimento foi alterado desde a abertura da remarcacao.' }
  }
  const modalidadeAtual = String(grupo.modalidade) === 'taxidog' ? 'taxidog' : 'sem_transporte'
  const tiraTaxidog = intencao.removerTaxidog === true
  if (tiraTaxidog ? !(modalidadeAtual === 'taxidog' && intencao.modalidade === 'sem_transporte') : modalidadeAtual !== intencao.modalidade) return invalida('A modalidade original deve ser preservada.')
  const servicosResposta = await admin.from('atendimento_servicos').select('id, servico_id, origem, adicional_pacote').eq('atendimento_id', intencao.atendimentoId).eq('ativo', true)
  if (servicosResposta.error) throw servicosResposta.error
  const servicos = (servicosResposta.data ?? []) as unknown as Linha[]
  const removido = intencao.removerAdicionalId ? servicos.find(item => item.id === intencao.removerAdicionalId && item.adicional_pacote === true && item.origem === 'solicitado') : null
  if (intencao.removerAdicionalId && (!removido || !operadorId)) return invalida('Escolha um adicional válido e não pago.')
  const trocaServicos = intencao.servicoIds !== undefined && (intencao.servicoIds.length !== servicos.filter(item => item.origem === 'solicitado').length
    || intencao.servicoIds.some(id => !servicos.some(item => item.origem === 'solicitado' && String(item.servico_id) === id)))
  if (trocaServicos && (removido || intencao.adicional)) return invalida('Faça uma mudança de cada vez.')
  if (tiraTaxidog && (removido || intencao.adicional)) return invalida('Tire o TaxiDog e mude adicionais em remarcações separadas.')
  let restantes = servicos.filter(item => item.id !== removido?.id)
  const solicitados = trocaServicos ? [...intencao.servicoIds!] : restantes.filter((item) => item.origem === 'solicitado').map((item) => String(item.servico_id))
  const adicional = intencao.adicional
  if (adicional && servicos.some(item => item.servico_id === adicional.servicoId)) return invalida('Esse serviço já está no atendimento.')
  if (adicional) solicitados.push(adicional.servicoId)
  const entrada = { petId: String(atendimento.pet_id), servicoIds: solicitados, data: intencao.data,
    preferenciaFuncionario: 'obrigatorio' as const,
    funcionarioPreferidoId: intencao.funcionarioResponsavelId,
    tipoPlanejamento: 'normal' as const, modalidade: intencao.modalidade, cicloTaxidogId: intencao.cicloTaxidogId }
  const dados = await carregarDadosDisponibilidadeComCliente(entrada, admin, undefined, intencao.atendimentoId)
  const resultado = intencao.modalidade === 'taxidog' ? calcularDisponibilidade(entrada, dados) : calcularDisponibilidadeNoHorario(entrada, dados, intencao.horarioEscolhido!)
  if (resultado.erro?.codigo === 'CADASTRO_PET_INCOMPLETO') {
    return { status: 'invalido', codigo: resultado.erro.codigo, mensagem: resultado.motivos[0], campos: resultado.erro.campos }
  }
  const opcao = resultado.opcoes[0]
  if (!opcao) return { status: 'disponibilidade_alterada', codigo: intencao.modalidade === 'taxidog' ? 'CICLO_TAXIDOG_INVALIDO' : 'HORARIO_INDISPONIVEL', mensagem: resultado.motivos[0] ?? 'A nova programacao nao esta mais disponivel.', versaoOcupacaoAtual: versaoOcupacao }
  let servicosNovos: Record<string, unknown>[] = []
  let servicosRemover: string[] = []
  if (trocaServicos) {
    // Mantem as linhas dos servicos que continuam; cria as novas; retira as que sairam. Dependencias novas ainda nao sao suportadas.
    const finais = new Set(opcao.servicos.map(item => item.id))
    restantes = servicos.filter(item => finais.has(String(item.servico_id)))
    servicosRemover = servicos.filter(item => !finais.has(String(item.servico_id))).map(item => String(item.id))
    const existentes = new Set(servicos.map(item => String(item.servico_id)))
    const criar = opcao.servicos.filter(item => !existentes.has(item.id))
    if (criar.some(item => item.origem !== 'solicitado')) return invalida('Este serviço depende de outro serviço. Para trocar, cancele e agende de novo.')
    const dadosPreco = await carregarDadosPrecificacaoComCliente(entrada.petId, admin)
    try {
      const calculados = calcularPrecificacao(dadosPreco.pet, criar, dadosPreco.dados).servicos
      servicosNovos = criar.map(item => {
        const preco = calculados.find(c => c.servicoId === item.id)!
        return { id: crypto.randomUUID(), servicoId: item.id, nome: preco.servicoNome, original: preco.valorCalculado, precoBase: preco.precoBaseSnapshot, acrescimos: preco.acrescimos }
      })
    } catch (erro) {
      if (erro instanceof ErroCadastroPetIncompleto) return { status: 'invalido', codigo: 'CADASTRO_PET_INCOMPLETO', mensagem: erro.message, campos: erro.campos }
      throw erro
    }
  }
  const mapa = new Map(restantes.map((item) => [String(item.servico_id), String(item.id)]))
  for (const novo of servicosNovos) mapa.set(String(novo.servicoId), String(novo.id))
  let dadosAdicional: Record<string, unknown> | null = null
  if (adicional) {
    const extra = opcao.servicos.find(item => item.id === adicional.servicoId && item.origem === 'solicitado')
    if (!extra) return invalida('O serviço adicional não está disponível neste atendimento.')
    const dadosPreco = await carregarDadosPrecificacaoComCliente(entrada.petId, admin)
    try {
      const preco = calcularPrecificacao(dadosPreco.pet, [extra], dadosPreco.dados).servicos[0]
      if (preco.valorCalculado !== adicional.original) return invalida('O valor original do adicional mudou. Consulte novamente.')
      const id = crypto.randomUUID()
      mapa.set(extra.id, id)
      dadosAdicional = { id, servicoId: extra.id, nome: preco.servicoNome, original: preco.valorCalculado,
        precoBase: preco.precoBaseSnapshot, valor: adicional.valor, acrescimos: preco.acrescimos }
    } catch (erro) {
      if (erro instanceof ErroCadastroPetIncompleto) return { status: 'invalido', codigo: 'CADASTRO_PET_INCOMPLETO', mensagem: erro.message, campos: erro.campos }
      throw erro
    }
  }
  if (opcao.servicos.length !== mapa.size || opcao.servicos.some((item) => !mapa.has(item.id))) return invalida('Os servicos atuais nao correspondem ao plano recalculado.')
  const plano = montarPlanoRemarcacaoRpc(intencao, dados, opcao, mapa, hash)
  const mudanca = { removerTaxidog: tiraTaxidog, servicosNovos, servicosRemover, ...(intencao.totalEsperado !== undefined ? { totalEsperado: intencao.totalEsperado } : {}) }
  const { data, error } = (tiraTaxidog || trocaServicos)
    ? await admin.rpc('remarcar_com_mudancas_060', { p_plano: plano, p_mudanca: mudanca, p_servicos_esperados: servicos.map(item => item.id), p_operador: operadorId })
    : dadosAdicional
    ? await admin.rpc('incluir_adicional_pacote_049', { p_plano: plano, p_adicional: dadosAdicional, p_servicos_esperados: servicos.map(item => item.id) })
    : removido
      ? await admin.rpc('remover_adicional_pacote_058', { p_plano: plano, p_adicional_id: removido.id, p_servicos_esperados: servicos.map(item => item.id), p_operador: operadorId })
      : await admin.rpc('remarcar_atendimento_transacional', { p_plano: plano })
  if (error?.code === 'P0054') return invalida(error.message)
  if (!error && intencao.viaAdicionais && (tiraTaxidog || trocaServicos) && (data as Linha | null)?.status === 'remarcado') {
    // Só rótulo do saldo a resolver (aparece como "Adicional" na tela A receber); o valor e o pagamento já foram tratados na função do banco.
    await admin.from('atendimento_remarcacao_mudancas_060').update({ origem: 'adicional' }).eq('chave_idempotencia', String((plano as Linha).chaveIdempotencia))
  }
  if (error) { console.error({ evento: 'remarcacao_rpc_erro', codigo: error.code, mensagem: error.message, details: error.details, hint: error.hint, chaveIdempotencia: intencao.chaveIdempotencia, atendimentoId: intencao.atendimentoId }); throw error }
  return traduzir(data, opcao, intencao.modalidade)
}
function traduzir(valor: unknown, opcao: ReturnType<typeof calcularDisponibilidade>['opcoes'][number] | null, modalidade: RemarcacaoIntent['modalidade']): RemarcacaoResposta {
  if (!valor || typeof valor !== 'object' || Array.isArray(valor)) throw new Error('Resposta invalida da RPC de remarcacao.')
  const item = valor as Linha
  if (item.status === 'remarcado') return { status: 'remarcado', codigo: 'REMARCADO', atendimentoId: String(item.atendimentoId), grupoAgendamentoId: String(item.grupoAgendamentoId), funcionarioResponsavelId: String(item.funcionarioResponsavelId), dataOperacional: String(item.dataOperacional), horarioConfirmado: Number(item.horarioConfirmado ?? opcao?.horarioApresentado ?? 0), conclusaoPrevista: Number(item.conclusaoPrevista ?? opcao?.conclusaoPrevista ?? 0), versaoOcupacao: Number(item.versaoOcupacao), reutilizadoPorIdempotencia: Boolean(item.reutilizadoPorIdempotencia), ...(item.valorAntes !== undefined ? { valorAntes: Number(item.valorAntes), valorDepois: Number(item.valorDepois), totalRecebido: Number(item.totalRecebido), saldoADevolver: Number(item.saldoADevolver) } : {}) }
  if (item.codigo === 'IDEMPOTENCIA_CONFLITANTE') return { status: 'conflito', codigo: 'IDEMPOTENCIA_CONFLITANTE', mensagem: String(item.mensagem) }
  if (item.codigo === 'ATENDIMENTO_ALTERADO') return { status: 'conflito', codigo: 'ATENDIMENTO_ALTERADO', mensagem: String(item.mensagem) }
  if (item.codigo === 'CONFIGURACAO_ALTERADA') return { status: 'configuracao_alterada', codigo: 'CONFIGURACAO_ALTERADA', mensagem: String(item.mensagem), versaoConfiguracaoAtual: Number(item.versaoConfiguracaoAtual ?? 0) }
  if (item.codigo === 'CONFLITO_RECURSO') return { status: 'disponibilidade_alterada', codigo: modalidade === 'taxidog' ? 'CICLO_TAXIDOG_INVALIDO' : 'HORARIO_INDISPONIVEL', mensagem: String(item.mensagem), versaoOcupacaoAtual: Number(item.versaoOcupacaoAtual ?? 0) }
  if (item.codigo === 'STATUS_NAO_PERMITE_REMARCACAO') return { status: 'invalido', codigo: 'STATUS_NAO_PERMITE_REMARCACAO', mensagem: String(item.mensagem) }
  return invalida(String(item.mensagem || 'Plano de remarcacao invalido.'))
}
function invalida(mensagem: string): RemarcacaoResposta { return { status: 'invalido', codigo: 'INTENCAO_INVALIDA', mensagem } }
function nuloOuTexto(valor: unknown) { return valor == null ? null : String(valor) }
