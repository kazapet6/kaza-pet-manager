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
export type SituacaoChave = { estado: EstadoChave; podeLigar: boolean; podeDesligar: boolean; texto: string }

export const MENSAGENS_COM_CHAVE = [
  'CONFIRMACAO_AGENDAMENTO', 'COMPROVANTE_AGENDAMENTO', 'COMPROVANTE_AGENDAMENTO_TAXIDOG',
  'AGENDAMENTO_REMARCADO', 'AGENDAMENTO_CANCELADO', 'RESUMO_USO_PACOTE',
  'PACOTE_ATIVADO', 'PACOTE_RENOVADO', 'ULTIMO_BANHO_PACOTE',
] as const

export function situacaoDaChave(e: EntradaChave): SituacaoChave {
  if (e.regra?.ativo) {
    return { estado: 'ligada', podeLigar: false, podeDesligar: true, texto: 'Ligada. Os clientes recebem esta mensagem.' }
  }
  // A confirmação tem convite com botões: quem liga é o administrador.
  if (e.codigo === 'CONFIRMACAO_AGENDAMENTO') {
    return { estado: 'administrador', podeLigar: false, podeDesligar: false, texto: 'Desligada. Quem liga a confirmação é o administrador.' }
  }
  if (!e.regra?.meta_template_id || !e.regra.meta_nome) {
    return { estado: 'sem_modelo', podeLigar: false, podeDesligar: false, texto: 'Desligada. Falta o modelo aprovado pela Meta. Peça ao administrador.' }
  }
  if (e.ativacaoHabilitada === true && e.versaoPublicada && e.modeloValido) {
    return { estado: 'desligada', podeLigar: true, podeDesligar: false, texto: 'Desligada. Pronta para ligar.' }
  }
  return { estado: 'administrador', podeLigar: false, podeDesligar: false, texto: 'Desligada. O administrador ainda precisa liberar a ativação.' }
}

export function pedidoDeConfirmacao(nome: string, ligar: boolean) {
  return ligar
    ? 'Ligar "' + nome + '"? A partir de agora esta mensagem será enviada a clientes reais.'
    : 'Desligar "' + nome + '"? Os clientes deixam de receber esta mensagem.'
}
