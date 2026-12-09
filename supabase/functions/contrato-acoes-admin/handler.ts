import { ehAdministrador, lerIntencaoAcaoContrato, type IntencaoAcaoContrato, type PreviaAcaoContrato } from '../_shared/contrato-acoes-admin.ts'
type Usuario = { id: string; app_metadata?: Record<string, unknown> }
type Resposta = Record<string, unknown>
type Deps = {
  validarToken(t: string): Promise<Usuario | null>
  executar(i: IntencaoAcaoContrato, usuarioId: string): Promise<Resposta>
  previa(contratoId: string): Promise<PreviaAcaoContrato | null>
}
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

// Só administrador executa. A checagem fica aqui; o banco só aceita chamada do serviço.
export function criarHandlerAcoesContrato(d: Deps, origens: ReadonlySet<string>) {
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
      if (!ehAdministrador(user.app_metadata)) return json(403, { mensagem: 'Somente administrador pode executar esta ação.' }, cors)
      let body: unknown
      try { body = await req.json() } catch { return json(400, { status: 'invalido', codigo: 'JSON_INVALIDO', mensagem: 'JSON inválido.' }, cors) }
      const b = (body ?? {}) as Record<string, unknown>
      if (b.operacao === 'previa') {
        if (typeof b.contratoId !== 'string' || !UUID.test(b.contratoId)) return json(400, { status: 'invalido', codigo: 'INTENCAO_INVALIDA', mensagem: 'Contrato inválido.' }, cors)
        const previa = await d.previa(b.contratoId)
        return previa ? json(200, { status: 'ok', previa }, cors) : json(404, { status: 'invalido', codigo: 'CONTRATO_NAO_ENCONTRADO', mensagem: 'Contrato não encontrado.' }, cors)
      }
      const i = lerIntencaoAcaoContrato(body)
      if (!i) return json(400, { status: 'invalido', codigo: 'INTENCAO_INVALIDA', mensagem: 'Dados da ação inválidos. Confira o motivo e os campos obrigatórios.' }, cors)
      return json(200, await d.executar(i, user.id), cors)
    } catch {
      return json(500, { status: 'erro', mensagem: 'Não foi possível concluir a operação.' }, cors)
    }
  }
}
function json(status: number, body: unknown, headers: Record<string, string> = {}) { return new Response(JSON.stringify(body), { status, headers: { ...headers, 'content-type': 'application/json; charset=utf-8' } }) }
