import { useCallback, useEffect, useState } from 'react'
import Button from '../components/ui/Button'
import { executarAcaoContrato, previaAcoesContrato, usuarioEhAdministrador } from './clienteSupabase'
import { acoesDisponiveis, MENSAGEM_COM_HISTORICO, resumoDaAcao, type AcaoContrato, type PreviaAcaoContrato } from '../../../supabase/functions/_shared/contrato-acoes-admin.ts'

const TITULOS: Record<AcaoContrato, string> = { pausar: 'Pausar contrato', retomar: 'Retomar contrato', cancelar: 'Cancelar contrato', excluir: 'Excluir contrato' }
const SUCESSO: Record<AcaoContrato, string> = { pausar: 'Contrato pausado.', retomar: 'Contrato retomado.', cancelar: 'Contrato cancelado.', excluir: 'Contrato excluído.' }

// Seção "Ações administrativas" do detalhe do contrato. Só aparece para administrador.
export default function AcoesAdministrativas({ contratoId, status, petNome, onAtualizar, onFechar, focar = false }: {
  contratoId: string; status: string; petNome: string; onAtualizar?: () => Promise<void>; onFechar: () => void; focar?: boolean
}) {
  const [admin, setAdmin] = useState(false), [previa, setPrevia] = useState<PreviaAcaoContrato | null>(null)
  const [acao, setAcao] = useState<AcaoContrato | null>(null), [chave, setChave] = useState('')
  const [motivo, setMotivo] = useState(''), [agendamentos, setAgendamentos] = useState<'manter' | 'cancelar'>('manter')
  const [dataCiclo, setDataCiclo] = useState(''), [avisar, setAvisar] = useState(false), [nomePet, setNomePet] = useState('')
  const [salvando, setSalvando] = useState(false), [erro, setErro] = useState(''), [ok, setOk] = useState('')
  const carregar = useCallback(async () => { try { setPrevia(await previaAcoesContrato(contratoId)) } catch (e) { setErro(e instanceof Error ? e.message : 'Não foi possível carregar.') } }, [contratoId])
  useEffect(() => { void usuarioEhAdministrador().then(setAdmin).catch(() => setAdmin(false)) }, [])
  useEffect(() => { if (admin) void carregar() }, [admin, carregar])
  useEffect(() => { if (admin && focar) document.getElementById('acoes-administrativas')?.scrollIntoView({ block: 'center' }) }, [admin, focar, previa])
  if (!admin) return null

  const disponiveis = acoesDisponiveis(status)
  const bloqueadoExcluir = previa ? !previa.excluivel : false
  function abrir(a: AcaoContrato) { setAcao(a); setChave(crypto.randomUUID()); setMotivo(''); setAgendamentos('manter'); setDataCiclo(''); setAvisar(false); setNomePet(''); setErro(''); setOk('') }
  const motivoObrigatorio = acao === 'cancelar' || acao === 'excluir'
  const podeConfirmar = !salvando && !!previa && (!motivoObrigatorio || !!motivo.trim()) && (acao !== 'excluir' || (previa.excluivel && nomePet.trim().toLowerCase() === petNome.trim().toLowerCase()))
  async function confirmar() {
    if (!acao || !podeConfirmar) return
    setSalvando(true); setErro('')
    try {
      await executarAcaoContrato({ acao, contratoId, chaveIdempotencia: chave, motivo: motivo.trim() || undefined, agendamentos, dataProximoCiclo: dataCiclo || undefined, avisarCliente: avisar, confirmacaoNomePet: acao === 'excluir' ? nomePet.trim() : undefined })
      const feita = acao
      setAcao(null); setOk(SUCESSO[feita])
      await onAtualizar?.()
      if (feita === 'excluir') onFechar(); else await carregar()
    } catch (e) { setErro(e instanceof Error ? e.message : 'Não foi possível concluir a ação.') } finally { setSalvando(false) }
  }

  return <section id="acoes-administrativas" className="contrato-acoes-admin" aria-label="Ações administrativas">
    <div className="contrato-titulo-secao"><h3>Ações administrativas</h3><span /></div>
    {ok && <p role="status">{ok}</p>}
    {!acao && <div className="acoes-admin-grade">
      <button type="button" className="acoes-admin-btn" disabled={!disponiveis.pausar} onClick={() => abrir('pausar')}>Pausar</button>
      <button type="button" className="acoes-admin-btn" disabled={!disponiveis.retomar} onClick={() => abrir('retomar')}>Retomar</button>
      <button type="button" className="acoes-admin-btn acoes-admin-cancelar" disabled={!disponiveis.cancelar} onClick={() => abrir('cancelar')}>Cancelar contrato</button>
      <button type="button" className="acoes-admin-btn acoes-admin-excluir" disabled={bloqueadoExcluir} onClick={() => abrir('excluir')}>Excluir contrato</button>
    </div>}
    {!acao && bloqueadoExcluir && <p className="acoes-admin-nota">{MENSAGEM_COM_HISTORICO}</p>}
    {!acao && erro && <p role="alert">{erro}</p>}
    {acao && previa && <div className="contrato-form-acao" role="dialog" aria-label={TITULOS[acao]}>
      <h3>{TITULOS[acao]}</h3>
      <p>O que vai acontecer:</p>
      <ul>{resumoDaAcao(acao, previa, { agendamentos }).map(l => <li key={l}>{l}</li>)}</ul>
      {acao === 'pausar' && <label>Agendamentos futuros já marcados
        <select value={agendamentos} onChange={e => setAgendamentos(e.target.value as 'manter' | 'cancelar')}>
          <option value="manter">Manter</option><option value="cancelar">Cancelar</option>
        </select></label>}
      {acao === 'retomar' && <label>Data de início do próximo ciclo (opcional; padrão: próxima data prevista)
        <input type="date" value={dataCiclo} onChange={e => setDataCiclo(e.target.value)} /></label>}
      {acao === 'cancelar' && <label className="contrato-aviso-whatsapp"><span>Avisar o cliente por WhatsApp sobre os agendamentos cancelados?</span>
        <select value={avisar ? 'sim' : 'nao'} onChange={e => setAvisar(e.target.value === 'sim')}>
          <option value="nao">Não</option><option value="sim">Sim</option>
        </select></label>}
      <label>{motivoObrigatorio ? 'Motivo *' : 'Motivo (opcional)'}<textarea value={motivo} maxLength={1000} onChange={e => setMotivo(e.target.value)} /></label>
      {acao === 'excluir' && <label>Para confirmar, digite o nome do pet: <b>{petNome}</b>
        <input value={nomePet} onChange={e => setNomePet(e.target.value)} autoComplete="off" /></label>}
      {erro && <p role="alert">{erro}</p>}
      <div><Button variant="secondary" disabled={salvando} onClick={() => setAcao(null)}>Voltar</Button><Button disabled={!podeConfirmar} onClick={() => void confirmar()}>{salvando ? 'Salvando…' : 'Confirmar'}</Button></div>
    </div>}
  </section>
}
