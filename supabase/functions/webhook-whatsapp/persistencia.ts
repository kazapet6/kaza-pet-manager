import type { EntradaPersistenciaWebhook, PersistirWebhook } from './handler.ts'

type Fetch = typeof fetch
export const RPC_TIMEOUT_MS = 5_000

export function criarPersistenciaSupabase(supabaseUrl: string, serviceRoleKey: string, fetchImpl: Fetch = fetch): PersistirWebhook {
  const endpoint = `${supabaseUrl.replace(/\/$/, '')}/rest/v1/rpc/mensageria_persistir_webhook_meta`

  return async (entrada: EntradaPersistenciaWebhook): Promise<unknown> => {
    const response = await fetchImpl(endpoint, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        apikey: serviceRoleKey,
        authorization: `Bearer ${serviceRoleKey}`,
      },
      body: JSON.stringify({
        p_payload_sha256: entrada.payloadSha256,
        p_payload: entrada.payload,
        p_classificacao: entrada.classificacao,
        p_itens: entrada.itens,
      }),
      signal: AbortSignal.timeout(RPC_TIMEOUT_MS),
    })

    if (!response.ok) throw new Error(`PERSISTENCIA_WEBHOOK_HTTP_${response.status}`)
    return response.json()
  }
}
