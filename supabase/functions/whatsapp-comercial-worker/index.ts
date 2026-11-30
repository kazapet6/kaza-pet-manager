import { consumirOutbox } from '../_shared/whatsapp-eventos/consumidorOutbox.ts'
import { prepararConviteProducao,NOME_TEMPLATE_CONFIRMACAO } from '../_shared/whatsapp-producao/convite.ts'
import { enviarMeta,type ResultadoMeta } from '../_shared/whatsapp-producao/transporte.ts'
const projeto='https://fdnjhnzigveoypdkdwkq.supabase.co'
const graph='https://graph.facebook.com/v27.0'
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i
const metaId=/^[0-9]{5,32}$/
const tel=/^55[1-9][0-9]([2-9][0-9]{7}|9[0-9]{8})$/
function resposta(codigo:string,status=200){return Response.json({codigo},{status})}
export function criarWorkerComercial(env:{get(n:string):string|undefined},requisitar=fetch){
 const service=env.get('SUPABASE_SERVICE_ROLE_KEY')??''
 const token=env.get('WHATSAPP_PRODUCAO_META_TOKEN')??''
 const empresa=env.get('WHATSAPP_PRODUCAO_EMPRESA')??''
 const unidade=env.get('WHATSAPP_PRODUCAO_UNIDADE')??''
 const operador=env.get('WHATSAPP_PRODUCAO_OPERADOR')??''
 const waba=env.get('WHATSAPP_PRODUCAO_WABA_ID')??''
 const phone=env.get('WHATSAPP_PRODUCAO_PHONE_NUMBER_ID')??''
 const scope={p_empresa:empresa,p_unidade:unidade}
 async function rpc(nome:string,body:object){
  const r=await requisitar(projeto+'/rest/v1/rpc/'+nome,{method:'POST',redirect:'error',signal:AbortSignal.timeout(8000),
   headers:{apikey:service,Authorization:'Bearer '+service,'Content-Type':'application/json'},body:JSON.stringify(body)})
  if(!r.ok)throw Error('RPC_INDISPONIVEL')
  return r.json()
 }
 async function consultar(rota:string){
  const r=await requisitar(graph+rota,{redirect:'error',signal:AbortSignal.timeout(8000),headers:{Authorization:'Bearer '+token}})
  if(!r.ok)throw Error('META_INDISPONIVEL')
  return (await r.json()).data
 }
 return async(req:Request)=>{
  if(req.method!=='POST')return resposta('METODO',405)
  if(env.get('SUPABASE_URL')!==projeto||!service||!token||![empresa,unidade,operador].every(x=>uuid.test(x))||!metaId.test(waba)||!metaId.test(phone))return resposta('CONFIGURACAO',503)
  try{
   if(Number(req.headers.get('content-length')??0)>256)return resposta('ENTRADA',400)
   const raw=await req.text();if(raw.length>256)return resposta('ENTRADA',400)
   const entrada=JSON.parse(raw)
   if(!entrada||Object.keys(entrada).length!==1||typeof entrada.ticket!=='string'||!uuid.test(entrada.ticket))return resposta('ENTRADA',400)
   if(await rpc('mensageria_comercial_reivindicar',{...scope,p_ticket:entrada.ticket})!==true)return resposta('TICKET_INVALIDO',403)
   const conta={p_waba:waba,p_phone:phone}
   await rpc('mensageria_reconciliar_whatsapp_producao',{...scope,...conta})
   await rpc('mensageria_processar_cliques_producao',{...scope,...conta,p_operador:operador})
   await rpc('mensageria_lote_inbox_producao',{...conta,p_limite:10})
   await rpc('mensageria_recuperar_whatsapp_producao',scope)
   const registro=await rpc('mensageria_comercial_reservar',{...scope,...conta})
   if(!registro){
    try{return resposta(await consumirOutbox(rpc,consultar,scope,conta,graph,token,requisitar))}
    catch{console.warn('WA_OUTBOX_CICLO_INDISPONIVEL');return resposta('OUTBOX_CICLO_INDISPONIVEL',502)}
   }
   if(!uuid.test(registro.reserva))return resposta('RESERVA_INVALIDA',502)
   const reserva={...scope,p_reserva:registro.reserva}
   const envio=registro.envio
   let resultado:ResultadoMeta={estado:'recusada',wamid:null}
   if(envio&&typeof envio.to==='string'&&tel.test(envio.to)&&envio.waba===waba&&envio.phone===phone){
    let corpo:Record<string,unknown>|undefined
    if(envio.kind==='confirmacao'){
     const telefones=await consultar('/'+waba+'/phone_numbers?fields=id&limit=100')
     if(!Array.isArray(telefones)||!telefones.some(t=>t?.id===phone))throw Error('WABA_PHONE_INCOMPATIVEIS')
     const modelos=await consultar('/'+waba+'/message_templates?name='+NOME_TEMPLATE_CONFIRMACAO+'&fields=name,language,category,status,components')
     const modelo=Array.isArray(modelos)&&modelos.find(m=>m?.name===NOME_TEMPLATE_CONFIRMACAO&&m?.language==='pt_BR')
     if(!modelo)throw Error('TEMPLATE_INDISPONIVEL')
     const tokens=await rpc('mensageria_tokens_convite_producao',reserva)
     if(tokens&&/^KPAG1_[0-9a-f-]{36}$/i.test(tokens.confirmar)&&/^KPAG1_[0-9a-f-]{36}$/i.test(tokens.remarcar)&&tokens.confirmar!==tokens.remarcar){
      try{
       const convite=await prepararConviteProducao(modelo,'+'+envio.to,'+'+envio.to,envio.valores)
       const botoes=convite.corpoApi.template.components.filter(c=>c.type==='button')
       botoes[0].parameters[0].payload=tokens.confirmar
       botoes[1].parameters[0].payload=tokens.remarcar
       corpo={...convite.corpoApi,biz_opaque_callback_data:registro.reserva}
      }catch{console.warn('WA_COMERCIAL_TEMPLATE_INVALIDO')}
     }
    }else if(envio.kind==='agradecimento'&&typeof envio.texto==='string'&&envio.texto.trim().length>0&&envio.texto.length<=4096&&typeof envio.contexto==='string'&&/^wamid\.[!-~]{4,500}$/.test(envio.contexto)&&Date.parse(envio.expira)>Date.now()+15000){
     corpo={messaging_product:'whatsapp',to:envio.to,type:'text',context:{message_id:envio.contexto},text:{body:envio.texto,preview_url:false},biz_opaque_callback_data:registro.reserva}
    }
    // A autorizacao, o telefone atual, o consentimento, a data e o escopo sao verificados na reserva e imediatamente antes do POST.
    // Nao existe caminho de envio de cobranca ou marketing nesta Edge.
    if(corpo&&await rpc('mensageria_comercial_revalidar',{...reserva,...conta})===true){
     resultado=await enviarMeta(graph+'/'+phone+'/messages',token,corpo,requisitar)
    }
   }
   const salvo=await rpc('mensageria_finalizar_whatsapp_producao',{...reserva,p_resultado:resultado.estado,p_wamid:resultado.wamid})
   return resposta(salvo===true?'CICLO_'+resultado.estado.toUpperCase():'CICLO_INCERTA',salvo===true?200:502)
  }catch{console.warn('WA_COMERCIAL_CICLO_INDISPONIVEL');return resposta('CICLO_INDISPONIVEL',502)}
 }
}
Deno.serve(criarWorkerComercial(Deno.env))
