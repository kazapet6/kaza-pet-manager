import { confereSegredo } from '../consumidor-whatsapp-producao/handler.ts'
import { enviarMeta } from '../_shared/whatsapp-producao/transporte.ts'
import { conferirTemplate, corpoDeEnvio, type TemplateMeta, type VinculoTemplate } from '../_shared/whatsapp-eventos/templates.ts'

const supabase = 'https://fdnjhnzigveoypdkdwkq.supabase.co'
const graph = 'https://graph.facebook.com/v27.0'
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const metaId = /^[0-9]{5,32}$/
const numero = /^55[1-9][0-9]([2-9][0-9]{7}|9[0-9]{8})$/
type Env = { get(chave: string): string | undefined }
type Preparado = VinculoTemplate & { reserva: string; to: string; snapshot: Record<string, unknown>; prova: string }
const json = (estado: string, status = 200) => Response.json({ estado }, { status })

export function criarConsumidorEventos(env: Env, requisitar = fetch) {
  const ativo = () => env.get('WHATSAPP_OUTBOX_EVENTOS_ATIVO') === 'true'
  return async (req: Request) => {
    if (req.method !== 'POST') return json('METODO', 405)
    const segredo = env.get('WHATSAPP_OUTBOX_EVENTOS_SEGREDO') ?? ''
    const recebido = req.headers.get('x-whatsapp-worker-secret') ?? ''
    const service = env.get('SUPABASE_SERVICE_ROLE_KEY')
    const token = env.get('WHATSAPP_PRODUCAO_META_TOKEN')
    const scope = {
      p_empresa: env.get('WHATSAPP_PRODUCAO_EMPRESA') ?? '',
      p_unidade: env.get('WHATSAPP_PRODUCAO_UNIDADE') ?? '',
      p_waba: env.get('WHATSAPP_PRODUCAO_WABA_ID') ?? '',
      p_phone: env.get('WHATSAPP_PRODUCAO_PHONE_NUMBER_ID') ?? '',
    }
    if (!ativo() || env.get('SUPABASE_URL') !== supabase || !service || !token || segredo.length < 32 ||
      !uuid.test(scope.p_empresa) || !uuid.test(scope.p_unidade) ||
      !metaId.test(scope.p_waba) || !metaId.test(scope.p_phone)) return json('INDISPONIVEL', 503)
    if (recebido.length > 256 || !await confereSegredo(recebido, segredo)) return json('NAO_AUTORIZADO', 403)

    async function rpc(acao: string, reserva?: string, valor?: string | null) {
      const r = await requisitar(supabase + '/rest/v1/rpc/mensageria_outbox_transicao', {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(8000),
        headers: { apikey: service!, Authorization: 'Bearer ' + service, 'Content-Type': 'application/json' },
        body: JSON.stringify({ ...scope, p_acao: acao, p_reserva: reserva, p_wamid: valor }),
      })
      if (!r.ok) throw new Error('RPC_INDISPONIVEL')
      return r.json()
    }

    try {
      await rpc('recuperar')
      await rpc('reconciliar')
      const reserva = (await rpc('reservar'))?.reserva
      if (!reserva) return json('SEM_EVENTO')
      if (!uuid.test(reserva)) return json('RESERVA_INVALIDA', 502)
      const preparo: Preparado | null = await rpc('preparar', reserva)
      if (!preparo) return json('BLOQUEADA')
      if (!numero.test(preparo.to) || !metaId.test(preparo.id)) {
        await rpc('bloquear', reserva)
        return json('BLOQUEADA')
      }

      let modelos: TemplateMeta[]
      try {
        const url = new URL(graph + '/' + scope.p_waba + '/message_templates')
        url.searchParams.set('name', preparo.nome)
        url.searchParams.set('fields', 'id,name,language,status,category,parameter_format,components')
        const r = await requisitar(url.href, {
          redirect: 'error', signal: AbortSignal.timeout(8000), headers: { Authorization: 'Bearer ' + token },
        })
        if (!r.ok) throw new Error('META_INDISPONIVEL')
        modelos = (await r.json()).data
      } catch {
        await rpc('liberar', reserva)
        return json('CONSULTA_META_INDISPONIVEL', 502)
      }
      if (!Array.isArray(modelos) || !modelos.some(meta => conferirTemplate(meta, preparo))) {
        await rpc('bloquear', reserva)
        return json('TEMPLATE_INCOMPATIVEL')
      }

      let corpo
      try {
        corpo = corpoDeEnvio(preparo, preparo.snapshot, preparo.to, reserva)
      } catch {
        await rpc('bloquear', reserva)
        return json('TAG_SEM_DADOS')
      }
      if (!ativo()) {
        await rpc('liberar', reserva)
        return json('INDISPONIVEL', 503)
      }
      const autorizado = await rpc('autorizar', reserva, preparo.prova)
      if (!autorizado) return json('BLOQUEADA')
      if (!ativo()) {
        await rpc('recusada', reserva)
        return json('INDISPONIVEL', 503)
      }
      const resultado = await enviarMeta(graph + '/' + scope.p_phone + '/messages', token, corpo, requisitar)
      await rpc(resultado.estado, reserva, resultado.wamid)
      return json(resultado.estado)
    } catch {
      // Após a transição para despachando, a expiração recupera como incerta.
      return json('CICLO_INDISPONIVEL', 502)
    }
  }
}
