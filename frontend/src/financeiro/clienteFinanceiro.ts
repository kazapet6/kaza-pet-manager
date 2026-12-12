import { supabase } from '../lib/supabase.ts'
import { lerResumoFinanceiro, type Periodo, type ResumoFinanceiro } from './periodos.ts'

/** Somente leitura. Erro de rede, de permissão ou resposta fora do formato lança erro (nunca vira zero). */
export async function carregarFinanceiro(p: Periodo): Promise<ResumoFinanceiro> {
  const { data, error } = await supabase.functions.invoke('financeiro-resumo', { body: p })
  if (error) {
    const status = (error as { context?: { status?: number } }).context?.status
    throw new Error(status === 403 ? 'Somente administrador pode ver o financeiro.' : status === 401 ? 'Entre novamente para ver o financeiro.' : 'Não foi possível carregar o financeiro.')
  }
  const resumo = lerResumoFinanceiro(data)
  if (!resumo) throw new Error('Resposta do financeiro não reconhecida.')
  return resumo
}

export type AcaoFinanceiro =
  | { acao: 'perdoar'; tipo: 'pacote' | 'avulso'; id: string; motivo: string; senha: string; chaveIdempotencia: string }
  | { acao: 'retomar'; avisoId?: string; cicloId?: string; atendimentoId?: string }
  | { acao: 'resolver'; avisoId: string }

/** Ações que alteram dados (perdoar, retomar cobrança, resolver aviso). A senha só viaja nesta chamada e nunca é guardada. */
export async function executarAcaoFinanceiro(corpo: AcaoFinanceiro): Promise<{ status: string; mensagem?: string; codigo?: string }> {
  const { data, error } = await supabase.functions.invoke('financeiro-acoes', { body: corpo })
  if (error) {
    const status = (error as { context?: { status?: number } }).context?.status
    throw new Error(status === 403 ? 'Você não tem permissão para esta ação.' : status === 401 ? 'Entre novamente para continuar.' : 'Não foi possível concluir a ação.')
  }
  if (!data || typeof data !== 'object' || typeof (data as { status?: unknown }).status !== 'string') throw new Error('Resposta não reconhecida.')
  return data as { status: string; mensagem?: string; codigo?: string }
}

export type AcaoDespesa =
  | { acao: 'dre'; inicio: string; fim: string }
  | { acao: 'despesas_listar'; inicio: string; fim: string; categoriaId?: string; situacao?: 'pendente' | 'pago'; incluirAnuladas?: boolean }
  | { acao: 'despesa_lancar'; dados: Record<string, unknown> }
  | { acao: 'despesa_editar'; id: string; dados: Record<string, unknown> }
  | { acao: 'despesa_pagar'; id: string; dataPagamento?: string }
  | { acao: 'despesa_anular'; id: string; motivo: string }
  | { acao: 'categoria_salvar'; id?: string; nome: string; ativa?: boolean }

/** Despesas e DRE (somente administrador). Devolve a resposta crua; quem chama valida com lerDre/lerListaDespesas. */
export async function chamarDespesas(corpo: AcaoDespesa): Promise<unknown> {
  const { data, error } = await supabase.functions.invoke('financeiro-acoes', { body: corpo })
  if (error) {
    const status = (error as { context?: { status?: number } }).context?.status
    throw new Error(status === 403 ? 'Somente administrador pode ver despesas e DRE.' : status === 401 ? 'Entre novamente para continuar.' : 'Não foi possível concluir a ação.')
  }
  return data
}
