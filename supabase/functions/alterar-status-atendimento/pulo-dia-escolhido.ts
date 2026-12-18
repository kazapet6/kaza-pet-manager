import type { SupabaseClient } from 'npm:@supabase/supabase-js@2.112.2'
import { calcularDisponibilidade, calcularDisponibilidadeNoHorario, calcularPossibilidadesDisponibilidade } from '../_shared/motor/motor.ts'
import { carregarDadosDisponibilidadeComCliente } from '../_shared/motor/supabase.ts'
import { calcularHashRemarcacao, type RemarcacaoIntent } from '../../../frontend/src/remarcacao/contrato.ts'
import { montarPlanoRemarcacaoRpc } from '../../../frontend/src/remarcacao/plano.ts'
import { LIMITE_PULOS_SEM_ADMIN, classificarMudancaData, diasDaSemanaSeguinte, mensagemConflitoPulo } from '../../../frontend/src/remarcacao/puloDiaEscolhido.ts'
import type { AlterarStatusIntent, AlterarStatusResposta, PreviaPuloResposta } from '../_shared/status-atendimento.ts'

type Pulo = Extract<AlterarStatusIntent, { acao: 'pular_banho' }>
type Previa = Extract<AlterarStatusIntent, { acao: 'pular_previa' }>
type Alvo = { ordem: number; ocorrenciaId: string; atendimentoId: string; grupoId: string; petId: string; status: 'agendado' | 'confirmado'; inicioEsperado: string; responsavelAtual: string | null; dataAnterior: string; dataNova: string; horarioNovo: string; escolhido: boolean }
type Contexto = { status: 'planejado'; semanas?: number; cicloId: string; contratoId: string; modalidade: string; cicloTaxidogId: string | null; responsavelPadrao: string; configuracaoVersao: number; ocupacaoVersao: number; pulosUsados: number; exigeAdmin: boolean; cicloTermina: string; alvos: Alvo[] }
type Invalido = Extract<AlterarStatusResposta, { status: 'invalido' }>

const invalido = (codigo: Invalido['codigo'], mensagem: string, extra: Partial<Invalido> = {}): Invalido => ({ status: 'invalido', codigo, mensagem, ...extra })
const minutos = (h: string) => { const [a, b] = h.split(':').map(Number); return a * 60 + b }
const hhmm = (m: number) => String(Math.floor(m / 60)).padStart(2, '0') + ':' + String(m % 60).padStart(2, '0')

async function chaveEstavel(valor: string): Promise<string> {
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(valor)))
  hash[6] = (hash[6] & 0x0f) | 0x40
  hash[8] = (hash[8] & 0x3f) | 0x80
  const h = Array.from(hash.slice(0, 16), (b) => b.toString(16).padStart(2, '0')).join('')
  return h.slice(0, 8) + '-' + h.slice(8, 12) + '-' + h.slice(12, 16) + '-' + h.slice(16, 20) + '-' + h.slice(20, 32)
}

// Verdadeiro quando o banco ainda não tem as funções novas (migration candidata não aplicada).
export function funcaoAusente(erro: { code?: string; message?: string } | null | undefined): boolean {
  return Boolean(erro && (erro.code === 'PGRST202' || erro.code === '42883' || /could not find the function|does not exist/i.test(erro.message ?? '')))
}
const indisponivelNoBanco = () => invalido('PULO_DIA_ESCOLHIDO_INDISPONIVEL', 'A escolha de dia e horário ainda não está disponível. Use o pulo comum.')

async function dataDoAtendimento(admin: SupabaseClient, atendimentoId: string): Promise<string | null> {
  const { data, error } = await admin.from('atendimentos').select('grupos_agendamento(data_operacional)').eq('id', atendimentoId).maybeSingle()
  if (error) throw error
  const grupo = (data as { grupos_agendamento?: { data_operacional?: string } | { data_operacional?: string }[] } | null)?.grupos_agendamento
  const g = Array.isArray(grupo) ? grupo[0] : grupo
  return g?.data_operacional ?? null
}

