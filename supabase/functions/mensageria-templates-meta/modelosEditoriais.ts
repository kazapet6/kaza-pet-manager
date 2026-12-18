import { botoesDoModelo, modelosParaRevisao } from '../_shared/whatsapp-eventos/modelosParaRevisao.ts'
import { conferirTemplate, prepararCorpoMeta, type TemplateMeta } from '../_shared/whatsapp-eventos/templates.ts'

type Rpc = (nome: string, dados: object, privilegiado?: boolean) => Promise<unknown>
type Escopo = { empresa: string; unidade: string; acao?: string; evento?: string; versao?: number;
  revisado?: boolean; botoes?: string[]; submissao?: string; metaId?: string; metaNome?: string; configuracao?: object }
type Registro = { id: string; nome: string; meta_id?: string; reservada?: boolean }

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/
const metaId = /^[0-9]{5,32}$/
const campos = 'id,name,language,status,category,parameter_format,components'
// Eventos de cobrança que podem ter botões de resposta rápida (a resposta automática nunca tem).
const eventosComBotoes = new Set(['COBRANCA_PACOTE_LEMBRETE', 'COBRANCA_PACOTE_VENCIMENTO', 'COBRANCA_DIVIDA_DIARIA'])
const quantidadeBotoesPorEvento: Record<string, number> = {
  COBRANCA_DIVIDA_DIARIA: 2,
  COBRANCA_PACOTE_LEMBRETE: 1,
  COBRANCA_PACOTE_VENCIMENTO: 1,
}
/** Cada evento aceita sua quantidade definida de rótulos (1 a 25 letras); valores divergentes são recusados. */
export function rotulosDeBotoes(evento: string | undefined, entrada: unknown): string[] | null {
  const esperados = quantidadeBotoesPorEvento[evento ?? ''] ?? 0
  if (entrada === undefined || entrada === null) return esperados === 0 ? [] : null
  if (!Array.isArray(entrada) || entrada.length > 3) return null
  if (entrada.length !== esperados || !entrada.every(b => typeof b === 'string' && b.trim().length >= 1 && b.trim().length <= 25)) return null
  if (entrada.length && !eventosComBotoes.has(evento ?? '')) return null
  return entrada.map(b => (b as string).trim())
}
const estados = new Set(['APPROVED','IN_APPEAL','PENDING','REJECTED','PENDING_DELETION','DELETED',
  'DISABLED','PAUSED','LIMIT_EXCEEDED','ARCHIVED'])

