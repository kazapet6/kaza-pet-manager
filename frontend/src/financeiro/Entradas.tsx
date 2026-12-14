import { useCallback, useEffect, useState } from 'react'
import { carregarFinanceiro } from './clienteFinanceiro.ts'
import { FORMAS, ROTULO_FORMA, dataBR, destinoDaLinha, hojeSaoPaulo, moeda, periodoDe, periodoValido, type DestinoLinha, type Periodo, type ResumoFinanceiro } from './periodos.ts'
import { ROTULO_ORIGEM, filtrarEntradas, totalEntradas, type FiltroEntradas } from './resumo.ts'

/** Lista completa de entradas (só se chega pelo "Ver todas" do Resumo). */
export function EntradasTela({ onAbrir, onIr }: { onAbrir: (d: NonNullable<DestinoLinha>) => void; onIr: (pagina: string) => void }) {
  const hoje = hojeSaoPaulo()
  const [periodo, setPeriodo] = useState<Periodo>(() => periodoDe('mes', hoje))
  const [filtro, setFiltro] = useState<FiltroEntradas>({ origem: '', forma: '' })
  const [dados, setDados] = useState<ResumoFinanceiro | null>(null)
  const [erro, setErro] = useState('')
  const valido = periodoValido(periodo)
  const carregar = useCallback(async (p: Periodo) => {
    setErro('')
    try { setDados(await carregarFinanceiro(p)) } catch (e) { setDados(null); setErro(e instanceof Error ? e.message : 'Não foi possível carregar as entradas.') }
  }, [])
  useEffect(() => { if (valido) void carregar(periodo) }, [valido, periodo, carregar])
  const lista = dados ? filtrarEntradas(dados.entradas, filtro) : []
  return <div className="financeiro-page">
    <header className="financeiro-topo"><div><h1 className="financeiro-titulo">Entradas</h1><p className="financeiro-subtitulo">Tudo o que entrou no período · <button type="button" className="link-botao" onClick={() => onIr('financeiro-resumo')}>‹ Voltar ao resumo</button></p></div>
      {dados && <div className="financeiro-total"><span>Total</span><strong>{moeda(totalEntradas(lista))}</strong></div>}</header>
    <div className="financeiro-datas">
      <label>De<input type="date" value={periodo.inicio} onChange={e => setPeriodo({ ...periodo, inicio: e.target.value })} /></label>
      <label>Até<input type="date" value={periodo.fim} onChange={e => setPeriodo({ ...periodo, fim: e.target.value })} /></label>
      <label>Origem<select value={filtro.origem} onChange={e => setFiltro({ ...filtro, origem: e.target.value as FiltroEntradas['origem'] })}><option value="">Todas</option><option value="pacote">Pacotes</option><option value="avulso">Avulsos e adicionais</option></select></label>
      <label>Forma<select value={filtro.forma} onChange={e => setFiltro({ ...filtro, forma: e.target.value })}><option value="">Todas</option>{FORMAS.map(f => <option key={f} value={f}>{ROTULO_FORMA[f]}</option>)}</select></label>
    </div>
    {!valido && <p className="financeiro-erro" role="alert">Escolha um período válido (até 1 ano).</p>}
    {erro && <p className="financeiro-erro" role="alert">{erro} <button type="button" onClick={() => void carregar(periodo)}>Tentar de novo</button></p>}
    {dados && <section className="financeiro-bloco">
      {lista.length === 0 ? <p className="aviso-suave">Nenhuma entrada neste filtro.</p> : <div className="tabela-rolagem"><table><thead><tr><th>Data</th><th>Cliente · pet</th><th>O quê</th><th>Origem</th><th>Forma</th><th>Valor</th></tr></thead><tbody>
        {lista.map(e => <tr key={e.origem + e.id} className={destinoDaLinha(e) ? 'clicavel' : ''} onClick={() => { const d = destinoDaLinha(e); if (d) onAbrir(d) }}><td>{dataBR(e.dia)}</td><td>{e.cliente ?? '—'}{e.pet ? ` · ${e.pet}` : ''}</td><td>{e.descricao ?? '—'}</td><td>{ROTULO_ORIGEM[e.origem] ?? e.origem}</td><td>{ROTULO_FORMA[e.forma as keyof typeof ROTULO_FORMA] ?? e.forma}</td><td>{moeda(e.valor)}</td></tr>)}
      </tbody></table></div>}
      {dados.entradas.length >= 500 && <p className="aviso-suave">Mostrando as 500 entradas mais recentes do período.</p>}
    </section>}
  </div>
}
