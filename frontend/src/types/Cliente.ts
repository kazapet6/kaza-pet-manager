export type ConsentimentoWhatsAppCadastro = {
  empresaId: string
  unidadeId: string
  origem: 'whatsapp' | 'presencial' | 'contrato' | 'formulario'
  referencia: string
  obtidoEm: string
}

export type Cliente = {
  id: string
  nome: string
  whatsapp: string
  endereco: string
  bairro: string
  cidade: string
  observacoes: string
  criadoEm: string
  autorizarWhatsappCompartilhado?: boolean
  consentimentoWhatsApp?: ConsentimentoWhatsAppCadastro
}
