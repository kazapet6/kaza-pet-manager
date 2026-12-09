// Ações administrativas de contrato (pausar, retomar, cancelar, excluir): contrato de dados e textos de confirmação.
// A regra de verdade está no banco (public.contrato_acao_admin). Aqui ficam só a validação da entrada e os textos.
export type AcaoContrato = 'pausar' | 'retomar' | 'cancelar' | 'excluir'

export type PreviaAcaoContrato = {
  contratoId: string
  status: string
  petNome: string
  renovacaoAutomatica: boolean
  agendamentosFuturos: number
  agendamentosEmAbertoTotal: number
  agendamentosEmAndamento: number
  atendimentosConcluidos: number
  ciclos: number
  creditos: { pendentes: number; consumidos: number; perdidos: number; revisaoHistorica: number; aguardandoDecisao: number }
  eventosWhatsappPendentes: number
  excluivel: boolean
  bloqueiosExclusao: string[]
}

export type IntencaoAcaoContrato = {
  acao: AcaoContrato
  contratoId: string
  chaveIdempotencia: string
  motivo?: string
  agendamentos?: 'manter' | 'cancelar'
  dataProximoCiclo?: string
  avisarCliente?: boolean
  confirmacaoNomePet?: string
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const DATA = /^\d{4}-\d{2}-\d{2}$/

export const MENSAGEM_COM_HISTORICO = 'Este contrato já tem histórico. Use Cancelar.'

export function lerIntencaoAcaoContrato(x: unknown): IntencaoAcaoContrato | null {
  if (!x || typeof x !== 'object') return null
  const o = x as Record<string, unknown>
  if (!['pausar', 'retomar', 'cancelar', 'excluir'].includes(String(o.acao))) return null
  if (typeof o.contratoId !== 'string' || !UUID.test(o.contratoId) || typeof o.chaveIdempotencia !== 'string' || !UUID.test(o.chaveIdempotencia)) return null
  const motivo = typeof o.motivo === 'string' ? o.motivo.trim().slice(0, 1000) : ''
  const acao = o.acao as AcaoContrato
  if ((acao === 'cancelar' || acao === 'excluir') && !motivo) return null // motivo obrigatório
  if (o.agendamentos !== undefined && o.agendamentos !== 'manter' && o.agendamentos !== 'cancelar') return null
  if (o.dataProximoCiclo !== undefined && o.dataProximoCiclo !== '' && (typeof o.dataProximoCiclo !== 'string' || !DATA.test(o.dataProximoCiclo))) return null
  if (acao === 'excluir' && (typeof o.confirmacaoNomePet !== 'string' || !o.confirmacaoNomePet.trim())) return null
  return {
    acao, contratoId: o.contratoId, chaveIdempotencia: o.chaveIdempotencia, ...(motivo ? { motivo } : {}),
    agendamentos: (o.agendamentos as 'manter' | 'cancelar' | undefined) ?? 'manter',
    ...(typeof o.dataProximoCiclo === 'string' && o.dataProximoCiclo ? { dataProximoCiclo: o.dataProximoCiclo } : {}),
    avisarCliente: o.avisarCliente === true,
    ...(typeof o.confirmacaoNomePet === 'string' ? { confirmacaoNomePet: o.confirmacaoNomePet.trim() } : {}),
  }
}

// Só administrador (mesmo critério do resto do sistema: role internal + whatsapp_admin).
export function ehAdministrador(meta: Record<string, unknown> | undefined | null) {
  return meta?.role === 'internal' && meta?.whatsapp_admin === true
}

export function rotuloStatusContrato(status: string) {
  return ({ ativo: 'Ativo', pausado: 'Pausado', cancelado: 'Cancelado', concluido: 'Concluído', bloqueado_inadimplencia: 'Bloqueado por inadimplência' } as Record<string, string>)[status] ?? status
}

export const STATUS_CONTRATO_FILTRO = ['ativo', 'pausado', 'cancelado', 'concluido', 'bloqueado_inadimplencia'] as const

export function acoesDisponiveis(status: string): Record<AcaoContrato, boolean> {
  return {
    pausar: status === 'ativo',
    retomar: status === 'pausado',
    cancelar: ['ativo', 'pausado', 'bloqueado_inadimplencia'].includes(status),
    excluir: true, // sempre visível; bloqueia com a mensagem de histórico quando não permitido
  }
}

const plural = (n: number, um: string, varios: string) => `${n} ${n === 1 ? um : varios}`

// O que vai acontecer, em português simples, para a janela de confirmação.
export function resumoDaAcao(acao: AcaoContrato, p: PreviaAcaoContrato, opcoes: { agendamentos?: 'manter' | 'cancelar' } = {}): string[] {
  if (acao === 'pausar') {
    const l = ['O contrato fica pausado: não renova ciclo novo, não gera mensagem de pacote e não cria agendamentos novos.', 'Os créditos ficam guardados.']
    l.push(opcoes.agendamentos === 'cancelar'
      ? `${plural(p.agendamentosFuturos, 'agendamento futuro será cancelado', 'agendamentos futuros serão cancelados')}.`
      : `${plural(p.agendamentosFuturos, 'agendamento futuro continua marcado', 'agendamentos futuros continuam marcados')}.`)
    return l
  }
  if (acao === 'retomar') return ['O contrato volta ao normal.', 'Nenhum ciclo do período da pausa será criado.', 'O próximo ciclo parte da data informada abaixo (ou da próxima data prevista).']
  if (acao === 'cancelar') return [
    'O contrato é encerrado e a renovação automática é desligada.',
    `${plural(p.agendamentosEmAbertoTotal, 'agendamento ainda não concluído será cancelado', 'agendamentos ainda não concluídos serão cancelados')}.`,
    `${plural(p.creditos.pendentes, 'crédito pendente vira perdido', 'créditos pendentes viram perdidos')}.`,
    'O ciclo atual é encerrado e as mensagens de WhatsApp pendentes deste contrato deixam de valer.',
    'Histórico, pagamentos e atendimentos concluídos ficam intactos.',
  ]
  return p.excluivel
    ? ['O contrato e tudo que depende dele (ciclos, créditos, agendamentos do ciclo e mensagens pendentes) serão apagados de vez.', 'Isto não pode ser desfeito.']
    : [MENSAGEM_COM_HISTORICO]
}
