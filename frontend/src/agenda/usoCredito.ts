// Usar crédito de pacote dentro do "Novo agendamento" (regras puras, sem tela e sem rede).
import type { CicloCreditoPet044, Resposta044, SolicitarReaproveitamento044 } from '../../../supabase/functions/_shared/reaproveitamento-044.ts'
import type { Tentativa044 } from '../contratos/reaproveitamentoFluxo.ts'

export const MOTIVO_NOVO_AGENDAMENTO = 'Crédito de pacote usado no Novo agendamento'
export type CreditoUsavel = { chave: string; ocorrenciaId: string; contratoItemId: string; cicloId: string; contratoId: string; pacoteNome: string; servicoId: string; servicoNome: string; dataOriginal: string; versao: number; eventoLiberacaoId: string; modalidade: 'taxidog' | 'sem_transporte'; taxidogCicloId: string | null; funcionarioPadraoId: string }
export type ServicoCatalogo = { id: string; nome: string; precoBase: number; ativo: boolean; exigeCreditoDeServicoId?: string | null }
export type LinhaRevisao = { servicoId: string; nome: string; tipo: 'credito' | 'adicional_pacote' | 'avulso'; valor: number; rotulo: string }

export function creditosUsaveis(ciclos: CicloCreditoPet044[]): CreditoUsavel[] {
  return ciclos.flatMap(c => c.unidades.filter(u => u.reaproveitavel === true && u.estadoComercial === 'disponivel').map(u => ({
    chave: `${u.ocorrenciaId}:${u.contratoItemId}`, ocorrenciaId: String(u.ocorrenciaId), contratoItemId: String(u.contratoItemId), cicloId: c.cicloId, contratoId: c.contratoId,
    pacoteNome: c.pacoteNome, servicoId: String(u.servicoId), servicoNome: String(u.servicoNome), dataOriginal: String(u.data ?? ''), versao: Number(u.versao), eventoLiberacaoId: String(u.eventoLiberacaoId),
    modalidade: c.modalidade, taxidogCicloId: c.taxidogCicloId, funcionarioPadraoId: c.funcionarioPadraoId,
  })))
}

/** Motivo (em português simples) pelo qual este crédito ainda não pode ser marcado; null = pode. */
export function motivoNaoPodeMarcar(creditos: CreditoUsavel[], marcados: string[], alvo: CreditoUsavel): string | null {
  const atuais = creditos.filter(c => marcados.includes(c.chave) && c.chave !== alvo.chave)
  if (atuais.some(c => c.servicoId === alvo.servicoId)) return 'Só um crédito por serviço.'
  if (atuais.some(c => c.ocorrenciaId !== alvo.ocorrenciaId || c.cicloId !== alvo.cicloId)) return 'Só créditos da mesma ocorrência do pacote podem ser usados juntos.'
  return null
}

/** Item 1: os serviços agrupados do pacote (ex.: Banho + Hidratação do mesmo atendimento) andam juntos. Devolve as chaves de todas as unidades da mesma ocorrência. */
export function irmaosDoCredito(creditos: CreditoUsavel[], chave: string): string[] {
  const alvo = creditos.find(c => c.chave === chave)
  if (!alvo) return [chave]
  return creditos.filter(c => c.ocorrenciaId === alvo.ocorrenciaId && c.cicloId === alvo.cicloId).map(c => c.chave)
}

/** Normaliza a escolha: créditos válidos, serviço do crédito sempre incluso, adicionais só com o crédito exigido marcado. */
export function normalizarSelecao(entrada: { servicoIds: string[]; marcados: string[]; creditos: CreditoUsavel[]; catalogo: ServicoCatalogo[]; somenteCreditos?: boolean }) {
  const marcados: string[] = []
  for (const chave of entrada.marcados) {
    const c = entrada.creditos.find(x => x.chave === chave)
    if (!c || marcados.includes(chave)) continue
    // O grupo inteiro entra junto (ou nenhum): nunca sobra só um serviço agrupado marcado.
    const grupo = irmaosDoCredito(entrada.creditos, chave).filter(k => !marcados.includes(k))
    const aceitos: string[] = []
    let ok = true
    for (const k of grupo) {
      const g = entrada.creditos.find(x => x.chave === k)!
      if (motivoNaoPodeMarcar(entrada.creditos, [...marcados, ...aceitos], g)) { ok = false; break }
      aceitos.push(k)
    }
    if (ok) marcados.push(...aceitos)
  }
  const creditoServicoIds = marcados.map(ch => entrada.creditos.find(c => c.chave === ch)!.servicoId)
  const exigido = (id: string) => entrada.catalogo.find(s => s.id === id)?.exigeCreditoDeServicoId ?? null
  const permitido = (id: string) => { const req = exigido(id); return !req || creditoServicoIds.includes(req) }
  // somenteCreditos: servidor ainda sem suporte a servicos extras junto com crédito.
  const servicoIds = [...new Set([...entrada.servicoIds, ...creditoServicoIds])].filter(permitido).filter(id => !(entrada.somenteCreditos && marcados.length && !creditoServicoIds.includes(id)))
  return { marcados, servicoIds, creditoServicoIds, adicionalIds: servicoIds.filter(id => !creditoServicoIds.includes(id)) }
}

/** Serviços que só existem quando o crédito exigido está marcado (ex.: Tosa na tesoura). */
export function adicionaisDePacoteVisiveis<T extends ServicoCatalogo>(catalogo: T[], creditoServicoIds: string[]) {
  return catalogo.filter(s => s.ativo && !!s.exigeCreditoDeServicoId && creditoServicoIds.includes(s.exigeCreditoDeServicoId))
}

