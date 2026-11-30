import { montarCobrancaMeta } from '../_shared/whatsapp-producao/cobranca.ts'
import { prepararConviteProducao, NOME_TEMPLATE_CONFIRMACAO } from '../_shared/whatsapp-producao/convite.ts'
import { enviarMeta, type ResultadoMeta } from '../_shared/whatsapp-producao/transporte.ts'
import { confereSegredo } from '../consumidor-whatsapp-producao/handler.ts'

const supabase = 'https://fdnjhnzigveoypdkdwkq.supabase.co'
const graph = 'https://graph.facebook.com/v27.0'
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const metaId = /^[0-9]{5,32}$/

export function criarEnvioProducao(env: { get(nome: string): string | undefined }, requisitar = fetch) {
  const segredo = env.get('WHATSAPP_ENVIO_PRODUCAO_SEGREDO') ?? ''
  const service = env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
  const empresa = env.get('WHATSAPP_PRODUCAO_EMPRESA') ?? ''
  const unidade = env.get('WHATSAPP_PRODUCAO_UNIDADE') ?? ''
  const waba = env.get('WHATSAPP_PRODUCAO_WABA_ID') ?? ''
  const phone = env.get('WHATSAPP_PRODUCAO_PHONE_NUMBER_ID') ?? ''
  const token = env.get('WHATSAPP_PRODUCAO_META_TOKEN') ?? ''
  const destino = env.get('WHATSAPP_PRODUCAO_TESTE_E164') ?? ''
  const escopo = { p_empresa: empresa, p_unidade: unidade }

  async function rpc(nome: string, dados: object) {
    const resposta = await requisitar(supabase + '/rest/v1/rpc/' + nome, {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(8000),
      headers: { apikey: service, Authorization: 'Bearer ' + service, 'Content-Type': 'application/json' },
      body: JSON.stringify({ ...escopo, ...dados }),
    })
    if (!resposta.ok) throw new Error('RPC_INDISPONIVEL')
    return await resposta.json()
  }

  async function consultarMeta(rota: string) {
    const resposta = await requisitar(graph + rota, {
      redirect: 'error', signal: AbortSignal.timeout(8000), headers: { Authorization: 'Bearer ' + token },
    })
    if (!resposta.ok) throw new Error('META_INDISPONIVEL')
    return (await resposta.json()).data
  }

  return async (req: Request) => {
    const ativo = () => env.get('WHATSAPP_ENVIO_PRODUCAO_PILOTO') === 'true' &&
      Date.parse(env.get('WHATSAPP_ENVIO_PRODUCAO_EXPIRA_EM') ?? '') > Date.now()
    if (!ativo() || env.get('SUPABASE_URL') !== supabase || !service || !token ||
      segredo.length < 32 || !uuid.test(empresa) || !uuid.test(unidade) ||
      !metaId.test(waba) || !metaId.test(phone) || !/^\+55[1-9][0-9]{9,10}$/.test(destino)) {
      return Response.json({ codigo: 'INDISPONIVEL' }, { status: 503 })
    }
    if (req.method !== 'POST') return Response.json({ codigo: 'METODO' }, { status: 405 })
    const recebido = req.headers.get('x-whatsapp-worker-secret') ?? ''
    if (recebido.length > 256 || !await confereSegredo(recebido, segredo)) {
      return Response.json({ codigo: 'NAO_AUTORIZADO' }, { status: 403 })
    }
    try {
      const telefones = await consultarMeta('/' + waba + '/phone_numbers?fields=id&limit=100')
      if (!Array.isArray(telefones) || !telefones.some(t => t?.id === phone)) {
        return Response.json({ codigo: 'WABA_PHONE_INCOMPATIVEIS' }, { status: 409 })
      }
      const modelos = await consultarMeta('/' + waba + '/message_templates?name=' +
        NOME_TEMPLATE_CONFIRMACAO + '&fields=name,language,category,status,components')
      const modelo = Array.isArray(modelos) && modelos.find(m => m?.name === NOME_TEMPLATE_CONFIRMACAO && m?.language === 'pt_BR')
      if (!modelo) return Response.json({ codigo: 'TEMPLATE_INDISPONIVEL' }, { status: 409 })
      await rpc('mensageria_recuperar_whatsapp_producao', {})
      await rpc('mensageria_programar_lembretes_producao', { p_waba: waba, p_phone: phone, p_destino: destino.slice(1) })
      const cobrancaAtiva = () => ativo() && env.get('WHATSAPP_COBRANCA_PRODUCAO_PILOTO') === 'true'
      if (cobrancaAtiva()) {
        await rpc('mensageria_enfileirar_cobranca_producao', { p_waba: waba, p_phone: phone, p_destino: destino.slice(1) })
      }
      const registro = await rpc('mensageria_reservar_whatsapp_producao', { p_waba: waba, p_phone: phone, p_destino: destino.slice(1) })
      if (!registro) return Response.json({ estado: 'vazio' })
      let resultado: ResultadoMeta = { estado: 'recusada', wamid: null }
      const envio = registro.envio
      if (envio?.kind === 'confirmacao') {
        const tokens = await rpc('mensageria_tokens_convite_producao', { p_reserva: registro.reserva })
        Object.assign(envio, tokens)
      }
      if (ativo() && envio?.to === destino.slice(1) && envio.kind === 'confirmacao') {
        let corpo: Record<string, unknown> | undefined
        try {
          // Os payloads duráveis são emitidos pelo produtor autorizado e vinculados à reserva.
          const convite = await prepararConviteProducao(modelo, destino, destino, envio.valores)
          const botoes = convite.corpoApi.template.components.filter(c => c.type === 'button')
          if (!/^KPAG1_[0-9a-f-]{36}$/i.test(envio.confirmar) || !/^KPAG1_[0-9a-f-]{36}$/i.test(envio.remarcar) ||
            envio.confirmar === envio.remarcar) throw new Error('CONVITE_INVALIDO')
          botoes[0].parameters[0].payload = envio.confirmar
          botoes[1].parameters[0].payload = envio.remarcar
          corpo = { ...convite.corpoApi, biz_opaque_callback_data: registro.reserva }
        } catch (erro) {
          // Diagnóstico por lista fechada: jamais registrar texto arbitrário, tokens ou dados de clientes.
          const motivo = erro instanceof Error ? erro.message : ''
          const permitidos = ['TEMPLATE_OFICIAL_INCOMPATIVEL','DESTINATARIO_NAO_AUTORIZADO','TEMPLATE_INVALIDO','PARAMETROS_INVALIDOS','ENTROPIA_INSUFICIENTE','CONVITE_INVALIDO']
          console.warn('WA_PILOTO_PRE_POST', permitidos.includes(motivo) ? motivo : 'MONTAGEM_INVALIDA')
        }
        if (corpo && ativo()) resultado = await enviarMeta(graph + '/' + phone + '/messages', token, corpo, requisitar)
        else if (corpo) console.warn('WA_PILOTO_PRE_POST', 'JANELA_EXPIRADA')
      }
      if (ativo() && envio?.kind === 'agradecimento' && envio.to === destino.slice(1) &&
        typeof envio.texto === 'string' && envio.texto.trim().length > 0 && envio.texto.length <= 4096 &&
        typeof envio.contexto === 'string' && /^wamid\.[!-~]{4,500}$/.test(envio.contexto) &&
        Date.parse(envio.expira) > Date.now() + 15_000) {
        resultado = await enviarMeta(graph + '/' + phone + '/messages', token, {
          messaging_product: 'whatsapp', to: envio.to, type: 'text',
          context: { message_id: envio.contexto }, text: { body: envio.texto, preview_url: false },
          biz_opaque_callback_data: registro.reserva,
        }, requisitar)
      }
      if (cobrancaAtiva() && envio?.kind === 'cobranca' && envio.to === destino.slice(1) &&
        /^[a-z][a-z0-9_]{2,100}$/.test(envio.template)) {
        const templates = await consultarMeta('/' + waba + '/message_templates?name=' +
          envio.template + '&fields=name,language,category,status,components')
        const aprovado = Array.isArray(templates) && templates.find(t => t?.name === envio.template &&
          t?.status === 'APPROVED' && t?.language === 'pt_BR' && t?.category === 'UTILITY')
        if (aprovado) {
          // A consulta financeira é o último I/O antes do POST Meta.
          const atual = await rpc('mensageria_revalidar_cobranca_producao', { p_reserva: registro.reserva })
          if (!atual) {
            const cancelada = await rpc('mensageria_cancelar_cobranca_producao', { p_reserva: registro.reserva })
            return Response.json({ estado: cancelada === true ? 'cancelada' : 'incerta' })
          }
          const corpo = atual.template === envio.template &&
            montarCobrancaMeta(aprovado, atual.template, atual.modelo, atual.variaveis, envio.to)
          if (corpo && cobrancaAtiva()) resultado = await enviarMeta(graph + '/' + phone + '/messages', token,
            { ...corpo, biz_opaque_callback_data: registro.reserva }, requisitar)
        }
      }
      const salvo = await rpc('mensageria_finalizar_whatsapp_producao', {
        p_reserva: registro.reserva, p_resultado: resultado.estado, p_wamid: resultado.wamid,
      })
      return Response.json({ estado: salvo === true ? resultado.estado : 'incerta' })
    } catch {
      return Response.json({ codigo: 'DESPACHO_INDISPONIVEL' }, { status: 502 })
    }
  }
}
