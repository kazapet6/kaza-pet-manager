import { useCallback, useEffect, useState } from 'react'
import { chamarDespesas, chamarFinanceiro } from './clienteFinanceiro.ts'
import { dataBR, hojeSaoPaulo, moeda } from './periodos.ts'
import { larguraBarra, lerDre, lerListaDespesas, lerValor, mesCheio, mesVizinho, rotuloMes, rotuloSituacao, variacao, type Despesa, type Dre, type ListaDespesas } from './despesas.ts'
import { cartoesDespesas, filtrarDespesas, textoSituacao, lerSerie, type FiltroDespesas, type PontoSerie } from './despesasTela.ts'
import { montarCsvDre, nomeArquivoDre } from './dreCsv.ts'

const msgErro = (e: unknown, padrao: string) => e instanceof Error ? e.message : padrao
type Form = { id?: string; descricao: string; categoriaId: string; valor: string; dataVencimento: string; jaPaga: boolean; dataPagamento: string; repetir: boolean; recorrenciaMeses: string; fornecedor: string; observacao: string }
const formVazio = (categoriaId: string, hoje: string): Form => ({ descricao: '', categoriaId, valor: '', dataVencimento: hoje, jaPaga: false, dataPagamento: hoje, repetir: false, recorrenciaMeses: '3', fornecedor: '', observacao: '' })

