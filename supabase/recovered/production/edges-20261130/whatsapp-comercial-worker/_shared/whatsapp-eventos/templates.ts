export type VinculoTemplate = { id: string; nome: string; idioma: string; corpo: string; tags: string[] }
export type TemplateMeta = {
  id: string; name: string; language: string; status: string; category: string;
  parameter_format?: string; components: { type: string; text?: string }[];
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

export function conferirTemplate(meta: TemplateMeta, vinculo: VinculoTemplate) {
  const corpo = meta.components?.find(c => c.type === 'BODY')?.text
  const numeros = [...(corpo ?? '').matchAll(posicoes)].map(m => Number(m[1]))
  return meta.id === vinculo.id && meta.name === vinculo.nome && meta.language === vinculo.idioma &&
    meta.status === 'APPROVED' && meta.category === 'UTILITY' &&
    (!meta.parameter_format || meta.parameter_format === 'POSITIONAL') &&
    meta.components?.length === 1 && corpo === vinculo.corpo &&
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
      ...(parameters.length ? { components: [{ type: 'body', parameters }] } : {}),
    },
  }
}
