export const STATUS_ATENDIMENTO = [
  'agendado', 'confirmado', 'recebido', 'em_atendimento',
  'aguardando_retirada', 'aguardando_entrega', 'concluido', 'cancelado', 'faltou',
] as const
export const STATUS_OPERACIONAIS_EDITAVEIS = [
  'agendado', 'confirmado', 'recebido', 'em_atendimento',
  'aguardando_retirada', 'aguardando_entrega', 'concluido',
] as const
export const ACOES_EXCEPCIONAIS_ATENDIMENTO = ['cancelar', 'registrar_falta'] as const

export type StatusAtendimento = typeof STATUS_ATENDIMENTO[number]
export type StatusOperacionalEditavel = typeof STATUS_OPERACIONAIS_EDITAVEIS[number]
export type AcaoExcepcionalAtendimento = typeof ACOES_EXCEPCIONAIS_ATENDIMENTO[number]
type Base = { atendimentoId: string; statusEsperado: StatusAtendimento }
export type AlterarStatusIntent = Base & (
  | { novoStatus: StatusOperacionalEditavel; acao?: never }
  | { acao: AcaoExcepcionalAtendimento; novoStatus?: never }
  | { acao: 'pular_banho'; motivo: string; senha?: string; inicioOperacionalEsperado?: string; dataEscolhida?: string; horarioEscolhido?: string; novoStatus?: never }
  | { acao: 'pular_previa'; inicioOperacionalEsperado: string; dataEscolhida?: string; horarioEscolhido?: string; novoStatus?: never }
)
export type AlterarStatusResposta =
  | { status: 'atualizado'; atendimentoId: string; statusAnterior: StatusAtendimento; statusAtual: StatusAtendimento; reutilizado: boolean; renovacaoPendente?: boolean }
  | { status: 'conflito'; codigo: 'STATUS_ALTERADO'; mensagem: string; statusAtual: StatusAtendimento }
  | { status: 'invalido'; codigo: 'INTENCAO_INVALIDA' | 'ATENDIMENTO_NAO_ENCONTRADO' | 'TRANSICAO_INVALIDA' | 'PAGAMENTO_INTEGRAL_PACOTE_PENDENTE' | 'PULO_INDISPONIVEL' | 'PULO_EXIGE_ADMIN' | 'PULO_LIMITE' | 'AUTORIZACAO_PULO_INVALIDA' | 'ADICIONAL_JA_RECEBIDO' | 'PULO_DATA_INVALIDA' | 'PULO_CONFLITO' | 'PULO_DIA_ESCOLHIDO_INDISPONIVEL'; mensagem: string; dataConflito?: string }

/** Prévia do pulo com dia e horário escolhidos (nada é gravado). */
export type PreviaPulo = {
  status: 'previa'; dias: string[]; horarios: string[]; dataEscolhida: string | null; horarioEscolhido: string | null
  alvos: { ordem: number; dataNova: string; horarioNovo: string; escolhido: boolean }[]
  cicloTermina: string | null; pulosUsados: number; pulosAntes?: number; limitePulos: number; exigeAdmin: boolean; conflito: { data: string; mensagem: string } | null
}
export type PreviaPuloResposta = PreviaPulo | Extract<AlterarStatusResposta, { status: 'invalido' }>