// Procura um horário livre para uma ocorrência (com as demais ocorrências movidas liberando seus lugares).
async function planejarAlvo(ctx: Contexto, alvo: Alvo, ids: string[], admin: SupabaseClient, chave: string) {
  const servicos = await admin.from('atendimento_servicos').select('id,servico_id,origem').eq('atendimento_id', alvo.atendimentoId).eq('ativo', true)
  if (servicos.error) throw servicos.error
  const mapa = new Map<string, string>((servicos.data ?? []).map((s) => [String(s.servico_id), String(s.id)]))
  const solicitados = (servicos.data ?? []).filter((s) => s.origem === 'solicitado').map((s) => String(s.servico_id))
  const modalidade = ctx.modalidade === 'taxidog' ? 'taxidog' as const : 'sem_transporte' as const
  const horario = minutos(alvo.horarioNovo)
  const entrada = { petId: alvo.petId, servicoIds: solicitados, data: alvo.dataNova, preferenciaFuncionario: 'obrigatorio' as const,
    funcionarioPreferidoId: ctx.responsavelPadrao, tipoPlanejamento: 'normal' as const, modalidade, cicloTaxidogId: modalidade === 'taxidog' ? ctx.cicloTaxidogId : null }
  const dados = await carregarDadosDisponibilidadeComCliente(entrada, admin, undefined, ids)
  const resultado = modalidade === 'taxidog' ? calcularDisponibilidade(entrada, dados) : calcularDisponibilidadeNoHorario(entrada, dados, horario)
  const opcao = modalidade === 'taxidog' ? resultado.opcoes.find((o) => o.cicloTaxidog?.coletaInicio === horario) : resultado.opcoes[0]
  if (!opcao || opcao.servicos.length !== mapa.size || opcao.servicos.some((s) => !mapa.has(s.id))) return null
  const remarcacao: RemarcacaoIntent = {
    chaveIdempotencia: await chaveEstavel(chave + ':' + alvo.atendimentoId), atendimentoId: alvo.atendimentoId,
    grupoAgendamentoIdEsperado: alvo.grupoId, statusEsperado: alvo.status, inicioOperacionalEsperado: alvo.inicioEsperado,
    funcionarioResponsavelIdEsperado: alvo.responsavelAtual, funcionarioResponsavelId: ctx.responsavelPadrao, data: alvo.dataNova,
    horarioEscolhido: modalidade === 'taxidog' ? null : horario, modalidade, cicloTaxidogId: entrada.cicloTaxidogId,
    versaoConfiguracaoConsultada: ctx.configuracaoVersao, versaoOcupacaoConsultada: ctx.ocupacaoVersao,
  }
  const plano = montarPlanoRemarcacaoRpc(remarcacao, dados, opcao, mapa, await calcularHashRemarcacao(remarcacao))
  return { ...plano, planoMotor: { ...opcao, petPorte: dados.pets[0].porte, petSexo: dados.pets[0].sexo } }
}

async function planejar(admin: SupabaseClient, atendimentoId: string, usuarioId: string, inicio: string, autorizado: boolean, data: string, horario: string) {
  const { data: ctx, error } = await admin.rpc('planejar_pulo_dia_escolhido_061', { p_atendimento_id: atendimentoId, p_usuario_id: usuarioId, p_inicio_esperado: inicio, p_autorizado: autorizado, p_data_escolhida: data, p_horario: horario })
  return { ctx, error }
}

