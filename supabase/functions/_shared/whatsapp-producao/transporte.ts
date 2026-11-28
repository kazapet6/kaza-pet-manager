export type ResultadoMeta = { estado: 'aceita' | 'recusada' | 'incerta' | 'limitada'; wamid: string | null }

export async function enviarMeta(
  url: string,
  token: string,
  corpo: Record<string, unknown>,
  requisitar: typeof fetch,
): Promise<ResultadoMeta> {
  try {
    const resposta = await requisitar(url, {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(12000),
      headers: { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' },
      body: JSON.stringify(corpo),
    })
    if (resposta.status === 429) return { estado: 'limitada', wamid: null }
    if (resposta.status >= 400 && resposta.status < 500) return { estado: 'recusada', wamid: null }
    if (resposta.ok) {
      const dados = await resposta.json()
      const id: unknown = dados?.messages?.[0]?.id
      if (dados?.messaging_product === 'whatsapp' && dados?.messages?.length === 1 &&
        typeof id === 'string' && /^wamid\.[!-~]{4,500}$/.test(id)) {
        return { estado: 'aceita', wamid: id }
      }
    }
  } catch {
    // A Meta pode ter recebido a requisição. A reserva não volta à fila.
  }
  return { estado: 'incerta', wamid: null }
}