export const opcoesStatusOperacional = STATUS_OPERACIONAIS_EDITAVEIS.map((valor) => ({ valor, rotulo: rotuloStatusAtendimento(valor) }))
export function podeEditarStatus(status: string): status is StatusOperacionalEditavel { return (STATUS_OPERACIONAIS_EDITAVEIS as readonly string[]).includes(status) }
export function podeExecutarAcaoExcepcional(status: StatusAtendimento, acao: AcaoExcepcionalAtendimento) {
  if (acao === 'registrar_falta') return status === 'agendado' || status === 'confirmado'
  return ['agendado', 'confirmado', 'recebido', 'em_atendimento', 'aguardando_retirada', 'aguardando_entrega'].includes(status)
}
export function statusDaAcaoExcepcional(acao: AcaoExcepcionalAtendimento): StatusAtendimento { return acao === 'cancelar' ? 'cancelado' : 'faltou' }
export function rotuloStatusAtendimento(status: string) { return ({ agendado: 'Agendado', confirmado: 'Confirmado', recebido: 'Recebido', em_atendimento: 'Em atendimento', aguardando_retirada: 'Aguardando retirada', aguardando_entrega: 'Aguardando entrega', concluido: 'Concluído', cancelado: 'Cancelado', faltou: 'Faltou' } as Record<string, string>)[status] ?? status.replaceAll('_', ' ') }
export function statusAtendimento(valor: unknown): valor is StatusAtendimento { return typeof valor === 'string' && (STATUS_ATENDIMENTO as readonly string[]).includes(valor) }
export function statusOperacionalEditavel(valor: unknown): valor is StatusOperacionalEditavel { return typeof valor === 'string' && (STATUS_OPERACIONAIS_EDITAVEIS as readonly string[]).includes(valor) }
export function acaoExcepcionalAtendimento(valor: unknown): valor is AcaoExcepcionalAtendimento { return typeof valor === 'string' && (ACOES_EXCEPCIONAIS_ATENDIMENTO as readonly string[]).includes(valor) }
export function lerAlterarStatusIntent(valor: unknown): AlterarStatusIntent | null {
  if (!objeto(valor) || typeof valor.atendimentoId !== 'string' || !valor.atendimentoId.trim() || !statusAtendimento(valor.statusEsperado)) return null
  if (statusOperacionalEditavel(valor.novoStatus) && valor.acao === undefined) return { atendimentoId: valor.atendimentoId, statusEsperado: valor.statusEsperado, novoStatus: valor.novoStatus }
  if (acaoExcepcionalAtendimento(valor.acao) && valor.novoStatus === undefined) return { atendimentoId: valor.atendimentoId, statusEsperado: valor.statusEsperado, acao: valor.acao }
  if (valor.acao === 'pular_banho' && valor.novoStatus === undefined &&
      typeof valor.motivo === 'string' && valor.motivo.trim() && valor.motivo.length <= 500 &&
      (valor.senha === undefined || typeof valor.senha === 'string' && valor.senha.length <= 1024)) {
    if (valor.inicioOperacionalEsperado !== undefined && (typeof valor.inicioOperacionalEsperado !== 'string' || !Number.isFinite(Date.parse(valor.inicioOperacionalEsperado)))) return null
    const escolha = lerEscolhaPulo(valor)
    if (escolha === null) return null
    return { atendimentoId: valor.atendimentoId, statusEsperado: valor.statusEsperado, acao: valor.acao, motivo: valor.motivo.trim(), senha: valor.senha, ...(typeof valor.inicioOperacionalEsperado === 'string' ? { inicioOperacionalEsperado: valor.inicioOperacionalEsperado } : {}), ...escolha }
  }
  if (valor.acao === 'pular_previa' && valor.novoStatus === undefined && typeof valor.inicioOperacionalEsperado === 'string' && Number.isFinite(Date.parse(valor.inicioOperacionalEsperado))) {
    const escolha = lerEscolhaPulo(valor)
    if (escolha === null) return null
    return { atendimentoId: valor.atendimentoId, statusEsperado: valor.statusEsperado, acao: valor.acao, inicioOperacionalEsperado: valor.inicioOperacionalEsperado, ...escolha }
  }
  return null
}
// Dia (AAAA-MM-DD) e horário (HH:MM) escolhidos: ambos ou nenhum. Devolve null se algum for inválido.
function lerEscolhaPulo(valor: Record<string, unknown>): { dataEscolhida?: string; horarioEscolhido?: string } | null {
  const { dataEscolhida: data, horarioEscolhido: horario } = valor
  if (data === undefined && horario === undefined) return {}
  if (typeof data !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(data) || new Date(data + 'T00:00:00.000Z').toISOString().slice(0, 10) !== data) return null
  if (horario === undefined) return { dataEscolhida: data }
  if (typeof horario !== 'string' || !/^([01]\d|2[0-3]):[0-5]\d$/.test(horario)) return null
  return { dataEscolhida: data, horarioEscolhido: horario }
}
export function respostaPreviaPuloValida(valor: unknown): valor is PreviaPuloResposta {
  if (!objeto(valor)) return false
  if (valor.status === 'invalido') return respostaAlterarStatusValida(valor)
  return valor.status === 'previa' && Array.isArray(valor.dias) && valor.dias.length === 7 && Array.isArray(valor.horarios) && Array.isArray(valor.alvos) &&
    typeof valor.pulosUsados === 'number' && typeof valor.limitePulos === 'number' && typeof valor.exigeAdmin === 'boolean'
}
export function respostaAlterarStatusValida(valor: unknown): valor is AlterarStatusResposta {
  if (!objeto(valor) || !['atualizado', 'conflito', 'invalido'].includes(String(valor.status))) return false
  if (valor.status === 'atualizado') return typeof valor.atendimentoId === 'string' && statusAtendimento(valor.statusAnterior) && statusAtendimento(valor.statusAtual) && typeof valor.reutilizado === 'boolean'
  if (valor.status === 'conflito') return valor.codigo === 'STATUS_ALTERADO' && typeof valor.mensagem === 'string' && statusAtendimento(valor.statusAtual)
  return ['INTENCAO_INVALIDA', 'ATENDIMENTO_NAO_ENCONTRADO', 'TRANSICAO_INVALIDA', 'PAGAMENTO_INTEGRAL_PACOTE_PENDENTE', 'PULO_INDISPONIVEL', 'PULO_EXIGE_ADMIN', 'PULO_LIMITE', 'AUTORIZACAO_PULO_INVALIDA', 'ADICIONAL_JA_RECEBIDO', 'PULO_DATA_INVALIDA', 'PULO_CONFLITO', 'PULO_DIA_ESCOLHIDO_INDISPONIVEL'].includes(String(valor.codigo)) && typeof valor.mensagem === 'string'
}
function objeto(valor: unknown): valor is Record<string, unknown> { return typeof valor === 'object' && valor !== null && !Array.isArray(valor) }
