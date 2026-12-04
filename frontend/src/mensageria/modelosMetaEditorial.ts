// A ordem dos parâmetros deve corresponder a prepararCorpoMeta da Edge.
export const EVENTOS_META_EDITORIAIS = [
  { codigo: 'COMPROVANTE_AGENDAMENTO', nome: 'Comprovante de agendamento' },
  { codigo: 'COMPROVANTE_AGENDAMENTO_TAXIDOG', nome: 'Comprovante de agendamento - TaxiDog' },
  { codigo: 'RESUMO_USO_PACOTE', nome: 'Resumo de utilização do pacote' },
  { codigo: 'PACOTE_ATIVADO', nome: 'Pacote ativado' },
  { codigo: 'PACOTE_RENOVADO', nome: 'Pacote renovado' },
  { codigo: 'ULTIMO_BANHO_PACOTE', nome: 'Último banho do pacote' },
  { codigo: 'AGENDAMENTO_REMARCADO', nome: 'Agendamento remarcado' },
  { codigo: 'AGENDAMENTO_CANCELADO', nome: 'Agendamento cancelado' },
] as const

export type ModeloMetaEditorial = {
  id: string; evento: string; versao: number; texto: string; exemplos: Record<string, string>
}

export function versaoPublicada(dados: unknown, evento: string): number | null {
  if (!dados || typeof dados !== 'object') return null
  const mapa = (dados as { publicacoes_internas?: Record<string, unknown> }).publicacoes_internas
  const versao = mapa?.[evento]
  return typeof versao === 'number' && Number.isSafeInteger(versao) && versao > 0 ? versao : null
}

export function prepararRevisaoMeta(dados: unknown, evento: string, versao: number) {
  if (!dados || typeof dados !== 'object') throw new Error('VERSAO_PUBLICADA_OBRIGATORIA')
  const m = dados as ModeloMetaEditorial
  if (typeof m.id !== 'string' || !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(m.id) ||
    m.evento !== evento || m.versao !== versao || typeof m.texto !== 'string' ||
    !m.exemplos || typeof m.exemplos !== 'object' || Array.isArray(m.exemplos)) {
    throw new Error('VERSAO_DIVERGENTE')
  }
  const marcadores = /\{\{\s*([A-Z][A-Z0-9_]*)\s*\}\}/g
  const parametros: { tag: string; exemplo: string }[] = []
  const corpo = m.texto.trim().replace(marcadores, (_, tag: string) => {
    const exemplo = m.exemplos[tag]
    if (!Object.prototype.hasOwnProperty.call(m.exemplos, tag) || typeof exemplo !== 'string' || !exemplo.trim()) {
      throw new Error('TAG_INCOMPATIVEL')
    }
    parametros.push({ tag, exemplo })
    return '{{' + parametros.length + '}}'
  })
  if (!corpo || corpo.length > 1024 || parametros.length > 20 || /\{\{|\}\}/.test(m.texto.replace(marcadores, ''))) {
    throw new Error('CORPO_INVALIDO')
  }
  return { modelo: m, corpo, parametros, nomeMeta: 'kaza_editor_' + m.id.replaceAll('-', '') }
}
