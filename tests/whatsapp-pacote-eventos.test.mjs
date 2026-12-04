import test from 'node:test';
import assert from 'node:assert/strict';
import {projetarEventoContrato,projetarUltimoBanho} from '../src/whatsapp/pacote-eventos.mjs';
const evento={id:'e1',contrato_id:'c1',tipo:'contrato_criado',ocorrido_em:'2026-12-04'};
test('contratação cria candidato único',()=>{
 const x=projetarEventoContrato(evento,{contratoId:'c1'});
 assert.equal(x.codigo,'PACOTE_CONTRATADO');
 assert.equal(x.chave,'contrato_evento:e1');
});
test('cancelamento não cria mensagem',()=>assert.equal(
 projetarEventoContrato(evento,{contratoId:'c1',cancelado:true}),null));
test('materialização não equivale a ativação sem quitação',()=>assert.equal(
 projetarEventoContrato({...evento,tipo:'ciclo_materializado'},{
 contratoId:'c1',cicloEstado:'em_andamento',situacaoFinanceira:'pendente'}),null));
test('ativação exige ciclo em andamento e pago',()=>assert.equal(
 projetarEventoContrato({...evento,tipo:'ciclo_materializado'},{
 contratoId:'c1',cicloEstado:'em_andamento',situacaoFinanceira:'pago'}).codigo,'PACOTE_ATIVADO'));
test('renovação não é inferida da materialização',()=>assert.equal(
 projetarEventoContrato({...evento,tipo:'contrato_renovado'},{
 contratoId:'c1'}),null));
test('último banho exige saldo zero e serviço banho',()=>{
 const x=projetarUltimoBanho({eventoCreditoId:'e1',cicloId:'c1',atendimentoId:'a1',
 servicoBanho:true,totalBanhos:4,consumidos:4});
 assert.equal(x.substituirResumo,true);
 assert.equal(projetarUltimoBanho({eventoCreditoId:'e1',cicloId:'c1',
 atendimentoId:'a1',servicoBanho:true,totalBanhos:4,consumidos:3}),null);
});
