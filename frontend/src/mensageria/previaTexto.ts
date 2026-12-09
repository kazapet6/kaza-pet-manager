// Prévia da mensagem como o cliente vê, com dados de exemplo. Sem rede, sem banco.
export type TagComExemplo = { codigo: string; exemplo: string | null }

export function previaComExemplos(texto: string, tags: TagComExemplo[]) {
  return texto.replace(/{{\s*([^{}]*?)\s*}}/g, (_, tag: string) =>
    tags.find(t => t.codigo === tag.trim())?.exemplo ?? '[' + tag.trim() + ']')
}
