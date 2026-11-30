type JsonObject = Record<string, unknown>

export type WhatsAppWebhookEvent =
  | { kind: 'status'; status: 'sent' | 'delivered' | 'read' | 'failed'; messageId?: string; occurredAt?: string; raw: JsonObject }
  | { kind: 'message'; messageId?: string; messageType?: string; occurredAt?: string; raw: JsonObject }

export type WebhookParseResult = {
  accepted: boolean
  events: readonly WhatsAppWebhookEvent[]
  reason?: 'invalid_root' | 'unsupported_object' | 'no_supported_events'
}

export type ItemPersistenciaWebhook = {
  dedupe_key: string
  tipo: 'status' | 'mensagem_inbound'
  mensagem_externa_id?: string
  status_meta?: 'sent' | 'delivered' | 'read' | 'failed'
  tipo_mensagem?: string
  ocorrido_at?: string
}

export type EntradaPersistenciaWebhook = {
  payloadSha256: string
  payload: JsonObject
  classificacao: 'processavel' | 'irrelevante' | 'nao_suportado'
  itens: readonly ItemPersistenciaWebhook[]
}

type VerifyToken = () => string | undefined
type AppSecret = () => string | undefined
export type PersistirWebhook = (entrada: EntradaPersistenciaWebhook) => Promise<unknown>
export type CodigoOperacional =
  | 'SIGNATURE_HEADER_MISSING'
  | 'SIGNATURE_FORMAT_INVALID'
  | 'APP_SECRET_MISSING'
  | 'SIGNATURE_MISMATCH'
  | 'SIGNATURE_OK'
  | 'BODY_TOO_LARGE'
  | 'PERSISTENCE_OK'
  | 'PERSISTENCE_ERROR'
type RegistrarOperacao = (codigo: CodigoOperacional) => void

const STATUS_ACCEPTED = new Set(['sent', 'delivered', 'read', 'failed'])
export const MAX_WEBHOOK_BODY_BYTES = 1024 * 1024
export const MAX_WEBHOOK_DRAIN_BYTES = 2 * 1024 * 1024
export const WEBHOOK_DRAIN_TIMEOUT_MS = 500

export type ResultadoDrenagem = 'eof' | 'limite' | 'timeout' | 'erro'
type OpcoesDrenagem = { maxBytes?: number; timeoutMs?: number }
type OpcoesWebhook = OpcoesDrenagem & { wabaTesteId?: string }

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8' },
  })
}

function text(status: number, body: string): Response {
  return new Response(body, { status, headers: { 'content-type': 'text/plain; charset=utf-8' } })
}

