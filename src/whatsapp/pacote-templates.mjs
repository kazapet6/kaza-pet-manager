/**
 * Corpos propostos para submissão como templates UTILITY (pt_BR).
 * NÃO são templates aprovados. A outbox deve validar ID, texto e status
 * APPROVED da Meta antes de qualquer envio.
 *
 * A saudação usa NOME_TUTOR_PRIMEIRO; nunca nome completo.
 */
export const MODELOS_PACOTE_PT_BR = Object.freeze({
 PACOTE_CONTRATADO:
  'Olá, {{NOME_TUTOR_PRIMEIRO}}! O pacote {{NOME_PACOTE}} de {{NOME_PET}} foi contratado. A liberação depende da confirmação do pagamento.',
 PACOTE_ATIVADO:
  'Olá, {{NOME_TUTOR_PRIMEIRO}}! O pacote {{NOME_PACOTE}} de {{NOME_PET}} está ativo. Banhos disponíveis: {{TOTAL_BANHOS_PACOTE}}.',
 ULTIMO_BANHO_PACOTE:
  'Olá, {{NOME_TUTOR_PRIMEIRO}}! O último banho do pacote de {{NOME_PET}} foi concluído. Banhos utilizados: {{BANHOS_UTILIZADOS}} de {{TOTAL_BANHOS_PACOTE}}. Restantes: 0.',
 PACOTE_RENOVADO:
  'Olá, {{NOME_TUTOR_PRIMEIRO}}! Um novo ciclo do pacote {{NOME_PACOTE}} de {{NOME_PET}} foi gerado. Situação do pagamento: {{STATUS_PAGAMENTO}}.',
});
export function primeiroNomeTutor(nome) {
 const partes=String(nome??'').trim().split(/\s+/u).filter(Boolean);
 if(!partes.length)throw new TypeError('Nome do tutor ausente');
 return partes[0];
}
export function snapshotParaModeloPacote(dados) {
 if(!dados||typeof dados!=='object')throw new TypeError('Snapshot inválido');
 return Object.freeze({...dados,NOME_TUTOR_PRIMEIRO:primeiroNomeTutor(dados.NOME_TUTOR)});
}
