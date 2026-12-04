import test from 'node:test';
import assert from 'node:assert/strict';
import {prepararOutboxPacote} from '../src/whatsapp/pacote-outbox.mjs';
const id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const base={tipo:'contrato_criado',origemId:id,contratoId:id,
 ocorridoEm:'2026-12-04T12:00:00Z',snapshot:{NOME_TUTOR:'Ana'}};
test('evento com origem idempotente',()=>{
 const r=prepararOutboxPacote(base);
 assert.equal(r.eventoCodigo,'PACOTE_CONTRATADO');
 assert.equal(r.ocorrencia,'pacote:contrato_criado:'+id);
});
test('ativação sem quitação bloqueada',()=>assert.equal(prepararOutboxPacote({
 ...base,tipo:'ciclo_ativado',estadoFinanceiro:'pendente',estadoCiclo:'em_andamento'
}),null));
test('renovação exige confirmação',()=>assert.equal(prepararOutboxPacote({
 ...base,tipo:'contrato_renovado'
}),null));
test('último banho exige saldo zero',()=>assert.equal(prepararOutboxPacote({
 ...base,tipo:'ultimo_banho',cicloId:id,snapshot:{saldoBanhos:1}
}),null));