function object(value: unknown): value is JsonObject {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

function stringValue(value: unknown): string | undefined {
  return typeof value === 'string' && value.length > 0 ? value : undefined
}

function timestampMeta(value: unknown): string | undefined {
  const raw = stringValue(value)
  if (!raw || !/^\d+$/.test(raw)) return undefined
  const date = new Date(Number(raw) * 1000)
  return Number.isNaN(date.getTime()) ? undefined : date.toISOString()
}

function assinaturaHex(value: string | null): Uint8Array | null {
  if (!value || !/^sha256=[0-9a-f]{64}$/i.test(value)) return null
  const bytes = new Uint8Array(32)
  for (let indice = 0; indice < bytes.length; indice += 1) bytes[indice] = Number.parseInt(value.slice(7 + indice * 2, 9 + indice * 2), 16)
  return bytes
}

function contentLengthExcedeLimite(value: string | null): boolean {
  if (!value || !/^\d+$/.test(value)) return false
  return BigInt(value) > BigInt(MAX_WEBHOOK_BODY_BYTES)
}

function cancelarLeitura(reader: ReadableStreamDefaultReader<Uint8Array>, motivo: string): void {
  try {
    void reader.cancel(motivo).catch(() => undefined)
  } catch {
    // O request ja e invalido; falha de cancelamento nao muda o 413.
  }
}

async function drenarReaderControlado(
  reader: ReadableStreamDefaultReader<Uint8Array>,
  opcoes: OpcoesDrenagem = {},
): Promise<ResultadoDrenagem> {
  const maxBytes = opcoes.maxBytes ?? MAX_WEBHOOK_DRAIN_BYTES
  const timeoutMs = opcoes.timeoutMs ?? WEBHOOK_DRAIN_TIMEOUT_MS
  const expirou = Symbol('DRAIN_TIMEOUT')
  let timer: ReturnType<typeof setTimeout> | undefined
  const timeout = new Promise<typeof expirou>((resolve) => {
    timer = setTimeout(() => resolve(expirou), timeoutMs)
  })
  let descartados = 0

  try {
    while (descartados < maxBytes) {
      const leitura = reader.read()
      const resultado = await Promise.race([leitura, timeout])
      if (resultado === expirou) {
        leitura.catch(() => undefined)
        cancelarLeitura(reader, 'BODY_TOO_LARGE_DRAIN_TIMEOUT')
        return 'timeout'
      }
      if (resultado.done) return 'eof'
      descartados += resultado.value.byteLength
      if (descartados >= maxBytes) {
        cancelarLeitura(reader, 'BODY_TOO_LARGE_DRAIN_LIMIT')
        return 'limite'
      }
    }
    cancelarLeitura(reader, 'BODY_TOO_LARGE_DRAIN_LIMIT')
    return 'limite'
  } catch {
    cancelarLeitura(reader, 'BODY_TOO_LARGE_DRAIN_ERROR')
    return 'erro'
  } finally {
    if (timer !== undefined) clearTimeout(timer)
  }
}

export async function descartarCorpoExcedente(
  body: ReadableStream<Uint8Array> | null,
  opcoes: OpcoesDrenagem = {},
): Promise<ResultadoDrenagem> {
  if (!body) return 'eof'
  const reader = body.getReader()
  try {
    return await drenarReaderControlado(reader, opcoes)
  } finally {
    try {
      reader.releaseLock()
    } catch {
      // Um read pendente cancelado pode manter o lock ate o runtime concluir o cancelamento.
    }
  }
}

async function lerCorpoLimitado(request: Request, opcoesDrenagem: OpcoesDrenagem): Promise<ArrayBuffer | null> {
  if (!request.body) return new ArrayBuffer(0)
  const reader = request.body.getReader()
  const chunks: Uint8Array[] = []
  let total = 0
  try {
    while (true) {
      const { done, value } = await reader.read()
      if (done) break
      if (total + value.byteLength > MAX_WEBHOOK_BODY_BYTES) {
        await drenarReaderControlado(reader, opcoesDrenagem)
        return null
      }
      chunks.push(value)
      total += value.byteLength
    }
  } finally {
    try {
      reader.releaseLock()
    } catch {
      // O cancelamento por timeout pode concluir de forma assincrona no runtime.
    }
  }

  const body = new Uint8Array(total)
  let offset = 0
  for (const chunk of chunks) {
    body.set(chunk, offset)
    offset += chunk.byteLength
  }
  return body.buffer
}

function compararConstantTime(esquerda: Uint8Array, direita: Uint8Array): boolean {
  if (esquerda.length !== direita.length) return false
  let diferenca = 0
  for (let indice = 0; indice < esquerda.length; indice += 1) diferenca |= esquerda[indice] ^ direita[indice]
  return diferenca === 0
}

function hex(bytes: Uint8Array): string {
  return [...bytes].map((byte) => byte.toString(16).padStart(2, '0')).join('')
}

async function sha256(value: ArrayBuffer | string): Promise<string> {
  const bytes = typeof value === 'string' ? new TextEncoder().encode(value) : value
  return hex(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)))
}

