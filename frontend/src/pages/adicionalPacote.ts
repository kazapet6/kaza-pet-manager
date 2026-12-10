// Regras do "Adicional de pacote" no cadastro de Servicos (sem tela e sem rede).
// Um adicional so aparece no Novo agendamento quando o credito do servico base esta marcado,
// e o preco base dele e o valor cobrado. No banco: servicos.exige_credito_de_servico_id.
export type ServicoAdicionalCatalogo = { id: string; nome: string; ativo: boolean; exigeCreditoDeServicoId?: string | null }

/** Servicos que podem ser "base": nao e ele mesmo e nao e outro adicional. Mantem o base atual visivel mesmo se inativo. */
export function opcoesServicoBase<T extends ServicoAdicionalCatalogo>(servicoId: string | null, catalogo: T[], baseAtualId?: string | null): T[] {
  return catalogo.filter(s => s.id !== servicoId && !s.exigeCreditoDeServicoId && (s.ativo || s.id === baseAtualId))
}

/** Mensagem em portugues simples se a escolha e invalida; null se pode salvar. */
export function validarAdicionalDePacote(entrada: { servicoId: string | null; adicional: boolean; baseId: string; catalogo: ServicoAdicionalCatalogo[] }): string | null {
  if (!entrada.adicional) return null
  if (!entrada.baseId) return 'Escolha o serviço base deste adicional.'
  if (entrada.servicoId && entrada.baseId === entrada.servicoId) return 'O serviço base não pode ser o próprio serviço.'
  const base = entrada.catalogo.find(s => s.id === entrada.baseId)
  if (!base) return 'O serviço base escolhido não existe mais.'
  if (base.exigeCreditoDeServicoId) return 'O serviço base não pode ser outro adicional de pacote.'
  if (entrada.servicoId) {
    const dependente = entrada.catalogo.find(s => s.exigeCreditoDeServicoId === entrada.servicoId)
    if (dependente) return `Este serviço é base do adicional "${dependente.nome}"; ele não pode ser adicional ao mesmo tempo.`
  }
  return null
}

/** Etiqueta da lista de Servicos: "Adicional de Banho" (ou null se nao e adicional). */
export function rotuloAdicional(servico: ServicoAdicionalCatalogo, catalogo: ServicoAdicionalCatalogo[]): string | null {
  if (!servico.exigeCreditoDeServicoId) return null
  const base = catalogo.find(s => s.id === servico.exigeCreditoDeServicoId)
  return 'Adicional de ' + (base?.nome ?? 'outro serviço')
}
