import { prepararCorpoMeta } from './templates.ts'

export const modelosParaRevisao = [
  {
    evento: 'COMPROVANTE_AGENDAMENTO', rotulo: 'Comprovante de agendamento',
    nome: 'kaza_comprovante_agendamento_v1',
    texto: 'Olá, {{NOME_TUTOR}}. Registramos o agendamento de {{NOME_PET}} para {{DATA_AGENDAMENTO}}. Equipe Kaza Pet Care.',
    exemplos: { NOME_TUTOR: 'Alex', NOME_PET: 'Pipoca', DATA_AGENDAMENTO: '15/12/2026' },
  },
  {
    evento: 'RESUMO_USO_PACOTE', rotulo: 'Resumo de utilização do pacote',
    nome: 'kaza_resumo_uso_pacote_v1',
    texto: 'Olá, {{NOME_TUTOR}}. O banho de {{NOME_PET}} foi utilizado. Neste ciclo, foram usados {{BANHOS_UTILIZADOS}} de {{TOTAL_BANHOS_PACOTE}} banhos. Restam {{BANHOS_RESTANTES}} banhos. Equipe Kaza Pet Care.',
    exemplos: { NOME_TUTOR: 'Alex', NOME_PET: 'Pipoca', BANHOS_UTILIZADOS: '2', TOTAL_BANHOS_PACOTE: '4', BANHOS_RESTANTES: '2' },
  },
  {
    evento: 'AGENDAMENTO_REMARCADO', rotulo: 'Remarcação de agendamento',
    nome: 'kaza_agendamento_remarcado_v1',
    texto: 'Olá, {{NOME_TUTOR}}. O agendamento de {{NOME_PET}} foi alterado para {{DATA_AGENDAMENTO}}. Equipe Kaza Pet Care.',
    exemplos: { NOME_TUTOR: 'Alex', NOME_PET: 'Pipoca', DATA_AGENDAMENTO: '16/12/2026' },
  },
  {
    evento: 'AGENDAMENTO_CANCELADO', rotulo: 'Cancelamento de agendamento',
    nome: 'kaza_agendamento_cancelado_v1',
    texto: 'Olá, {{NOME_TUTOR}}. O agendamento de {{NOME_PET}} previsto para {{DATA_AGENDAMENTO}} foi cancelado. Equipe Kaza Pet Care.',
    exemplos: { NOME_TUTOR: 'Alex', NOME_PET: 'Pipoca', DATA_AGENDAMENTO: '15/12/2026' },
  },
  {
    evento: 'COBRANCA_DIVIDA_DIARIA', rotulo: 'Cobrança diária de dívida vencida', nome: 'cobranca_divida_diaria',
    texto: "Olá, {{NOME_CLIENTE}}! Aqui é da Kaza Pet. Identificamos {{QTD_PENDENCIAS}} pendência(s) em aberto, no total de {{VALOR_TOTAL}}, a mais antiga com vencimento em {{DATA_VENCIMENTO_MAIS_ANTIGO}}. Se você já pagou, desconsidere esta mensagem. Se tiver qualquer dúvida, use um dos botões abaixo.",
    exemplos: { NOME_CLIENTE: 'Mariana', QTD_PENDENCIAS: '2', VALOR_TOTAL: 'R$ 176,00', DATA_VENCIMENTO_MAIS_ANTIGO: '15/12/2026' },
    botoes: ['Desconheço esta cobrança', 'Falar com a equipe'],
  },
  {
    evento: 'COBRANCA_PACOTE_LEMBRETE', rotulo: 'Lembrete de pagamento do pacote', nome: 'cobranca_pacote_lembrete',
    texto: "Olá, {{NOME_CLIENTE}}! Aqui é da Kaza Pet. Lembrete: o pagamento do seu pacote, no valor de {{VALOR_PACOTE}}, vence em {{DATA_VENCIMENTO}}. Se você já pagou, desconsidere esta mensagem. Dúvidas? Use o botão abaixo para falar com a nossa equipe.",
    exemplos: { NOME_CLIENTE: 'Mariana', VALOR_PACOTE: 'R$ 176,00', DATA_VENCIMENTO: '15/12/2026' },
    botoes: ['Falar com a equipe'],
  },
  {
    evento: 'COBRANCA_PACOTE_VENCIMENTO', rotulo: 'Pagamento do pacote vence hoje', nome: 'cobranca_pacote_vencimento',
    texto: "Olá, {{NOME_CLIENTE}}! Aqui é da Kaza Pet. O pagamento do seu pacote, no valor de {{VALOR_PACOTE}}, vence hoje ({{DATA_VENCIMENTO}}). Se você já pagou, desconsidere esta mensagem. Dúvidas? Use o botão abaixo para falar com a nossa equipe.",
    exemplos: { NOME_CLIENTE: 'Mariana', VALOR_PACOTE: 'R$ 176,00', DATA_VENCIMENTO: '15/12/2026' },
    botoes: ['Falar com a equipe'],
  },
  {
    evento: 'COBRANCA_RESPOSTA_RECEBIDA', rotulo: 'Resposta automática ao clique da cobrança', nome: 'cobranca_resposta_recebida',
    texto: 'Olá, {{NOME_CLIENTE}}! Recebemos sua resposta sobre a cobrança. Nossa equipe vai entrar em contato com você.',
    exemplos: { NOME_CLIENTE: 'Mariana' },
  },
] as const

/** Rótulos dos botões de resposta rápida do modelo preparado (vazio = modelo sem botões). */
export function botoesDoModelo(nome: string): readonly string[] {
  const m = modelosParaRevisao.find(x => x.nome === nome) as { botoes?: readonly string[] } | undefined
  return m?.botoes ?? []
}

export function montarSubmissaoModelo(nome: string) {
  const modelo = modelosParaRevisao.find(m => m.nome === nome)
  if (!modelo) return null
  const exemplos: Readonly<Record<string, string>> = modelo.exemplos
  const { corpo, tags } = prepararCorpoMeta(modelo.texto, Object.keys(exemplos))
  return {
    name: modelo.nome,
    language: 'pt_BR',
    category: 'UTILITY',
    parameter_format: 'POSITIONAL',
    components: [{
      type: 'BODY', text: corpo, example: { body_text: [tags.map(tag => exemplos[tag])] },
    }, ...(botoesDoModelo(nome).length ? [{ type: 'BUTTONS', buttons: botoesDoModelo(nome).map(text => ({ type: 'QUICK_REPLY', text })) }] : [])],
  }
}
