import { botoesDoModelo } from '../../../supabase/functions/_shared/whatsapp-eventos/modelosParaRevisao.ts'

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
  { codigo: 'COBRANCA_DIVIDA_DIARIA', nome: 'Cobrança diária de dívida vencida' },
  { codigo: 'COBRANCA_PACOTE_LEMBRETE', nome: 'Lembrete de pagamento do pacote' },
  { codigo: 'COBRANCA_PACOTE_VENCIMENTO', nome: 'Pagamento do pacote vence hoje' },
  { codigo: 'COBRANCA_RESPOSTA_RECEBIDA', nome: 'Resposta automática ao clique da cobrança' },
] as const

/** Eventos de cobrança que aceitam botões de resposta rápida (a resposta automática não tem botões). */
export const EVENTOS_COM_BOTOES = ['COBRANCA_DIVIDA_DIARIA', 'COBRANCA_PACOTE_LEMBRETE', 'COBRANCA_PACOTE_VENCIMENTO'] as const
const modeloCobrancaPorEvento: Record<string, string> = {
  COBRANCA_DIVIDA_DIARIA: 'cobranca_divida_diaria',
  COBRANCA_PACOTE_LEMBRETE: 'cobranca_pacote_lembrete',
  COBRANCA_PACOTE_VENCIMENTO: 'cobranca_pacote_vencimento',
}
export const BOTOES_RAPIDOS_COBRANCA: Record<string, readonly string[]> = Object.fromEntries(
  Object.entries(modeloCobrancaPorEvento).map(([evento, nome]) => [evento, botoesDoModelo(nome)]),
)
/** Limpa os campos de rótulo: tira vazios, corta espaços e limita a 3 botões de até 25 letras. Inválido → null. */
export function rotulosDosBotoes(campos: string[], quantidadeEsperada?: number): string[] | null {
  const r = campos.map(c => c.trim()).filter(Boolean)
  return (quantidadeEsperada === undefined || r.length === quantidadeEsperada) && r.length <= 3 && r.every(x => x.length <= 25) ? r : null
}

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