function jsonCanonico(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(jsonCanonico).join(',')}]`
  if (object(value)) return `{${Object.keys(value).sort().map((key) => `${JSON.stringify(key)}:${jsonCanonico(value[key])}`).join(',')}}`
  return JSON.stringify(value) ?? 'null'
}

export async function classificarAssinaturaMeta(corpoBruto: ArrayBuffer, assinaturaRecebida: string | null, appSecret: string | undefined): Promise<CodigoOperacional> {
  if (!assinaturaRecebida) return 'SIGNATURE_HEADER_MISSING'
  const recebida = assinaturaHex(assinaturaRecebida)
  if (!recebida) return 'SIGNATURE_FORMAT_INVALID'
  if (!appSecret) return 'APP_SECRET_MISSING'
  const chave = await crypto.subtle.importKey('raw', new TextEncoder().encode(appSecret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'])
  const calculada = new Uint8Array(await crypto.subtle.sign('HMAC', chave, corpoBruto))
  return compararConstantTime(calculada, recebida) ? 'SIGNATURE_OK' : 'SIGNATURE_MISMATCH'
}

function entries(body: JsonObject): JsonObject[] {
  return Array.isArray(body.entry) ? body.entry.filter(object) : []
}

export function parseWhatsAppWebhook(body: unknown): WebhookParseResult {
  if (!object(body)) return { accepted: false, events: [], reason: 'invalid_root' }
  if (body.object !== 'whatsapp_business_account') return { accepted: true, events: [], reason: 'unsupported_object' }

  const events: WhatsAppWebhookEvent[] = []
  for (const entry of entries(body)) {
    const changes = Array.isArray(entry.changes) ? entry.changes.filter(object) : []
    for (const change of changes) {
      if (change.field !== 'messages') continue
      const value = object(change.value) ? change.value : {}
      const statuses = Array.isArray(value.statuses) ? value.statuses.filter(object) : []
      for (const status of statuses) {
        const code = stringValue(status.status)
        if (code && STATUS_ACCEPTED.has(code)) {
          events.push({
            kind: 'status',
            status: code as 'sent' | 'delivered' | 'read' | 'failed',
            messageId: stringValue(status.id),
            occurredAt: timestampMeta(status.timestamp),
            raw: status,
          })
        }
      }
      const messages = Array.isArray(value.messages) ? value.messages.filter(object) : []
      for (const message of messages) {
        events.push({
          kind: 'message',
          messageId: stringValue(message.id),
          messageType: stringValue(message.type),
          occurredAt: timestampMeta(message.timestamp),
          raw: message,
        })
      }
    }
  }

  return events.length > 0 ? { accepted: true, events } : { accepted: true, events: [], reason: 'no_supported_events' }
}

async function itemPersistencia(event: WhatsAppWebhookEvent): Promise<ItemPersistenciaWebhook> {
  if (event.kind === 'message') {
    return {
      dedupe_key: event.messageId ? `message:${event.messageId}` : `message:sha256:${await sha256(jsonCanonico(event.raw))}`,
      tipo: 'mensagem_inbound',
      mensagem_externa_id: event.messageId,
      tipo_mensagem: event.messageType,
      ocorrido_at: event.occurredAt,
    }
  }

  return {
    dedupe_key: event.messageId
      ? `status:${event.messageId}:${event.status}:${event.occurredAt ?? 'sem-timestamp'}`
      : `status:sha256:${await sha256(jsonCanonico(event.raw))}`,
    tipo: 'status',
    mensagem_externa_id: event.messageId,
    status_meta: event.status,
    ocorrido_at: event.occurredAt,
  }
}

export function criarHandlerWebhookWhatsApp(
  getVerifyToken: VerifyToken,
  getAppSecret: AppSecret,
  persistirWebhook: PersistirWebhook,
  registrarOperacao: RegistrarOperacao = (codigo) => console.info({ evento: 'webhook_whatsapp', codigo }),
  opcoes: OpcoesWebhook = {},
) {
  return async (request: Request): Promise<Response> => {
    if (request.method === 'GET') {
      const url = new URL(request.url)
      const mode = url.searchParams.get('hub.mode')
      const token = url.searchParams.get('hub.verify_token')
      const challenge = url.searchParams.get('hub.challenge')
      const expected = getVerifyToken()
      if (!expected || mode !== 'subscribe' || !token || token !== expected || !challenge) return text(token && token !== expected ? 403 : 400, token && token !== expected ? 'Forbidden' : 'Bad Request')
      return text(200, challenge)
    }

    if (request.method !== 'POST') return json(405, { status: 'rejeitado', codigo: 'METODO_NAO_PERMITIDO' })
    if (!request.headers.get('content-type')?.toLowerCase().includes('application/json')) return json(415, { status: 'rejeitado', codigo: 'CONTENT_TYPE_INVALIDO' })

    const assinaturaRecebida = request.headers.get('x-hub-signature-256')
    if (!assinaturaRecebida) {
      registrarOperacao('SIGNATURE_HEADER_MISSING')
      return json(401, { status: 'rejeitado', codigo: 'ASSINATURA_INVALIDA' })
    }
    if (!assinaturaHex(assinaturaRecebida)) {
      registrarOperacao('SIGNATURE_FORMAT_INVALID')
      return json(401, { status: 'rejeitado', codigo: 'ASSINATURA_INVALIDA' })
    }
    if (contentLengthExcedeLimite(request.headers.get('content-length'))) {
      await descartarCorpoExcedente(request.body, opcoes)
      registrarOperacao('BODY_TOO_LARGE')
      return json(413, { status: 'rejeitado', codigo: 'PAYLOAD_MUITO_GRANDE' })
    }

    const corpoBruto = await lerCorpoLimitado(request, opcoes)
    if (!corpoBruto) {
      registrarOperacao('BODY_TOO_LARGE')
      return json(413, { status: 'rejeitado', codigo: 'PAYLOAD_MUITO_GRANDE' })
    }

    const resultadoAssinatura = await classificarAssinaturaMeta(corpoBruto, assinaturaRecebida, getAppSecret())
    if (resultadoAssinatura !== 'SIGNATURE_OK') {
      registrarOperacao(resultadoAssinatura)
      return json(401, { status: 'rejeitado', codigo: 'ASSINATURA_INVALIDA' })
    }

    let body: unknown
    try {
      body = JSON.parse(new TextDecoder().decode(corpoBruto))
    } catch {
      registrarOperacao(resultadoAssinatura)
      return json(400, { status: 'rejeitado', codigo: 'JSON_INVALIDO' })
    }

    if (opcoes.wabaTesteId && object(body) && body.object === 'whatsapp_business_account' && Array.isArray(body.entry)) {
      const entradas = body.entry.filter((entry: unknown) => (
        !object(entry) ||
        (entry.id !== opcoes.wabaTesteId &&
          !(typeof entry.id === 'number' && Number.isSafeInteger(entry.id) && String(entry.id) === opcoes.wabaTesteId))
      ))
      if (entradas.length !== body.entry.length) {
        if (!entradas.some(object)) return json(200, { status: 'aceito', eventos_reconhecidos: 0 })
        body = { ...body, entry: entradas }
      }
    }

    registrarOperacao(resultadoAssinatura)
    const parsed = parseWhatsAppWebhook(body)
    if (!parsed.accepted || !object(body)) return json(400, { status: 'rejeitado', codigo: 'PAYLOAD_INVALIDO' })

    const classificacao = parsed.reason === 'unsupported_object'
      ? 'nao_suportado'
      : parsed.events.length > 0 ? 'processavel' : 'irrelevante'
    const itens = await Promise.all(parsed.events.map(itemPersistencia))

    try {
      await persistirWebhook({
        payloadSha256: await sha256(corpoBruto),
        payload: body,
        classificacao,
        itens,
      })
      registrarOperacao('PERSISTENCE_OK')
    } catch {
      registrarOperacao('PERSISTENCE_ERROR')
      return json(503, { status: 'rejeitado', codigo: 'PERSISTENCIA_INDISPONIVEL' })
    }

    return json(200, { status: 'aceito', eventos_reconhecidos: parsed.events.length })
  }
}
