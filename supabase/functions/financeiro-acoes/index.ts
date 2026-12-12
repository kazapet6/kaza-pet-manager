import { createClient } from 'npm:@supabase/supabase-js@2.112.2'
import { criarOrigensPermitidas } from '../_shared/cors.ts'
import { criarHandlerAcoes } from './handler.ts'
// Origem do site de testes (HML). Soma-se à lista padrão e ao secret ALLOWED_ORIGINS; não substitui nenhuma.
const ORIGEM_HML = 'https://hml.kazapetcare.com.br'
const url = Deno.env.get('SUPABASE_URL'), anon = Deno.env.get('SUPABASE_ANON_KEY'), secret = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
if (!url || !anon || !secret) throw new Error('Configuração segura do financeiro ausente.')
const opcoes = { auth: { persistSession: false, autoRefreshToken: false } }
const auth = createClient(url, anon, opcoes), admin = createClient(url, secret, opcoes)
Deno.serve(criarHandlerAcoes({
  validarToken: async token => { const { data, error } = await auth.auth.getUser(token); return error ? null : data.user },
  autorizarSenha: async (usuario, senha) => {
    if (!usuario.email) return false
    const verificacao = createClient(url, anon, opcoes)
    const { data, error } = await verificacao.auth.signInWithPassword({ email: usuario.email, password: senha })
    if (error || !data.user) return false
    const autorizado = data.user.id === usuario.id && data.user.app_metadata.creditos_admin === true
    await verificacao.auth.signOut({ scope: 'local' })
    return autorizado
  },
  executar: async (rpc, args) => {
    const { data, error } = await admin.rpc(rpc, args)
    if (error) throw error
    return data
  },
}, new Set([...criarOrigensPermitidas(Deno.env.get('ALLOWED_ORIGINS')), ORIGEM_HML])))
