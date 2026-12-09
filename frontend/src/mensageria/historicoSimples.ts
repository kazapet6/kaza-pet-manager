// Regras do histórico simples de mensagens (tela do dono). Sem rede, sem banco.

export type EstadoSimples = 'enviada' | 'entregue' | 'lida' | 'falhou' | 'andamento'

const nomesMensagem: Record<string, string> = {
  NOVO_AGENDAMENTO: 'Confirmação de agendamento',
  CONFIRMACAO_AGENDAMENTO: 'Confirmação de agendamento',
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
  enviada: 'Enviada', entregue: 'Entregue', lida: 'Lida', falhou: 'Falhou', andamento: 'Em andamento',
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
  if (valor === 'failed' || valor === 'falhou' || valor === 'cancelada') return 'falhou'
  return 'andamento'
}

export function rotuloEstado(estado: EstadoSimples) {
  return rotulos[estado]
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