/** Prévia: dias válidos, horários realmente livres no dia escolhido e datas das próximas ocorrências. Não grava nada. */
export async function previaPuloDiaEscolhido(intencao: Previa, usuarioId: string, podeAutorizar: boolean, admin: SupabaseClient): Promise<PreviaPuloResposta> {
  const inicio = new Date(intencao.inicioOperacionalEsperado).toISOString()
  const dataAtual = await dataDoAtendimento(admin, intencao.atendimentoId)
  if (!dataAtual) return invalido('PULO_INDISPONIVEL', 'Atendimento não encontrado. Atualize a Agenda.')
  const dias = diasDaSemanaSeguinte(dataAtual)
  const dataEscolhida = intencao.dataEscolhida ?? null
  // Item 4: qualquer semana DEPOIS da semana do banho vale como pulo; a mesma semana é remarcação.
  if (dataEscolhida && classificarMudancaData(dataAtual, dataEscolhida) !== 'pulo') return invalido('PULO_DATA_INVALIDA', 'Para a mesma semana use a remarcação; datas de semanas anteriores não são permitidas.')
  const dia = dataEscolhida ?? dias[0]
  const horarioBase = intencao.horarioEscolhido ?? '08:00'
  const { ctx, error } = await planejar(admin, intencao.atendimentoId, usuarioId, inicio, podeAutorizar, dia, horarioBase)
  if (error) { if (funcaoAusente(error)) return indisponivelNoBanco(); throw error }
  if (ctx?.status !== 'planejado') {
    if (ctx?.codigo === 'PULO_LIMITE') return { status: 'previa', dias, horarios: [], dataEscolhida, horarioEscolhido: null, alvos: [], cicloTermina: null, pulosUsados: Number((ctx as { pulosUsados?: number }).pulosUsados ?? LIMITE_PULOS_SEM_ADMIN), pulosAntes: Number((ctx as { pulosUsados?: number }).pulosUsados ?? LIMITE_PULOS_SEM_ADMIN), limitePulos: LIMITE_PULOS_SEM_ADMIN, exigeAdmin: false, conflito: { data: dia, mensagem: String(ctx.mensagem) } }
    if (ctx?.codigo === 'PULO_EXIGE_ADMIN') return { status: 'previa', dias, horarios: [], dataEscolhida, horarioEscolhido: null, alvos: [], cicloTermina: null, pulosUsados: LIMITE_PULOS_SEM_ADMIN, limitePulos: LIMITE_PULOS_SEM_ADMIN, exigeAdmin: true, conflito: null }
    return ctx as Invalido
  }
  const c = ctx as Contexto
  const base = { status: 'previa' as const, dias, limitePulos: LIMITE_PULOS_SEM_ADMIN, exigeAdmin: c.exigeAdmin, pulosUsados: c.pulosUsados, pulosAntes: c.pulosUsados - (c.semanas ?? 1) }
  if (!dataEscolhida) return { ...base, horarios: [], dataEscolhida: null, horarioEscolhido: null, alvos: [], cicloTermina: null, conflito: null }

  // Horários livres no dia escolhido para a ocorrência pulada (as ocorrências movidas liberam seus lugares).
  const ids = c.alvos.map((a) => a.atendimentoId)
  const primeiro = c.alvos.find((a) => a.escolhido) ?? c.alvos[0]
  const servicos = await admin.from('atendimento_servicos').select('servico_id,origem').eq('atendimento_id', primeiro.atendimentoId).eq('ativo', true)
  if (servicos.error) throw servicos.error
  const modalidade = c.modalidade === 'taxidog' ? 'taxidog' as const : 'sem_transporte' as const
  const entrada = { petId: primeiro.petId, servicoIds: (servicos.data ?? []).filter((s) => s.origem === 'solicitado').map((s) => String(s.servico_id)), data: dataEscolhida,
    preferenciaFuncionario: 'obrigatorio' as const, funcionarioPreferidoId: c.responsavelPadrao, tipoPlanejamento: 'normal' as const, modalidade, cicloTaxidogId: modalidade === 'taxidog' ? c.cicloTaxidogId : null }
  const dados = await carregarDadosDisponibilidadeComCliente(entrada, admin, undefined, ids)
  const opcoes = (modalidade === 'taxidog' ? calcularDisponibilidade(entrada, dados) : calcularPossibilidadesDisponibilidade(entrada, dados)).opcoes
  const horarios = [...new Set(opcoes.map((o) => modalidade === 'taxidog' ? (o.cicloTaxidog?.coletaInicio ?? o.horarioApresentado) : o.horarioApresentado))].sort((a, b) => a - b).map(hhmm)
  if (!intencao.horarioEscolhido) return { ...base, horarios, dataEscolhida, horarioEscolhido: null, alvos: [], cicloTermina: null, conflito: null }
  if (!horarios.includes(intencao.horarioEscolhido)) return { ...base, horarios, dataEscolhida, horarioEscolhido: null, alvos: [], cicloTermina: null, conflito: { data: dataEscolhida, mensagem: mensagemConflitoPulo(dataEscolhida) } }

  // Com horário escolhido: confere se TODAS as ocorrências da sequência cabem (mesma regra da confirmação).
  const alvos = c.alvos
  let conflito: { data: string; mensagem: string } | null = null
  for (const alvo of alvos) {
    if (!(await planejarAlvo(c, alvo, ids, admin, 'previa'))) { conflito = { data: alvo.dataNova, mensagem: mensagemConflitoPulo(alvo.dataNova) }; break }
  }
  return { ...base, horarios, dataEscolhida, horarioEscolhido: intencao.horarioEscolhido, conflito,
    alvos: alvos.map((a) => ({ ordem: a.ordem, dataNova: a.dataNova, horarioNovo: a.horarioNovo, escolhido: a.escolhido })), cicloTermina: c.cicloTermina }
}

