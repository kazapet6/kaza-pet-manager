import { administrarModeloMeta } from './modelosEditoriais.ts'
import { montarSubmissaoModelo } from '../_shared/whatsapp-eventos/modelosParaRevisao.ts'

const projeto = 'https://fdnjhnzigveoypdkdwkq.supabase.co'
const origemComercial = 'https://app.kazapetcare.com.br'
const graph = 'https://graph.facebook.com/v27.0'
type Env = { get(chave: string): string | undefined }
type Unidade = { empresa_id: string; unidade_id: string }

export function criarConsultaTemplates(env: Env, requisitar = fetch) {
  return async (req: Request) => {
    if (req.headers.get('origin') !== origemComercial) return Response.json({ erro: 'ORIGEM_INVALIDA' }, { status: 403 })
    const cors = {
      'Access-Control-Allow-Origin': origemComercial, Vary: 'Origin',
      'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
      'Access-Control-Allow-Methods': 'POST, OPTIONS', 'Cache-Control': 'no-store',
    }
    const resposta = (data: object, status = 200) => Response.json(data, { status, headers: cors })
    if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors })
    if (req.method !== 'POST') return resposta({ erro: 'METODO' }, 405)
    const anon = env.get('SUPABASE_ANON_KEY')
    const token = env.get('WHATSAPP_PRODUCAO_META_TOKEN')
    const waba = env.get('WHATSAPP_PRODUCAO_WABA_ID') ?? ''
    const empresa = env.get('WHATSAPP_PRODUCAO_EMPRESA')
    const unidade = env.get('WHATSAPP_PRODUCAO_UNIDADE')
    const jwt = req.headers.get('authorization') ?? ''
    if (env.get('SUPABASE_URL') !== projeto || !anon || !token || !empresa || !unidade || !/^[0-9]{5,32}$/.test(waba)) {
      return resposta({ erro: 'INDISPONIVEL' }, 503)
    }
    if (jwt.length > 8192 || !/^Bearer [A-Za-z0-9._-]+$/i.test(jwt)) return resposta({ erro: 'SESSAO' }, 401)
    try {
      const entrada = await req.text()
      if (entrada.length > 4096) return resposta({ erro: 'DADOS_INVALIDOS' }, 400)
      const escopo = JSON.parse(entrada)
      if (!escopo || escopo.empresa !== empresa || escopo.unidade !== unidade ||
        (escopo.pagina !== undefined && (typeof escopo.pagina !== 'string' || !/^[A-Za-z0-9_+=/-]{1,1024}$/.test(escopo.pagina)))) {
        return resposta({ erro: 'ESCOPO_INVALIDO' }, 400)
      }
      const unidades = await requisitar(projeto + '/rest/v1/rpc/mensageria_editor_unidades_producao', {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(8000),
        headers: { apikey: anon, Authorization: jwt, 'Content-Type': 'application/json' }, body: '{}',
      })
      if (!unidades.ok) return resposta({ erro: 'SESSAO' }, 401)
      const lista = await unidades.json()
      if (!Array.isArray(lista) || !lista.some((u: Unidade) => u.empresa_id === empresa && u.unidade_id === unidade)) {
        return resposta({ erro: 'SEM_PERMISSAO' }, 403)
      }
      const url = new URL(graph + '/' + waba + '/message_templates')
      const ativacaoHabilitada = env.get('WHATSAPP_OUTBOX_EVENTOS_ATIVO') === 'true' &&
        env.get('WHATSAPP_OUTBOX_EVENTOS_LIBERAR_ADMIN') === 'true'
      if (escopo.acao === 'status_ativacao') return resposta({ habilitada: ativacaoHabilitada })
      if (escopo.acao === 'ativar' && !ativacaoHabilitada) return resposta({ erro: 'ATIVACAO_BLOQUEADA' }, 403)
      if (['submeter_versao', 'sincronizar', 'vincular', 'ativar'].includes(escopo.acao)) {
        const service = env.get('SUPABASE_SERVICE_ROLE_KEY')
        if (!service) return resposta({ erro: 'INDISPONIVEL' }, 503)
        const resultado = await administrarModeloMeta(escopo, async (nome, dados, privilegiado) => {
          const r = await requisitar(projeto + '/rest/v1/rpc/' + nome, {
            method: 'POST', redirect: 'error', signal: AbortSignal.timeout(8000),
            headers: { apikey: privilegiado ? service : anon,
              Authorization: privilegiado ? 'Bearer ' + service : jwt, 'Content-Type': 'application/json' },
            body: JSON.stringify(dados),
          })
          if (!r.ok) throw new Error('RPC_INDISPONIVEL')
          return r.json()
        }, url, token, requisitar)
        return resposta(resultado.data, resultado.status)
      }
      if (escopo.acao === 'submeter') {
        if (escopo.revisado !== true || typeof escopo.nome !== 'string') {
          return resposta({ erro: 'REVISAO_OBRIGATORIA' }, 400)
        }
        const modelo = montarSubmissaoModelo(escopo.nome)
        if (!modelo) return resposta({ erro: 'MODELO_INVALIDO' }, 400)
        const consulta = new URL(url)
        consulta.search = new URLSearchParams({ name: modelo.name, language: modelo.language, fields: 'id,name,language,status,category,parameter_format,components' }).toString()
        const headers = { Authorization: 'Bearer ' + token }
        const existente = await requisitar(consulta.href, {
          redirect: 'error', signal: AbortSignal.timeout(8000), headers,
        })
        if (!existente.ok) return resposta({ erro: 'CONSULTA_META_FALHOU' }, 502)
        const encontrados = (await existente.json()).data
        if (!Array.isArray(encontrados)) return resposta({ erro: 'CONSULTA_META_FALHOU' }, 502)
        const mesmoNome = encontrados.find(m => m.name === modelo.name && m.language === modelo.language)
        if (mesmoNome) return resposta({ existente: true, template: mesmoNome })
        const criacao = await requisitar(url.href, {
          method: 'POST', redirect: 'error', signal: AbortSignal.timeout(8000),
          headers: { ...headers, 'Content-Type': 'application/json' }, body: JSON.stringify(modelo),
        })
        if (!criacao.ok) return resposta({ erro: 'META_RECUSOU_MODELO' }, 502)
        const resultado = await criacao.json()
        if (typeof resultado.id !== 'string' || typeof resultado.status !== 'string') {
          return resposta({ erro: 'SUBMISSAO_INCERTA' }, 502)
        }
        return resposta({ template: { ...resultado, name: modelo.name, language: modelo.language } }, 201)
      }
      if (escopo.acao !== undefined && escopo.acao !== 'listar') return resposta({ erro: 'ACAO_INVALIDA' }, 400)
      url.searchParams.set('fields', 'id,name,language,status,category,parameter_format,components')
      url.searchParams.set('limit', '50')
      if (escopo.pagina) url.searchParams.set('after', escopo.pagina)
      const r = await requisitar(url.href, {
        redirect: 'error', signal: AbortSignal.timeout(8000), headers: { Authorization: 'Bearer ' + token },
      })
      if (!r.ok) return resposta({ erro: 'META_INDISPONIVEL' }, 502)
      const data = await r.json()
      if (!Array.isArray(data.data)) return resposta({ erro: 'META_INDISPONIVEL' }, 502)
      const templates = data.data.map((m: Record<string, unknown>) => ({
        id: m.id, name: m.name, language: m.language, status: m.status, category: m.category,
        parameter_format: m.parameter_format, components: m.components,
      }))
      return resposta({ templates, proxima: data.paging?.next ? data.paging?.cursors?.after ?? null : null })
    } catch {
      return resposta({ erro: 'CONSULTA_INDISPONIVEL' }, 502)
    }
  }
}
