export type RemarcacaoIntent = {
  readonly chaveIdempotencia: string
  readonly atendimentoId: string
  readonly grupoAgendamentoIdEsperado: string
  readonly statusEsperado: 'agendado' | 'confirmado'
  readonly inicioOperacionalEsperado: string
  readonly funcionarioResponsavelIdEsperado: string | null
  readonly funcionarioResponsavelId: string
  readonly data: string
  readonly horarioEscolhido: number | null
  readonly modalidade: 'sem_transporte' | 'taxidog'
  readonly cicloTaxidogId: string | null
  readonly versaoConfiguracaoConsultada: number
  readonly versaoOcupacaoConsultada: number
  readonly removerAdicionalId?: string
  readonly adicional?: { readonly servicoId: string; readonly valor: number; readonly original: number }
  /** Tirar o TaxiDog deste atendimento (so vale com modalidade 'sem_transporte'). */
  readonly removerTaxidog?: true
  /** Lista completa de servicos escolhidos (so atendimento avulso). Ausente = servicos como estao. */
  readonly servicoIds?: readonly string[]
  /** Valor total que a tela mostrou ao dono; o servidor recusa se o calculo for diferente. */
  readonly totalEsperado?: number
  /** Quando a data é de OUTRA semana o servidor trata como pulo de banho e exige este motivo (3 a 500 letras). */
  readonly motivoPulo?: string
  /** A mudança veio da seção Adicionais do atendimento (mesmo dia e horário): só serve para rotular o saldo a resolver. */
  readonly viaAdicionais?: true
}

export type RemarcacaoResposta =
  | { status: 'remarcado'; codigo: 'REMARCADO'; tipo?: 'remarcacao' | 'pulo'; pulosUsados?: number; valorAntes?: number; valorDepois?: number; totalRecebido?: number; saldoADevolver?: number; atendimentoId: string; grupoAgendamentoId: string; funcionarioResponsavelId: string; dataOperacional: string; horarioConfirmado: number; conclusaoPrevista: number; versaoOcupacao: number; reutilizadoPorIdempotencia: boolean }
  | { status: 'disponibilidade_alterada'; codigo: 'HORARIO_INDISPONIVEL' | 'CICLO_TAXIDOG_INVALIDO'; mensagem: string; versaoOcupacaoAtual: number }
  | { status: 'configuracao_alterada'; codigo: 'CONFIGURACAO_ALTERADA'; mensagem: string; versaoConfiguracaoAtual: number }
  | { status: 'conflito'; codigo: 'ATENDIMENTO_ALTERADO' | 'IDEMPOTENCIA_CONFLITANTE'; mensagem: string }
  | { status: 'invalido'; codigo: 'INTENCAO_INVALIDA' | 'STATUS_NAO_PERMITE_REMARCACAO' | 'CADASTRO_PET_INCOMPLETO'; mensagem: string; campos?: readonly string[] }

export function lerRemarcacaoIntent(valor: unknown): RemarcacaoIntent | null {
  if (!registro(valor)) return null
  const modalidade = valor.modalidade === 'taxidog' ? 'taxidog' : valor.modalidade === 'sem_transporte' ? 'sem_transporte' : null
  const status = valor.statusEsperado === 'agendado' || valor.statusEsperado === 'confirmado' ? valor.statusEsperado : null
  const adicional = valor.adicional
  const removerAdicionalId = valor.removerAdicionalId
  if (removerAdicionalId !== undefined && (!uuid(texto(removerAdicionalId)) || adicional !== undefined)) return null
  if (adicional !== undefined && (!registro(adicional) || !uuid(texto(adicional.servicoId))
    || !precoValido(adicional.valor) || !precoValido(adicional.original))) return null
  const servicoIds = valor.servicoIds
  if (servicoIds !== undefined && (!Array.isArray(servicoIds) || servicoIds.length < 1 || servicoIds.length > 20 || !servicoIds.every((id) => uuid(texto(id))) || new Set(servicoIds).size !== servicoIds.length)) return null
  if (valor.removerTaxidog !== undefined && valor.removerTaxidog !== true) return null
  if (valor.totalEsperado !== undefined && !precoValido(valor.totalEsperado)) return null
  if (valor.motivoPulo !== undefined && (typeof valor.motivoPulo !== 'string' || valor.motivoPulo.trim().length < 3 || valor.motivoPulo.length > 500)) return null
  const intencao: RemarcacaoIntent = {
    chaveIdempotencia: texto(valor.chaveIdempotencia), atendimentoId: texto(valor.atendimentoId),
    grupoAgendamentoIdEsperado: texto(valor.grupoAgendamentoIdEsperado), statusEsperado: status!,
    inicioOperacionalEsperado: texto(valor.inicioOperacionalEsperado), data: texto(valor.data),
    funcionarioResponsavelIdEsperado: valor.funcionarioResponsavelIdEsperado === null ? null : texto(valor.funcionarioResponsavelIdEsperado),
    funcionarioResponsavelId: texto(valor.funcionarioResponsavelId),
    horarioEscolhido: valor.horarioEscolhido === null ? null : Number(valor.horarioEscolhido),
    modalidade: modalidade!, cicloTaxidogId: valor.cicloTaxidogId === null ? null : texto(valor.cicloTaxidogId),
    versaoConfiguracaoConsultada: Number(valor.versaoConfiguracaoConsultada),
    versaoOcupacaoConsultada: Number(valor.versaoOcupacaoConsultada),
    ...(removerAdicionalId !== undefined ? { removerAdicionalId: texto(removerAdicionalId) } : {}),
    ...(adicional ? { adicional: { servicoId: texto(adicional.servicoId), valor: Number(adicional.valor), original: Number(adicional.original) } } : {}),
    ...(valor.removerTaxidog === true ? { removerTaxidog: true as const } : {}),
    ...(servicoIds !== undefined ? { servicoIds: (servicoIds as unknown[]).map(texto) } : {}),
    ...(valor.totalEsperado !== undefined ? { totalEsperado: Number(valor.totalEsperado) } : {}),
    ...(valor.viaAdicionais === true ? { viaAdicionais: true as const } : {}),
    ...(valor.motivoPulo !== undefined ? { motivoPulo: String(valor.motivoPulo).trim() } : {}),
  }
  return modalidade && status && validarRemarcacaoIntent(intencao) ? intencao : null
}

