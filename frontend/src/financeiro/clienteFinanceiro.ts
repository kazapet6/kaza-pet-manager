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
  | { acao: 'resolver'; avisoId: string; retomar?: boolean }
  | { acao: 'saldo_resolver'; id: string; observacao: string }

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

export type AcaoPiloto =
  | { acao: 'liberados_listar' }
  | { acao: 'clientes_buscar'; texto: string }
  | { acao: 'liberado_adicionar'; clienteId: string }
  | { acao: 'liberado_remover'; clienteId: string }
  | { acao: 'piloto_definir'; ligado: boolean }
export type Liberados = { piloto: boolean; liberados: { clienteId: string; nome: string | null; desde: string }[] }
export type ClienteBusca = { clienteId: string; nome: string; liberado: boolean }

/** Modo piloto (clientes liberados). Respostas conferidas aqui; formato estranho vira erro, nunca lista vazia. */
export async function chamarPiloto(corpo: AcaoPiloto): Promise<unknown> {
  const { data, error } = await supabase.functions.invoke('financeiro-acoes', { body: corpo })
  if (error) {
    const status = (error as { context?: { status?: number } }).context?.status
    throw new Error(status === 403 ? 'Somente administrador pode usar o piloto.' : status === 401 ? 'Entre novamente para continuar.' : 'Não foi possível concluir a ação.')
  }
  return data
}
export function lerLiberados(d: unknown): Liberados | null {
  const o = d as { status?: unknown; piloto?: unknown; liberados?: unknown } | null
  if (!o || o.status !== 'ok' || typeof o.piloto !== 'boolean' || !Array.isArray(o.liberados)) return null
  const lista: Liberados['liberados'] = []
  for (const x of o.liberados as Record<string, unknown>[]) { if (!x || typeof x.clienteId !== 'string') return null; lista.push({ clienteId: x.clienteId, nome: typeof x.nome === 'string' ? x.nome : null, desde: typeof x.desde === 'string' ? x.desde : '' }) }
  return { piloto: o.piloto, liberados: lista }
}
export function lerBusca(d: unknown): ClienteBusca[] | null {
  const o = d as { status?: unknown; clientes?: unknown } | null
  if (!o || o.status !== 'ok' || !Array.isArray(o.clientes)) return null
  const r: ClienteBusca[] = []
  for (const x of o.clientes as Record<string, unknown>[]) { if (!x || typeof x.clienteId !== 'string' || typeof x.nome !== 'string') return null; r.push({ clienteId: x.clienteId, nome: x.nome, liberado: x.liberado === true }) }
  return r
}

/** Quantidade de dívidas vencidas para a bolinha do menu. Falha silenciosa: sem número, a bolinha some. */
export async function contarDevendo(): Promise<number | null> {
  try {
    const { data, error } = await supabase.functions.invoke('financeiro-acoes', { body: { acao: 'devendo_contagem' } })
    const q = (data as { status?: string; quantidade?: unknown } | null)?.quantidade
    return error || (data as { status?: string } | null)?.status !== 'ok' || typeof q !== 'number' ? null : q
  } catch { return null }
}

/** Chamada genérica de leitura/ação do redesenho (A receber, Cobrança automática, DRE em série). Devolve a resposta crua. */
export async function chamarFinanceiro(corpo: Record<string, unknown>): Promise<unknown> {
  const { data, error } = await supabase.functions.invoke('financeiro-acoes', { body: corpo })
  if (error) {
    const status = (error as { context?: { status?: number } }).context?.status
    throw new Error(status === 403 ? 'Somente administrador pode usar o financeiro.' : status === 401 ? 'Entre novamente para continuar.' : 'Não foi possível concluir a ação.')
  }
  return data
}
