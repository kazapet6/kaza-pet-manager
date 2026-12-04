import test from 'node:test';
import assert from 'node:assert/strict';
import {MODELOS_PACOTE_PT_BR,primeiroNomeTutor,snapshotParaModeloPacote}
 from '../src/whatsapp/pacote-templates.mjs';
test('tutor recebe somente primeiro nome',()=>{
 assert.equal(primeiroNomeTutor('  Maria   de Souza  '),'Maria');
 assert.equal(snapshotParaModeloPacote({NOME_TUTOR:'João Silva'}).NOME_TUTOR_PRIMEIRO,'João');
});
test('nenhum modelo solicita nome completo',()=>{
 for(const texto of Object.values(MODELOS_PACOTE_PT_BR)){
  assert.match(texto,/\{\{NOME_TUTOR_PRIMEIRO\}\}/);
  assert.doesNotMatch(texto,/\{\{NOME_TUTOR\}\}/);
  assert.ok(texto.length<=1024);
 }
});
test('sem nome do tutor não dispara',()=>assert.throws(()=>primeiroNomeTutor(' ')));
