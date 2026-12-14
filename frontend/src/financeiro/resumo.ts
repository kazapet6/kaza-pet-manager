// Tela "Resumo" do Financeiro: contas de exibição (sem rede, sem tela).
import type { Devedor, Entrada, Periodo, TipoPeriodo } from './periodos.ts'
import { dataBR } from './periodos.ts'

const MESES = ['janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', 'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro']
const partes = (iso: string) => ({ a: Number(iso.slice(0, 4)), m: Number(iso.slice(5, 7)), d: Number(iso.slice(8, 10)) })

/** Período por extenso: "Hoje, 12 de dezembro de 2026" · "De 1 a 31 de dezembro de 2026" · "De 28 de dezembro de 2026 a 3 de janeiro de 2027". */
export function periodoPorExtenso(tipo: TipoPeriodo, p: Periodo): string {
  const i = partes(p.inicio), f = partes(p.fim)
  if (p.inicio === p.fim) return `${tipo === 'hoje' ? 'Hoje, ' : ''}${i.d} de ${MESES[i.m - 1]} de ${i.a}`
  if (i.a === f.a && i.m === f.m) return `De ${i.d} a ${f.d} de ${MESES[f.m - 1]} de ${f.a}`
  if (i.a === f.a) return `De ${i.d} de ${MESES[i.m - 1]} a ${f.d} de ${MESES[f.m - 1]} de ${f.a}`
  return `De ${i.d} de ${MESES[i.m - 1]} de ${i.a} a ${f.d} de ${MESES[f.m - 1]} de ${f.a}`
}
/** Os 5 que mais precisam de atenção: mais antigos primeiro (a lista já vem assim do servidor; reordena por segurança). */
export function cincoMaisAntigos(devedores: Devedor[]): Devedor[] {
  return [...devedores].sort((a, b) => a.data_ref.localeCompare(b.data_ref) || a.id.localeCompare(b.id)).slice(0, 5)
}
export function cincoUltimasEntradas(entradas: Entrada[]): Entrada[] {
  return [...entradas].sort((a, b) => b.dia.localeCompare(a.dia) || a.id.localeCompare(b.id)).slice(0, 5)
}
export function faixaDeAvisos(qtd: number): string | null {
  if (qtd <= 0) return null
  return qtd === 1 ? '1 cliente respondeu à cobrança e precisa de você' : `${qtd} clientes responderam à cobrança e precisam de você`
}
export const ROTULO_ORIGEM: Record<string, string> = { pacote: 'Pacote', avulso: 'Avulso' }
export function linhaEntrada(e: Entrada): string { return `${dataBR(e.dia)} · ${ROTULO_ORIGEM[e.origem] ?? e.origem}` }

export type FiltroEntradas = { origem: '' | 'pacote' | 'avulso'; forma: string }
export function filtrarEntradas(lista: Entrada[], f: FiltroEntradas): Entrada[] {
  return lista.filter(e => (!f.origem || e.origem === f.origem) && (!f.forma || e.forma === f.forma))
}
export function totalEntradas(lista: Entrada[]): number { return Math.round(lista.reduce((s, e) => s + e.valor, 0) * 100) / 100 }