export function DespesasTela() {
  const hoje = hojeSaoPaulo()
  const [mes, setMes] = useState(() => mesCheio(hoje))
  const [filtro, setFiltro] = useState<FiltroDespesas>({ categoria: '', situacao: '', anuladas: false })
  const [lista, setLista] = useState<ListaDespesas | null>(null)
  const [erro, setErro] = useState('')
  const [form, setForm] = useState<Form | null>(null)
  const [msg, setMsg] = useState('')
  const [anular, setAnular] = useState<Despesa | null>(null)
  const [pagar, setPagar] = useState<{ d: Despesa; data: string } | null>(null)
  const [motivo, setMotivo] = useState('')
  const [categoriasAberto, setCategoriasAberto] = useState(false)
  const [novaCat, setNovaCat] = useState('')
  const [ocupado, setOcupado] = useState(false)

  const carregar = useCallback(async () => {
    setErro('')
    try {
      const r = lerListaDespesas(await chamarDespesas({ acao: 'despesas_listar', inicio: mes.inicio, fim: mes.fim, incluirAnuladas: true }))
      if (!r) throw new Error('Resposta das despesas não reconhecida.')
      setLista(r)
    } catch (e) { setLista(null); setErro(msgErro(e, 'Não foi possível carregar as despesas.')) }
  }, [mes.inicio, mes.fim])
  useEffect(() => { void carregar() }, [carregar])

  const ativas = lista?.categorias.filter(c => c.ativa) ?? []
  const executar = async (corpo: Parameters<typeof chamarDespesas>[0], depois?: () => void) => {
    if (ocupado) return
    setOcupado(true); setMsg('')
    try {
      const r = await chamarDespesas(corpo) as { status?: string; mensagem?: string }
      if (r?.status === 'ok') { depois?.(); await carregar() } else setMsg(r?.mensagem ?? 'Não foi possível concluir.')
    } catch (e) { setMsg(msgErro(e, 'Não foi possível concluir.')) } finally { setOcupado(false) }
  }
  const salvar = () => {
    if (!form) return
    const valor = lerValor(form.valor)
    if (valor === null) { setMsg('Informe um valor maior que zero.'); return }
    const dados: Record<string, unknown> = { descricao: form.descricao, categoriaId: form.categoriaId, valor, dataVencimento: form.dataVencimento, fornecedor: form.fornecedor, observacao: form.observacao }
    if (form.id) void executar({ acao: 'despesa_editar', id: form.id, dados }, () => setForm(null))
    else void executar({ acao: 'despesa_lancar', dados: { ...dados, dataPagamento: form.jaPaga ? form.dataPagamento || null : null, recorrenciaMeses: !form.jaPaga && form.repetir ? Math.min(24, Math.max(2, Number(form.recorrenciaMeses) || 2)) : 1 } }, () => setForm(null))
  }
  const visiveis = lista ? filtrarDespesas(lista.despesas, filtro, hoje) : []
  const cartoes = lista ? cartoesDespesas(lista.despesas, hoje) : null
  const editar = (d: Despesa) => { setMsg(''); setForm({ id: d.id, descricao: d.descricao, categoriaId: d.categoria_id, valor: String(d.valor).replace('.', ','), dataVencimento: d.data_vencimento, jaPaga: false, dataPagamento: hoje, repetir: false, recorrenciaMeses: '3', fornecedor: d.fornecedor ?? '', observacao: d.observacao ?? '' }) }
  return <div className="financeiro-page">
    <header className="financeiro-topo"><div><h1 className="financeiro-titulo">Despesas</h1>
      <div className="financeiro-mes"><button type="button" className="secundario" aria-label="Mês anterior" onClick={() => setMes(mesVizinho(mes.inicio, -1))}>‹</button><strong>{rotuloMes(mes.inicio)}</strong><button type="button" className="secundario" aria-label="Próximo mês" onClick={() => setMes(mesVizinho(mes.inicio, 1))}>›</button></div></div>
      <div className="financeiro-topo-botoes"><button type="button" className="secundario" onClick={() => { setMsg(''); setCategoriasAberto(true) }}>Gerenciar categorias</button>
        <button type="button" onClick={() => { setMsg(''); setForm(formVazio(ativas[0]?.id ?? '', hoje)) }} disabled={ativas.length === 0}>+ Nova despesa</button></div></header>
    {erro && <p className="financeiro-erro" role="alert">{erro} <button type="button" onClick={() => void carregar()}>Tentar de novo</button></p>}
    {msg && !form && !anular && !pagar && !categoriasAberto && <p className="financeiro-erro" role="alert">{msg}</p>}
    {cartoes && <section className="financeiro-cartoes tres">
      <div className="financeiro-cartao"><span>Pagas no mês</span><strong>{moeda(cartoes.pagas)}</strong></div>
      <div className="financeiro-cartao"><span>A pagar</span><strong>{moeda(cartoes.aPagar)}</strong></div>
      <div className="financeiro-cartao alerta"><span>Vencidas</span><strong>{moeda(cartoes.vencidas)}</strong></div></section>}
    <div className="financeiro-datas">
      <label>Categoria<select value={filtro.categoria} onChange={e => setFiltro({ ...filtro, categoria: e.target.value })}><option value="">Todas</option>{lista?.categorias.map(c => <option key={c.id} value={c.id}>{c.nome}{c.ativa ? '' : ' (desativada)'}</option>)}</select></label>
      <label>Situação<select value={filtro.situacao} onChange={e => setFiltro({ ...filtro, situacao: e.target.value as FiltroDespesas['situacao'] })}><option value="">Todas</option><option value="a_pagar">A pagar</option><option value="vencida">Vencidas</option><option value="paga">Pagas</option></select></label>
      <label className="financeiro-check"><input type="checkbox" checked={filtro.anuladas} onChange={e => setFiltro({ ...filtro, anuladas: e.target.checked })} /> Mostrar anuladas</label>
    </div>
    {lista && <section className="financeiro-bloco">
      {visiveis.length === 0 ? <p className="aviso-suave">Nenhuma despesa neste filtro.</p> : <div className="tabela-rolagem"><table><thead><tr><th>Vence</th><th>Descrição</th><th>Categoria</th><th>Situação</th><th>Valor</th><th></th></tr></thead><tbody>
        {visiveis.map(d => <tr key={d.id} className={d.anulada_em ? 'anulada' : ''}><td>{dataBR(d.data_vencimento)}</td>
          <td>{d.descricao}{d.fornecedor ? ` · ${d.fornecedor}` : ''}{d.recorrencia_mensal ? ' · mensal' : ''}{d.anulada_em && d.motivo_anulacao ? <small className="linha-motivo">Anulada: {d.motivo_anulacao}</small> : null}</td>
          <td>{d.categoria}</td><td><span className={'financeiro-etiqueta sit-' + rotuloSituacao(d, hoje).toLowerCase()}>{textoSituacao(d, hoje)}</span></td><td>{moeda(d.valor)}</td>
          <td className="acoes-linha">{!d.anulada_em && <>
            {d.status === 'pendente' && <button type="button" disabled={ocupado} onClick={() => { setMsg(''); setPagar({ d, data: hoje }) }}>Marcar como paga</button>}
            <button type="button" className="secundario" onClick={() => editar(d)}>Editar</button>
            <button type="button" className="secundario" onClick={() => { setMotivo(''); setMsg(''); setAnular(d) }}>Anular</button></>}</td></tr>)}
      </tbody></table></div>}
    </section>}
    {categoriasAberto && lista && <div className="financeiro-modal-fundo" role="dialog" aria-modal="true" aria-label="Categorias"><div className="financeiro-modal">
      <h2>Categorias de despesa</h2>
      <p className="aviso-suave">Categoria desativada não aparece no formulário; as despesas antigas dela continuam valendo.</p>
      <ul className="financeiro-lista-categorias">{lista.categorias.map(c => <li key={c.id}><span>{c.nome}{c.ativa ? '' : ' (desativada)'}</span>
        <button type="button" className="secundario" disabled={ocupado} onClick={() => void executar({ acao: 'categoria_salvar', id: c.id, nome: c.nome, ativa: !c.ativa })}>{c.ativa ? 'Desativar' : 'Reativar'}</button></li>)}</ul>
      <div className="financeiro-datas"><label>Nova categoria<input value={novaCat} onChange={e => setNovaCat(e.target.value)} maxLength={60} /></label>
        <button type="button" disabled={ocupado || novaCat.trim().length < 2} onClick={() => void executar({ acao: 'categoria_salvar', nome: novaCat }, () => setNovaCat(''))}>Criar categoria</button></div>
      {msg && <p className="financeiro-erro" role="alert">{msg}</p>}
      <div className="financeiro-modal-botoes"><button type="button" className="secundario" onClick={() => setCategoriasAberto(false)}>Fechar</button></div>
    </div></div>}
    {form && <div className="financeiro-modal-fundo" role="dialog" aria-modal="true" aria-label="Despesa"><div className="financeiro-modal">
      <h2>{form.id ? 'Editar despesa' : 'Nova despesa'}</h2>
      <label>Descrição<input value={form.descricao} onChange={e => setForm({ ...form, descricao: e.target.value })} maxLength={120} /></label>
      <label>Categoria<select value={form.categoriaId} onChange={e => setForm({ ...form, categoriaId: e.target.value })}>{(form.id ? lista?.categorias ?? [] : ativas).map(c => <option key={c.id} value={c.id}>{c.nome}</option>)}</select></label>
      <label>Valor (R$)<input inputMode="decimal" value={form.valor} onChange={e => setForm({ ...form, valor: e.target.value })} /></label>
      <label>Vencimento<input type="date" value={form.dataVencimento} onChange={e => setForm({ ...form, dataVencimento: e.target.value })} /></label>
      {!form.id && <label className="financeiro-check"><input type="checkbox" checked={form.jaPaga} onChange={e => setForm({ ...form, jaPaga: e.target.checked, repetir: false })} /> Já foi paga</label>}
      {!form.id && form.jaPaga && <label>Data do pagamento<input type="date" max={hoje} value={form.dataPagamento} onChange={e => setForm({ ...form, dataPagamento: e.target.value })} /></label>}
      {!form.id && !form.jaPaga && <label className="financeiro-check"><input type="checkbox" checked={form.repetir} onChange={e => setForm({ ...form, repetir: e.target.checked })} /> Repetir todo mês</label>}
      {!form.id && !form.jaPaga && form.repetir && <label>Por quantos meses<input type="number" min={2} max={24} value={form.recorrenciaMeses} onChange={e => setForm({ ...form, recorrenciaMeses: e.target.value })} /></label>}
      <label>Fornecedor (opcional)<input value={form.fornecedor} onChange={e => setForm({ ...form, fornecedor: e.target.value })} maxLength={80} /></label>
      <label>Observação (opcional)<textarea rows={2} value={form.observacao} onChange={e => setForm({ ...form, observacao: e.target.value })} maxLength={300} /></label>
      {msg && <p className="financeiro-erro" role="alert">{msg}</p>}
      <div className="financeiro-modal-botoes"><button type="button" className="secundario" onClick={() => setForm(null)} disabled={ocupado}>Cancelar</button><button type="button" onClick={salvar} disabled={ocupado}>Salvar</button></div>
    </div></div>}
    {pagar && <div className="financeiro-modal-fundo" role="dialog" aria-modal="true" aria-label="Marcar como paga"><div className="financeiro-modal">
      <h2>Marcar como paga</h2><p><strong>{pagar.d.descricao}</strong> · {moeda(pagar.d.valor)}</p>
      <label>Data do pagamento<input type="date" max={hoje} value={pagar.data} onChange={e => setPagar({ ...pagar, data: e.target.value })} /></label>
      {msg && <p className="financeiro-erro" role="alert">{msg}</p>}
      <div className="financeiro-modal-botoes"><button type="button" className="secundario" onClick={() => setPagar(null)} disabled={ocupado}>Cancelar</button>
        <button type="button" disabled={ocupado || !pagar.data} onClick={() => void executar({ acao: 'despesa_pagar', id: pagar.d.id, dataPagamento: pagar.data }, () => setPagar(null))}>Confirmar pagamento</button></div>
    </div></div>}
    {anular && <div className="financeiro-modal-fundo" role="dialog" aria-modal="true" aria-label="Anular despesa"><div className="financeiro-modal">
      <h2>Anular despesa</h2><p><strong>{anular.descricao}</strong> · {moeda(anular.valor)}<br />A despesa deixa de contar no resultado, mas continua registrada com o motivo.</p>
      <label>Motivo (obrigatório)<textarea rows={2} value={motivo} onChange={e => setMotivo(e.target.value)} maxLength={300} /></label>
      {msg && <p className="financeiro-erro" role="alert">{msg}</p>}
      <div className="financeiro-modal-botoes"><button type="button" className="secundario" onClick={() => setAnular(null)} disabled={ocupado}>Cancelar</button><button type="button" className="perigo" disabled={ocupado || motivo.trim().length < 3} onClick={() => void executar({ acao: 'despesa_anular', id: anular.id, motivo }, () => setAnular(null))}>Anular despesa</button></div>
    </div></div>}
  </div>
}

