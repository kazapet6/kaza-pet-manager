// Despesas e DRE (regime de caixa). Funções puras: tipos, leitura segura das respostas e contas de exibição.
export type Categoria = { id: string; nome: string; ativa: boolean; ordem: number }
export type Despesa = { id: string; descricao: string; categoria_id: string; categoria: string; valor: number; data_vencimento: string; data_pagamento: string | null; status: 'pendente' | 'pago'; fornecedor: string | null; observacao: string | null; recorrencia_mensal: boolean; anulada_em: string | null; motivo_anulacao: string | null }
export type ListaDespesas = { categorias: Categoria[]; despesas: Despesa[] }
export type PeriodoDre = { inicio: string; fim: string; receita: number; pacotes: number; avulsos: number; perdas: number; despesas: number; resultado: number; porCategoria: { categoriaId: string; nome: string; total: number }[] }
export type APagar = { total: number; vencidas: number; itens: { id: string; descricao: string; categoria: string; valor: number; data_vencimento: string; fornecedor: string | null; vencida: boolean }[] }
export type Dre = { atual: PeriodoDre; anterior: PeriodoDre; aPagar: APagar }

const obj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const num = (v: unknown): number | null => { const n = typeof v === 'string' || typeof v === 'number' ? Number(v) : NaN; return Number.isFinite(n) ? n : null }
const txt = (v: unknown): string | null => typeof v === 'string' ? v : null
const dia = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}/.test(v)

export function lerListaDespesas(d: unknown): ListaDespesas | null {
  if (!obj(d) || d.status !== 'ok' || !Array.isArray(d.categorias) || !Array.isArray(d.despesas)) return null
  const categorias: Categoria[] = []
  for (const c of d.categorias) { if (!obj(c) || typeof c.id !== 'string' || typeof c.nome !== 'string') return null; categorias.push({ id: c.id, nome: c.nome, ativa: c.ativa !== false, ordem: num(c.ordem) ?? 100 }) }
  const despesas: Despesa[] = []
  for (const x of d.despesas) {
    const valor = obj(x) ? num(x.valor) : null
    if (!obj(x) || typeof x.id !== 'string' || valor === null || !dia(x.data_vencimento) || (x.status !== 'pendente' && x.status !== 'pago')) return null
    despesas.push({ id: x.id, descricao: txt(x.descricao) ?? '', categoria_id: txt(x.categoria_id) ?? '', categoria: txt(x.categoria) ?? '—', valor, data_vencimento: x.data_vencimento.slice(0, 10), data_pagamento: dia(x.data_pagamento) ? x.data_pagamento.slice(0, 10) : null, status: x.status, fornecedor: txt(x.fornecedor), observacao: txt(x.observacao), recorrencia_mensal: x.recorrencia_mensal === true, anulada_em: txt(x.anulada_em), motivo_anulacao: txt(x.motivo_anulacao) })
  }
  return { categorias, despesas }
}

function lerPeriodo(p: unknown): PeriodoDre | null {
  if (!obj(p) || !dia(p.inicio) || !dia(p.fim) || !Array.isArray(p.porCategoria)) return null
  const n = ['receita', 'pacotes', 'avulsos', 'perdas', 'despesas', 'resultado'].map(k => num(p[k]))
  if (n.some(v => v === null)) return null
  const porCategoria: PeriodoDre['porCategoria'] = []
  for (const c of p.porCategoria) { const t = obj(c) ? num(c.total) : null; if (!obj(c) || typeof c.nome !== 'string' || t === null) return null; porCategoria.push({ categoriaId: txt(c.categoriaId) ?? '', nome: c.nome, total: t }) }
  const [receita, pacotes, avulsos, perdas, despesas, resultado] = n as number[]
  return { inicio: p.inicio, fim: p.fim, receita, pacotes, avulsos, perdas, despesas, resultado, porCategoria }
}
export function lerDre(d: unknown): Dre | null {
  if (!obj(d) || d.status !== 'ok' || !obj(d.aPagar) || !Array.isArray(d.aPagar.itens)) return null
  const atual = lerPeriodo(d.atual), anterior = lerPeriodo(d.anterior), total = num(d.aPagar.total), vencidas = num(d.aPagar.vencidas)
  if (!atual || !anterior || total === null || vencidas === null) return null
  const itens: APagar['itens'] = []
  for (const i of d.aPagar.itens) { const v = obj(i) ? num(i.valor) : null; if (!obj(i) || typeof i.id !== 'string' || v === null || !dia(i.data_vencimento)) return null; itens.push({ id: i.id, descricao: txt(i.descricao) ?? '', categoria: txt(i.categoria) ?? '—', valor: v, data_vencimento: i.data_vencimento.slice(0, 10), fornecedor: txt(i.fornecedor), vencida: i.vencida === true }) }
  return { atual, anterior, aPagar: { total, vencidas, itens } }
}

/** Primeiro e último dia do mês de uma data AAAA-MM-DD (mês cheio). */
export function mesCheio(dataIso: string): { inicio: string; fim: string } {
  const [a, m] = dataIso.split('-').map(Number)
  const ultimo = new Date(Date.UTC(a, m, 0)).getUTCDate()
  const mm = String(m).padStart(2, '0')
  return { inicio: `${a}-${mm}-01`, fim: `${a}-${mm}-${String(ultimo).padStart(2, '0')}` }
}
/** Mês anterior/seguinte ao mês de uma data (delta -1 ou +1), já como mês cheio. */
export function mesVizinho(dataIso: string, delta: number): { inicio: string; fim: string } {
  const [a, m] = dataIso.split('-').map(Number)
  const d = new Date(Date.UTC(a, m - 1 + delta, 1))
  return mesCheio(d.toISOString().slice(0, 10))
}
export function rotuloMes(inicio: string): string {
  const nomes = ['janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', 'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro']
  return `${nomes[Number(inicio.slice(5, 7)) - 1]} de ${inicio.slice(0, 4)}`
}
/** Variação em relação ao mês anterior: texto simples. Sem base de comparação (anterior = 0) não inventa percentual. */
export function variacao(atual: number, anterior: number): string {
  if (anterior === 0) return atual === 0 ? 'sem mudança' : 'sem mês anterior para comparar'
  const p = Math.round(((atual - anterior) / Math.abs(anterior)) * 100)
  return p === 0 ? 'igual ao mês anterior' : `${p > 0 ? '+' : ''}${p}% vs. mês anterior`
}
/** Largura (0–100) das barras do gráfico simples; maior valor = 100. */
export function larguraBarra(total: number, maior: number): number { return maior <= 0 || total <= 0 ? 0 : Math.max(2, Math.round((total / maior) * 100)) }
export function rotuloSituacao(d: Pick<Despesa, 'status' | 'anulada_em' | 'data_vencimento'>, hoje: string): string {
  if (d.anulada_em) return 'Anulada'
  if (d.status === 'pago') return 'Paga'
  return d.data_vencimento < hoje ? 'Vencida' : 'A pagar'
}
/** Converte "1.234,56" / "12,5" / "12.50" em número com 2 casas; inválido → null. */
export function lerValor(txtValor: string): number | null {
  const s = txtValor.trim().replace(/\s/g, '').replace(/^R\$/, '')
  if (!s) return null
  const n = /,/.test(s) ? Number(s.replace(/\./g, '').replace(',', '.')) : Number(s)
  return Number.isFinite(n) && n > 0 ? Math.round(n * 100) / 100 : null
}
