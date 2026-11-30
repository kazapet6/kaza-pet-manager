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
] as const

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
    }],
  }
}