export async function administrarModeloMeta(
  entrada: Escopo, rpc: Rpc, colecao: URL, token: string, requisitar = fetch,
) {
  const filtro = { p_empresa: entrada.empresa, p_unidade: entrada.unidade }
  const baseGravar = { ...filtro, p_waba: colecao.pathname.split('/').at(-2) }
  const gravar = (p_acao: string, dados: object = {}) =>
    rpc('mensageria_modelos_meta_gravar', { ...baseGravar, p_acao, ...dados }, true)
  const auth = { Authorization: 'Bearer ' + token }
  const responder = (data: object, status = 200) => ({ data, status })

  async function lerPorNome(nome: string) {
    const url = new URL(colecao)
    url.search = new URLSearchParams({ name: nome, language: 'pt_BR', fields: campos }).toString()
    const r = await requisitar(url.href, { headers: auth, redirect: 'error', signal: AbortSignal.timeout(8000) })
    if (!r.ok) throw new Error('META_INDISPONIVEL')
    const dado = (await r.json()).data
    if (!Array.isArray(dado)) throw new Error('META_INDISPONIVEL')
    return dado.find((m: TemplateMeta) => m.name === nome && m.language === 'pt_BR')
  }

  async function observar(registro: Registro, id: unknown, status: string) {
    const estado = estados.has(status) || ['RECUSADO','INCERTO'].includes(status) ? status : 'UNKNOWN'
    const visto = await gravar('observar', {
      p_submissao: registro.id, p_meta_id: typeof id === 'string' && metaId.test(id) ? id : null,
      p_estado: estado,
    })
    if (!visto) throw new Error('HISTORICO_INDISPONIVEL')
    return visto
  }

  if (entrada.acao === 'sincronizar') {
    if (!uuid.test(entrada.submissao ?? '')) return responder({ erro: 'SUBMISSAO_INVALIDA' }, 400)
    const registro = await gravar('consultar', { p_submissao: entrada.submissao }) as Registro | null
    if (!registro) return responder({ erro: 'SUBMISSAO_INVALIDA' }, 404)
    const encontrado = await lerPorNome(registro.nome)
    if (!encontrado) return responder({ pendente: true })
    if (!metaId.test(encontrado.id)) throw new Error('META_INDISPONIVEL')
    return responder({ submissao: await observar(registro, encontrado.id, encontrado.status) })
  }
  if (!/^[A-Z][A-Z0-9_]{1,80}$/.test(entrada.evento ?? '') ||
    !Number.isSafeInteger(entrada.versao) || Number(entrada.versao) < 1) {
    return responder({ erro: 'VERSAO_INVALIDA' }, 400)
  }
  if (entrada.acao === 'submeter_versao' && entrada.revisado !== true) {
    return responder({ erro: 'REVISAO_OBRIGATORIA' }, 400)
  }
  const modelo = await rpc('mensageria_modelos_meta_leitura', {
    ...filtro, p_acao: 'modelo', p_dados: { evento: entrada.evento, versao: entrada.versao },
  }) as { id: string; texto: string; exemplos: Record<string, string> } | null
  if (!modelo || !uuid.test(modelo.id)) return responder({ erro: 'VERSAO_PUBLICADA_OBRIGATORIA' }, 404)
  const { corpo, tags } = prepararCorpoMeta(modelo.texto, Object.keys(modelo.exemplos))
  if (entrada.acao === 'vincular' || entrada.acao === 'ativar') {
    if (!metaId.test(entrada.metaId ?? '') || entrada.acao === 'vincular' && (!entrada.configuracao || typeof entrada.configuracao !== 'object')) {
      return responder({ erro: 'MODELO_META_INVALIDO' }, 400)
    }
    const nomeEditorial = 'kaza_editor_' + modelo.id.replaceAll('-', '')
    const nomePreparado = modelosParaRevisao.find(m => m.evento === entrada.evento)?.nome
    const nome = entrada.metaNome === nomePreparado && nomePreparado ? nomePreparado : nomeEditorial
    // Modelo preparado: os botões vêm do próprio modelo (confiável). Modelo do editor: vêm do pedido e a Meta confere.
    const rotulos = nome === nomePreparado && nomePreparado ? [...botoesDoModelo(nomePreparado)] : rotulosDeBotoes(entrada.evento, entrada.botoes)
    if (rotulos === null) return responder({ erro: 'BOTOES_INVALIDOS' }, 400)
    const url = new URL(colecao)
    url.search = new URLSearchParams({ fields: campos, name: nome }).toString()
    const resposta = await requisitar(url.href, { headers: auth, redirect: 'error', signal: AbortSignal.timeout(8000) })
    if (!resposta.ok) throw new Error('META_INDISPONIVEL')
    const lista = (await resposta.json()).data
    const aprovado: TemplateMeta | undefined = Array.isArray(lista) && lista.find(m => m.id === entrada.metaId)
    if (!aprovado || !conferirTemplate(aprovado, { id: entrada.metaId!, nome, idioma: 'pt_BR', corpo, tags, ...(rotulos.length ? { rotulosBotoes: rotulos } : {}) })) {
      return responder({ erro: 'TEMPLATE_NAO_CORRESPONDE' }, 409)
    }
    if (entrada.acao === 'ativar') {
      const ativada = await rpc('mensageria_ativar_modelo_verificado', {
        ...filtro, p_rascunho: modelo.id, p_evento: entrada.evento,
        p_meta_id: aprovado.id, p_meta_nome: aprovado.name, p_meta_corpo: corpo,
        ...(rotulos.length ? { p_botoes: rotulos } : {}),
      }, true)
      return ativada === true ? responder({ ativa: true }) : responder({ erro: 'REGRA_ALTERADA' }, 409)
    }
    const configuracao = await rpc('mensageria_admin_automacoes', {
      ...filtro, p_acao: 'salvar', p_dados: { ...entrada.configuracao, evento: entrada.evento, versao: entrada.versao,
        meta_template_id: aprovado.id, meta_nome: aprovado.name, meta_idioma: aprovado.language,
        ...(rotulos.length ? { botoes: rotulos } : {}) },
    })
    return responder({ configuracao })
  }

  const rotulosSubmissao = rotulosDeBotoes(entrada.evento, entrada.botoes)
  if (rotulosSubmissao === null) return responder({ erro: 'BOTOES_INVALIDOS' }, 400)
  const registro = await gravar('reservar', { p_rascunho: modelo.id }) as Registro | null
  if (!registro) return responder({ erro: 'RESERVA_INDISPONIVEL' }, 409)
  try {
    const existente = await lerPorNome(registro.nome)
    if (existente) {
      if (!metaId.test(existente.id)) throw new Error('META_INDISPONIVEL')
      return responder({ submissao: await observar(registro, existente.id, existente.status), existente: true })
    }
    if (!registro.reservada) return responder({ erro: 'SUBMISSAO_PENDENTE_DE_RECONCILIACAO' }, 409)
    const corpoMeta = {
      name: registro.nome, language: 'pt_BR', category: 'UTILITY', parameter_format: 'POSITIONAL',
      components: [{ type: 'BODY', text: corpo,
        ...(tags.length ? { example: { body_text: [tags.map(tag => modelo.exemplos[tag])] } } : {}) },
        ...(rotulosSubmissao.length ? [{ type: 'BUTTONS', buttons: rotulosSubmissao.map(text => ({ type: 'QUICK_REPLY', text })) }] : [])],
    }
    const criacao = await requisitar(colecao.href, {
      method: 'POST', headers: { ...auth, 'Content-Type': 'application/json' },
      redirect: 'error', signal: AbortSignal.timeout(8000), body: JSON.stringify(corpoMeta),
    })
    if (!criacao.ok) {
      const estado = criacao.status >= 500 || criacao.status === 429 ? 'INCERTO' : 'RECUSADO'
      await observar(registro, null, estado)
      return responder({ erro: estado === 'INCERTO' ? 'SUBMISSAO_INCERTA' : 'META_RECUSOU_MODELO' }, 502)
    }
    const criado = await criacao.json()
    if (!metaId.test(criado.id) || typeof criado.status !== 'string') throw new Error('SUBMISSAO_INCERTA')
    return responder({ submissao: await observar(registro, criado.id, criado.status) }, 201)
  } catch (erro) {
    if (registro.reservada) await observar(registro, null, 'INCERTO')
    throw erro
  }
}
