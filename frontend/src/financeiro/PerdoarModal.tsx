import { useState } from 'react'
import { executarAcaoFinanceiro } from './clienteFinanceiro.ts'
import { moeda, rotuloDias } from './periodos.ts'
import type { DevedorAR } from './aReceber.ts'

/** Janela "Perdoar dívida": mostra o que acontece, pede motivo e senha de administrador (a regra de permissão é a de sempre, no servidor). */
export function PerdoarModal({ devedor, onFechar, onFeito }: { devedor: DevedorAR; onFechar: () => void; onFeito: () => void }) {
  const [motivo, setMotivo] = useState('')
  const [senha, setSenha] = useState('')
  const [chave] = useState(() => crypto.randomUUID())
  const [msg, setMsg] = useState('')
  const [enviando, setEnviando] = useState(false)
  const confirmar = async () => {
    if (enviando) return
    setEnviando(true); setMsg('')
    try {
      const r = await executarAcaoFinanceiro({ acao: 'perdoar', tipo: devedor.origem, id: devedor.origem === 'pacote' ? devedor.ciclo_id ?? '' : devedor.atendimento_id ?? '', motivo, senha, chaveIdempotencia: chave })
      if (r.status === 'ok' || r.status === 'ja_registrado') onFeito(); else setMsg(r.mensagem ?? 'Não foi possível perdoar.')
    } catch (e) { setMsg(e instanceof Error ? e.message : 'Não foi possível perdoar.') } finally { setSenha(''); setEnviando(false) }
  }
  return <div className="financeiro-modal-fundo" role="dialog" aria-modal="true" aria-label="Perdoar dívida"><div className="financeiro-modal">
    <h2>Perdoar dívida</h2>
    <p><strong>{devedor.cliente ?? 'Cliente'}{devedor.pet ? ` · ${devedor.pet}` : ''}</strong><br />{devedor.descricao ?? ''} · {rotuloDias(devedor.dias)} · <strong>{moeda(devedor.saldo)}</strong></p>
    <div className="financeiro-caixa-aviso">
      <strong>O que acontece ao perdoar</strong>
      <ul><li>A cobrança automática desse cliente para.</li><li>O valor entra como prejuízo no DRE.</li><li>Os banhos do pacote continuam valendo.</li><li>Pagamentos já recebidos não mudam.</li></ul>
    </div>
    <label>Motivo (obrigatório)<textarea value={motivo} onChange={e => setMotivo(e.target.value)} maxLength={500} rows={3} /></label>
    <label>Senha de administrador<input type="password" autoComplete="current-password" value={senha} onChange={e => setSenha(e.target.value)} /></label>
    {msg && <p className="financeiro-erro" role="alert">{msg}</p>}
    <div className="financeiro-modal-botoes"><button type="button" className="secundario" onClick={onFechar} disabled={enviando}>Cancelar</button>
      <button type="button" className="perigo" onClick={() => void confirmar()} disabled={enviando || motivo.trim().length < 5 || !senha}>Perdoar {moeda(devedor.saldo)}</button></div>
  </div></div>
}
