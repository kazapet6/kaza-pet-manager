import { useCallback, useEffect, useState } from 'react'
import { carregarFinanceiro, chamarDespesas } from './clienteFinanceiro.ts'
import { lerDre, mesCheio } from './despesas.ts'
import { FORMAS, ROTULO_FORMA, dataBR, destinoDaLinha, hojeSaoPaulo, moeda, periodoDe, periodoValido, rotuloDias, type DestinoLinha, type Periodo, type ResumoFinanceiro, type TipoPeriodo } from './periodos.ts'
import { ROTULO_ORIGEM, cincoMaisAntigos, cincoUltimasEntradas, faixaDeAvisos, periodoPorExtenso } from './resumo.ts'

const ABAS: [TipoPeriodo, string][] = [['hoje', 'Hoje'], ['semana', 'Semana'], ['mes', 'Este mês'], ['datas', 'Escolher datas']]

export function ResumoTela({ onAbrir, onIr }: { onAbrir: (d: NonNullable<DestinoLinha>) => void; onIr: (pagina: string) => void }) {
  const [tipo, setTipo] = useState<TipoPeriodo>('mes')
  const [custom, setCustom] = useState<Periodo>(() => { const h = hojeSaoPaulo(); return { inicio: h, fim: h } })
  const [dados, setDados] = useState<ResumoFinanceiro | null>(null)
  const [resultadoMes, setResultadoMes] = useState<number | null>(null)
  const [erro, setErro] = useState('')
  const [carregando, setCarregando] = useState(false)
  const hoje = hojeSaoPaulo()
  const periodo = periodoDe(tipo, hoje, custom)
  const valido = periodoValido(periodo)

  const carregar = useCallback(async (p: Periodo) => {
    setCarregando(true); setErro('')
    try { setDados(await carregarFinanceiro(p)) } catch (e) { setDados(null); setErro(e instanceof Error ? e.message : 'Não foi possível carregar o financeiro.') } finally { setCarregando(false) }
  }, [])
  useEffect(() => { if (valido) void carregar({ inicio: periodo.inicio, fim: periodo.fim }) }, [valido, periodo.inicio, periodo.fim, carregar])
  // "Resultado do mês" é sempre o do mês atual (vem do DRE), não do período escolhido.
  useEffect(() => {
    const m = mesCheio(hoje)
    chamarDespesas({ acao: 'dre', inicio: m.inicio, fim: m.fim }).then(r => setResultadoMes(lerDre(r)?.atual.resultado ?? null)).catch(() => setResultadoMes(null))
  }, [hoje])

  const abrir = (l: Parameters<typeof destinoDaLinha>[0]) => { const d = destinoDaLinha(l); if (d) onAbrir(d) }
  const faixa = dados ? faixaDeAvisos(dados.avisos.length) : null
  return <div className="financeiro-page">
    <header className="financeiro-topo"><div><h1 className="financeiro-titulo">Resumo</h1>
      <p className="financeiro-subtitulo">{valido ? periodoPorExtenso(tipo, periodo) : 'Escolha um período válido (até 1 ano).'}</p></div>
      <nav className="financeiro-periodos" aria-label="Período">{ABAS.map(([id, rotulo]) => <button type="button" key={id} className={tipo === id ? 'ativa' : ''} onClick={() => setTipo(id)}>{rotulo}</button>)}</nav></header>
    {tipo === 'datas' && <div className="financeiro-datas"><label>De<input type="date" value={custom.inicio} onChange={e => setCustom({ ...custom, inicio: e.target.value })} /></label><label>Até<input type="date" value={custom.fim} onChange={e => setCustom({ ...custom, fim: e.target.value })} /></label></div>}
    {erro && <p className="financeiro-erro" role="alert">{erro} <button type="button" onClick={() => void carregar(periodo)}>Tentar de novo</button></p>}
    {carregando && !dados && <p>Carregando…</p>}
    {dados && <>
      {faixa && <div className="financeiro-faixa-aviso" role="status"><span>{faixa}</span><button type="button" className="link-botao" onClick={() => onIr('financeiro-a-receber')}>Ver avisos ›</button></div>}
      <section className="financeiro-cartoes" aria-busy={carregando}>
        <div className="financeiro-cartao destaque"><span>Entrou</span><strong>{moeda(dados.entrou)}</strong><small>Pacotes {moeda(dados.pacotes)} · Avulsos {moeda(dados.avulsos)}</small></div>
        <div className="financeiro-cartao alerta"><span>Está devendo</span><strong>{moeda(dados.devendo)}</strong><small>{dados.quantidadeDevedores} {dados.quantidadeDevedores === 1 ? 'cobrança vencida' : 'cobranças vencidas'}</small></div>
        <div className="financeiro-cartao"><span>A vencer</span><strong>{moeda(dados.aVencerTotal)}</strong><small>{dados.quantidadeAVencer} {dados.quantidadeAVencer === 1 ? 'pacote no prazo' : 'pacotes no prazo'}</small></div>
        <div className={'financeiro-cartao' + (resultadoMes !== null && resultadoMes < 0 ? ' alerta' : '')}><span>Resultado do mês</span><strong>{resultadoMes === null ? '—' : moeda(resultadoMes)}</strong>
          <small><button type="button" className="link-botao" onClick={() => onIr('financeiro-dre')}>ver na aba DRE</button></small></div>
      </section>
      <p className="financeiro-forma-linha" aria-label="Total por forma de pagamento"><strong>Por forma:</strong> {FORMAS.map(f => `${ROTULO_FORMA[f]} ${moeda(dados.porForma[f] ?? 0)}`).join(' · ')}</p>
      <section className="financeiro-bloco"><div className="financeiro-bloco-topo"><h2>Quem está devendo</h2><button type="button" className="link-botao" onClick={() => onIr('financeiro-a-receber')}>Ver todos ›</button></div>
        {dados.devedores.length === 0 ? <p className="aviso-suave">Ninguém está devendo.</p> : <div className="tabela-rolagem"><table><thead><tr><th>Cliente · pet</th><th>O quê</th><th>Há quanto tempo</th><th>Valor</th></tr></thead><tbody>
          {cincoMaisAntigos(dados.devedores).map(d => <tr key={d.origem + d.id} className={destinoDaLinha(d) ? 'clicavel' : ''} onClick={() => abrir(d)}><td>{d.cliente ?? '—'}{d.pet ? ` · ${d.pet}` : ''}</td><td>{d.descricao ?? '—'}</td><td>{rotuloDias(d.dias)}</td><td>{moeda(d.saldo)}</td></tr>)}
        </tbody></table></div>}
      </section>
      <section className="financeiro-bloco"><div className="financeiro-bloco-topo"><h2>Últimas entradas</h2><button type="button" className="link-botao" onClick={() => onIr('financeiro-entradas')}>Ver todas ›</button></div>
        {dados.entradas.length === 0 ? <p className="aviso-suave">Nenhuma entrada neste período.</p> : <div className="tabela-rolagem"><table><thead><tr><th>Cliente · pet</th><th>Quando</th><th>Forma</th><th>Valor</th></tr></thead><tbody>
          {cincoUltimasEntradas(dados.entradas).map(e => <tr key={e.origem + e.id} className={destinoDaLinha(e) ? 'clicavel' : ''} onClick={() => abrir(e)}><td>{e.cliente ?? '—'}{e.pet ? ` · ${e.pet}` : ''}</td><td>{dataBR(e.dia)} · {ROTULO_ORIGEM[e.origem] ?? e.origem}</td><td>{ROTULO_FORMA[e.forma as keyof typeof ROTULO_FORMA] ?? e.forma}</td><td>{moeda(e.valor)}</td></tr>)}
        </tbody></table></div>}
      </section>
    </>}
  </div>
}
