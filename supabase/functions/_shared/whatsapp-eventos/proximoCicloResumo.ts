// Modelo de referência (sem banco) da data que o "Resumo de uso do pacote" mostra quando NÃO há próximo
// atendimento agendado. Espelha supabase/candidatas/resumo_proximo_ciclo_20261209.sql e usa a mesma conta
// da renovação automática (proximaAncora em supabase/functions/renovar-contrato/servico.ts).
// Não é chamado pelo envio; serve para testar a regra.
export type CicloSeguinte = { estado: 'reservado' | 'em_andamento' | 'concluido' | 'requer_revisao' | 'cancelado'; dataAncora: string }

export type EntradaProximoCiclo = {
  contratoAtivo: boolean
  renovacaoAutomatica: boolean
  cicloPago: boolean
  creditosPendentes: number // créditos do ciclo que não estão consumidos nem perdidos
  valorContratado: number
  cicloSeguinte: CicloSeguinte | null
  outroCicloPosterior?: boolean // existe ciclo com número maior que o seguinte
  datasDoCiclo: string[] // datas planejadas (yyyy-mm-dd) das ocorrências do ciclo
  ultimaDataDoCiclo: string | null // maior data atual de crédito do ciclo
  hoje: string
  cadenciaBanhoDias: number | null // 7 ou 14 quando o banho tem essa cadência
}

const DIA = 86_400_000
const t = (d: string) => Date.parse(`${d}T00:00:00Z`)

// Devolve yyyy-mm-dd ou null (null = "não dá para calcular com segurança": mantém o texto de antes).
export function dataProximoCiclo(e: EntradaProximoCiclo): string | null {
  if (!e.contratoAtivo || !e.renovacaoAutomatica) return null
  if (e.valorContratado > 0 && !e.cicloPago) return null
  // Regra A: só quando o ciclo atual foi todo usado (perdido não conta como pendente).
  if (e.creditosPendentes > 0) return null
  if (e.cicloSeguinte) {
    return ['reservado', 'em_andamento', 'concluido'].includes(e.cicloSeguinte.estado) ? e.cicloSeguinte.dataAncora : null
  }
  const datas = [...new Set(e.datasDoCiclo)].sort()
  if (!datas.length || !e.ultimaDataDoCiclo) return null
  const planejadas = datas.map(t)
  const intervalos = planejadas.slice(1).map((d, i) => d - planejadas[i])
  const uniforme = intervalos.length > 0 && intervalos[0] > 0 && intervalos.every(i => i === intervalos[0])
  const intervalo = e.cadenciaBanhoDias === 7 || e.cadenciaBanhoDias === 14 ? e.cadenciaBanhoDias * DIA : uniforme ? intervalos[0] : 7 * DIA
  const fim = planejadas[planejadas.length - 1]
  const limite = Math.max(t(e.ultimaDataDoCiclo) + DIA, t(e.hoje))
  const passos = Math.max(1, Math.ceil((limite - fim) / intervalo))
  return new Date(fim + passos * intervalo).toISOString().slice(0, 10)
}

// O que vai na variável DATA_PROXIMO_BANHO.
export function dataProximoBanhoDoResumo(proximoAgendado: string | null, e: EntradaProximoCiclo, total: number, utilizados: number): string {
  if (proximoAgendado) return proximoAgendado
  const ciclo = dataProximoCiclo(e)
  if (ciclo) return ciclo
  return total === utilizados ? 'Não há outro banho neste ciclo' : 'A definir'
}