export function validarRemarcacaoIntent(item: RemarcacaoIntent) {
  const mudancas = item.removerTaxidog === true || item.servicoIds !== undefined
  if (item.removerTaxidog === true && item.modalidade !== 'sem_transporte') return false
  if (item.servicoIds !== undefined && (item.removerAdicionalId !== undefined || item.adicional !== undefined)) return false
  if (item.removerTaxidog === true && (item.removerAdicionalId !== undefined || item.adicional !== undefined)) return false
  if (item.totalEsperado !== undefined && item.servicoIds === undefined) return false
  void mudancas
  return (item.removerAdicionalId === undefined || (uuid(item.removerAdicionalId) && item.adicional === undefined))
    && uuid(item.chaveIdempotencia) && uuid(item.atendimentoId)
    && uuid(item.grupoAgendamentoIdEsperado) && Boolean(Date.parse(item.inicioOperacionalEsperado))
    && (item.funcionarioResponsavelIdEsperado === null || uuid(item.funcionarioResponsavelIdEsperado))
    && uuid(item.funcionarioResponsavelId)
    && /^\d{4}-\d{2}-\d{2}$/.test(item.data)
    && Number.isSafeInteger(item.versaoConfiguracaoConsultada) && item.versaoConfiguracaoConsultada > 0
    && Number.isSafeInteger(item.versaoOcupacaoConsultada) && item.versaoOcupacaoConsultada > 0
    && (item.modalidade === 'taxidog'
      ? item.horarioEscolhido === null && Boolean(item.cicloTaxidogId)
      : Number.isInteger(item.horarioEscolhido) && item.horarioEscolhido! >= 0
        && item.horarioEscolhido! < 1440 && item.cicloTaxidogId === null)
}

export async function calcularHashRemarcacao(item: RemarcacaoIntent) {
  const normalizado = { ...item, chaveIdempotencia: undefined }
  const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(JSON.stringify(normalizado)))
  return [...new Uint8Array(hash)].map((byte) => byte.toString(16).padStart(2, '0')).join('')
}

export function respostaRemarcacaoValida(valor: unknown): valor is RemarcacaoResposta {
  if (!registro(valor) || typeof valor.status !== 'string' || typeof valor.codigo !== 'string') return false
  if (valor.status === 'remarcado') return valor.codigo === 'REMARCADO' && texto(valor.atendimentoId) !== '' && texto(valor.grupoAgendamentoId) !== '' && uuid(texto(valor.funcionarioResponsavelId))
  return ['disponibilidade_alterada', 'configuracao_alterada', 'conflito', 'invalido'].includes(valor.status)
    && typeof valor.mensagem === 'string'
}
function registro(v: unknown): v is Record<string, unknown> { return typeof v === 'object' && v !== null && !Array.isArray(v) }
function texto(v: unknown) { return typeof v === 'string' ? v : '' }
function precoValido(v: unknown): v is number {
  return typeof v === 'number' && Number.isFinite(v) && v >= 0 && v <= 99_999_999.99 && Number(v.toFixed(2)) === v
}
function uuid(v: string) { return /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(v) }
