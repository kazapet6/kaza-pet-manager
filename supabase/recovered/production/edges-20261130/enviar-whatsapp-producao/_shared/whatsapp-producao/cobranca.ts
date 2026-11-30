type Modelo = { name?: unknown; status?: unknown; category?: unknown; language?: unknown;
  components?: { type?: unknown; text?: unknown }[] }

export function montarCobrancaMeta(template: Modelo, nome: string, texto: string, variaveis: Record<string, unknown>, telefone: string) {
  if (template.name !== nome || template.status !== 'APPROVED' || template.category !== 'UTILITY' ||
    template.language !== 'pt_BR' || template.components?.length !== 1 ||
    template.components[0].type !== 'BODY') return null
  const valores: { type: string; text: string }[] = []
  let invalido = false
  const esperado = texto.replace(/\{\{([A-Z_]+)\}\}/g, (_tag, chave: string) => {
    const valor = variaveis[chave]
    if (typeof valor !== 'string' || !valor.trim() || valor.length > 255 || /[\r\n\t]/.test(valor)) invalido = true
    valores.push({ type: 'text', text: String(valor ?? '') })
    return '{{' + valores.length + '}}'
  })
  if (invalido || valores.length === 0 || valores.length > 8 || esperado !== template.components[0].text) return null
  return { messaging_product: 'whatsapp', to: telefone, type: 'template',
    template: { name: nome, language: { code: 'pt_BR' }, components: [{ type: 'body', parameters: valores }] } }
}
