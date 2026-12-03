import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import type { ConsentimentoWhatsAppCadastro as Consentimento } from '../types/Cliente'

type Unidade = { empresa_id: string; unidade_id: string; nome: string }

export default function ConsentimentoWhatsAppCadastro({ value, onChange, disabled }: {
  value: Consentimento | undefined; onChange: (value: Consentimento | undefined) => void; disabled: boolean
}) {
  const [unidade, setUnidade] = useState<Unidade | null>(null)
  const [carregando, setCarregando] = useState(true)
  const [erro, setErro] = useState(false)
  const producao = import.meta.env.VITE_MENSAGERIA_PRODUCAO_LEITURA === 'true'
    && import.meta.env.VITE_SUPABASE_URL === 'https://fdnjhnzigveoypdkdwkq.supabase.co'
  useEffect(() => {
    if (!producao) return
    let ativo = true
    void supabase.rpc('mensageria_editor_unidades_producao').then(({ data, error }) => {
      if (!ativo) return
      if (!error && Array.isArray(data) && data.length === 1) setUnidade(data[0] as Unidade)
      else setErro(true)
      setCarregando(false)
    })
    return () => { ativo = false }
  }, [producao])
  if (!producao) return null
  if (carregando) return <small role="status">Consultando autorização de WhatsApp…</small>
  if (erro || !unidade) return <small>Registre a autorização de WhatsApp na Central de Mensageria com um administrador.</small>
  return <fieldset disabled={disabled} style={{ border: '1px solid var(--color-border)', borderRadius: 10, padding: 12, display: 'grid', gap: 8, minWidth: 0 }}>
    <legend>Mensagens de atendimento</legend>
    <label style={{ display: 'flex', alignItems: 'start', gap: 8 }}>
      <input type="checkbox" checked={Boolean(value)} onChange={e => onChange(e.target.checked ? {
        empresaId: unidade.empresa_id, unidadeId: unidade.unidade_id,
        origem: 'presencial', referencia: '', obtidoEm: new Date().toISOString(),
      } : undefined)} />
      <span>O tutor autorizou receber mensagens de agendamento e atendimento pelo WhatsApp.</span>
    </label>
    {value && <>
      <label>Origem da autorização <select required value={value.origem} onChange={e => onChange({ ...value, origem: e.target.value as Consentimento['origem'] })}>
        <option value="presencial">Presencial</option><option value="whatsapp">WhatsApp</option><option value="contrato">Contrato</option><option value="formulario">Formulário</option>
      </select></label>
      <label>Referência da autorização <input required minLength={5} maxLength={250} value={value.referencia} placeholder="Ex.: autorização verbal no atendimento de hoje" onChange={e => onChange({ ...value, referencia: e.target.value })} /></label>
    </>}
    <small>Marque somente se o tutor realmente autorizou. Deixar desmarcado não altera autorizações anteriores.</small>
  </fieldset>
}
