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
