const projeto = 'fdnjhnzigveoypdkdwkq'
const url = process.env.VITE_SUPABASE_URL
const chave = process.env.VITE_SUPABASE_PUBLISHABLE_KEY ?? ''

if (url !== `https://${projeto}.supabase.co`) {
  throw new Error('A build comercial exige a URL canônica do Supabase de produção.')
}

let chavePublica = /^sb_publishable_[A-Za-z0-9_-]{20,}$/.test(chave)
if (!chavePublica && chave.split('.').length === 3) {
  try {
    const claims = JSON.parse(Buffer.from(chave.split('.')[1], 'base64url').toString())
    chavePublica = claims.role === 'anon' && claims.ref === projeto
  } catch {
    chavePublica = false
  }
}
if (!chavePublica) throw new Error('A build comercial exige uma chave pública.')
