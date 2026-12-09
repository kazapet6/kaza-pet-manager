// Modelo de referência (sem banco) da contagem do "Último banho do pacote".
// Espelha supabase/candidatas/ultimo_banho_contagem_20261209.sql. Não é chamado pelo envio.
// Gatilho: todos os créditos do ciclo (qualquer serviço) já usados. Números da mensagem: só banhos.
export type EstadoCredito = 'reservado' | 'disponivel' | 'aguardando_decisao' | 'revisao_legado' | 'consumido' | 'perdido'
export type Credito = { servico: string; estado: EstadoCredito; atendimentoId: string | null }

// Lista única do que conta como banho (no banco: tabela mensageria_interna.whatsapp_servicos_banho).
export const SERVICOS_BANHO = ['Banho', 'Banho e tosa bebê', 'Banho e tosa na maquina', 'Banho e tosa na tesoura']

export type Resultado =
  | { dispara: false; motivo: 'ja_registrado' | 'atendimento_nao_concluido' | 'nao_e_do_pacote' | 'ainda_restam_sessoes' | 'sem_banho' }
  | { dispara: true; total: number; utilizados: number; restantes: 0 }

export function decidirUltimoBanhoContagem(e: {
  creditosDoCiclo: Credito[]; atendimentoId: string; atendimentoConcluido: boolean; eventoJaRegistrado: boolean
  servicosBanho?: string[]
}): Resultado {
  if (e.eventoJaRegistrado) return { dispara: false, motivo: 'ja_registrado' }
  if (!e.atendimentoConcluido) return { dispara: false, motivo: 'atendimento_nao_concluido' }
  const lista = e.servicosBanho ?? SERVICOS_BANHO
  const validos = e.creditosDoCiclo.filter(c => c.estado !== 'perdido') // perdido não conta
  if (!validos.some(c => c.estado === 'consumido' && c.atendimentoId === e.atendimentoId)) return { dispara: false, motivo: 'nao_e_do_pacote' }
  if (validos.some(c => c.estado !== 'consumido')) return { dispara: false, motivo: 'ainda_restam_sessoes' } // gatilho: ciclo todo
  const banhos = validos.filter(c => lista.includes(c.servico))
  if (!banhos.length) return { dispara: false, motivo: 'sem_banho' }
  return { dispara: true, total: banhos.length, utilizados: banhos.filter(c => c.estado === 'consumido').length, restantes: 0 }
}
