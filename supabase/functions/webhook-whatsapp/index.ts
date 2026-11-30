import { criarHandlerWebhookWhatsApp } from './handler.ts'
import { criarPersistenciaSupabase } from './persistencia.ts'

const verifyToken = Deno.env.get('WHATSAPP_WEBHOOK_VERIFY_TOKEN')
const appSecret = Deno.env.get('META_APP_SECRET')
const supabaseUrl = Deno.env.get('SUPABASE_URL')
const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
const wabaTesteId = Deno.env.get('WHATSAPP_TEST_WABA_ID')
if (!verifyToken || !appSecret || !supabaseUrl || !serviceRoleKey || !wabaTesteId || !/^[0-9]{5,30}$/.test(wabaTesteId)) {
	throw new Error('Configuracao segura do webhook ausente ou invalida.')
}

Deno.serve(criarHandlerWebhookWhatsApp(
	() => verifyToken,
	() => appSecret,
	criarPersistenciaSupabase(supabaseUrl, serviceRoleKey),
	undefined,
	{ wabaTesteId },
))
