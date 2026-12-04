/**
 * Política de elegibilidade de mensagens de pacote.
 * Funções puras; a entrega é responsabilidade do worker já homologado.
 */
export function avaliarEnvioPacote({
  evento, consentimento, ativo, telefoneValido, templateAprovado,
  canalAutorizado, pagamentoPendente = false, eventoJaEnviado = false
}) {
  const eventos = new Set([
    'PACOTE_CONTRATADO','PACOTE_ATIVADO','RESUMO_USO_PACOTE',
    'ULTIMO_BANHO_PACOTE','PACOTE_RENOVADO'
  ]);
  if (!eventos.has(evento)) return { permitido:false, motivo:'evento_desconhecido' };
  if (!ativo || !consentimento) return { permitido:false, motivo:'sem_consentimento' };
  if (!telefoneValido) return { permitido:false, motivo:'telefone_invalido' };
  if (eventoJaEnviado) return { permitido:false, motivo:'duplicidade' };
  if (evento === 'PACOTE_ATIVADO' && pagamentoPendente) {
    return { permitido:false, motivo:'pagamento_pendente' };
  }
  if (!canalAutorizado) return { permitido:false, motivo:'canal_nao_autorizado' };
  if (!templateAprovado) return { permitido:false, motivo:'template_nao_aprovado' };
  return { permitido:true, motivo:null };
}
