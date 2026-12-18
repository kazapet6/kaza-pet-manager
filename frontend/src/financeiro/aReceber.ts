// Tela "A receber": tipos, leitura segura da resposta e pequenas contas de exibição. Sem rede e sem tela.
import { dataBR } from './periodos.ts'

export type EstadoCobranca = 'ativa' | 'pausada' | 'fora_do_piloto' | 'desligada'
export type DevedorAR = { origem: 'pacote' | 'avulso'; id: string; cliente_id: string | null; cliente: string | null; pet: string | null; descricao: string | null; saldo: number; data_ref: string; dias: number; contrato_id: string | null; ciclo_id: string | null; atendimento_id: string | null; pausada: boolean; whatsapp: string | null; cobranca: EstadoCobranca }
export type AVencerAR = { origem: 'pacote'; id: string; cliente_id: string | null; cliente: string | null; pet: string | null; descricao: string | null; valor: number; data_vencimento: string; dias_para_vencer: number; contrato_id: string | null; ciclo_id: string | null; whatsapp: string | null; lembrete_data: string }
export type AvisoAR = { id: string; tipo: 'desconhece_cobranca' | 'quer_falar_equipe'; clienteId: string; cliente: string | null; valor: number; dividas: number; texto: string; criadoEm: string; whatsapp: string | null; pausada: boolean }
export type AReceber = { hoje: string; devendoTotal: number; aVencerTotal: number; devedores: DevedorAR[]; aVencer: AVencerAR[]; avisos: AvisoAR[] }
export type Perdoada = { id: string; cliente: string | null; valor: number; data: string; motivo: string | null; quem: string | null }

export type SaldoAR = { id: string; atendimentoId: string; cliente: string | null; pet: string | null; origem: 'remarcacao' | 'troca_servico' | 'adicional'; saldo: number; recebido: number; valorDepois: number; data: string }
export type SaldosAR = { total: number; itens: SaldoAR[] }
export const ROTULO_ORIGEM: Record<SaldoAR['origem'], string> = { remarcacao: 'Remarcação', troca_servico: 'Troca de serviço', adicional: 'Adicional' }

export const ROTULO_COBRANCA: Record<EstadoCobranca, string> = { ativa: 'Ativa', pausada: 'Pausada', fora_do_piloto: 'Fora do piloto', desligada: 'Desligada' }
export const ROTULO_BOTAO: Record<AvisoAR['tipo'], string> = { desconhece_cobranca: 'Desconheço esta cobrança', quer_falar_equipe: 'Falar com a equipe' }

const obj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const num = (v: unknown): number | null => { const n = typeof v === 'string' || typeof v === 'number' ? Number(v) : NaN; return Number.isFinite(n) ? n : null }
const txt = (v: unknown): string | null => typeof v === 'string' ? v : null
const dia = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}/.test(v)
const ESTADOS: EstadoCobranca[] = ['ativa', 'pausada', 'fora_do_piloto', 'desligada']

