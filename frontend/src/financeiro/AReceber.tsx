import { AVISO_RENOVACAO_AGUARDANDO, dividasComRenovacaoAguardando } from '../contratos/renovacaoSemPagamento.ts'
import { useCallback, useEffect, useState } from 'react'
import { chamarFinanceiro, executarAcaoFinanceiro } from './clienteFinanceiro.ts'
import { ROTULO_BOTAO, ROTULO_COBRANCA, ROTULO_ORIGEM, dataHoraBR, filtrarPorBusca, lerAReceber, lerPerdoadas, lerSaldos, linkWhatsApp, textoLembrete, vencimentoTexto, type AReceber, type DevedorAR, type Perdoada, type SaldoAR, type SaldosAR } from './aReceber.ts'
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
  const [saldos, setSaldos] = useState<SaldosAR | null>(null)
  const [resolvendo, setResolvendo] = useState<SaldoAR | null>(null)
  const [observacao, setObservacao] = useState('')
  const [erroSaldo, setErroSaldo] = useState('')

  const carregar = useCallback(async () => {
    setErro('')
    try { const r = lerAReceber(await chamarFinanceiro({ acao: 'a_receber' })); if (!r) throw new Error('Resposta de "A receber" não reconhecida.'); setDados(r) }
    catch (e) { setDados(null); setErro(e instanceof Error ? e.message : 'Não foi possível carregar.') }
    try { const s = lerSaldos(await chamarFinanceiro({ acao: 'saldos_a_resolver' })); if (!s) throw new Error('Resposta dos saldos não reconhecida.'); setSaldos(s) }
    catch (e) { setSaldos(null); setErro(atual => atual || (e instanceof Error ? e.message : 'Não foi possível carregar os saldos.')) }
  }, [])
  const resolverSaldo = async () => {
    if (!resolvendo || ocupado) return
    setOcupado(true); setErroSaldo('')
    try {
      const r = await executarAcaoFinanceiro({ acao: 'saldo_resolver', id: resolvendo.id, observacao })
      if (r.status !== 'resolvido') throw new Error(r.mensagem ?? 'Não foi possível marcar como resolvido.')
      setResolvendo(null); setObservacao(''); await carregar()
    } catch (e) { setErroSaldo(e instanceof Error ? e.message : 'Não foi possível marcar como resolvido.') } finally { setOcupado(false) }
  }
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
  const aguardando = dados ? dividasComRenovacaoAguardando(dados.devedores) : new Set<string>()
  const aVencer = dados ? filtrarPorBusca(dados.aVencer, busca) : []
  const abrir = (d: DevedorAR) => { const x = destinoDaLinha(d); if (x) onAbrir(x) }

  return <div className="financeiro-page">
    <header className="financeiro-topo"><div><h1 className="financeiro-titulo">A receber</h1>
      {dados && <p className="financeiro-subtitulo"><strong className="texto-perigo">Devendo agora {moeda(dados.devendoTotal)}</strong> · A vencer {moeda(dados.aVencerTotal)}{saldos && saldos.total > 0 ? <> · <strong className="texto-aviso">Saldos a resolver {moeda(saldos.total)}</strong></> : null}</p>}</div>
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
      {saldos && saldos.itens.length > 0 && <section className="financeiro-bloco financeiro-saldos"><h2>Saldos a resolver <small className="aviso-suave">(o cliente pagou a mais; nada é devolvido sozinho e não entra em “Está devendo”)</small></h2>
        <div className="tabela-rolagem"><table><thead><tr><th>Cliente · pet</th><th>De onde veio</th><th>Data</th><th>Já pagou</th><th>Novo valor</th><th>Sobrando</th><th></th></tr></thead><tbody>
          {saldos.itens.map(x => <tr key={x.id}><td>{x.cliente ?? '—'}{x.pet ? ` · ${x.pet}` : ''}</td><td>{ROTULO_ORIGEM[x.origem]}</td><td>{dataBR(x.data.slice(0, 10))}</td><td>{moeda(x.recebido)}</td><td>{moeda(x.valorDepois)}</td><td><strong>{moeda(x.saldo)}</strong></td>
            <td><button type="button" disabled={ocupado} onClick={() => { setResolvendo(x); setObservacao(''); setErroSaldo('') }}>Marcar como resolvido</button></td></tr>)}
        </tbody></table></div></section>}
      <section className="financeiro-bloco"><h2>Está devendo</h2>
        {devedores.length === 0 ? <p className="aviso-suave">{busca ? 'Nenhum cliente encontrado.' : 'Ninguém está devendo.'}</p> : <div className="tabela-rolagem"><table><thead><tr><th>Cliente · pet</th><th>O quê</th><th>Atraso</th><th>Valor</th><th>Cobrança</th></tr></thead><tbody>
          {devedores.map(d => <tr key={d.origem + d.id} className="clicavel" tabIndex={0} onClick={() => setDetalhe(d)} onKeyDown={e => { if (e.key === 'Enter') setDetalhe(d) }}>
            <td>{d.cliente ?? '—'}{d.pet ? ` · ${d.pet}` : ''}</td><td>{d.descricao ?? (d.origem === 'avulso' ? 'Banho avulso' : '—')}{aguardando.has(d.origem + d.id) && <small className="texto-aviso"> · {AVISO_RENOVACAO_AGUARDANDO}</small>}</td><td>{rotuloDias(d.dias)}</td><td>{moeda(d.saldo)}</td>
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
    {resolvendo && <div className="financeiro-modal-fundo" role="dialog" aria-modal="true" aria-label="Marcar saldo como resolvido"><div className="financeiro-modal">
      <h2>Marcar como resolvido</h2>
      <p>{resolvendo.cliente ?? 'Cliente'}{resolvendo.pet ? ` · ${resolvendo.pet}` : ''} · sobrando <strong>{moeda(resolvendo.saldo)}</strong><br />Isto só registra que você já resolveu com o cliente. Nenhum dinheiro é movido e os pagamentos não mudam.</p>
      <label>Como foi resolvido?<textarea value={observacao} maxLength={500} rows={3} onChange={e => setObservacao(e.target.value)} placeholder="Ex.: devolvi em dinheiro, ficou de crédito para o próximo banho" /></label>
      {erroSaldo && <p className="financeiro-erro" role="alert">{erroSaldo}</p>}
      <div className="financeiro-modal-botoes"><button type="button" className="secundario" disabled={ocupado} onClick={() => setResolvendo(null)}>Cancelar</button><button type="button" disabled={ocupado || observacao.trim().length < 3} onClick={() => void resolverSaldo()}>Marcar como resolvido</button></div>
    </div></div>}
    {perdao && <PerdoarModal devedor={perdao} onFechar={() => setPerdao(null)} onFeito={() => { setPerdao(null); setDetalhe(null); void carregar() }} />}
  </div>
}
