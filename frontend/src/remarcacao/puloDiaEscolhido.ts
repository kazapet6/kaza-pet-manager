// Regra do "Pular banho" com dia e horário escolhidos (definição do dono, 10/12/2026).
// Datas civis (America/Sao_Paulo) tratadas como "AAAA-MM-DD", sem fuso. Esta é a MESMA regra
// aplicada pelo banco (função planejar_pulo_dia_escolhido_060); aqui ela serve à prévia da tela,
// ao servidor de borda e aos testes.

export const LIMITE_PULOS_SEM_ADMIN = 2

export type OcorrenciaPulo = { ordem: number; data: string; horario: string; estado?: string }
export type AlvoPulo = { ordem: number; dataAnterior: string; dataNova: string; horarioNovo: string; escolhido: boolean }
export type PlanoPulo =
  | { ok: true; alvos: AlvoPulo[]; cicloTermina: string; pulosUsados: number; exigeAdmin: false }
  | { ok: true; alvos: AlvoPulo[]; cicloTermina: string; pulosUsados: number; exigeAdmin: true }
  | { ok: false; codigo: 'DATA_FORA_DA_SEMANA_SEGUINTE' | 'HORARIO_INVALIDO' | 'OCORRENCIA_NAO_ENCONTRADA' | 'OCORRENCIA_ENCERRADA' | 'PULO_EXIGE_ADMIN'; mensagem: string }

function dia(data: string): number {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(data)) throw new Error('Data inválida.')
  const ms = Date.parse(data + 'T00:00:00.000Z')
  if (!Number.isFinite(ms) || new Date(ms).toISOString().slice(0, 10) !== data) throw new Error('Data inválida.')
  return ms / 86_400_000
}
const texto = (n: number) => new Date(n * 86_400_000).toISOString().slice(0, 10)
// Segunda-feira da semana civil (segunda a domingo) que contém o dia.
const segunda = (n: number) => n - ((n + 3) % 7 + 7) % 7

export function somarDias(data: string, dias: number): string { return texto(dia(data) + dias) }
export function diaDaSemana(data: string): number { return (dia(data) + 4) % 7 } // 0 = domingo
/** Os 7 dias (segunda a domingo) da semana civil seguinte à da data informada. */
export function diasDaSemanaSeguinte(dataAtual: string): string[] {
  const primeiro = segunda(dia(dataAtual)) + 7
  return Array.from({ length: 7 }, (_, i) => texto(primeiro + i))
}
export function dataNaSemanaSeguinte(dataAtual: string, escolhida: string): boolean {
  try { return diasDaSemanaSeguinte(dataAtual).includes(escolhida) } catch { return false }
}
/** Mesma data da rotina (dia da semana fixo) na semana seguinte à da data informada. */
export function mesmoDiaFixoSemanaSeguinte(data: string, diaSemanaFixo: number): string {
  return texto(segunda(dia(data)) + 7 + (diaSemanaFixo + 6) % 7)
}
export function horarioValido(h: string): boolean { return /^([01]\d|2[0-3]):[0-5]\d$/.test(h) }

/**
 * Calcula o resultado do pulo. `ocorrencias` = todas as ocorrências do ciclo em ordem (as já
 * realizadas incluídas: ficam intactas). A ocorrência pulada vai para o dia/horário escolhidos;
 * as seguintes ainda não realizadas andam para a semana seguinte, mantendo dia e horário da rotina.
 */
