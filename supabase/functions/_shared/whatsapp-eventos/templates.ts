export type VinculoTemplate = { id: string; nome: string; idioma: string; corpo: string; tags: string[]; /** Botões de resposta rápida (payload de cada um), na ordem do modelo. Só as cobranças usam. */ botoes?: string[]; /** Rótulos esperados dos botões no modelo da Meta (conferência na vinculação/ativação). */ rotulosBotoes?: string[] }
export type TemplateMeta = {
  id: string; name: string; language: string; status: string; category: string;
  parameter_format?: string; components: { type: string; text?: string; buttons?: { type: string; text?: string }[] }[];
}

const marcadores = /\{\{\s*([A-Z][A-Z0-9_]*)\s*\}\}/g
const posicoes = /\{\{([0-9]+)\}\}/g

export function prepararCorpoMeta(texto: string, permitidas: readonly string[]) {
  const tags: string[] = []
  const corpo = texto.trim().replace(marcadores, (_, tag: string) => {
    if (!permitidas.includes(tag)) throw new Error('TAG_INCOMPATIVEL')
    tags.push(tag)
    return '{{' + tags.length + '}}'
  })
  if (!corpo || corpo.length > 1024 || tags.length > 20 ||
    /\{\{|\}\}/.test(texto.replace(marcadores, ''))) throw new Error('CORPO_INVALIDO')
  return { corpo, tags }
}

// Sem botões: só o corpo. Com botões: corpo + um componente BUTTONS só de respostas rápidas, na mesma quantidade.
function botoesConferem(meta: TemplateMeta, vinculo: VinculoTemplate) {
  const rotulos = vinculo.rotulosBotoes
  const qtd = rotulos?.length ?? vinculo.botoes?.length ?? 0
  if (!qtd) return meta.components?.length === 1
  const botoes = meta.components?.find(c => c.type === 'BUTTONS')?.buttons
  return meta.components?.length === 2 && Array.isArray(botoes) && botoes.length === qtd && botoes.every((b, i) => b.type === 'QUICK_REPLY' && (!rotulos || b.text === rotulos[i]))
}

export function conferirTemplate(meta: TemplateMeta, vinculo: VinculoTemplate) {
  const corpo = meta.components?.find(c => c.type === 'BODY')?.text
  const numeros = [...(corpo ?? '').matchAll(posicoes)].map(m => Number(m[1]))
  return meta.id === vinculo.id && meta.name === vinculo.nome && meta.language === vinculo.idioma &&
    meta.status === 'APPROVED' && meta.category === 'UTILITY' &&
    (!meta.parameter_format || meta.parameter_format === 'POSITIONAL') &&
    botoesConferem(meta, vinculo) && corpo === vinculo.corpo &&
    numeros.length === vinculo.tags.length && numeros.every((n, i) => n === i + 1)
}

function formatar(tag: string, valor: unknown) {
  if (typeof valor !== 'string' && typeof valor !== 'number') throw new Error('TAG_SEM_DADOS')
  if (tag.startsWith('DATA_') && typeof valor === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(valor)) {
    return valor.split('-').reverse().join('/')
  }
  if (tag.startsWith('VALOR_') && typeof valor === 'number') {
    return new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' }).format(valor)
  }
  const texto = String(valor).replace(/\s+/g, ' ').trim()
  if (!texto || texto.length > 1024) throw new Error('TAG_SEM_DADOS')
  return texto
}

export function corpoDeEnvio(vinculo: VinculoTemplate, dados: Record<string, unknown>, to: string, reserva: string) {
  const parameters = vinculo.tags.map(tag => ({ type: 'text', text: formatar(tag, dados[tag]) }))
  return {
    messaging_product: 'whatsapp', to, type: 'template',
    biz_opaque_callback_data: 'kaza-evento:' + reserva,
    template: {
      name: vinculo.nome, language: { code: vinculo.idioma },
      ...(parameters.length || vinculo.botoes?.length ? { components: [
        ...(parameters.length ? [{ type: 'body', parameters }] : []),
        ...(vinculo.botoes ?? []).map((payload, index) => {
          if (typeof payload !== 'string' || !payload || payload.length > 256) throw new Error('BOTAO_INVALIDO')
          return { type: 'button', sub_type: 'quick_reply', index: String(index), parameters: [{ type: 'payload', payload }] }
        }),
      ] } : {}),
    },
  }
}
