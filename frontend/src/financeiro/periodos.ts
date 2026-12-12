// Regras puras da tela Financeiro (sem rede e sem tela). Datas sempre no fuso America/Sao_Paulo.
export type TipoPeriodo = 'hoje' | 'semana' | 'mes' | 'datas'
export type Periodo = { inicio: string; fim: string }

/** Data de hoje (AAAA-MM-DD) em America/Sao_Paulo, mesmo que o computador esteja em outro fuso. */
export function hojeSaoPaulo(agora: Date = new Date()): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Sao_Paulo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(agora)
}

function somarDias(data: string, dias: number): string {
  const d = new Date(data + 'T00:00:00Z'); d.setUTCDate(d.getUTCDate() + dias); return d.toISOString().slice(0, 10)
}

/** Semana = segunda a domingo da semana de `hoje`. Mês = dia 1 ao último dia. */
export function periodoDe(tipo: TipoPeriodo, hoje: string, personalizado?: Periodo): Periodo {
  if (tipo === 'hoje') return { inicio: hoje, fim: hoje }
  if (tipo === 'semana') {
    const dia = new Date(hoje + 'T00:00:00Z').getUTCDay() // 0 = domingo
    const desdeSegunda = (dia + 6) % 7
    const inicio = somarDias(hoje, -desdeSegunda)
    return { inicio, fim: somarDias(inicio, 6) }
  }
  if (tipo === 'mes') {
    const [a, m] = hoje.split('-').map(Number)
    const ultimo = new Date(Date.UTC(a, m, 0)).getUTCDate()
    return { inicio: `${a}-${String(m).padStart(2, '0')}-01`, fim: `${a}-${String(m).padStart(2, '0')}-${String(ultimo).padStart(2, '0')}` }
  }
  return personalizado ?? { inicio: hoje, fim: hoje }
}

export function periodoValido(p: Periodo): boolean {
  const ok = (v: string) => /^\d{4}-\d{2}-\d{2}$/.test(v) && new Date(v + 'T00:00:00Z').toISOString().slice(0, 10) === v
  return ok(p.inicio) && ok(p.fim) && p.fim >= p.inicio && (new Date(p.fim).getTime() - new Date(p.inicio).getTime()) / 86400000 <= 366
}

export const FORMAS = ['pix', 'dinheiro', 'debito', 'credito', 'outro'] as const
export const ROTULO_FORMA: Record<(typeof FORMAS)[number], string> = { pix: 'Pix', dinheiro: 'Dinheiro', debito: 'Débito', credito: 'Crédito', outro: 'Outro' }