export function planejarPuloDiaEscolhido(entrada: {
  ocorrencias: OcorrenciaPulo[]; ordemPulada: number; dataEscolhida: string; horarioEscolhido: string
  diaSemanaFixo: number; pulosJaUsados: number; administrador: boolean
}): PlanoPulo {
  const { ocorrencias, ordemPulada, dataEscolhida, horarioEscolhido, diaSemanaFixo, pulosJaUsados, administrador } = entrada
  const alvo = ocorrencias.find((o) => o.ordem === ordemPulada)
  if (!alvo) return { ok: false, codigo: 'OCORRENCIA_NAO_ENCONTRADA', mensagem: 'Este banho não pertence ao ciclo do pacote.' }
  const abertas = ocorrencias.filter((o) => o.ordem >= ordemPulada)
  if (abertas.some((o) => o.estado !== undefined && o.estado !== 'agendado' && o.estado !== 'confirmado'))
    return { ok: false, codigo: 'OCORRENCIA_ENCERRADA', mensagem: 'Há banhos já realizados ou encerrados a partir deste. O pulo não é possível.' }
  if (!dataNaSemanaSeguinte(alvo.data, dataEscolhida))
    return { ok: false, codigo: 'DATA_FORA_DA_SEMANA_SEGUINTE', mensagem: 'Escolha um dia da semana seguinte (segunda a domingo).' }
  if (!horarioValido(horarioEscolhido))
    return { ok: false, codigo: 'HORARIO_INVALIDO', mensagem: 'Escolha um horário válido.' }
  if (pulosJaUsados >= LIMITE_PULOS_SEM_ADMIN && !administrador)
    return { ok: false, codigo: 'PULO_EXIGE_ADMIN', mensagem: 'A partir do terceiro pulo, é necessária autorização administrativa.' }
  const alvos: AlvoPulo[] = abertas.map((o) => o.ordem === ordemPulada
    ? { ordem: o.ordem, dataAnterior: o.data, dataNova: dataEscolhida, horarioNovo: horarioEscolhido, escolhido: true }
    : { ordem: o.ordem, dataAnterior: o.data, dataNova: mesmoDiaFixoSemanaSeguinte(o.data, diaSemanaFixo), horarioNovo: o.horario, escolhido: false })
  const anteriores = ocorrencias.filter((o) => o.ordem < ordemPulada).map((o) => o.data)
  const todas = [...anteriores, ...alvos.map((a) => a.dataNova)]
  const cicloTermina = todas.reduce((maior, d) => (d > maior ? d : maior))
  const usados = pulosJaUsados + 1
  return { ok: true, alvos, cicloTermina, pulosUsados: usados, exigeAdmin: pulosJaUsados >= LIMITE_PULOS_SEM_ADMIN } as PlanoPulo
}

export const formatarDiaMes = (data: string) => `${data.slice(8, 10)}/${data.slice(5, 7)}`
export const formatarDataCompleta = (data: string) => `${data.slice(8, 10)}/${data.slice(5, 7)}/${data.slice(0, 4)}`

/** Texto da prévia mostrado antes de confirmar. */
export function textoPreviaPulo(p: { dataEscolhida: string; horario: string; proximas: string[]; cicloTermina: string; pulosUsados: number }): string {
  const proximas = p.proximas.length ? p.proximas.map(formatarDiaMes).join(', ') : 'nenhum'
  return `Este banho: ${formatarDiaMes(p.dataEscolhida)} ${p.horario}. Próximos: ${proximas}. Ciclo termina em ${formatarDiaMes(p.cicloTermina)}. Pulos usados: ${p.pulosUsados} de ${LIMITE_PULOS_SEM_ADMIN}.`
}

/** Mensagem simples de conflito: nomeia a data que impediu o pulo. */
export function mensagemConflitoPulo(dataConflito: string | null): string {
  return dataConflito
    ? `Não há horário livre em ${formatarDataCompleta(dataConflito)}. Nada foi alterado.`
    : 'Não foi possível reprogramar todos os banhos. Nada foi alterado.'
}

// ---- Item 4 (remarcar e pular em uma acao so) ----
/** Quantas semanas civis (segunda a domingo) o destino está depois da data original. 0 = mesma semana; negativo = antes. */
export function semanasDeDistancia(original: string, destino: string): number {
  return Math.round((segunda(dia(destino)) - segunda(dia(original))) / 7)
}
export type ClasseMudancaData = 'remarcacao' | 'pulo' | 'anterior'
/** Mesma semana = remarcação; semana depois = pulo de banho; semana antes = não permitida. */
export function classificarMudancaData(original: string, destino: string): ClasseMudancaData {
  const s = semanasDeDistancia(original, destino)
  return s === 0 ? 'remarcacao' : s > 0 ? 'pulo' : 'anterior'
}
/** Por que um dia do calendário não pode ser escolhido (null = pode). Mesma lógica do servidor (função planejar_pulo_dia_escolhido_061). */
export function motivoBloqueioData(entrada: { original: string; destino: string; pulosJaUsados: number; houveMudancaDeServico: boolean }): string | null {
  const s = semanasDeDistancia(entrada.original, entrada.destino)
  if (s < 0) return 'Bloqueado: esta data é de uma semana anterior ao banho. Escolha esta semana ou as seguintes.'
  if (s === 0) return null
  if (entrada.houveMudancaDeServico) return 'Bloqueado: para outra semana (pulo de banho) só mudam data e horário. Desfaça a troca de serviço ou do TaxiDog.'
  if (entrada.pulosJaUsados + s > LIMITE_PULOS_SEM_ADMIN) {
    return `Bloqueado: passa do limite de pulos do ciclo (${entrada.pulosJaUsados} de ${LIMITE_PULOS_SEM_ADMIN} usados; esta data usaria ${s}).`
  }
  return null
}
