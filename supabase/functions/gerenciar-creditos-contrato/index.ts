import { createClient } from 'npm:@supabase/supabase-js@2.112.2'
import { criarOrigensPermitidas } from '../_shared/cors.ts'
import { criarHandlerCreditos, criarValidadorTokenCreditos } from './handler.ts'
import { executarCreditosContrato } from './servico.ts'
import { criarAssinadorRenovacao } from '../renovar-contrato/assinatura.ts'
import { renovarAutomaticamente } from '../renovar-contrato/servico.ts'

const url=Deno.env.get('SUPABASE_URL'),anonKey=Deno.env.get('SUPABASE_ANON_KEY'),serviceRoleKey=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
if(!url||!anonKey||!serviceRoleKey)throw new Error('Configuração segura da Edge Function ausente.')
const opcoes={auth:{persistSession:false,autoRefreshToken:false}}
const auth=createClient(url,anonKey,opcoes),admin=createClient(url,serviceRoleKey,opcoes)
const origens=new Set([...criarOrigensPermitidas(Deno.env.get('ALLOWED_ORIGINS')), 'https://hml.kazapetcare.com.br'])
const assinador=await criarAssinadorRenovacao(serviceRoleKey)
Deno.serve(criarHandlerCreditos({
  validarToken:criarValidadorTokenCreditos(auth),
  executar:(intencao,usuarioId)=>executarCreditosContrato(
    intencao,usuarioId,admin,cicloId=>renovarAutomaticamente(cicloId,usuarioId,admin,assinador),
  ),
},origens))
