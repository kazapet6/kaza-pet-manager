import { useCallback, useEffect, useState } from 'react'
import { chamarDespesas } from './clienteFinanceiro.ts'
import { dataBR, hojeSaoPaulo, moeda } from './periodos.ts'
import { larguraBarra, lerDre, lerListaDespesas, lerValor, mesCheio, mesVizinho, rotuloMes, rotuloSituacao, variacao, type Despesa, type Dre, type ListaDespesas } from './despesas.ts'

const msgErro = (e: unknown, padrao: string) => e instanceof Error ? e.message : padrao
type Form = { id?: string; descricao: string; categoriaId: string; valor: string; dataVencimento: string; dataPagamento: string; fornecedor: string; observacao: string; recorrenciaMeses: string }
const formVazio = (categoriaId: string): Form => ({ descricao: '', categoriaId, valor: '', dataVencimento: hojeSaoPaulo(), dataPagamento: '', fornecedor: '', observacao: '', recorrenciaMeses: '1' })

export function DespesasTela() {
  const hoje = hojeSaoPaulo()
  const [mes, setMes] = useState(() => mesCheio(hoje))
  const [categoria, setCategoria] = useState('')
  const [situacao, setSituacao] = useState<'' | 'pendente' | 'pago'>('')
  const [anuladas, setAnuladas] = useState(false)
  const [lista, setLista] = useState<ListaDespesas | null>(null)
  const [erro, setErro] = useState('')
  const [form, setForm] = useState<Form | null>(null)
  const [msg, setMsg] = useState('')
  const [anular, setAnular] = useState<Despesa | null>(null)
  const [motivo, setMotivo] = useState('')
  const [novaCat, setNovaCat] = useState('')
  const [ocupado, setOcupado] = useState(false)

  const carregar = useCallback(async () => {
    setErro('')
    try {
      const r = lerListaDespesas(await chamarDespesas({ acao: 'despesas_listar', inicio: mes.inicio, fim: mes.fim, categoriaId: categoria || undefined, situacao: situacao || undefined, incluirAnuladas: anuladas }))
      if (!r) throw new Error('Resposta das despesas não reconhecida.')
      setLista(r)
    } catch (e) { setLista(null); setErro(msgErro(e, 'Não foi possível carregar as despesas.')) }
  }, [mes.inicio, mes.fim, categoria, situacao, anuladas])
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
    else void executar({ acao: 'despesa_lancar', dados: { ...dados, dataPagamento: form.dataPagamento || null, recorrenciaMeses: Number(form.recorrenciaMeses) || 1 } }, () => setForm(null))
  }
  const total = lista?.despesas.filter(d => !d.anulada_em).reduce((s, d) => s + d.valor, 0) ?? 0
  return <div className="financeiro-page">
    <header className="financeiro-topo"><div><h1>Despesas</h1><p>Contas da loja. Só entram no resultado (DRE) quando são marcadas como pagas. Nada é apagado: lançamento errado se anula.</p></div>
      <button type="button" onClick={() => { setMsg(''); setForm(formVazio(ativas[0]?.id ?? '')) }} disabled={ativas.length === 0}>Nova despesa</button></header>
    <div className="financeiro-datas">
      <button type="button" className="secundario" onClick={() => setMes(mesVizinho(mes.inicio, -1))}>◀</button><strong>{rotuloMes(mes.inicio)}</strong><button type="button" className="secundario" onClick={() => setMes(mesVizinho(mes.inicio, 1))}>▶</button>
      <label>Categoria<select value={categoria} onChange={e => setCategoria(e.target.value)}><option value="">Todas</option>{lista?.categorias.map(c => <option key={c.id} value={c.id}>{c.nome}{c.ativa ? '' : ' (desativada)'}</option>)}</select></label>
      <label>Situação<select value={situacao} onChange={e => setSituacao(e.target.value as '' | 'pendente' | 'pago')}><option value="">Todas</option><option value="pendente">A pagar</option><option value="pago">Pagas</option></select></label>
      <label><input type="checkbox" checked={anuladas} onChange={e => setAnuladas(e.target.checked)} /> Mostrar anuladas</label>
    </div>
    {erro && <p className="financeiro-erro" role="alert">{erro} <button type="button" onClick={() => void carregar()}>Tentar de novo</button></p>}
    {msg && !form && !anular && <p className="financeiro-erro" role="alert">{msg}</p>}
    {lista && <section className="financeiro-bloco"><h2>Lançamentos ({moeda(total)})</h2>
      {lista.despesas.length === 0 ? <p className="aviso-suave">Nenhuma despesa neste filtro.</p> : <table><thead><tr><th>Data</th><th>Descrição</th><th>Categoria</th><th>Situação</th><th>Valor</th><th></th></tr></thead><tbody>
        {lista.despesas.map(d => <tr key={d.id} className={d.anulada_em ? 'anulada' : ''}><td>{dataBR(d.data_pagamento ?? d.data_vencimento)}</td><td>{d.descricao}{d.fornecedor ? ` · ${d.fornecedor}` : ''}{d.recorrencia_mensal ? ' · mensal' : ''}{d.anulada_em && d.motivo_anulacao ? ` (motivo: ${d.motivo_anulacao})` : ''}</td><td>{d.categoria}</td><td>{rotuloSituacao(d, hoje)}{d.status === 'pendente' && !d.anulada_em ? ` · vence ${dataBR(d.data_vencimento)}` : ''}</td><td>{moeda(d.valor)}</td>
          <td>{!d.anulada_em && <>{d.status === 'pendente' && <button type="button" disabled={ocupado} onClick={() => void executar({ acao: 'despesa_pagar', id: d.id })}>Marcar como paga</button>} <button type="button" className="secundario" onClick={() => { setMsg(''); setForm({ id: d.id, descricao: d.descricao, categoriaId: d.categoria_id, valor: String(d.valor).replace('.', ','), dataVencimento: d.data_vencimento, dataPagamento: d.data_pagamento ?? '', fornecedor: d.fornecedor ?? '', observacao: d.observacao ?? '', recorrenciaMeses: '1' }) }}>Editar</button> <button type="button" className="secundario" onClick={() => { setMsg(''); setMotivo(''); setAnular(d) }}>Anular</button></>}</td></tr>)}
      </tbody></table>}
    </section>}
    {lista && <section className="financeiro-bloco"><h2>Categorias</h2>
      <p>{lista.categorias.map(c => <span key={c.id} className="financeiro-tag">{c.nome}{c.ativa ? '' : ' (desativada)'} <button type="button" className="secundario" disabled={ocupado} onClick={() => void executar({ acao: 'categoria_salvar', id: c.id, nome: c.nome, ativa: !c.ativa })}>{c.ativa ? 'Desativar' : 'Reativar'}</button></span>)}</p>
      <div className="financeiro-datas"><label>Nova categoria<input value={novaCat} onChange={e => setNovaCat(e.target.value)} maxLength={60} /></label><button type="button" disabled={ocupado || novaCat.trim().length < 2} onClick={() => void executar({ acao: 'categoria_salvar', nome: novaCat }, () => setNovaCat(''))}>Criar categoria</button></div>
    </section>}
    {form && <div className="financeiro-modal-fundo" role="dialog" aria-modal="true" aria-label="Despesa"><div className="financeiro-modal">
      <h2>{form.id ? 'Editar despesa' : 'Nova despesa'}</h2>
      <label>Descrição<input value={form.descricao} onChange={e => setForm({ ...form, descricao: e.target.value })} maxLength={120} /></label>
      <label>Categoria<select value={form.categoriaId} onChange={e => setForm({ ...form, categoriaId: e.target.value })}>{(form.id ? lista?.categorias ?? [] : ativas).map(c => <option key={c.id} value={c.id}>{c.nome}</option>)}</select></label>
      <label>Valor (R$)<input inputMode="decimal" value={form.valor} onChange={e => setForm({ ...form, valor: e.target.value })} /></label>
      <label>Vencimento<input type="date" value={form.dataVencimento} onChange={e => setForm({ ...form, dataVencimento: e.target.value })} /></label>
      {!form.id && <label>Já foi paga? Data do pagamento (deixe vazio se ainda não)<input type="date" max={hoje} value={form.dataPagamento} onChange={e => setForm({ ...form, dataPagamento: e.target.value, recorrenciaMeses: '1' })} /></label>}
      {!form.id && !form.dataPagamento && <label>Repetir por quantos meses (1 = não repete)<input type="number" min={1} max={24} value={form.recorrenciaMeses} onChange={e => setForm({ ...form, recorrenciaMeses: e.target.value })} /></label>}
      <label>Fornecedor (opcional)<input value={form.fornecedor} onChange={e => setForm({ ...form, fornecedor: e.target.value })} maxLength={80} /></label>
      <label>Observação (opcional)<textarea rows={2} value={form.observacao} onChange={e => setForm({ ...form, observacao: e.target.value })} maxLength={300} /></label>
      {msg && <p className="financeiro-erro" role="alert">{msg}</p>}
      <div className="financeiro-modal-botoes"><button type="button" className="secundario" onClick={() => setForm(null)} disabled={ocupado}>Cancelar</button><button type="button" onClick={salvar} disabled={ocupado}>Salvar</button></div>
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
  const [erro, setErro] = useState('')
  const carregar = useCallback(async () => {
    setErro('')
    try { const r = lerDre(await chamarDespesas({ acao: 'dre', inicio: mes.inicio, fim: mes.fim })); if (!r) throw new Error('Resposta do DRE não reconhecida.'); setDre(r) } catch (e) { setDre(null); setErro(msgErro(e, 'Não foi possível carregar o DRE.')) }
  }, [mes.inicio, mes.fim])
  useEffect(() => { void carregar() }, [carregar])
  const a = dre?.atual, p = dre?.anterior
  const maior = Math.max(0, ...(a?.porCategoria.map(c => c.total) ?? []))
  const linha = (nome: string, v: number, ant: number, sinal = '') => <tr><td>{nome}</td><td>{sinal}{moeda(v)}</td><td>{moeda(ant)}</td><td>{variacao(v, ant)}</td></tr>
  return <div className="financeiro-page">
    <header className="financeiro-topo"><div><h1>DRE (resultado do mês)</h1><p>Regime de caixa: conta o que realmente entrou e saiu no mês. Receita − perdas por perdão − despesas pagas.</p></div></header>
    <div className="financeiro-datas"><button type="button" className="secundario" onClick={() => setMes(mesVizinho(mes.inicio, -1))}>◀</button><strong>{rotuloMes(mes.inicio)}</strong><button type="button" className="secundario" onClick={() => setMes(mesVizinho(mes.inicio, 1))}>▶</button></div>
    {erro && <p className="financeiro-erro" role="alert">{erro} <button type="button" onClick={() => void carregar()}>Tentar de novo</button></p>}
    {dre && a && p && <>
      <section className="financeiro-cartoes"><div className={'financeiro-cartao destaque' + (a.resultado < 0 ? ' alerta' : '')}><span>Resultado do mês</span><strong>{moeda(a.resultado)}</strong><small>{variacao(a.resultado, p.resultado)}</small></div>
        <div className="financeiro-cartao"><span>Receita</span><strong>{moeda(a.receita)}</strong></div><div className="financeiro-cartao"><span>Perdas por perdão</span><strong>{moeda(a.perdas)}</strong></div><div className="financeiro-cartao"><span>Despesas pagas</span><strong>{moeda(a.despesas)}</strong></div></section>
      <section className="financeiro-bloco"><h2>Demonstrativo</h2><table><thead><tr><th></th><th>{rotuloMes(a.inicio)}</th><th>{rotuloMes(p.inicio)}</th><th>Comparação</th></tr></thead><tbody>
        {linha('Receita (pacotes)', a.pacotes, p.pacotes)}{linha('Receita (avulsos e adicionais)', a.avulsos, p.avulsos)}{linha('(−) Perdas por perdão', a.perdas, p.perdas, '− ')}{linha('(−) Despesas pagas', a.despesas, p.despesas, '− ')}
        <tr><td><strong>Resultado</strong></td><td><strong>{moeda(a.resultado)}</strong></td><td>{moeda(p.resultado)}</td><td>{variacao(a.resultado, p.resultado)}</td></tr></tbody></table></section>
      <section className="financeiro-bloco"><h2>Despesas pagas por categoria</h2>
        {a.porCategoria.length === 0 ? <p className="aviso-suave">Nenhuma despesa paga neste mês.</p> : a.porCategoria.map(c => <div key={c.categoriaId + c.nome} className="financeiro-barra"><span>{c.nome}</span><div className="trilho"><div className="preenchida" style={{ width: `${larguraBarra(c.total, maior)}%` }} /></div><strong>{moeda(c.total)}</strong></div>)}</section>
      <section className="financeiro-bloco"><h2>Despesas a pagar (fora do resultado)</h2>
        <p className="aviso-suave">Total a pagar: {moeda(dre.aPagar.total)}{dre.aPagar.vencidas > 0 ? ` · vencidas: ${moeda(dre.aPagar.vencidas)}` : ''}. Só entram no resultado quando forem pagas.</p>
        {dre.aPagar.itens.length > 0 && <table><thead><tr><th>Vencimento</th><th>Descrição</th><th>Categoria</th><th>Valor</th></tr></thead><tbody>{dre.aPagar.itens.map(i => <tr key={i.id}><td>{dataBR(i.data_vencimento)}{i.vencida ? ' · vencida' : ''}</td><td>{i.descricao}{i.fornecedor ? ` · ${i.fornecedor}` : ''}</td><td>{i.categoria}</td><td>{moeda(i.valor)}</td></tr>)}</tbody></table>}</section>
    </>}
  </div>
}
