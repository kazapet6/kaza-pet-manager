import { supabase } from '../lib/supabase.ts'
import { respostaAlterarStatusValida, respostaPreviaPuloValida, type AlterarStatusIntent } from './contrato.ts'

type IntencaoPrevia = Extract<AlterarStatusIntent, { acao: 'pular_previa' }>

/** Prévia do pulo com dia e horário escolhidos. Se o servidor ainda não conhece a prévia, lança erro (a tela usa o pulo antigo). */
export async function previaPuloBanho(intencao: IntencaoPrevia) {
  const { data: sessao, error: erroSessao } = await supabase.auth.getSession()
  if (erroSessao || !sessao.session?.access_token) throw new Error('Sessão autenticada obrigatória.')
  const { data, error } = await supabase.functions.invoke('alterar-status-atendimento', { body: intencao, headers: { Authorization: `Bearer ${sessao.session.access_token}` } })
  if (error) throw error
  if (!respostaPreviaPuloValida(data)) throw new Error('Resposta inválida da prévia do pulo.')
  return data
}

export async function alterarStatusAtendimento(intencao: AlterarStatusIntent) {
  const { data: sessao, error: erroSessao } = await supabase.auth.getSession()
  if (erroSessao || !sessao.session?.access_token) throw new Error('Sessão autenticada obrigatória.')
  const { data, error } = await supabase.functions.invoke('alterar-status-atendimento', {
    body: intencao,
    headers: { Authorization: `Bearer ${sessao.session.access_token}` },
  })
  if (error) throw error
  if (!respostaAlterarStatusValida(data)) throw new Error('Resposta inválida do backend de status.')
  return data
}
