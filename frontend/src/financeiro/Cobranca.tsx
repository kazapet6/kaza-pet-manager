import { useCallback, useEffect, useState } from 'react'
import { chamarFinanceiro } from './clienteFinanceiro.ts'
import { MENSAGEM_PREVIA, ROTULO_EVENTO, ROTULO_RESULTADO, lerHistorico, lerPainel, oQueFalta, textoVaiSair, type ItemHistorico, type PainelCobranca } from './cobranca.ts'
import { PilotoBloco as Piloto } from './Piloto.tsx'
import { dataHoraBR } from './aReceber.ts'
import { dataBR, moeda } from './periodos.ts'

function Interruptor({ ligado, desabilitado, rotulo, onMudar }: { ligado: boolean; desabilitado?: boolean; rotulo: string; onMudar: (v: boolean) => void }) {
  return <button type="button" role="switch" aria-checked={ligado} aria-label={rotulo} disabled={desabilitado} className={'interruptor' + (ligado ? ' ligado' : '')} onClick={() => onMudar(!ligado)}><span className="interruptor-bolinha" /></button>
}

export function CobrancaTela() {
  const [p, setP] = useState<PainelCobranca | null>(null)
  const [erro, setErro] = useState('')
  const [msg, setMsg] = useState('')
  const [confirmar, setConfirmar] = useState(false)
  const [ocupado, setOcupado] = useState(false)
  const [dias, setDias] = useState(30)
  const [resultado, setResultado] = useState('')
  const [hist, setHist] = useState<ItemHistorico[] | null>(null)

  const carregar = useCallback(async () => {
    setErro('')
    try { const r = lerPainel(await chamarFinanceiro({ acao: 'cobranca_painel' })); if (!r) throw new Error('Resposta da cobrança automática não reconhecida.'); setP(r) }
    catch (e) { setP(null); setErro(e instanceof Error ? e.message : 'Não foi possível carregar.') }
  }, [])
  const carregarHist = useCallback(async () => {
    try { const r = lerHistorico(await chamarFinanceiro({ acao: 'cobranca_historico', dias, resultado })); setHist(r) } catch { setHist(null) }
  }, [dias, resultado])
  useEffect(() => { void carregar() }, [carregar])
  useEffect(() => { void carregarHist() }, [carregarHist])

  const enviar = async (corpo: Record<string, unknown>, depois?: () => void) => {
    if (ocupado) return
    setOcupado(true); setMsg('')
    try {
      const r = await chamarFinanceiro(corpo) as { status?: string; mensagem?: string }
      if (r?.status === 'ok') { depois?.() } else setMsg(r?.mensagem ?? 'Não foi possível concluir.')
      await carregar()
    } catch (e) { setMsg(e instanceof Error ? e.message : 'Não foi possível concluir.') } finally { setOcupado(false) }
  }
  const falta = p ? oQueFalta(p) : []
  return <div className="financeiro-page">
    <header className="financeiro-topo"><div><h1 className="financeiro-titulo">Cobrança automática</h1>
      {p && <p className="financeiro-subtitulo"><span className={'financeiro-etiqueta ' + (p.geral ? 'ligada' : 'desligada')}>{p.geral ? 'Ligada' : 'Desligada'}</span></p>}</div>
      {p && (p.geral
        ? <button type="button" className="perigo" disabled={ocupado} onClick={() => void enviar({ acao: 'cobranca_geral', ligado: false })}>Desligar cobrança</button>
        : <button type="button" disabled={ocupado || falta.length > 0} onClick={() => { setMsg(''); setConfirmar(true) }}>Ligar cobrança</button>)}</header>
    {erro && <p className="financeiro-erro" role="alert">{erro} <button type="button" onClick={() => void carregar()}>Tentar de novo</button></p>}
    {msg && <p className="financeiro-erro" role="alert">{msg}</p>}
    {!p && !erro && <p>Carregando…</p>}
    {p && <>
      <section className="financeiro-bloco"><h2>Antes de ligar, precisa estar pronto</h2>
        <ul className="financeiro-checklist">{p.checklist.map(i => <li key={i.codigo} className={i.pronto ? 'ok' : 'falta'}><span aria-hidden="true">{i.pronto ? '✓' : '✗'}</span> <strong>{i.rotulo}</strong>{!i.pronto && i.motivo ? <small> — {i.motivo}</small> : null}</li>)}</ul>
        {falta.length > 0 && !p.geral && <p className="aviso-suave">Não dá para ligar ainda: faltam {falta.length} {falta.length === 1 ? 'item' : 'itens'} da lista acima.</p>}
      </section>
      <section className="financeiro-bloco"><h2>Regras</h2><div className="tabela-rolagem"><table><thead><tr><th>Regra</th><th>Quando</th><th>Ligada</th></tr></thead><tbody>
        {p.regras.map(r => <tr key={r.codigo}><td>{r.rotulo}{!r.pronta && !r.ligada ? <small className="linha-motivo">{r.motivo}</small> : null}</td><td>{r.quando}</td>
          <td><Interruptor ligado={r.ligada} desabilitado={ocupado || (!r.pronta && !r.ligada)} rotulo={`Regra: ${r.rotulo}`} onMudar={v => void enviar({ acao: 'cobranca_regra', evento: r.codigo, ligada: v })} /></td></tr>)}
        <tr><td>Não cobrar em domingo (fixo) e feriado nacional<small className="linha-motivo">Domingo nunca se cobra; o interruptor vale só para feriado nacional.</small></td><td>domingo e feriado</td>
          <td><Interruptor ligado={p.feriado} desabilitado={ocupado} rotulo="Não cobrar em feriado nacional" onMudar={v => void enviar({ acao: 'feriado_definir', ligado: v })} /></td></tr>
      </tbody></table></div></section>
      <Piloto onMudou={() => void carregar()} />
      <section className="financeiro-bloco"><h2>Prévia de hoje <small className="aviso-suave">(só leitura, nada é enviado por aqui)</small></h2>
        {p.previa.linhas.length === 0 ? <p className="aviso-suave">{p.previa.bloqueio === 'DOMINGO' ? 'Hoje é domingo: não se cobra.' : p.previa.bloqueio === 'FERIADO' ? 'Hoje é feriado nacional: não se cobra.' : 'Nenhuma mensagem seria enviada hoje.'}</p>
          : <div className="tabela-rolagem"><table><thead><tr><th>Cliente</th><th>Mensagem</th><th>Valor</th><th>Vai sair?</th></tr></thead><tbody>
            {p.previa.linhas.map((l, i) => <tr key={l.clienteId + l.mensagem + i}><td>{l.cliente ?? '—'}</td><td>{MENSAGEM_PREVIA[l.mensagem]}</td><td>{moeda(l.valor)}</td><td>{textoVaiSair(l.motivo)}</td></tr>)}
          </tbody></table></div>}
      </section>
      <section className="financeiro-bloco"><h2>Histórico de envios</h2>
        <div className="financeiro-datas"><label>Período<select value={dias} onChange={e => setDias(Number(e.target.value))}><option value={7}>Últimos 7 dias</option><option value={30}>Últimos 30 dias</option><option value={90}>Últimos 90 dias</option></select></label>
          <label>Resultado<select value={resultado} onChange={e => setResultado(e.target.value)}><option value="">Todos</option>{Object.entries(ROTULO_RESULTADO).map(([k, v]) => <option key={k} value={k}>{v.split(' (')[0]}</option>)}</select></label></div>
        {hist === null ? <p className="aviso-suave">Não foi possível carregar o histórico.</p> : hist.length === 0 ? <p className="aviso-suave">Nenhum envio neste filtro.</p> : <div className="tabela-rolagem"><table><thead><tr><th>Data</th><th>Cliente</th><th>Mensagem</th><th>Resultado</th></tr></thead><tbody>
          {hist.map(h => <tr key={h.id}><td>{dataHoraBR(h.quando)}</td><td>{h.cliente ?? '—'}</td><td>{ROTULO_EVENTO[h.evento] ?? h.evento}</td><td>{ROTULO_RESULTADO[h.resultado] ?? h.resultado}</td></tr>)}
        </tbody></table></div>}
      </section>
    </>}
    {confirmar && p && <div className="financeiro-modal-fundo" role="dialog" aria-modal="true" aria-label="Ligar cobrança"><div className="financeiro-modal">
      <h2>Ligar a cobrança automática?</h2>
      <p>Hoje ({dataBR(p.previa.data)}) <strong>{p.previa.receberiam} {p.previa.receberiam === 1 ? 'cliente receberia' : 'clientes receberiam'}</strong> mensagem{p.piloto ? ' (só clientes liberados no piloto)' : ''}, desde que a regra de cada mensagem também esteja ligada.</p>
      <p className="aviso-suave">Você pode desligar quando quiser. Domingo e feriado nacional nunca recebem cobrança.</p>
      <div className="financeiro-modal-botoes"><button type="button" className="secundario" onClick={() => setConfirmar(false)}>Cancelar</button>
        <button type="button" onClick={() => { setConfirmar(false); void enviar({ acao: 'cobranca_geral', ligado: true }) }}>Confirmar e ligar</button></div>
    </div></div>}
  </div>
}