export function moeda(v: number) { return v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' }) }
export function dataBR(iso: string | null | undefined) { return iso && /^\d{4}-\d{2}-\d{2}/.test(iso) ? iso.slice(8, 10) + '/' + iso.slice(5, 7) + '/' + iso.slice(0, 4) : '—' }
/** "há 5 dias" ou "hoje". Nunca negativo: dia no futuro não é atraso (use rotuloVence). */
export function rotuloDias(dias: number) {
  if (dias <= 0) return 'hoje'
  return `há ${dias} ${dias === 1 ? 'dia' : 'dias'}`
}
/** "vence hoje", "vence em 1 dia", "vence em 14 dias" (para o bloco "A vencer"). */
export function rotuloVence(dias: number) {
  if (dias <= 0) return 'vence hoje'
  return `vence em ${dias} ${dias === 1 ? 'dia' : 'dias'}`
}

export type Entrada = { origem: 'pacote' | 'avulso'; id: string; dia: string; valor: number; forma: string; cliente: string | null; pet: string | null; descricao: string | null; contrato_id: string | null; atendimento_id: string | null; data_atendimento: string | null }
export type Devedor = { origem: 'pacote' | 'avulso'; id: string; cliente_id: string | null; ciclo_id: string | null; pausada: boolean; cobrar_hoje: boolean; cliente: string | null; pet: string | null; descricao: string | null; saldo: number; data_ref: string; dias: number; contrato_id: string | null; atendimento_id: string | null }
export type AVencer = { origem: 'pacote'; id: string; cliente: string | null; pet: string | null; descricao: string | null; valor: number; data_vencimento: string; dias_para_vencer: number; contrato_id: string | null }
export type Aviso = { id: string; tipo: 'desconhece_cobranca' | 'quer_falar_equipe'; cliente_id: string; cliente_nome: string | null; valor_total: number; dividas: unknown[]; texto: string; criado_em: string; resposta_estado: string }
export type CobrancaHoje = { data: string; bloqueio: 'DOMINGO' | 'FERIADO' | null; regraLigada: boolean; piloto?: boolean; liberados?: number; janela: string; clientes: { clienteId: string; cliente: string | null; valor: number; quantidade: number; maisAntigo: string }[]; lembretes: { tipo: 'lembrete' | 'vencimento'; clienteId: string; cliente: string | null; valor: number; vencimento: string }[] }
export type ResumoFinanceiro = { avisos: Aviso[]; cobrancaHoje: CobrancaHoje | null; entrou: number; pacotes: number; avulsos: number; devendo: number; quantidadeDevedores: number; aVencerTotal: number; quantidadeAVencer: number; aVencer: AVencer[]; porForma: Record<string, number>; entradas: Entrada[]; devedores: Devedor[] }

const num = (v: unknown) => typeof v === 'number' && Number.isFinite(v) ? v : typeof v === 'string' && v.trim() !== '' && Number.isFinite(Number(v)) ? Number(v) : null
/** Valida a resposta do servidor; qualquer coisa fora do formato vira null (a tela mostra erro, nunca zero). */
export function lerResumoFinanceiro(d: unknown): ResumoFinanceiro | null {
  if (!d || typeof d !== 'object') return null
  const o = d as Record<string, unknown>
  if (o.status !== 'ok') return null
  const campos = ['entrou', 'pacotes', 'avulsos', 'devendo', 'quantidadeDevedores', 'aVencerTotal', 'quantidadeAVencer'].map(k => num(o[k]))
  if (campos.some(v => v === null) || !Array.isArray(o.entradas) || !Array.isArray(o.devedores) || !Array.isArray(o.aVencer) || !o.porForma || typeof o.porForma !== 'object') return null
  const porForma: Record<string, number> = {}
  for (const [k, v] of Object.entries(o.porForma as Record<string, unknown>)) { const n = num(v); if (n === null) return null; porForma[k] = n }
  const entradas = (o.entradas as Record<string, unknown>[]).map(e => ({ ...e, valor: num(e.valor) ?? NaN })) as unknown as Entrada[]
  const devedores = (o.devedores as Record<string, unknown>[]).map(e => ({ ...e, saldo: num(e.saldo) ?? NaN, dias: Math.max(0, num(e.dias) ?? NaN) })) as unknown as Devedor[]
  const aVencer = (o.aVencer as Record<string, unknown>[]).map(e => ({ ...e, valor: num(e.valor) ?? NaN, dias_para_vencer: num(e.dias_para_vencer) ?? NaN })) as unknown as AVencer[]
  if (aVencer.some(e => Number.isNaN(e.valor) || Number.isNaN(e.dias_para_vencer))) return null
  if (entradas.some(e => Number.isNaN(e.valor)) || devedores.some(e => Number.isNaN(e.saldo) || Number.isNaN(e.dias))) return null
  const avisos = (Array.isArray(o.avisos) ? o.avisos : []).map((a: Record<string, unknown>) => ({ ...a, valor_total: num(a.valor_total) ?? NaN })) as unknown as Aviso[]
  if (avisos.some(a => Number.isNaN(a.valor_total))) return null
  const c = o.cobrancaHoje as Record<string, unknown> | undefined
  const cobrancaHoje = c && typeof c === 'object' && Array.isArray(c.clientes) && Array.isArray(c.lembretes) && typeof c.regraLigada === 'boolean'
    ? { ...c, clientes: (c.clientes as Record<string, unknown>[]).map(x => ({ ...x, valor: num(x.valor) ?? 0, quantidade: num(x.quantidade) ?? 0 })), lembretes: (c.lembretes as Record<string, unknown>[]).map(x => ({ ...x, valor: num(x.valor) ?? 0 })) } as unknown as CobrancaHoje : null
  const [entrou, pacotes, avulsos, devendo, quantidadeDevedores, aVencerTotal, quantidadeAVencer] = campos as number[]
  return { avisos, cobrancaHoje, entrou, pacotes, avulsos, devendo, quantidadeDevedores, aVencerTotal, quantidadeAVencer, aVencer, porForma, entradas, devedores }
}

/** Destino do clique numa linha: contrato (pacote) ou atendimento na Agenda (avulso). */
export const ROTULO_BLOQUEIO: Record<string, string> = { DOMINGO: 'Hoje é domingo: não se cobra.', FERIADO: 'Hoje é feriado nacional: não se cobra.' }
export type DestinoLinha = { tipo: 'contrato'; contratoId: string } | { tipo: 'atendimento'; atendimentoId: string; data: string } | null
export function destinoDaLinha(l: { origem: string; contrato_id: string | null; atendimento_id: string | null; data_ref?: string; data_atendimento?: string | null }): DestinoLinha {
  if (l.origem === 'pacote' && l.contrato_id) return { tipo: 'contrato', contratoId: l.contrato_id }
  const data = l.data_atendimento ?? l.data_ref
  if (l.origem === 'avulso' && l.atendimento_id && data) return { tipo: 'atendimento', atendimentoId: l.atendimento_id, data }
  return null
}
