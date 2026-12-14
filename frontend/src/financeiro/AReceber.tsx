import { useCallback, useEffect, useState } from 'react'
import { chamarFinanceiro, executarAcaoFinanceiro } from './clienteFinanceiro.ts'
import { ROTULO_BOTAO, ROTULO_COBRANCA, dataHoraBR, filtrarPorBusca, lerAReceber, lerPerdoadas, linkWhatsApp, textoLembrete, vencimentoTexto, type AReceber, type DevedorAR, type Perdoada } from './aReceber.ts'
import { PerdoarModal } from './PerdoarModal.tsx'
import { dataBR, destinoDaLinha, moeda, rotuloDias, type DestinoLinha } from './periodos.ts'

export function AReceberTela({ onAbrir }: { onAbrir: (d: NonNullable<DestinoLinha>) => void }) {
  const [dados, setDados] = useState<AReceber | null>(null)
  const [erro, setErro] = useState('')
  const [busca, setBusca] = useState('')
  const [detalhe, setDetalhe] = useState<DevedorAR | null>(null)
  const [perdao, setPerdao] = useState<DevedorAR | null>(null)
  const [perdoadas, setPerdoadas] = useState<Perdoada[] | null>(null)
  const [ocupado, setOcupado] = useState(false)

  const carregar = useCallback(async () => {
    setErro('')
    try { const r = lerAReceber(await chamarFinanceiro({ acao: 'a_receber' })); if (!r) throw new Error('Resposta de "A receber" não reconhecida.'); setDados(r) }
    catch (e) { setDados(null); setErro(e instanceof Error ? e.message : 'Não foi possível carregar.') }
  }, [])
  useEffect(() => { void carregar() }, [carregar])

  const acao = async (corpo: Parameters<typeof executarAcaoFinanceiro>[0]) => {
    if (ocupado) return
    setOcupado(true); setErro('')
    try { await executarAcaoFinanceiro(corpo); setDetalhe(null); await carregar() } catch (e) { setErro(e instanceof Error ? e.message : 'Não foi possível concluir a ação.') } finally { setOcupado(false) }
  }
  const verPerdoadas = async () => {
    if (perdoadas) { setPerdoadas(null); return }
    try { const r = lerPerdoadas(await chamarFinanceiro({ acao: 'perdoadas' })); if (!r) throw new Error('Resposta das perdoadas não reconhecida.'); setPerdoadas(r) } catch (e) { setErro(e instanceof Error ? e.message : 'Não foi possível carregar as perdoadas.') }
  }
  const devedores = dados ? filtrarPorBusca(dados.devedores, busca) : []
  const aVencer = dados ? filtrarPorBusca(dados.aVencer, busca) : []
  const abrir = (d: DevedorAR) => { const x = destinoDaLinha(d); if (x) onAbrir(x) }

  return <div className="financeiro-page">
    <header className="financeiro-topo"><div><h1 className="financeiro-titulo">A receber</h1>
      {dados && <p className="financeiro-subtitulo"><strong className="texto-perigo">Devendo agora {moeda(dados.devendoTotal)}</strong> · A vencer {moeda(dados.aVencerTotal)}</p>}</div>
      <label className="financeiro-busca">Buscar cliente<input type="search" value={busca} onChange={e => setBusca(e.target.value)} placeholder="Nome do cliente ou do pet" /></label></header>
    {erro && <p className="financeiro-erro" role="alert">{erro} <button type="button" onClick={() => void carregar()}>Tentar de novo</button></p>}
    {!dados && !erro && <p>Carregando…</p>}
    {dados && <>
      {dados.avisos.length > 0 && <section className="financeiro-bloco financeiro-avisos"><h2>Avisos dos clientes</h2>
        {dados.avisos.map(a => { const zap = linkWhatsApp(a.whatsapp); return <div key={a.id} className="financeiro-aviso">
          <div><strong>{a.cliente ?? 'Cliente'}</strong> clicou em “{ROTULO_BOTAO[a.tipo]}”
            <small>{dataHoraBR(a.criadoEm)} · {moeda(a.valor)} · {a.dividas} {a.dividas === 1 ? 'dívida' : 'dívidas'}{a.pausada ? ' · cobrança pausada' : ''}</small></div>
          <div className="financeiro-aviso-acoes">
            {zap ? <a className="botao-link" href={zap} target="_blank" rel="noopener noreferrer">Abrir WhatsApp</a> : <span className="aviso-suave">Sem WhatsApp válido</span>}
            <button type="button" disabled={ocupado} onClick={() => void acao({ acao: 'resolver', avisoId: a.id, retomar: true })}>Resolver e retomar cobrança</button>
            <button type="button" className="secundario" disabled={ocupado} onClick={() => void acao({ acao: 'resolver', avisoId: a.id, retomar: false })}>Resolver e manter pausada</button></div>
        </div> })}
      </section>}
      <section className="financeiro-bloco"><h2>Está devendo</h2>
        {devedores.length === 0 ? <p className="aviso-suave">{busca ? 'Nenhum cliente encontrado.' : 'Ninguém está devendo.'}</p> : <div className="tabela-rolagem"><table><thead><tr><th>Cliente · pet</th><th>O quê</th><th>Atraso</th><th>Valor</th><th>Cobrança</th></tr></thead><tbody>
          {devedores.map(d => <tr key={d.origem + d.id} className="clicavel" tabIndex={0} onClick={() => setDetalhe(d)} onKeyDown={e => { if (e.key === 'Enter') setDetalhe(d) }}>
            <td>{d.cliente ?? '—'}{d.pet ? ` · ${d.pet}` : ''}</td><td>{d.descricao ?? (d.origem === 'avulso' ? 'Banho avulso' : '—')}</td><td>{rotuloDias(d.dias)}</td><td>{moeda(d.saldo)}</td>
            <td><span className={'financeiro-etiqueta cobranca-' + d.cobranca}>{ROTULO_COBRANCA[d.cobranca]}</span></td></tr>)}
        </tbody></table></div>}
      </section>
      <section className="financeiro-bloco"><h2>A vencer <small className="aviso-suave">(ainda não é dívida)</small></h2>
        {aVencer.length === 0 ? <p className="aviso-suave">Nenhum pacote a vencer.</p> : <div className="tabela-rolagem"><table><thead><tr><th>Cliente · pet</th><th>O quê</th><th>Vence</th><th>Valor</th><th>Lembrete</th></tr></thead><tbody>
          {aVencer.map(v => <tr key={v.id}><td>{v.cliente ?? '—'}{v.pet ? ` · ${v.pet}` : ''}</td><td>{v.descricao ?? '—'}</td><td>{vencimentoTexto(v.data_vencimento, v.dias_para_vencer)}</td><td>{moeda(v.valor)}</td><td>{textoLembrete(v.lembrete_data, dados.hoje)}</td></tr>)}
        </tbody></table></div>}
      </section>
      <p><button type="button" className="link-botao" onClick={() => void verPerdoadas()}>{perdoadas ? 'Esconder perdoadas' : 'Ver perdoadas'}</button></p>
      {perdoadas && <section className="financeiro-bloco"><h2>Dívidas perdoadas</h2>
        {perdoadas.length === 0 ? <p className="aviso-suave">Nenhuma dívida foi perdoada.</p> : <div className="tabela-rolagem"><table><thead><tr><th>Cliente</th><th>Valor</th><th>Data</th><th>Motivo</th><th>Quem perdoou</th></tr></thead><tbody>
          {perdoadas.map(p => <tr key={p.id}><td>{p.cliente ?? '—'}</td><td>{moeda(p.valor)}</td><td>{dataBR(p.data)}</td><td>{p.motivo ?? '—'}</td><td>{p.quem ?? '—'}</td></tr>)}
        </tbody></table></div>}
      </section>}
    </>}
    {detalhe && !perdao && <div className="financeiro-modal-fundo" role="dialog" aria-modal="true" aria-label="Detalhes da dívida"><div className="financeiro-modal">
      <h2>{detalhe.cliente ?? 'Cliente'}{detalhe.pet ? ` · ${detalhe.pet}` : ''}</h2>
      <p>{detalhe.descricao ?? (detalhe.origem === 'avulso' ? 'Banho avulso' : '')}<br />{rotuloDias(detalhe.dias)} · <strong>{moeda(detalhe.saldo)}</strong> · cobrança <strong>{ROTULO_COBRANCA[detalhe.cobranca].toLowerCase()}</strong></p>
      <div className="financeiro-acoes-coluna">
        {destinoDaLinha(detalhe) && <button type="button" className="secundario" onClick={() => abrir(detalhe)}>{detalhe.origem === 'pacote' ? 'Abrir contrato' : 'Abrir atendimento'}</button>}
        {linkWhatsApp(detalhe.whatsapp) && <a className="botao-link" href={linkWhatsApp(detalhe.whatsapp)!} target="_blank" rel="noopener noreferrer">Abrir WhatsApp</a>}
        {detalhe.pausada && <button type="button" disabled={ocupado} onClick={() => void acao(detalhe.origem === 'pacote' ? { acao: 'retomar', cicloId: detalhe.ciclo_id ?? undefined } : { acao: 'retomar', atendimentoId: detalhe.atendimento_id ?? undefined })}>Retomar cobrança</button>}
        <button type="button" className="perigo" onClick={() => setPerdao(detalhe)}>Perdoar dívida</button>
      </div>
      <div className="financeiro-modal-botoes"><button type="button" className="secundario" onClick={() => setDetalhe(null)}>Fechar</button></div>
    </div></div>}
    {perdao && <PerdoarModal devedor={perdao} onFechar={() => setPerdao(null)} onFeito={() => { setPerdao(null); setDetalhe(null); void carregar() }} />}
  </div>
}
