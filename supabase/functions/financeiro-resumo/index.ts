import { createClient } from 'npm:@supabase/supabase-js@2.112.2'
import { criarOrigensPermitidas } from '../_shared/cors.ts'
import { criarHandlerFinanceiro } from './handler.ts'
const url = Deno.env.get('SUPABASE_URL'), anon = Deno.env.get('SUPABASE_ANON_KEY'), secret = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
if (!url || !anon || !secret) throw new Error('Configuração segura do financeiro ausente.')
const opcoes = { auth: { persistSession: false, autoRefreshToken: false } }
const auth = createClient(url, anon, opcoes), admin = createClient(url, secret, opcoes)
Deno.serve(criarHandlerFinanceiro({
  validarToken: async token => { const { data, error } = await auth.auth.getUser(token); return error ? null : data.user },
  resumir: async (inicio, fim) => {
    const { data, error } = await admin.rpc('financeiro_resumo', { p_inicio: inicio, p_fim: fim })
    if (error) throw error
    return data as Record<string, unknown>
  },
}, criarOrigensPermitidas(Deno.env.get('ALLOWED_ORIGINS'))))
