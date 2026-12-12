import { useCallback, useEffect, useState } from 'react'
import { carregarFinanceiro } from './clienteFinanceiro.ts'
import { FORMAS, ROTULO_FORMA, dataBR, destinoDaLinha, hojeSaoPaulo, moeda, periodoDe, periodoValido, rotuloDias, rotuloVence, type DestinoLinha, type Periodo, type ResumoFinanceiro, type TipoPeriodo } from './periodos.ts'

const ABAS: [TipoPeriodo, string][] = [['hoje', 'Hoje'], ['semana', 'Semana'], ['mes', 'Este mês'], ['datas', 'Escolher datas']]

export default function Financeiro({ onAbrir }: { onAbrir: (destino: NonNullable<DestinoLinha>) => void }) {
  const [tipo, setTipo] = useState<TipoPeriodo>('mes')
  const [custom, setCustom] = useState<Periodo>(() => { const h = hojeSaoPaulo(); return { inicio: h, fim: h } })
  const [dados, setDados] = useState<ResumoFinanceiro | null>(null)
  const [erro, setErro] = useState('')
  const [carregando, setCarregando] = useState(false)
  const periodo = periodoDe(tipo, hojeSaoPaulo(), custom)
  const valido = periodoValido(periodo)

  const carregar = useCallback(async (p: Periodo) => {
    setCarregando(true); setErro('')
    try { setDados(await carregarFinanceiro(p)) } catch (e) { setDados(null); setErro(e instanceof Error ? e.message : 'Não foi possível carregar o financeiro.') } finally { setCarregando(false) }
  }, [])
  useEffect(() => { if (valido) void carregar({ inicio: periodo.inicio, fim: periodo.fim }) }, [valido, periodo.inicio, periodo.fim, carregar])

  const abrir = (l: Parameters<typeof destinoDaLinha>[0]) => { const d = destinoDaLinha(l); if (d) onAbrir(d) }
  return <div className="financeiro-page">
    <header className="financeiro-topo"><div><p className="servicos-kicker">Somente leitura</p><h1>Financeiro</h1><p>Os pagamentos continuam sendo registrados na Agenda.</p></div>
      <nav className="financeiro-periodos" aria-label="Período">{ABAS.map(([id, rotulo]) => <button type="button" key={id} className={tipo === id ? 'ativa' : ''} onClick={() => setTipo(id)}>{rotulo}</button>)}</nav></header>
    {tipo === 'datas' && <div className="financeiro-datas"><label>De<input type="date" value={custom.inicio} onChange={e => setCustom({ ...custom, inicio: e.target.value })} /></label><label>Até<input type="date" value={custom.fim} onChange={e => setCustom({ ...custom, fim: e.target.value })} /></label></div>}
    <p className="financeiro-periodo-texto">{valido ? `Período: ${dataBR(periodo.inicio)} a ${dataBR(periodo.fim)}` : 'Escolha um período válido (até 1 ano).'}</p>
    {erro && <p className="financeiro-erro" role="alert">{erro} <button type="button" onClick={() => void carregar(periodo)}>Tentar de novo</button></p>}
    {carregando && !dados && <p>Carregando…</p>}
    {dados && <>
      <section className="financeiro-cartoes" aria-busy={carregando}>
        <div className="financeiro-cartao destaque"><span>Entrou no período</span><strong>{moeda(dados.entrou)}</strong></div>
        <div className="financeiro-cartao"><span>Pacotes</span><strong>{moeda(dados.pacotes)}</strong></div>
        <div className="financeiro-cartao"><span>Avulsos e adicionais</span><strong>{moeda(dados.avulsos)}</strong></div>
        <div className="financeiro-cartao alerta"><span>Está devendo</span><strong>{moeda(dados.devendo)}</strong><small>{dados.quantidadeDevedores} {dados.quantidadeDevedores === 1 ? 'cobrança vencida' : 'cobranças vencidas'} (hoje)</small></div>
        <div className="financeiro-cartao"><span>A vencer</span><strong>{moeda(dados.aVencerTotal)}</strong><small>{dados.quantidadeAVencer} {dados.quantidadeAVencer === 1 ? 'pacote' : 'pacotes'} ainda no prazo (não é dívida)</small></div>
      </section>
      <section className="financeiro-formas" aria-label="Total por forma de pagamento">{FORMAS.map(f => <div key={f}><span>{ROTULO_FORMA[f]}</span><strong>{moeda(dados.porForma[f] ?? 0)}</strong></div>)}</section>
      <section className="financeiro-bloco"><h2>Quem está devendo</h2>
        {dados.devedores.length === 0 ? <p className="aviso-suave">Ninguém está devendo.</p> : <table><thead><tr><th>Cliente</th><th>Pet</th><th>O quê</th><th>Data</th><th>Há quanto tempo</th><th>Valor</th></tr></thead><tbody>
          {dados.devedores.map(d => <tr key={d.origem + d.id} className={destinoDaLinha(d) ? 'clicavel' : ''} onClick={() => abrir(d)}><td>{d.cliente ?? '—'}</td><td>{d.pet ?? '—'}</td><td>{d.descricao ?? '—'}{d.origem === 'pacote' && <em className="servico-etiqueta-adicional">Pacote</em>}</td><td>{dataBR(d.data_ref)}</td><td>{rotuloDias(d.dias)}</td><td>{moeda(d.saldo)}</td></tr>)}</tbody></table>}
      </section>
      <section className="financeiro-bloco"><h2>A vencer</h2>
        {dados.aVencer.length === 0 ? <p className="aviso-suave">Nenhum pacote a vencer.</p> : <table><thead><tr><th>Cliente</th><th>Pet</th><th>O quê</th><th>Vencimento</th><th>Prazo</th><th>Valor</th></tr></thead><tbody>
          {dados.aVencer.map(v => <tr key={v.id} className={destinoDaLinha({ origem: 'pacote', contrato_id: v.contrato_id, atendimento_id: null }) ? 'clicavel' : ''} onClick={() => abrir({ origem: 'pacote', contrato_id: v.contrato_id, atendimento_id: null })}><td>{v.cliente ?? '—'}</td><td>{v.pet ?? '—'}</td><td>{v.descricao ?? '—'}<em className="servico-etiqueta-adicional">Pacote</em></td><td>{dataBR(v.data_vencimento)}</td><td>{rotuloVence(v.dias_para_vencer)}</td><td>{moeda(v.valor)}</td></tr>)}</tbody></table>}
      </section>
      <section className="financeiro-bloco"><h2>Entradas</h2>
        {dados.entradas.length === 0 ? <p className="aviso-suave">Nenhuma entrada neste período.</p> : <table><thead><tr><th>Data</th><th>Cliente</th><th>Pet</th><th>O quê</th><th>Forma</th><th>Valor</th></tr></thead><tbody>
          {dados.entradas.map(e => <tr key={e.origem + e.id} className={destinoDaLinha(e) ? 'clicavel' : ''} onClick={() => abrir(e)}><td>{dataBR(e.dia)}</td><td>{e.cliente ?? '—'}</td><td>{e.pet ?? '—'}</td><td>{e.descricao ?? '—'}{e.origem === 'pacote' && <em className="servico-etiqueta-adicional">Pacote</em>}</td><td>{ROTULO_FORMA[e.forma as keyof typeof ROTULO_FORMA] ?? 'Outro'}</td><td>{moeda(e.valor)}</td></tr>)}</tbody></table>}
        {dados.entradas.length >= 500 && <p className="aviso-suave">Mostrando as 500 entradas mais recentes; os totais acima consideram todas.</p>}
      </section>
    </>}
  </div>
}
