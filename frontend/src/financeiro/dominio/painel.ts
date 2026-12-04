// Contrato de leitura do painel F08. Centavos chegam como texto decimal exato.
const chaves = ['bruto','taxas','estornos','devolucoes','liquido','despesasPagas','resultadoCaixa','saldoGerencial','receber','atrasado','pagar','previsto30Dias','creditoClientes','adiantamentosClientes','cartaoAConciliar','receitaCompetencia','despesaCompetencia','resultadoCompetencia','receitaDiferida'] as const
export type ChaveMonetaria = typeof chaves[number]
export type PainelFinanceiro = Record<ChaveMonetaria, string> & {
  inicio: string; fim: string; abertura: string; dreParcial: boolean
  serie: { mes: string; entradas: string; saidas: string }[]
  categorias: { categoria: string; centavos: string }[]
}
function objeto(v: unknown): Record<string, unknown> {
  if (!v || typeof v !== 'object' || Array.isArray(v)) throw Error('FINANCEIRO_RESPOSTA_INVALIDA')
  return v as Record<string, unknown>
}
function centavos(v: unknown): string {
  if (typeof v !== 'string' || !/^-?\d{1,30}$/.test(v)) throw Error('FINANCEIRO_RESPOSTA_INVALIDA')
  return v
}
function data(v: unknown): string {
  if (typeof v !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(v)) throw Error('FINANCEIRO_RESPOSTA_INVALIDA')
  return v
}
export function validarPainel(v: unknown): PainelFinanceiro {
  const o = objeto(v)
  if (!Array.isArray(o.serie) || o.serie.length > 14 || !Array.isArray(o.categorias) || o.categorias.length > 1000 || typeof o.dreParcial !== 'boolean') throw Error('FINANCEIRO_RESPOSTA_INVALIDA')
  const valores = Object.fromEntries(chaves.map(k => [k, centavos(o[k])])) as Record<ChaveMonetaria, string>
  return {...valores, inicio: data(o.inicio), fim: data(o.fim), abertura: data(o.abertura), dreParcial: o.dreParcial,
    serie: o.serie.map(x => {const l = objeto(x); if (typeof l.mes !== 'string' || !/^\d{4}-(0[1-9]|1[0-2])$/.test(l.mes)) throw Error('FINANCEIRO_RESPOSTA_INVALIDA'); return {mes:l.mes, entradas:centavos(l.entradas), saidas:centavos(l.saidas)}}),
    categorias: o.categorias.map(x => {const l = objeto(x); if (typeof l.categoria !== 'string' || l.categoria.length > 120) throw Error('FINANCEIRO_RESPOSTA_INVALIDA'); return {categoria:l.categoria,centavos:centavos(l.centavos)}})}
}
export function formatarCentavos(v: string): string {
  const n = BigInt(centavos(v)), a = n < 0n ? -n : n
  const inteiro = new Intl.NumberFormat('pt-BR').format(a / 100n)
  return (n < 0n ? '− ' : '') + 'R$ ' + inteiro + ',' + String(a % 100n).padStart(2, '0')
}
export function hojeSaoPaulo(agora = new Date()): string {
  const p = new Intl.DateTimeFormat('en-US',{timeZone:'America/Sao_Paulo',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(agora)
  return [p.find(x=>x.type==='year')?.value,p.find(x=>x.type==='month')?.value,p.find(x=>x.type==='day')?.value].join('-')
}
export function percentualBarra(valor: string, max: bigint): number {
  const v = BigInt(centavos(valor))
  if (v <= 0n || max <= 0n) return 0
  return Number((v > max ? max : v) * 10000n / max) / 100
}
