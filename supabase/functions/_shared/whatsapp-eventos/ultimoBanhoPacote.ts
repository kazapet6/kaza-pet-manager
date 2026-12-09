// Regra do "Último banho do pacote", sem serviço fixo. Modelo de referência em TypeScript da regra
// que o rascunho supabase/candidatas/ultimo_banho_do_pacote_20261209.sql aplica no banco.
// Serve para testar a regra sem banco. Não é chamado pelo envio.
export type EstadoCredito =
  'reservado' | 'disponivel' | 'aguardando_decisao' | 'revisao_legado' | 'consumido' | 'perdido'

// Uma sessão contratada dentro do pacote. Atendimento avulso NÃO tem crédito, então não aparece aqui.
export type Credito = { servico: string; estado: EstadoCredito; atendimentoId: string | null }

export type EntradaUltimoBanho = {
  creditosDoCiclo: Credito[]
  atendimentoId: string
  atendimentoConcluido: boolean
  eventoJaRegistrado: boolean
}

export type ResultadoUltimoBanho =
  | { dispara: false; motivo: 'ja_registrado' | 'atendimento_nao_concluido' | 'nao_e_do_pacote' | 'ainda_restam_sessoes' }
  | { dispara: true; total: number; utilizados: number; restantes: 0 }

export function decidirUltimoBanho(e: EntradaUltimoBanho): ResultadoUltimoBanho {
  if (e.eventoJaRegistrado) return { dispara: false, motivo: 'ja_registrado' }
  if (!e.atendimentoConcluido) return { dispara: false, motivo: 'atendimento_nao_concluido' }
  // Sessão perdida não conta (nem no total, nem como pendente).
  const validos = e.creditosDoCiclo.filter(c => c.estado !== 'perdido')
  if (!validos.some(c => c.estado === 'consumido' && c.atendimentoId === e.atendimentoId)) {
    return { dispara: false, motivo: 'nao_e_do_pacote' }
  }
  const utilizados = validos.filter(c => c.estado === 'consumido').length
  if (utilizados !== validos.length) return { dispara: false, motivo: 'ainda_restam_sessoes' }
  return { dispara: true, total: validos.length, utilizados, restantes: 0 }
}
