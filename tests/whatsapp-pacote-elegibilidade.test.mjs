import test from 'node:test';
import assert from 'node:assert/strict';
import { avaliarEnvioPacote } from '../src/whatsapp/pacote-elegibilidade.mjs';
const base={evento:'RESUMO_USO_PACOTE',consentimento:true,ativo:true,
telefoneValido:true,templateAprovado:true,canalAutorizado:true};
test('evento autorizado é elegível',()=>assert.equal(avaliarEnvioPacote(base).permitido,true));
for(const [campo,motivo] of [
 ['consentimento','sem_consentimento'],['ativo','sem_consentimento'],
 ['telefoneValido','telefone_invalido'],['templateAprovado','template_nao_aprovado'],
 ['canalAutorizado','canal_nao_autorizado']
]) {
 test('bloqueia '+campo,()=>assert.equal(
 avaliarEnvioPacote({...base,[campo]:false}).motivo,motivo));
}
test('bloqueia reenvio',()=>assert.equal(avaliarEnvioPacote({...base,eventoJaEnviado:true}).motivo,'duplicidade'));
test('bloqueia ativação com pagamento pendente',()=>assert.equal(avaliarEnvioPacote({...base,evento:'PACOTE_ATIVADO',pagamentoPendente:true}).motivo,'pagamento_pendente'));
