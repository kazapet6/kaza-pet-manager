import { ehAdministrador } from '../_shared/contrato-acoes-admin.ts'
type Usuario = { id: string; email?: string; app_metadata?: Record<string, unknown> }
type Deps = {
  validarToken(token: string): Promise<Usuario | null>
  /** Reautentica com a senha digitada de novo (mesmo padrão do "Pular banho"). Nunca registrar a senha. */
  autorizarSenha(usuario: Usuario, senha: string): Promise<boolean>
  executar(rpc: string, args: Record<string, unknown>): Promise<unknown>
}
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const uuid = (v: unknown): v is string => typeof v === 'string' && UUID.test(v)

// Ações do Financeiro que ALTERAM dados: perdoar dívida (senha + creditos_admin), retomar cobrança e resolver aviso (administrador).
export function criarHandlerAcoes(d: Deps, origens: ReadonlySet<string>) {
  return async (req: Request) => {
    const origem = req.headers.get('origin'), cors: Record<string, string> = origem && origens.has(origem) ? { 'access-control-allow-origin': origem, vary: 'Origin' } : {}
    if (origem && !origens.has(origem)) return json(403, { mensagem: 'Origem não permitida.' })
    if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: { ...cors, 'access-control-allow-methods': 'POST, OPTIONS', 'access-control-allow-headers': 'authorization, content-type, apikey, x-client-info' } })
    if (req.method !== 'POST') return json(405, { mensagem: 'Método não permitido.' }, cors)
    const token = /^Bearer\s+(.+)$/i.exec(req.headers.get('authorization') ?? '')?.[1]
    if (!token) return json(401, { mensagem: 'Autenticação obrigatória.' }, cors)
    try {
      const user = await d.validarToken(token)
      if (!user) return json(401, { mensagem: 'Sessão inválida ou expirada.' }, cors)
      if (!ehAdministrador(user.app_metadata)) return json(403, { mensagem: 'Somente administrador pode usar o financeiro.' }, cors)
      let body: unknown
      try { body = await req.json() } catch { return json(400, { status: 'invalido', mensagem: 'JSON inválido.' }, cors) }
      const b = (body ?? {}) as Record<string, unknown>
      const invalido = () => json(400, { status: 'invalido', codigo: 'DADOS_INVALIDOS', mensagem: 'Dados inválidos.' }, cors)
      if (b.acao === 'perdoar') {
        if (user.app_metadata?.creditos_admin !== true) return json(403, { mensagem: 'Somente quem tem permissão de créditos pode perdoar dívida.' }, cors)
        const motivo = typeof b.motivo === 'string' ? b.motivo.trim() : ''
        if ((b.tipo !== 'pacote' && b.tipo !== 'avulso') || !uuid(b.id) || !uuid(b.chaveIdempotencia)) return invalido()
        if (motivo.length < 5 || motivo.length > 500) return json(400, { status: 'invalido', codigo: 'MOTIVO_OBRIGATORIO', mensagem: 'Informe o motivo do perdão (mínimo 5 letras).' }, cors)
        if (typeof b.senha !== 'string' || !b.senha || !(await d.autorizarSenha(user, b.senha))) {
          return json(200, { status: 'invalido', codigo: 'AUTORIZACAO_INVALIDA', mensagem: 'Senha incorreta ou sem permissão de administrador de créditos.' }, cors)
        }
        return json(200, await d.executar('financeiro_perdoar', { p_usuario: user.id, p_tipo: b.tipo, p_id: b.id, p_motivo: motivo, p_chave: b.chaveIdempotencia }), cors)
      }
      if (b.acao === 'retomar') {
        const aviso = b.avisoId ?? null, ciclo = b.cicloId ?? null, atend = b.atendimentoId ?? null
        if ([aviso, ciclo, atend].some(v => v !== null && !uuid(v)) || (aviso === null && ciclo === null && atend === null)) return invalido()
        return json(200, await d.executar('financeiro_retomar_cobranca', { p_usuario: user.id, p_aviso: aviso, p_ciclo: ciclo, p_atendimento: atend }), cors)
      }
      if (b.acao === 'resolver') {
        if (!uuid(b.avisoId)) return invalido()
        return json(200, await d.executar('financeiro_aviso_resolver', { p_usuario: user.id, p_aviso: b.avisoId }), cors)
      }
      return invalido()
    } catch {
      return json(500, { status: 'erro', mensagem: 'Não foi possível concluir a operação.' }, cors)
    }
  }
}
function json(status: number, body: unknown, headers: Record<string, string> = {}) { return new Response(JSON.stringify(body), { status, headers: { ...headers, 'content-type': 'application/json; charset=utf-8' } }) }