/** Confirma o pulo com dia e horário escolhidos: tudo ou nada, em uma única transação no banco. */
export async function pularDiaEscolhido(intencao: Pulo, usuarioId: string, autorizado: boolean, admin: SupabaseClient): Promise<AlterarStatusResposta> {
  const { dataEscolhida, horarioEscolhido } = intencao
  if (!dataEscolhida || !horarioEscolhido || !intencao.inicioOperacionalEsperado || !Number.isFinite(Date.parse(intencao.inicioOperacionalEsperado))) return invalido('PULO_DATA_INVALIDA', 'Escolha o dia e o horário do banho.')
  const inicio = new Date(intencao.inicioOperacionalEsperado).toISOString()
  const chave = await chaveEstavel(['pulo', '060', intencao.atendimentoId, inicio, dataEscolhida, horarioEscolhido].join(':'))
  const argumentos = { p_atendimento_id: intencao.atendimentoId, p_usuario_id: usuarioId, p_inicio_esperado: inicio, p_data_escolhida: dataEscolhida, p_horario: horarioEscolhido }
  const confirmar = async (contexto: unknown, planos: unknown[]) => {
    const { data, error } = await admin.rpc('confirmar_pulo_dia_escolhido_061', { ...argumentos, p_chave: chave, p_motivo: intencao.motivo, p_autorizado: autorizado, p_contexto: contexto, p_planos: planos })
    if (error) { if (funcaoAusente(error)) return indisponivelNoBanco(); throw error }
    return data as AlterarStatusResposta
  }
  // Repetição da mesma operação: devolve o recibo sem mover de novo.
  const recibo = await admin.from('contrato_eventos').select('id').eq('tipo', 'banho_pulado').eq('detalhes->>chaveIdempotencia', chave).maybeSingle()
  if (recibo.error) throw recibo.error
  if (recibo.data) return confirmar({}, [])
  const { ctx, error } = await planejar(admin, intencao.atendimentoId, usuarioId, inicio, autorizado, dataEscolhida, horarioEscolhido)
  if (error) { if (funcaoAusente(error)) return indisponivelNoBanco(); throw error }
  if (ctx?.status !== 'planejado') return ctx as AlterarStatusResposta
  const c = ctx as Contexto
  if (!c.responsavelPadrao || !c.alvos.length || c.alvos[0].status !== intencao.statusEsperado) return invalido('PULO_INDISPONIVEL', 'A rotina foi alterada. Atualize a Agenda.')
  if (new Set(c.alvos.map((a) => a.dataNova)).size !== c.alvos.length) return invalido('PULO_INDISPONIVEL', 'A sequência contém datas sobrepostas.')
  const ids = c.alvos.map((a) => a.atendimentoId)
  const planos = []
  for (const alvo of c.alvos) {
    const plano = await planejarAlvo(c, alvo, ids, admin, chave)
    if (!plano) return invalido('PULO_CONFLITO', mensagemConflitoPulo(alvo.dataNova), { dataConflito: alvo.dataNova })
    planos.push(plano)
  }
  return confirmar(c, planos)
}
