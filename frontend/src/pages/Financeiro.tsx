import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import { validarPainel, formatarCentavos as dinheiro, hojeSaoPaulo, percentualBarra, type PainelFinanceiro, type ChaveMonetaria } from '../financeiro/dominio/painel'
import '../financeiro/Financeiro.css'

const cartoes: {chave: ChaveMonetaria; titulo:string; descricao:string; tom:string}[] = [
 {chave:'bruto',titulo:'Recebimentos brutos',descricao:'Dinheiro novo, antes das taxas',tom:'positivo'},
 {chave:'despesasPagas',titulo:'Despesas pagas',descricao:'Saídas de despesas no período',tom:'negativo'},
 {chave:'resultadoCaixa',titulo:'Resultado de caixa',descricao:'Entradas líquidas menos despesas',tom:'resultado'},
 {chave:'receber',titulo:'Contas a receber',descricao:'Saldo na data final',tom:'atencao'},
 {chave:'pagar',titulo:'Contas a pagar',descricao:'Obrigações da competência até a data final',tom:'neutro'},
 {chave:'saldoGerencial',titulo:'Saldo gerencial',descricao:'Inclui cartões ainda não conciliados',tom:'neutro'},
]
const linhas: {chave:ChaveMonetaria; titulo:string}[] = [
 {chave:'liquido',titulo:'Recebimentos líquidos'}, {chave:'taxas',titulo:'Taxas de cartão'},
 {chave:'estornos',titulo:'Estornos de registros'}, {chave:'devolucoes',titulo:'Devoluções de adiantamentos'}, {chave:'atrasado',titulo:'Contas a receber em atraso'},
 {chave:'creditoClientes',titulo:'Créditos monetários livres'}, {chave:'adiantamentosClientes',titulo:'Adiantamentos reservados'}, {chave:'cartaoAConciliar',titulo:'Cartões a conciliar'},
 {chave:'previsto30Dias',titulo:'Despesas previstas nos próximos 30 dias'},
]
export default function Financeiro() {
 const hoje = hojeSaoPaulo()
 const [inicio,setInicio] = useState(hoje.slice(0,7)+'-01')
 const [fim,setFim] = useState(hoje)
 const [atualizar,setAtualizar] = useState(0)
 const [dados,setDados] = useState<PainelFinanceiro|null>(null)
 const [estado,setEstado] = useState<'carregando'|'pronto'|'erro'>('carregando')
 const valido = inicio !== '' && fim !== '' && inicio<=fim && fim<=hoje
 useEffect(()=>{
  let ativo=true
  const controller = new AbortController()
  setDados(null)
  if (!valido) {setEstado('erro');return ()=>{ativo=false;controller.abort()}}
  setEstado('carregando')
  void (async()=>{
   try {
    const {data,error} = await supabase.rpc('financeiro_painel_f08',{p_inicio:inicio,p_fim:fim}).abortSignal(controller.signal)
    if (!ativo) return
    if (error) throw error
    setDados(validarPainel(data));setEstado('pronto')
   } catch {if (ativo) setEstado('erro')}
  })()
  return ()=>{ativo=false;controller.abort()}
 },[inicio,fim,atualizar,valido])
 const max = dados?.serie.reduce((m,l)=>[l.entradas,l.saidas].reduce((a,v)=>BigInt(v)>a?BigInt(v):a,m),0n) ?? 0n
 return <section className="financeiro-v1" aria-label="Financeiro">
  <header className="fin-cabecalho">
   <div><span className="fin-eyebrow">KAZA PET • HML</span><h2>Financeiro</h2><p>Visão gerencial · Somente leitura</p></div>
   <div className="fin-filtros"><label>De<input type="date" value={inicio} max={fim||hoje} onChange={e=>setInicio(e.target.value)}/></label><label>Até<input type="date" value={fim} min={inicio} max={hoje} onChange={e=>setFim(e.target.value)}/></label><button type="button" onClick={()=>setAtualizar(x=>x+1)} disabled={!valido||estado==='carregando'}>Atualizar</button></div>
  </header>
  {estado==='carregando'&&<div className="fin-feedback" role="status">Consultando dados financeiros…</div>}
  {estado==='erro'&&<div className="fin-feedback" role="alert">{!valido?'Selecione um período válido.':'Financeiro indisponível, período inválido ou acesso não autorizado. Nenhum valor fictício será exibido.'}</div>}
  {estado==='pronto'&&dados&&<>
   <div className="fin-nota">Dados considerados desde a abertura: {dados.abertura.split('-').reverse().join('/')}. Nenhum pagamento anterior foi importado.</div>
   <div className="fin-kpis">{cartoes.map(k=><article className={'fin-kpi fin-'+k.tom} key={k.chave}><span>{k.titulo}</span><strong>{dinheiro(dados[k.chave])}</strong><small>{k.descricao}</small></article>)}</div>
   <div className="fin-grid">
    <article className="fin-panel"><div className="fin-panel-title"><h3>Evolução financeira</h3><span>Bruto × despesas pagas</span></div>
     <div className="fin-legenda"><span><i className="fin-dot fin-in"/> Recebimentos</span><span><i className="fin-dot fin-out"/> Despesas</span></div>
     <div className="fin-grafico" role="table" aria-label="Evolução mensal">{dados.serie.map(m=><div className="fin-mes" role="row" key={m.mes}><span role="cell">{m.mes.split('-').reverse().join('/')}</span><div role="cell"><div className="fin-track"><div className="fin-bar fin-in" style={{width:percentualBarra(m.entradas,max)+'%'}}/></div><small>{dinheiro(m.entradas)}</small><div className="fin-track"><div className="fin-bar fin-out" style={{width:percentualBarra(m.saidas,max)+'%'}}/></div><small>{dinheiro(m.saidas)}</small></div></div>)}</div>
    </article>
    <article className="fin-panel"><div className="fin-panel-title"><h3>Controle financeiro</h3><span>Detalhamento</span></div>
     <dl>{linhas.map(l=><div key={l.chave}><dt>{l.titulo}</dt><dd>{dinheiro(dados[l.chave])}</dd></div>)}</dl>
    </article>
    <article className="fin-panel"><div className="fin-panel-title"><h3>Despesas por categoria</h3><span>Valores pagos</span></div>
     {dados.categorias.length===0?<p>Nenhuma despesa paga no período.</p>:<dl>{dados.categorias.map(c=><div key={c.categoria}><dt>{c.categoria}</dt><dd>{dinheiro(c.centavos)}</dd></div>)}</dl>}
    </article>
    <article className="fin-panel"><div className="fin-panel-title"><h3>DRE gerencial parcial</h3><span>Competência</span></div>
     <dl><div><dt>Receita reconhecida</dt><dd>{dinheiro(dados.receitaCompetencia)}</dd></div><div><dt>Despesas reconhecidas</dt><dd>{dinheiro(dados.despesaCompetencia)}</dd></div><div className="fin-total"><dt>Resultado parcial</dt><dd>{dinheiro(dados.resultadoCompetencia)}</dd></div><div><dt>Receita diferida de pacotes</dt><dd>{dinheiro(dados.receitaDiferida)}</dd></div></dl>
     {dados.dreParcial&&<p className="fin-nota">Reconhecimento dos serviços consumidos dos pacotes e demais ajustes ainda em homologação. Não usar como DRE definitiva.</p>}
    </article>
   </div>
  </>}
 </section>
}
