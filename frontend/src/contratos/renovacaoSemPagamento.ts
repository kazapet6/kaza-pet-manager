// Item 3 (HML): o pacote renova mesmo com o ciclo anterior ainda não pago.
// As duas DECISÕES ASSUMIDAS abaixo ficam em constantes, fáceis de mudar depois que o dono confirmar.

/** DECISÃO ASSUMIDA 1: se já existe esta quantidade de ciclos ANTERIORES em atraso, a renovação automática espera o pagamento. */
export const LIMITE_CICLOS_ANTERIORES_EM_ATRASO = 1

/** DECISÃO ASSUMIDA 2: agendar para cliente com pagamento pendente NÃO é bloqueado; a Agenda só mostra um aviso discreto. */
export const BLOQUEAR_AGENDAMENTO_DE_INADIMPLENTE = false
export const AVISO_PAGAMENTO_PENDENTE_AGENDA = 'Cliente com pagamento pendente'

export const AVISO_RENOVACAO_AGUARDANDO = 'Renovação aguardando pagamento do ciclo anterior'

export type CicloFinanceiro = { numero: number; situacaoFinanceira: string | null; dataAncora: string | null }

/** Em atraso = ainda deve (pendente/parcial) e a data âncora (primeiro banho do ciclo) já passou. Pagou antes da âncora = nunca atrasa. */
export function cicloEmAtraso(c: CicloFinanceiro, hoje: string): boolean {
  return (c.situacaoFinanceira === 'pendente' || c.situacaoFinanceira === 'parcial') && !!c.dataAncora && c.dataAncora < hoje
}
/** Quantos ciclos ANTES do ciclo de origem da renovação estão em atraso. */
export function ciclosAnterioresEmAtraso(ciclos: CicloFinanceiro[], numeroOrigem: number, hoje: string): number {
  return ciclos.filter(c => c.numero < numeroOrigem && cicloEmAtraso(c, hoje)).length
}
export function renovacaoAguardandoPagamento(ciclos: CicloFinanceiro[], numeroOrigem: number, hoje: string, limite = LIMITE_CICLOS_ANTERIORES_EM_ATRASO): boolean {
  return ciclosAnterioresEmAtraso(ciclos, numeroOrigem, hoje) >= limite
}

/** A receber: ids (origem+id) das dívidas de pacote cujo contrato tem mais de um ciclo em atraso — a mais recente aguarda o anterior. */
export function dividasComRenovacaoAguardando(devedores: { origem: string; id: string; contrato_id: string | null; data_ref: string }[], limite = LIMITE_CICLOS_ANTERIORES_EM_ATRASO): Set<string> {
  const porContrato = new Map<string, typeof devedores>()
  for (const d of devedores) if (d.origem === 'pacote' && d.contrato_id) porContrato.set(d.contrato_id, [...(porContrato.get(d.contrato_id) ?? []), d])
  const marcados = new Set<string>()
  for (const lista of porContrato.values()) {
    if (lista.length < limite + 1) continue
    const maisRecente = [...lista].sort((a, b) => b.data_ref.localeCompare(a.data_ref))[0]
    marcados.add(maisRecente.origem + maisRecente.id)
  }
  return marcados
}
