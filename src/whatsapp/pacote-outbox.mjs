/**
 * Adaptador puro para a outbox homologada da KAZA PET.
 * Não escreve na outbox: a escrita deve passar por
 * mensageria_interna.whatsapp_registrar_evento e suas regras de escopo.
 */
export const EVENTOS_PACOTE_OUTBOX = Object.freeze({
  contrato_criado:'PACOTE_CONTRATADO',
  ciclo_ativado:'PACOTE_ATIVADO',
  ultimo_banho:'ULTIMO_BANHO_PACOTE',
  contrato_renovado:'PACOTE_RENOVADO',
});
const id=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function prepararOutboxPacote({tipo,origemId,contratoId,cicloId,
  ocorridoEm,snapshot,estadoFinanceiro,estadoCiclo,renovacaoConfirmada=false}) {
 const codigo=EVENTOS_PACOTE_OUTBOX[tipo];
 if (!codigo) return null;
 if (![origemId,contratoId].every(v=>typeof v==='string'&&id.test(v))) throw Error('ORIGEM_INVALIDA');
 if (!Number.isFinite(Date.parse(ocorridoEm))) throw Error('DATA_INVALIDA');
 if (!snapshot||typeof snapshot!=='object'||Array.isArray(snapshot)) throw Error('SNAPSHOT_INVALIDO');
 if (tipo==='ciclo_ativado'&&(estadoFinanceiro!=='pago'||estadoCiclo!=='em_andamento'))return null;
 if (tipo==='contrato_renovado'&&!renovacaoConfirmada)return null;
 if (tipo==='ultimo_banho'&&(!id.test(cicloId??'')||snapshot.saldoBanhos!==0))return null;
 return Object.freeze({
  eventoCodigo:codigo,
  ocorrencia:`pacote:${tipo}:${origemId}`,
  ocorridoEm,
  snapshot:Object.freeze({...snapshot,contrato_id:contratoId,...(cicloId?{ciclo_id:cicloId}:{})})
 });
}
