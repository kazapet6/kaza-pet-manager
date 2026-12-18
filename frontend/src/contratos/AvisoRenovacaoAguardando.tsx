import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase.ts'
import { AVISO_RENOVACAO_AGUARDANDO, renovacaoAguardandoPagamento } from './renovacaoSemPagamento.ts'

const hojeCivil = () => new Intl.DateTimeFormat('sv-SE', { timeZone: 'America/Sao_Paulo' }).format(new Date())

/** Item 3: aviso discreto no contrato quando a renovação automática espera o pagamento de ciclos anteriores em atraso. */
export default function AvisoRenovacaoAguardando({ contratoId }: { contratoId: string }) {
  const [aguardando, setAguardando] = useState(false)
  useEffect(() => {
    let vivo = true
    void supabase.from('contrato_ciclos').select('numero,estado,situacao_financeira,data_ancora_pretendida').eq('contrato_id', contratoId)
      .then(({ data, error }) => {
        if (!vivo || error || !data?.length) return
        const ultimo = data.reduce((a, b) => (Number(b.numero) > Number(a.numero) ? b : a))
        const ciclos = data.map(c => ({ numero: Number(c.numero), situacaoFinanceira: typeof c.situacao_financeira === 'string' ? c.situacao_financeira : null, dataAncora: typeof c.data_ancora_pretendida === 'string' ? c.data_ancora_pretendida : null }))
        setAguardando(String(ultimo.estado) === 'concluido' && renovacaoAguardandoPagamento(ciclos, Number(ultimo.numero), hojeCivil()))
      })
    return () => { vivo = false }
  }, [contratoId])
  return aguardando ? <p className="contrato-aviso-renovacao" role="status">{AVISO_RENOVACAO_AGUARDANDO}</p> : null
}
