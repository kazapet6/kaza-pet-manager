import { createClient } from 'npm:@supabase/supabase-js@2.112.2'
import { criarOrigensPermitidas } from '../_shared/cors.ts'
import { criarHandlerAcoesContrato } from './handler.ts'
const url = Deno.env.get('SUPABASE_URL'), anon = Deno.env.get('SUPABASE_ANON_KEY'), secret = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
if (!url || !anon || !secret) throw new Error('Configuração segura das ações de contrato ausente.')
const opcoes = { auth: { persistSession: false, autoRefreshToken: false } }
const auth = createClient(url, anon, opcoes), admin = createClient(url, secret, opcoes)
Deno.serve(criarHandlerAcoesContrato({
  validarToken: async token => { const { data, error } = await auth.auth.getUser(token); return error ? null : data.user },
  executar: async (i, usuarioId) => {
    const { data, error } = await admin.rpc('contrato_acao_admin', { p_intencao: { ...i, usuarioId } })
    if (error) throw error
    return data as Record<string, unknown>
  },
  previa: async contratoId => {
    const { data, error } = await admin.rpc('contrato_acao_admin_previa', { p_contrato_id: contratoId })
    if (error) throw error
    return data
  },
}, criarOrigensPermitidas(Deno.env.get('ALLOWED_ORIGINS'))))