/** Valida a resposta do servidor; formato estranho vira null (a tela mostra erro, nunca "ninguém deve"). */
export function lerAReceber(d: unknown): AReceber | null {
  if (!obj(d) || d.status !== 'ok' || !Array.isArray(d.devedores) || !Array.isArray(d.aVencer) || !Array.isArray(d.avisos) || !dia(d.hoje)) return null
  const devendoTotal = num(d.devendoTotal), aVencerTotal = num(d.aVencerTotal)
  if (devendoTotal === null || aVencerTotal === null) return null
  const devedores: DevedorAR[] = []
  for (const x of d.devedores) {
    const saldo = obj(x) ? num(x.saldo) : null, dias = obj(x) ? num(x.dias) : null
    if (!obj(x) || typeof x.id !== 'string' || saldo === null || dias === null || !dia(x.data_ref) || (x.origem !== 'pacote' && x.origem !== 'avulso') || !ESTADOS.includes(x.cobranca as EstadoCobranca)) return null
    devedores.push({ origem: x.origem, id: x.id, cliente_id: txt(x.cliente_id), cliente: txt(x.cliente), pet: txt(x.pet), descricao: txt(x.descricao), saldo, data_ref: x.data_ref.slice(0, 10), dias: Math.max(0, dias), contrato_id: txt(x.contrato_id), ciclo_id: txt(x.ciclo_id), atendimento_id: txt(x.atendimento_id), pausada: x.pausada === true, whatsapp: txt(x.whatsapp), cobranca: x.cobranca as EstadoCobranca })
  }
  const aVencer: AVencerAR[] = []
  for (const x of d.aVencer) {
    const valor = obj(x) ? num(x.valor) : null, dias = obj(x) ? num(x.dias_para_vencer) : null
    if (!obj(x) || typeof x.id !== 'string' || valor === null || dias === null || !dia(x.data_vencimento) || !dia(x.lembrete_data)) return null
    aVencer.push({ origem: 'pacote', id: x.id, cliente_id: txt(x.cliente_id), cliente: txt(x.cliente), pet: txt(x.pet), descricao: txt(x.descricao), valor, data_vencimento: x.data_vencimento.slice(0, 10), dias_para_vencer: dias, contrato_id: txt(x.contrato_id), ciclo_id: txt(x.ciclo_id), whatsapp: txt(x.whatsapp), lembrete_data: x.lembrete_data.slice(0, 10) })
  }
  const avisos: AvisoAR[] = []
  for (const x of d.avisos) {
    const valor = obj(x) ? num(x.valor) : null
    if (!obj(x) || typeof x.id !== 'string' || valor === null || typeof x.clienteId !== 'string' || (x.tipo !== 'desconhece_cobranca' && x.tipo !== 'quer_falar_equipe') || typeof x.criadoEm !== 'string') return null
    avisos.push({ id: x.id, tipo: x.tipo, clienteId: x.clienteId, cliente: txt(x.cliente), valor, dividas: num(x.dividas) ?? 0, texto: txt(x.texto) ?? '', criadoEm: x.criadoEm, whatsapp: txt(x.whatsapp), pausada: x.pausada === true })
  }
  return { hoje: d.hoje.slice(0, 10), devendoTotal, aVencerTotal, devedores, aVencer, avisos }
}
export function lerPerdoadas(d: unknown): Perdoada[] | null {
  if (!obj(d) || d.status !== 'ok' || !Array.isArray(d.itens)) return null
  const r: Perdoada[] = []
  for (const x of d.itens) { const v = obj(x) ? num(x.valor) : null; if (!obj(x) || typeof x.id !== 'string' || v === null || !dia(x.data)) return null; r.push({ id: x.id, cliente: txt(x.cliente), valor: v, data: x.data.slice(0, 10), motivo: txt(x.motivo), quem: txt(x.quem) }) }
  return r
}

/** Link da conversa no WhatsApp (wa.me). Só aceita números brasileiros plausíveis; senão null (o botão some). */
export function linkWhatsApp(telefone: string | null | undefined): string | null {
  const d = (telefone ?? '').replace(/\D/g, '')
  const n = d.startsWith('55') && (d.length === 12 || d.length === 13) ? d : d.length === 10 || d.length === 11 ? '55' + d : null
  return n ? `https://wa.me/${n}` : null
}
/** "vai em 14/12" ou, quando o dia do lembrete já passou, a explicação. */
export function textoLembrete(lembreteData: string, hoje: string): string {
  return lembreteData >= hoje ? `vai em ${dataBR(lembreteData).slice(0, 5)}` : 'já passou do prazo do lembrete'
}
export function vencimentoTexto(dataVenc: string, dias: number): string {
  return `${dataBR(dataVenc)} · ${dias <= 0 ? 'hoje' : dias === 1 ? 'em 1 dia' : `em ${dias} dias`}`
}
const semAcento = (s: string) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase()
/** Busca por cliente (ou pet), sem diferenciar maiúsculas nem acentos. */
export function filtrarPorBusca<T extends { cliente: string | null; pet: string | null }>(lista: T[], busca: string): T[] {
  const q = semAcento(busca.trim())
  return q ? lista.filter(x => semAcento(`${x.cliente ?? ''} ${x.pet ?? ''}`).includes(q)) : lista
}
export function dataHoraBR(iso: string): string {
  const d = new Date(iso); if (Number.isNaN(d.getTime())) return '—'
  const f = new Intl.DateTimeFormat('pt-BR', { timeZone: 'America/Sao_Paulo', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false }).format(d)
  return f.replace(',', ' às')
}

/** Saldos a resolver (cliente pagou a mais depois de uma mudança). Formato estranho vira null. */
export function lerSaldos(d: unknown): SaldosAR | null {
  if (!obj(d) || d.status !== 'ok' || !Array.isArray(d.itens)) return null
  const total = num(d.total)
  if (total === null) return null
  const itens: SaldoAR[] = []
  for (const x of d.itens) {
    const saldo = obj(x) ? num(x.saldo) : null, recebido = obj(x) ? num(x.recebido) : null, valorDepois = obj(x) ? num(x.valorDepois) : null
    if (!obj(x) || typeof x.id !== 'string' || typeof x.atendimentoId !== 'string' || saldo === null || recebido === null || valorDepois === null || !dia(x.data) ||
      (x.origem !== 'remarcacao' && x.origem !== 'troca_servico' && x.origem !== 'adicional')) return null
    itens.push({ id: x.id, atendimentoId: x.atendimentoId, cliente: txt(x.cliente), pet: txt(x.pet), origem: x.origem, saldo, recebido, valorDepois, data: x.data })
  }
  return { total, itens }
}
