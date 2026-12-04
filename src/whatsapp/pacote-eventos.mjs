/**
 * Projeta eventos comerciais reais em candidatos de comunicação.
 * Não envia, não altera banco e não assume que pagamento=ativação.
 * O worker deve validar o estado atual e template Meta antes do envio.
 */
const tipos = Object.freeze({
  contrato_criado: 'PACOTE_CONTRATADO',
  ciclo_materializado: 'PACOTE_ATIVADO',
  contrato_renovado: 'PACOTE_RENOVADO',
});
export function projetarEventoContrato(registro, contexto) {
  if (!registro?.id || !registro?.contrato_id || !registro?.tipo) {
    throw new TypeError('Evento de contrato incompleto');
  }
  const codigo = tipos[registro.tipo];
  if (!codigo) return null;
  if (!contexto || contexto.contratoId !== registro.contrato_id) {
    throw new TypeError('Contrato divergente');
  }
  if (contexto.cancelado) return null;
  // A materialização por si só NÃO significa ativação financeira.
  if (codigo === 'PACOTE_ATIVADO' &&
      (contexto.cicloEstado !== 'em_andamento' || contexto.situacaoFinanceira !== 'pago')) {
    return null;
  }
  // Renovação exige prova explícita; não confundir materialização com renovação.
  if (codigo === 'PACOTE_RENOVADO' && contexto.renovacaoConfirmada !== true) return null;
  return Object.freeze({
    codigo,
    chave: `contrato_evento:${registro.id}`,
    contratoId: registro.contrato_id,
    eventoOrigemId: registro.id,
    ocorridoEm: registro.ocorrido_em,
  });
}
export function projetarUltimoBanho({ eventoCreditoId, cicloId, atendimentoId,
  servicoBanho, totalBanhos, consumidos }) {
  if (!servicoBanho) return null;
  if (![totalBanhos,consumidos].every(Number.isSafeInteger) ||
      totalBanhos <= 0 || consumidos < 0 || consumidos > totalBanhos) {
    throw new RangeError('Saldo inválido');
  }
  if (consumidos !== totalBanhos) return null;
  if (!eventoCreditoId || !cicloId || !atendimentoId) throw new TypeError('Origem incompleta');
  // Chave do mesmo consumo permite consolidar resumo e último banho.
  return Object.freeze({
    codigo:'ULTIMO_BANHO_PACOTE',
    chave:`credito_consumido:${eventoCreditoId}`,
    cicloId, atendimentoId, eventoOrigemId:eventoCreditoId,
    substituirResumo:true
  });
}