export function DreTela() {
  const hoje = hojeSaoPaulo()
  const [mes, setMes] = useState(() => mesCheio(hoje))
  const [dre, setDre] = useState<Dre | null>(null)
  const [serie, setSerie] = useState<PontoSerie[] | null>(null)
  const [fora, setFora] = useState<{ devendo: number; aVencer: number } | null>(null)
  const [aberto, setAberto] = useState(false)
  const [erro, setErro] = useState('')
  const carregar = useCallback(async () => {
    setErro('')
    try {
      const r = lerDre(await chamarDespesas({ acao: 'dre', inicio: mes.inicio, fim: mes.fim })); if (!r) throw new Error('Resposta do DRE não reconhecida.'); setDre(r)
      setSerie(lerSerie(await chamarFinanceiro({ acao: 'dre_serie', mes: mes.inicio })))
      const ar = await chamarFinanceiro({ acao: 'a_receber' }) as { devendoTotal?: unknown; aVencerTotal?: unknown }
      setFora(typeof ar.devendoTotal === 'number' && typeof ar.aVencerTotal === 'number' ? { devendo: ar.devendoTotal, aVencer: ar.aVencerTotal } : null)
    } catch (e) { setDre(null); setErro(msgErro(e, 'Não foi possível carregar o DRE.')) }
  }, [mes.inicio, mes.fim])
  useEffect(() => { void carregar() }, [carregar])
  const baixar = () => {
    if (!dre) return
    const url = URL.createObjectURL(new Blob([montarCsvDre(dre)], { type: 'text/csv;charset=utf-8' }))
    const a = document.createElement('a'); a.href = url; a.download = nomeArquivoDre(dre.atual.inicio); document.body.appendChild(a); a.click(); a.remove(); URL.revokeObjectURL(url)
  }
  const a = dre?.atual, p = dre?.anterior
  const maior = Math.max(0, ...(a?.porCategoria.map(c => c.total) ?? []))
  const maiorSerie = Math.max(1, ...(serie?.map(s => Math.abs(s.resultado)) ?? [1]))
  const linha = (nome: string, v: number, ant: number, sinal = '') => <tr><td>{nome}</td><td>{sinal}{moeda(v)}</td><td>{moeda(ant)}</td><td>{variacao(v, ant)}</td></tr>
  return <div className="financeiro-page">
    <header className="financeiro-topo"><div><h1 className="financeiro-titulo">DRE</h1>
      <div className="financeiro-mes"><button type="button" className="secundario" aria-label="Mês anterior" onClick={() => setMes(mesVizinho(mes.inicio, -1))}>‹</button><strong>{rotuloMes(mes.inicio)}</strong><button type="button" className="secundario" aria-label="Próximo mês" onClick={() => setMes(mesVizinho(mes.inicio, 1))}>›</button></div></div>
      <button type="button" className="secundario" onClick={baixar} disabled={!dre}>Baixar planilha</button></header>
    {erro && <p className="financeiro-erro" role="alert">{erro} <button type="button" onClick={() => void carregar()}>Tentar de novo</button></p>}
    {dre && a && p && <>
      <section className="financeiro-cartoes"><div className={'financeiro-cartao destaque ' + (a.resultado < 0 ? 'prejuizo' : 'lucro')}><span>Resultado do mês</span><strong>{moeda(a.resultado)}</strong><small>{variacao(a.resultado, p.resultado)}</small></div>
        <div className="financeiro-cartao"><span>Receita</span><strong>{moeda(a.receita)}</strong></div><div className="financeiro-cartao"><span>Perdas</span><strong>{moeda(a.perdas)}</strong></div><div className="financeiro-cartao"><span>Despesas pagas</span><strong>{moeda(a.despesas)}</strong></div></section>
      <section className="financeiro-bloco"><h2>Demonstrativo</h2><div className="tabela-rolagem"><table><thead><tr><th></th><th>{rotuloMes(a.inicio)}</th><th>{rotuloMes(p.inicio)}</th><th>Comparação</th></tr></thead><tbody>
        {linha('Receita de pacotes', a.pacotes, p.pacotes)}{linha('Receita de avulsos e adicionais', a.avulsos, p.avulsos)}{linha('(−) Perdas por perdão', a.perdas, p.perdas, '− ')}
        <tr><td><button type="button" className="link-botao" aria-expanded={aberto} onClick={() => setAberto(v => !v)}>{aberto ? '▾' : '▸'} (−) Despesas pagas</button></td><td>− {moeda(a.despesas)}</td><td>{moeda(p.despesas)}</td><td>{variacao(a.despesas, p.despesas)}</td></tr>
        {aberto && a.porCategoria.map(c => <tr key={c.categoriaId + c.nome} className="sub"><td>↳ {c.nome}</td><td>− {moeda(c.total)}</td><td>{moeda(p.porCategoria.find(x => x.categoriaId === c.categoriaId)?.total ?? 0)}</td><td></td></tr>)}
        <tr><td><strong>= Resultado</strong></td><td><strong>{moeda(a.resultado)}</strong></td><td>{moeda(p.resultado)}</td><td>{variacao(a.resultado, p.resultado)}</td></tr></tbody></table></div></section>
      <section className="financeiro-bloco"><h2>Despesas pagas por categoria</h2>
        {a.porCategoria.length === 0 ? <p className="aviso-suave">Nenhuma despesa paga neste mês.</p> : a.porCategoria.map(c => <div key={c.categoriaId + c.nome} className="financeiro-barra"><span>{c.nome}</span><div className="trilho"><div className="preenchida" style={{ width: `${larguraBarra(c.total, maior)}%` }} /></div><strong>{moeda(c.total)}</strong></div>)}</section>
      {serie && <section className="financeiro-bloco"><h2>Resultado dos últimos 6 meses</h2>
        <div className="financeiro-grafico" role="img" aria-label="Resultado por mês">{serie.map(s => <div key={s.inicio} className="coluna"><span className="valor">{moeda(s.resultado)}</span>
          <div className="barra-area"><div className={'barra ' + (s.resultado < 0 ? 'negativa' : 'positiva')} style={{ height: `${Math.max(s.resultado === 0 ? 0 : 4, Math.round((Math.abs(s.resultado) / maiorSerie) * 100))}%` }} /></div><span className="mes">{rotuloMes(s.inicio).split(' ')[0].slice(0, 3)}</span></div>)}</div></section>}
      <section className="financeiro-caixa-aviso"><strong>Fora do resultado</strong>
        <p>A pagar {moeda(dre.aPagar.total)}{fora ? ` · devendo ${moeda(fora.devendo)} · a vencer ${moeda(fora.aVencer)}` : ''}</p>
        <p className="aviso-suave">Só entra no resultado quando for pago ou recebido (regime de caixa).</p></section>
    </>}
  </div>
}
