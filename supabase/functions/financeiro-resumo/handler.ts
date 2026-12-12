import { ehAdministrador } from '../_shared/contrato-acoes-admin.ts'
type Usuario = { id: string; app_metadata?: Record<string, unknown> }
type Deps = { validarToken(t: string): Promise<Usuario | null>; resumir(inicio: string, fim: string): Promise<Record<string, unknown>> }
const DATA = /^\d{4}-\d{2}-\d{2}$/

/** Datas válidas no calendário (ex.: recusa 2026-02-31). */
export function dataValida(v: unknown): v is string {
  if (typeof v !== 'string' || !DATA.test(v)) return false
  const d = new Date(v + 'T00:00:00Z')
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v
}

// Somente leitura. Só administrador vê o financeiro; o banco só aceita chamada do serviço.
export function criarHandlerFinanceiro(d: Deps, origens: ReadonlySet<string>) {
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
      if (!ehAdministrador(user.app_metadata)) return json(403, { mensagem: 'Somente administrador pode ver o financeiro.' }, cors)
      let body: unknown
      try { body = await req.json() } catch { return json(400, { status: 'invalido', mensagem: 'JSON inválido.' }, cors) }
      const b = (body ?? {}) as Record<string, unknown>
      if (!dataValida(b.inicio) || !dataValida(b.fim) || b.fim < b.inicio) return json(400, { status: 'invalido', codigo: 'PERIODO_INVALIDO', mensagem: 'Período inválido.' }, cors)
      return json(200, await d.resumir(b.inicio, b.fim), cors)
    } catch {
      return json(500, { status: 'erro', mensagem: 'Não foi possível carregar o financeiro.' }, cors)
    }
  }
}
function json(status: number, body: unknown, headers: Record<string, string> = {}) { return new Response(JSON.stringify(body), { status, headers: { ...headers, 'content-type': 'application/json; charset=utf-8' } }) }