export function montarLinhasRevisao(entrada: { solicitados: { id: string; nome: string }[]; valoresCalculados: { servicoId: string; valorCalculado: number }[]; creditoServicoIds: string[]; catalogo: ServicoCatalogo[] }): { linhas: LinhaRevisao[]; total: number; nadaACobrar: boolean } {
  const linhas = entrada.solicitados.map((s): LinhaRevisao => {
    if (entrada.creditoServicoIds.includes(s.id)) return { servicoId: s.id, nome: s.nome, tipo: 'credito', valor: 0, rotulo: 'Incluso no pacote (crédito)' }
    const cat = entrada.catalogo.find(x => x.id === s.id)
    if (cat?.exigeCreditoDeServicoId) return { servicoId: s.id, nome: s.nome, tipo: 'adicional_pacote', valor: cat.precoBase, rotulo: 'Adicional do pacote · preço base' }
    return { servicoId: s.id, nome: s.nome, tipo: 'avulso', valor: entrada.valoresCalculados.find(v => v.servicoId === s.id)?.valorCalculado ?? cat?.precoBase ?? 0, rotulo: 'Serviço avulso' }
  })
  const total = Math.round(linhas.reduce((t, l) => t + Math.round(l.valor * 100), 0)) / 100
  return { linhas, total, nadaACobrar: total === 0 }
}

export function montarPedidoCredito(entrada: { marcados: CreditoUsavel[]; adicionalIds: string[]; data: string; horario: string; funcionarioResponsavelId: string }): SolicitarReaproveitamento044 {
  const creditos = [...entrada.marcados].sort((a, b) => a.ocorrenciaId.localeCompare(b.ocorrenciaId) || a.contratoItemId.localeCompare(b.contratoItemId))
  const [primeiro] = creditos
  if (!primeiro) throw new Error('Nenhum crédito marcado.')
  const adicionais = [...new Set(entrada.adicionalIds)].sort()
  return { contratoId: primeiro.contratoId, cicloId: primeiro.cicloId, creditos: creditos.map(c => ({ ocorrenciaId: c.ocorrenciaId, contratoItemId: c.contratoItemId, versaoEsperada: c.versao, eventoLiberacaoId: c.eventoLiberacaoId })), data: entrada.data, horario: entrada.horario, funcionarioResponsavelId: entrada.funcionarioResponsavelId, motivo: MOTIVO_NOVO_AGENDAMENTO, ...(adicionais.length ? { adicionais } : {}) }
}

const MENSAGENS: Record<string, string> = {
  CREDITO_NAO_DISPONIVEL: 'Este crédito mudou e não está mais disponível. Atualize o agendamento e escolha de novo.',
  LIBERACAO_NAO_COMPROVADA: 'A liberação deste crédito não pôde ser comprovada. Atualize o agendamento.',
  DISPONIBILIDADE_ALTERADA: 'A Agenda mudou enquanto você confirmava. Consulte o horário de novo. Nenhum crédito foi usado.',
  CAPACIDADE_INDISPONIVEL: 'Não há mais vaga para este horário. Escolha outro. Nenhum crédito foi usado.',
  ADICIONAL_NAO_PERMITIDO: 'O serviço adicional não pôde ser incluído. Nada foi criado e nenhum crédito foi usado.',
  ADICIONAL_SEM_CREDITO: 'O serviço adicional exige o crédito do pacote marcado. Nada foi criado.',
  ADICIONAIS_INDISPONIVEIS: 'Os serviços adicionais ainda não estão liberados no sistema. Nada foi criado.',
  MODALIDADE_INCOMPATIVEL: 'O transporte escolhido não combina com o do pacote. Nada foi criado.',
}
export function mensagemRecusaCredito(r: Resposta044): string {
  const codigo = 'codigo' in r ? r.codigo : ''
  return MENSAGENS[codigo] ?? ('mensagem' in r ? r.mensagem : 'Não foi possível usar o crédito.')
}

type Fluxo = { recuperar(c: string, o: string, i: string): Promise<Tentativa044 | null>; preparar(p: SolicitarReaproveitamento044, o: string, i: string): Promise<unknown>; confirmar(c: string, o: string, i: string): Promise<Resposta044>; alterar(c: string, o: string, i: string, nova?: string): Promise<void | undefined> }
/** Usa o MESMO caminho do Reaproveitar (preparar + confirmar assinados, chave de repetição guardada). */
export async function confirmarComCredito(fluxo: Fluxo, pedido: SolicitarReaproveitamento044): Promise<Extract<Resposta044, { status: 'reservado' }>> {
  const { cicloId } = pedido, [principal] = pedido.creditos
  const o = principal.ocorrenciaId, i = principal.contratoItemId
  const anterior = await fluxo.recuperar(cicloId, o, i)
  const igual = !!anterior && JSON.stringify(anterior.pedido) === JSON.stringify(pedido)
  if (anterior && !igual) {
    if (anterior.enviada && anterior.resultado?.status !== 'recusado') throw new Error('Existe uma tentativa anterior de usar este crédito ainda sem resposta. Abra o contrato, confira o resultado e só depois tente de novo.')
    await fluxo.alterar(cicloId, o, i)
  } else if (anterior?.resultado?.status === 'recusado') await fluxo.alterar(cicloId, o, i)
  else if (anterior?.resultado?.status === 'reservado') return anterior.resultado
  await fluxo.preparar(pedido, o, i)
  const r = await fluxo.confirmar(cicloId, o, i)
  if (r.status === 'reservado') return r
  throw new Error(mensagemRecusaCredito(r))
}
