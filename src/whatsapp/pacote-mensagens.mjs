/**
 * KAZA PET — renderizador puro de mensagens de pacote.
 * Sem efeitos colaterais, envio ou acesso ao banco. Uso no worker após
 * validar consentimento, autorização do canal e estado do evento.
 */
export const PACOTE_EVENTOS = Object.freeze([
  'PACOTE_CONTRATADO', 'PACOTE_ATIVADO', 'RESUMO_USO_PACOTE',
  'ULTIMO_BANHO_PACOTE', 'PACOTE_RENOVADO'
]);

function nomePrimeiro(nome) {
  const valor = String(nome ?? '').trim().replace(/\s+/g, ' ');
  return valor.split(' ')[0] || 'cliente';
}

function inteiroNaoNegativo(valor, campo) {
  if (!Number.isSafeInteger(valor) || valor < 0) {
    throw new TypeError(`${campo} deve ser inteiro não negativo`);
  }
  return valor;
}

export function renderizarMensagemPacote(evento, dados) {
  if (!PACOTE_EVENTOS.includes(evento)) {
    throw new TypeError('Evento de pacote não suportado');
  }
  if (!dados || typeof dados !== 'object') {
    throw new TypeError('Dados obrigatórios');
  }
  const tutor = nomePrimeiro(dados.nomeTutor);
  const pet = String(dados.nomePet ?? '').trim();
  if (!pet) throw new TypeError('Nome do pet obrigatório');

  const abertura = `Olá, ${tutor}! `;
  const pacote = String(dados.nomePacote ?? 'pacote').trim() || 'pacote';

  if (evento === 'PACOTE_CONTRATADO') {
    return abertura + `O pacote ${pacote} de ${pet} foi contratado. Avisaremos quando estiver ativo.`;
  }
  if (evento === 'PACOTE_ATIVADO') {
    if (dados.pagamentoPendente === true) {
      throw new Error('Não informar ativação com pagamento pendente');
    }
    return abertura + `O pacote ${pacote} de ${pet} está ativo!`;
  }
  if (evento === 'PACOTE_RENOVADO') {
    return abertura + (dados.pagamentoPendente
      ? `O novo ciclo do pacote de ${pet} foi gerado, mas aguarda pagamento para liberação.`
      : `O pacote de ${pet} foi renovado e o novo ciclo está disponível.`);
  }

  const total = inteiroNaoNegativo(dados.totalBanhos, 'totalBanhos');
  const consumidos = inteiroNaoNegativo(dados.banhosConsumidos, 'banhosConsumidos');
  if (total === 0 || consumidos > total) throw new RangeError('Saldo de banhos inconsistente');
  const restantes = total - consumidos;
  if (evento === 'ULTIMO_BANHO_PACOTE' && restantes !== 0) {
    throw new Error('Último banho exige saldo zero');
  }
  const saldo = `Banhos utilizados: ${consumidos} de ${total}. Restantes: ${restantes}.`;
  if (evento === 'ULTIMO_BANHO_PACOTE' || restantes === 0) {
    return abertura + `O último banho do pacote de ${pet} foi concluído. ${saldo} Consulte a renovação com nossa equipe.`;
  }
  return abertura + `O banho de ${pet} foi concluído. Resumo do pacote: ${saldo}`;
}
