import { conferirTemplate, corpoDeEnvio, type VinculoTemplate, type TemplateMeta } from './templates.ts'
import { enviarMeta } from '../whatsapp-producao/transporte.ts'
type Rpc=(nome:string,body:object)=>Promise<any>
type Consultar=(rota:string)=>Promise<any>
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i
const tel=/^55[1-9][0-9]([2-9][0-9]{7}|9[0-9]{8})$/
export async function consumirOutbox(rpc:Rpc,consultar:Consultar,scope:object,conta:{p_waba:string;p_phone:string},graph:string,token:string,requisitar:typeof fetch){
 const base={...scope,...conta}
 const trans=(acao:string,reserva:string|null=null,wamid:string|null=null)=>rpc('mensageria_outbox_transicao',{...base,p_acao:acao,p_reserva:reserva,p_wamid:wamid})
 await trans('recuperar')
 await trans('reconciliar')
 const registro=await trans('reservar')
 if(!registro)return 'CICLO_SEM_ENVIO'
 if(typeof registro.reserva!=='string'||!uuid.test(registro.reserva))throw Error('OUTBOX_RESERVA_INVALIDA')
 const reserva=registro.reserva
 // Antes de autorizar: nenhuma chamada de envio. Falha de rede pode liberar a reserva.
 let preparado:any
 let corpo:Record<string,unknown>
 try{
  preparado=await trans('preparar',reserva)
  if(!preparado)return 'OUTBOX_BLOQUEADA'
  if(preparado.reserva!==reserva||!tel.test(preparado.to)||!/^\d{5,32}$/.test(preparado.id)||!(/^[a-z0-9_]{1,128}$/).test(preparado.nome)||preparado.idioma!=='pt_BR'||typeof preparado.corpo!=='string'||!Array.isArray(preparado.tags)||preparado.tags.length>20||!preparado.tags.every((t:unknown)=>typeof t==='string'&&/^[A-Z][A-Z0-9_]*$/.test(t))||!preparado.snapshot||!(/^[a-f0-9]{64}$/).test(preparado.prova)){
   await trans('bloquear',reserva);return 'OUTBOX_BLOQUEADA'
  }
  const vinculo:VinculoTemplate={id:preparado.id,nome:preparado.nome,idioma:preparado.idioma,corpo:preparado.corpo,tags:preparado.tags,...(Array.isArray((preparado as {botoes?:unknown}).botoes)?{botoes:(preparado as {botoes:string[]}).botoes}:{})}
  const telefones=await consultar('/'+conta.p_waba+'/phone_numbers?fields=id&limit=100')
  if(!Array.isArray(telefones)||!telefones.some(t=>t?.id===conta.p_phone)){
   await trans('bloquear',reserva);return 'OUTBOX_CONTA_INCOMPATIVEL'
  }
  const lista=await consultar('/'+conta.p_waba+'/message_templates?'+new URLSearchParams({name:vinculo.nome,fields:'id,name,language,status,category,parameter_format,components'}))
  const modelo:TemplateMeta|undefined=Array.isArray(lista)?lista.find(m=>m?.id===vinculo.id):undefined
  if(!modelo||!conferirTemplate(modelo,vinculo)){await trans('bloquear',reserva);return 'OUTBOX_TEMPLATE_INVALIDO'}
  try{corpo=corpoDeEnvio(vinculo,preparado.snapshot,preparado.to,reserva)}catch{await trans('bloquear',reserva);return 'OUTBOX_DADOS_INVALIDOS'}
 }catch{await trans('liberar',reserva);return 'OUTBOX_PREPARACAO_INDISPONIVEL'}
 // A partir da autorização, jamais liberar ou reenviar automaticamente, inclusive em caso de timeout.
 const autorizado=await trans('autorizar',reserva,preparado.prova)
 if(!autorizado)return 'OUTBOX_NAO_AUTORIZADA'
 if(autorizado.prova!==preparado.prova||autorizado.reserva!==reserva){await trans('incerta',reserva);return 'OUTBOX_INCERTA'}
 const resultado=await enviarMeta(graph+'/'+conta.p_phone+'/messages',token,corpo,requisitar)
 const estado=resultado.estado==='limitada'?'recusada':resultado.estado
 await trans(estado,reserva,resultado.wamid)
 return 'OUTBOX_'+estado.toUpperCase()
}
