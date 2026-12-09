// Regras do histórico simples de mensagens (tela do dono). Sem rede, sem banco.

export type EstadoSimples =
  'enviada' | 'entregue' | 'lida' | 'falhou' | 'agendada' | 'enviando' | 'sem_confirmacao' | 'cancelada'

const nomesMensagem: Record<string, string> = {
  NOVO_AGENDAMENTO: 'Solicitação de confirmação',
  CONFIRMACAO_AGENDAMENTO: 'Solicitação de confirmação',
  AGENDAMENTO_CONFIRMADO_WHATSAPP: 'Agradecimento pela confirmação',
  REMARCACAO_SOLICITADA_WHATSAPP: 'Pedido de remarcação recebido',
  COMPROVANTE_AGENDAMENTO: 'Comprovante de agendamento',
  COMPROVANTE_AGENDAMENTO_TAXIDOG: 'Comprovante de agendamento (TaxiDog)',
  AGENDAMENTO_REMARCADO: 'Agendamento remarcado',
  AGENDAMENTO_CANCELADO: 'Agendamento cancelado',
  RESUMO_USO_PACOTE: 'Resumo de uso do pacote',
  PACOTE_ATIVADO: 'Pacote ativado',
  PACOTE_RENOVADO: 'Pacote renovado',
  ULTIMO_BANHO_PACOTE: 'Último banho do pacote',
}

const rotulos: Record<EstadoSimples, string> = {
  enviada: 'Enviada', entregue: 'Entregue', lida: 'Lida', falhou: 'Falhou',
  agendada: 'Agendada', enviando: 'Enviando', sem_confirmacao: 'Sem confirmação de envio', cancelada: 'Cancelada',
}

// O que cada estado quer dizer, em uma frase (aparece sob a linha quando ajuda).
const explicacoes: Partial<Record<EstadoSimples, string>> = {
  agendada: 'Ainda não foi enviada: aguarda o horário programado de envio.',
  enviando: 'Está sendo enviada agora.',
  sem_confirmacao: 'Não foi possível confirmar se saiu. Peça ajuda ao administrador.',
  falhou: 'Não foi entregue. Peça ajuda ao administrador.',
}

export function nomeDaMensagem(codigo: string) {
  return nomesMensagem[codigo] ?? 'Outra mensagem'
}

// status_meta (retorno da Meta) vale mais que o status interno quando existe.
export function estadoSimples(status: string, statusMeta: string | null): EstadoSimples {
  const valor = statusMeta ?? status
  if (valor === 'read') return 'lida'
  if (valor === 'delivered') return 'entregue'
  if (valor === 'sent' || valor === 'enviada') return 'enviada'
  if (valor === 'failed' || valor === 'falhou') return 'falhou'
  if (valor === 'cancelada') return 'cancelada'
  if (valor === 'processando') return 'enviando'
  if (valor === 'resultado_incerto') return 'sem_confirmacao'
  // 'pendente' e qualquer estado ainda desconhecido: a mensagem não saiu.
  return 'agendada'
}

export function rotuloEstado(estado: EstadoSimples, motivo?: string | null) {
  if (estado === 'cancelada') {
    if (motivo === 'agendamento_alterado') return 'Cancelada (agendamento alterado)'
    if (motivo === 'cancelado') return 'Cancelada (agendamento cancelado)'
  }
  return rotulos[estado]
}

export function explicacaoDoEstado(estado: EstadoSimples) {
  return explicacoes[estado] ?? null
}

export function opcoesDeFiltro() {
  return (Object.keys(rotulos) as EstadoSimples[]).map(valor => ({ valor, rotulo: rotulos[valor] }))
}

const hora = new Intl.DateTimeFormat('pt-BR', {
  dateStyle: 'short', timeStyle: 'short', timeZone: 'America/Sao_Paulo',
})
export function dataSimples(iso: string) {
  const data = new Date(iso)
  return Number.isNaN(data.valueOf()) ? '—' : hora.format(data)
}
