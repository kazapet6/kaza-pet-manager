import test from 'node:test';
import assert from 'node:assert/strict';
import { renderizarMensagemPacote } from '../src/whatsapp/pacote-mensagens.mjs';

test('saudação usa somente primeiro nome', () => {
 const texto=renderizarMensagemPacote('RESUMO_USO_PACOTE',{
  nomeTutor:'Maria da Silva',nomePet:'Luna',totalBanhos:4,banhosConsumidos:1
 });
 assert.match(texto,/Olá, Maria!/);
 assert.doesNotMatch(texto,/da Silva/);
 assert.match(texto,/Restantes: 3/);
});
test('saldo zero gera mensagem única de último banho',()=>{
 const dados={nomeTutor:'Ana',nomePet:'Tito',totalBanhos:2,banhosConsumidos:2};
 assert.match(renderizarMensagemPacote('RESUMO_USO_PACOTE',dados),/último banho/);
 assert.match(renderizarMensagemPacote('ULTIMO_BANHO_PACOTE',dados),/Restantes: 0/);
});
test('bloqueia saldo impossível',()=>{
 assert.throws(()=>renderizarMensagemPacote('RESUMO_USO_PACOTE',{
  nomeTutor:'Ana',nomePet:'Tito',totalBanhos:2,banhosConsumidos:3
 }),/inconsistente/);
});
test('não declara ativação quando pagamento está pendente',()=>{
 assert.throws(()=>renderizarMensagemPacote('PACOTE_ATIVADO',{
  nomeTutor:'Ana',nomePet:'Tito',pagamentoPendente:true
 }),/pagamento pendente/);
});
test('renovação pendente não declara liberação',()=>{
 const texto=renderizarMensagemPacote('PACOTE_RENOVADO',{
  nomeTutor:'Ana',nomePet:'Tito',pagamentoPendente:true
 });
 assert.match(texto,/aguarda pagamento/);
 assert.doesNotMatch(texto,/está disponível/);
});
