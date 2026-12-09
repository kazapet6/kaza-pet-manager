// Regras da chave ligar/desligar de cada mensagem. Sem rede, sem banco.
// Espelham as condições que a tela Automações já usava para Ativar e Desativar.

export type RegraChave = { ativo: boolean; meta_template_id: string | null; meta_nome: string | null }
export type EntradaChave = {
  codigo: string
  regra?: RegraChave
  versaoPublicada?: number
  modeloValido: boolean
  ativacaoHabilitada: boolean | null
}
export type EstadoChave = 'ligada' | 'desligada' | 'sem_modelo' | 'administrador'
// semChave: o cartão não mostra chave (o estado real não é controlado por ela).
export type SituacaoChave = { estado: EstadoChave; podeLigar: boolean; podeDesligar: boolean; texto: string; semChave?: boolean }

export const MENSAGENS_COM_CHAVE = [
  'CONFIRMACAO_AGENDAMENTO', 'COMPROVANTE_AGENDAMENTO', 'COMPROVANTE_AGENDAMENTO_TAXIDOG',
  'AGENDAMENTO_REMARCADO', 'AGENDAMENTO_CANCELADO', 'RESUMO_USO_PACOTE',
  'PACOTE_ATIVADO', 'PACOTE_RENOVADO', 'ULTIMO_BANHO_PACOTE',
] as const

export function situacaoDaChave(e: EntradaChave): SituacaoChave {
  // Em produção a confirmação é controlada pela configuração da unidade, não por esta regra:
  // mostrar Ligada/Desligada aqui poderia mentir. O administrador cuida dela.
  if (e.codigo === 'CONFIRMACAO_AGENDAMENTO') {
    return { estado: 'administrador', podeLigar: false, podeDesligar: false, semChave: true,
      texto: 'Gerenciada pelo administrador. Esta chave não controla o envio da confirmação.' }
  }
  if (e.regra?.ativo) {
    return { estado: 'ligada', podeLigar: false, podeDesligar: true, texto: 'Ligada. Os clientes recebem esta mensagem.' }
  }
  if (!e.regra?.meta_template_id || !e.regra.meta_nome) {
    return { estado: 'sem_modelo', podeLigar: false, podeDesligar: false, texto: 'Desligada. Falta vincular o modelo aprovado pela Meta. Peça ao administrador.' }
  }
  if (e.ativacaoHabilitada === true && e.versaoPublicada && e.modeloValido) {
    return { estado: 'desligada', podeLigar: true, podeDesligar: false, texto: 'Desligada. Pronta para ligar.' }
  }
  return { estado: 'administrador', podeLigar: false, podeDesligar: false, texto: 'Desligada. O administrador ainda precisa liberar a ativação.' }
}

export function pedidoDeConfirmacao(nome: string, ligar: boolean) {
  return ligar
    ? '"' + nome + '": os clientes passarão a receber esta mensagem. Confirmar?'
    : '"' + nome + '": os clientes deixarão de receber esta mensagem. Confirmar?'
}
