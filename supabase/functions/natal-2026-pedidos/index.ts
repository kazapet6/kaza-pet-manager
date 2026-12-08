const base=Deno.env.get("SUPABASE_URL")!, secret=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, anon=Deno.env.get("SUPABASE_ANON_KEY")!;
const cors={"Access-Control-Allow-Origin":"https://natal.kazapetcare.com.br","Access-Control-Allow-Methods":"GET, POST, OPTIONS","Access-Control-Allow-Headers":"content-type, authorization","Cache-Control":"no-store","X-Content-Type-Options":"nosniff"};
const send=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers:{...cors,"Content-Type":"application/json; charset=utf-8"}});
const uuid=(s:unknown)=>typeof s==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s);
async function rpc(name:string,data:unknown){const r=await fetch(base+"/rest/v1/rpc/"+name,{method:"POST",headers:{apikey:secret,Authorization:"Bearer "+secret,"Content-Type":"application/json"},body:JSON.stringify(data)});if(!r.ok)throw new Error("RPC");return await r.json();}
async function json(req:Request){if(!req.headers.get("content-type")?.startsWith("application/json"))throw new Error("BODY");const reader=req.body?.getReader();if(!reader)throw new Error("BODY");let bytes=0;const chunks:Uint8Array[]=[];for(;;){const {done,value}=await reader.read();if(done)break;bytes+=value.byteLength;if(bytes>4096){await reader.cancel();throw new Error("BODY")}chunks.push(value)}const a=new Uint8Array(bytes);let i=0;for(const c of chunks){a.set(c,i);i+=c.byteLength}const obj=JSON.parse(new TextDecoder().decode(a));if(!obj||typeof obj!=="object"||Array.isArray(obj))throw new Error("BODY");return obj;}
Deno.serve(async req=>{
 const path=new URL(req.url).pathname.split("/").filter(Boolean).at(-1);
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers:cors});
 if(req.method==="GET"&&path==="health")return send({ok:true,versao:"natal-2026-v1"});
 if(req.method==="GET"&&path==="config")return send({url:base,anon});
 if(req.method!=="POST")return send({codigo:"METODO_INVALIDO"},405);
 try{
  if(path==="pedido"){
   const b=await json(req);if(!uuid(b.chave)||typeof b.tutor!=="string"||b.tutor.trim().length<2||b.tutor.length>100||typeof b.pet!=="string"||!b.pet.trim()||b.pet.length>80||typeof b.telefone!=="string"||b.telefone.length>25||!/^[+\d().\s-]+$/.test(b.telefone)||typeof b.data!=="string"||!/^2026-12-(0[1-9]|[12]\d|3[01])$/.test(b.data)||typeof b.hora!=="string"||!/^\d{2}:\d{2}$/.test(b.hora)||!["banho","banho_tosa","outro","a_definir"].includes(b.servico)||!["sim","nao","a_definir"].includes(b.transporte)||b.consentimento!==true||b.website)return send({codigo:"DADOS_INVALIDOS"},400);
   const r=await rpc("natal_2026_receber",{p_chave:b.chave,p_tutor:b.tutor,p_telefone:b.telefone,p_pet:b.pet,p_data:b.data,p_hora:b.hora,p_servico:b.servico,p_transporte:b.transporte,p_consentimento:true});return send(r,r.codigo==="OK"?200:r.codigo==="LIMITE"?429:r.codigo==="ENCERRADA"?410:400);
  }
  if(path==="operador"){
   const authorization=req.headers.get("authorization")||"";if(!/^Bearer [^\s]+$/.test(authorization))return send({codigo:"SEM_ACESSO"},401);
   const res=await fetch(base+"/auth/v1/user",{headers:{apikey:anon,Authorization:authorization}});
   if(!res.ok)return send({codigo:"SEM_ACESSO"},401);
   const u=await res.json();if(!uuid(u.id)||u.app_metadata?.role!=="internal")return send({codigo:"SEM_ACESSO"},403);
   const b=await json(req);if(!["listar","buscar","arquivar","vincular"].includes(b.acao)||(b.acao!=="listar"&&!uuid(b.pedido))||(b.acao==="vincular"&&!uuid(b.atendimento)))return send({codigo:"DADOS_INVALIDOS"},400);
   const r=await rpc("natal_2026_operador",{p_usuario:u.id,p_acao:b.acao,p_pedido:b.pedido??null,p_atendimento:b.atendimento??null,p_pagina:Number.isInteger(b.pagina)?b.pagina:0});return send(r,r.codigo==="OK"?200:r.codigo==="SEM_ACESSO"?403:409);
  }
  return send({codigo:"NAO_ENCONTRADO"},404);
 }catch(e){return send({codigo:e instanceof Error&&e.message==="BODY"?"DADOS_INVALIDOS":"ERRO_TEMPORARIO"},e instanceof Error&&e.message==="BODY"?400:503)}
});