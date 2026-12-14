// Despesas e DRE na tela: filtros, cartões e série de 6 meses (sem rede e sem tela).
import { dataBR } from './periodos.ts'
import { rotuloSituacao, type Despesa } from './despesas.ts'

export type FiltroDespesas = { categoria: string; situacao: '' | 'a_pagar' | 'vencida' | 'paga'; anuladas: boolean }
export type PontoSerie = { inicio: string; resultado: number }

const situacao = (d: Despesa, hoje: string) => rotuloSituacao(d, hoje)
/** Três cartões do mês: pagas, a pagar (ainda no prazo) e vencidas. Anuladas nunca contam. */
export function cartoesDespesas(lista: Despesa[], hoje: string): { pagas: number; aPagar: number; vencidas: number } {
  const soma = (s: string) => Math.round(lista.filter(d => !d.anulada_em && situacao(d, hoje) === s).reduce((t, d) => t + d.valor, 0) * 100) / 100
  return { pagas: soma('Paga'), aPagar: soma('A pagar'), vencidas: soma('Vencida') }
}
export function filtrarDespesas(lista: Despesa[], f: FiltroDespesas, hoje: string): Despesa[] {
  return lista.filter(d => {
    if (d.anulada_em && !f.anuladas) return false
    if (f.categoria && d.categoria_id !== f.categoria) return false
    if (!f.situacao) return true
    if (d.anulada_em) return false
    const s = situacao(d, hoje)
    return (f.situacao === 'paga' && s === 'Paga') || (f.situacao === 'a_pagar' && s === 'A pagar') || (f.situacao === 'vencida' && s === 'Vencida')
  })
}
/** "Paga 12/12" · "A pagar" · "Vencida" · "Anulada". */
export function textoSituacao(d: Despesa, hoje: string): string {
  const s = situacao(d, hoje)
  return s === 'Paga' && d.data_pagamento ? `Paga ${dataBR(d.data_pagamento).slice(0, 5)}` : s
}
export function lerSerie(d: unknown): PontoSerie[] | null {
  const o = d as { status?: unknown; meses?: unknown } | null
  if (!o || o.status !== 'ok' || !Array.isArray(o.meses)) return null
  const r: PontoSerie[] = []
  for (const m of o.meses as Record<string, unknown>[]) {
    const v = typeof m?.resultado === 'number' ? m.resultado : Number(m?.resultado)
    if (typeof m?.inicio !== 'string' || !Number.isFinite(v)) return null
    r.push({ inicio: m.inicio.slice(0, 10), resultado: v })
  }
  return r
}
