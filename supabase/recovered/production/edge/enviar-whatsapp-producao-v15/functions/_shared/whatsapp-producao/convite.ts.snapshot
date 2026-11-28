import { prepararTemplateConfirmacaoHml } from '../../mensageria-confirmacao-hml/templateConfirmacao.ts'

export const NOME_TEMPLATE_CONFIRMACAO = 'kaza_confirmacao_agendamento'

type ModeloMeta = {
  name?: unknown
  language?: unknown
  category?: unknown
  status?: unknown
  components?: Array<{ type: string; text?: string; buttons?: Array<{ type: string; text: string }> }>
}

export async function prepararConviteProducao(
  modelo: ModeloMeta,
  destinoE164: string,
  testeAutorizadoE164: string,
  valores: { tutor: string; pet: string; data: string; hora: string },
) {
  const body = modelo.components?.find((componente) => componente.type === 'BODY')
  const botoes = modelo.components?.find((componente) => componente.type === 'BUTTONS')?.buttons
  const variaveis = [...(body?.text ?? '').matchAll(/\{\{(\d+)\}\}/g)].map((match) => match[1]).join(',')
  if (modelo.name !== NOME_TEMPLATE_CONFIRMACAO || modelo.language !== 'pt_BR' ||
    modelo.category !== 'UTILITY' || modelo.status !== 'APPROVED' || variaveis !== '1,2,3,4' ||
    botoes?.length !== 2 || botoes[0].type !== 'QUICK_REPLY' || botoes[0].text !== 'Confirmar' ||
    botoes[1].type !== 'QUICK_REPLY' || botoes[1].text !== 'Remarcar') {
    throw new Error('TEMPLATE_OFICIAL_INCOMPATIVEL')
  }
  return prepararTemplateConfirmacaoHml({
    destinoE164,
    permitidoE164: testeAutorizadoE164,
    templateNome: NOME_TEMPLATE_CONFIRMACAO,
    idioma: 'pt_BR',
    parametros: [valores.tutor, valores.pet, valores.data, valores.hora],
  })
}
