// Estado do texto de uma mensagem, em linguagem simples. Sem rede, sem banco.

export type SubmissaoMeta = { evento_codigo: string; versao: number; estados: { estado: string }[] }
export type EstadoTexto = 'em_uso' | 'rascunho' | 'publicado' | 'aguardando' | 'aprovado' | 'recusado' | 'pausado' | 'desconhecido'

const aguardando = ['RESERVADO', 'PENDING', 'INCERTO', 'IN_APPEAL']
const recusado = ['REJECTED', 'RECUSADO']
const pausado = ['PAUSED', 'DISABLED', 'LIMIT_EXCEEDED', 'DELETED', 'PENDING_DELETION', 'ARCHIVED']

export function estadoDoTexto(e: {
  evento: string; temRascunho: boolean; versaoRascunho: number; versaoPublicada?: number; submissoes: SubmissaoMeta[] | null
}): { estado: EstadoTexto; texto: string } {
  if (!e.temRascunho) return { estado: 'em_uso', texto: 'Texto atual em uso. Edite e salve para criar uma nova versão.' }
  if (e.versaoPublicada !== e.versaoRascunho) {
    return { estado: 'rascunho', texto: 'Rascunho salvo. Ainda não vale para os clientes.' }
  }
  if (!e.submissoes) return { estado: 'desconhecido', texto: 'Não foi possível conferir a aprovação na Meta.' }
  const envio = e.submissoes.find(s => s.evento_codigo === e.evento && s.versao === e.versaoRascunho)
  const meta = envio?.estados[0]?.estado
  if (!meta) {
    return { estado: 'publicado', texto: 'Texto pronto. O administrador precisa enviá-lo para aprovação da Meta. Até lá, continua o texto antigo.' }
  }
  if (meta === 'APPROVED') {
    return { estado: 'aprovado', texto: 'Aprovado pela Meta. Falta o administrador vincular e ligar o texto novo, se ainda não fez.' }
  }
  if (recusado.includes(meta)) {
    return { estado: 'recusado', texto: 'Recusado pela Meta. Revise o texto (sem promoção) e salve de novo.' }
  }
  if (pausado.includes(meta)) {
    return { estado: 'pausado', texto: 'Modelo pausado ou desativado pela Meta. Peça ajuda ao administrador.' }
  }
  if (aguardando.includes(meta)) {
    return { estado: 'aguardando', texto: 'Aguardando aprovação da Meta. O texto antigo continua sendo enviado.' }
  }
  return { estado: 'desconhecido', texto: 'Não foi possível conferir a aprovação na Meta.' }
}
