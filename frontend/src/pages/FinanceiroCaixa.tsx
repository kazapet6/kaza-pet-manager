import { useEffect, useRef, useState, type FormEvent } from 'react'
import { supabase } from '../lib/supabase'
import { interpretarReais } from '../financeiro/dominio/fundacao'
import { formatarCentavos as dinheiro, hojeSaoPaulo } from '../financeiro/dominio/painel'
import '../financeiro/Financeiro.css'

type Conta={id:string;nome:string;saldo:string}
type Movimento={id:string;data:string;descricao:string;origem:string;valor:string}
type Extrato={contaId:string;inicio:string;fim:string;saldoInicial:string;saldoFinal:string;itens:Movimento[];mais:boolean}
type Transferencia={chave:string;origemId:string;destinoId:string;data:string;centavos:number;descricao:string}
const obj=(v:unknown):Record<string,unknown>=>{if(!v||typeof v!=='object'||Array.isArray(v))throw Error('RESPOSTA_INVALIDA');return v as Record<string,unknown>}
const str=(v:unknown):string=>{if(typeof v!=='string')throw Error('RESPOSTA_INVALIDA');return v}
const id=(v:unknown)=>{const s=str(v);if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s))throw Error('RESPOSTA_INVALIDA');return s}
const money=(v:unknown)=>{const s=str(v);if(!/^-?\d{1,30}$/.test(s))throw Error('RESPOSTA_INVALIDA');return s}
const date=(v:unknown)=>{const s=str(v);if(!/^\d{4}-\d{2}-\d{2}$/.test(s))throw Error('RESPOSTA_INVALIDA');return s}
function contas(v:unknown){const x=obj(v);if(!Array.isArray(x.itens))throw Error('RESPOSTA_INVALIDA');return{abertura:date(x.abertura),itens:x.itens.map(y=>{const c=obj(y);return{id:id(c.id),nome:str(c.nome),saldo:money(c.saldo)}})}}
function extrato(v:unknown):Extrato{const x=obj(v);if(!Array.isArray(x.itens)||x.itens.length>100||typeof x.mais!=='boolean')throw Error('RESPOSTA_INVALIDA');return{contaId:id(x.contaId),inicio:date(x.inicio),fim:date(x.fim),saldoInicial:money(x.saldoInicial),saldoFinal:money(x.saldoFinal),mais:x.mais,itens:x.itens.map(y=>{const m=obj(y);return{id:id(m.id),data:date(m.data),descricao:str(m.descricao),origem:str(m.origem),valor:money(m.valor)}})}}
async function rpc(acao:string,dados:Record<string,unknown>,signal?:AbortSignal):Promise<unknown>{
 const q=supabase.rpc('financeiro_caixa_f08d',{p_acao:acao,p_dados:dados})
 const {data,error}=await(signal?q.abortSignal(signal):q);if(error)throw error;return data
}
function restaurar(key:string):Transferencia|null{
 try{const raw=sessionStorage.getItem(key);if(!raw)return null;const x=obj(JSON.parse(raw));if(typeof x.centavos!=='number'||!Number.isSafeInteger(x.centavos)||x.centavos<1||x.centavos>1_000_000_000_000)return null
 return{chave:id(x.chave),origemId:id(x.origemId),destinoId:id(x.destinoId),data:date(x.data),centavos:x.centavos,descricao:str(x.descricao)}}catch{return null}
}
export default function FinanceiroCaixa({usuarioId}:{usuarioId:string}){
 const hoje=hojeSaoPaulo(),key='kaza.financeiro.hml.transferencia.pendente.'+usuarioId
 const [catalogo,setCatalogo]=useState<{abertura:string;itens:Conta[]}|null>(null),[conta,setConta]=useState('')
 const [inicio,setInicio]=useState(hoje.slice(0,7)+'-01'),[fim,setFim]=useState(hoje)
 const [dados,setDados]=useState<Extrato|null>(null),[erro,setErro]=useState(''),[msg,setMsg]=useState(''),[versao,setVersao]=useState(0)
 const [carregando,setCarregando]=useState(false),[abrir,setAbrir]=useState(false),[origem,setOrigem]=useState(''),[destino,setDestino]=useState('')
 const [valor,setValor]=useState(''),[data,setData]=useState(hoje),[descricao,setDescricao]=useState('')
 const [pendente,setPendente]=useState<Transferencia|null>(()=>restaurar(key)),[enviando,setEnviando]=useState(false)
 const ativo=useRef(true),seq=useRef(0),lock=useRef(false)
 useEffect(()=>{ativo.current=true;return()=>{ativo.current=false;seq.current++}},[])
 useEffect(()=>{const ctrl=new AbortController();setCatalogo(null);setErro('')
 void rpc('contas',{},ctrl.signal).then(v=>{if(!ctrl.signal.aborted){const x=contas(v);setCatalogo(x);setConta(c=>x.itens.some(i=>i.id===c)?c:x.itens[0]?.id??'')}}).catch(()=>{if(!ctrl.signal.aborted)setErro('Não foi possível consultar as contas financeiras.')})
 return()=>ctrl.abort()},[versao])
 useEffect(()=>{const ctrl=new AbortController(),n=++seq.current;setDados(null);setCarregando(false)
 if(conta&&inicio&&fim&&inicio<=fim&&fim<=hoje){setCarregando(true);void rpc('extrato',{contaId:conta,inicio,fim},ctrl.signal).then(v=>{if(!ctrl.signal.aborted&&n===seq.current){const x=extrato(v);if(x.contaId!==conta||x.inicio!==inicio||x.fim!==fim)throw Error('RESPOSTA_INVALIDA');setDados(x)}}).catch(()=>{if(!ctrl.signal.aborted&&n===seq.current)setErro('Não foi possível consultar o extrato.')}).finally(()=>{if(!ctrl.signal.aborted&&n===seq.current)setCarregando(false)})}
 return()=>ctrl.abort()},[conta,inicio,fim,hoje,versao])
 async function mais(){if(!dados?.mais||carregando||!dados.itens.length)return;const n=++seq.current,m=dados.itens.at(-1)!;setCarregando(true)
 try{const x=extrato(await rpc('extrato',{contaId:conta,inicio,fim,cursorData:m.data,cursorLancamento:m.id}));if(ativo.current&&n===seq.current)setDados({...x,itens:[...dados.itens,...x.itens.filter(i=>!dados.itens.some(j=>j.id===i.id))]})}
 catch{if(ativo.current&&n===seq.current)setErro('Não foi possível carregar mais movimentos.')}finally{if(ativo.current&&n===seq.current)setCarregando(false)}}
 async function enviar(t:Transferencia){
 if(lock.current)return;const primeira=!pendente;lock.current=true;setEnviando(true);setMsg('')
 try{sessionStorage.setItem(key,JSON.stringify(t))}catch{lock.current=false;setEnviando(false);setMsg('Não foi possível preservar a chave. Nenhuma transferência foi enviada.');return}
 setPendente(t)
 try{const r=obj(await rpc('transferir',t));if(r.status!=='registrado'||!id(r.id))throw Error('RESPOSTA_INVALIDA');sessionStorage.removeItem(key)
 if(ativo.current){setPendente(null);setAbrir(false);setMsg('Transferência registrada.');setVersao(v=>v+1)}}
 catch(e){const c=e&&typeof e==='object'&&'code' in e?String(e.code):''
 if(primeira&&['22023','22P02','23514','23503','23502','42501','55000','55P03'].includes(c)){try{sessionStorage.removeItem(key);if(ativo.current){setPendente(null);setMsg('Transferência recusada. Confira os dados, as permissões e o período.')}}catch{if(ativo.current)setMsg('Confira a tentativa pendente.')}}
 else if(ativo.current)setMsg('Transferência sem confirmação. Repita somente com a mesma chave.')}
 finally{lock.current=false;if(ativo.current)setEnviando(false)}}
 function submeter(e:FormEvent<HTMLFormElement>){e.preventDefault();if(!catalogo||pendente||lock.current)return
 try{const c=interpretarReais(valor);if(c<=0||!origem||!destino||origem===destino||!data||data<catalogo.abertura||data>hoje)throw Error('Confira as contas, a data e o valor.')
 void enviar({chave:crypto.randomUUID(),origemId:origem,destinoId:destino,data,centavos:c,descricao:descricao.trim()||'Transferência entre contas'})}
 catch{setMsg('Confira as contas, a data e o valor em reais.')}}
 const bloqueado=!!pendente||enviando
 return <section className="financeiro-v1" aria-label="Caixa e extratos">
 <header className="fin-cabecalho"><div><span className="fin-eyebrow">HOMOLOGAÇÃO • CAIXA</span><h2>Caixa e contas financeiras</h2><p>Saldo gerencial; inclui cartões ainda não conciliados.</p></div><div className="fin-filtros"><button type="button" disabled={bloqueado||!catalogo||catalogo.itens.length<2} onClick={()=>{setAbrir(true);setOrigem('');setDestino('');setValor('');setData(hoje);setDescricao('')}}>Nova transferência</button></div></header>
 {msg&&<p className="fin-feedback" role="status">{msg}</p>}{erro&&<p className="fin-feedback" role="alert">{erro}</p>}
 {pendente&&<article className="fin-panel"><h3>Transferência aguardando confirmação</h3><p>{dinheiro(String(pendente.centavos))} — repetir a mesma operação, sem nova chave.</p><div className="fin-filtros"><button type="button" disabled={enviando} onClick={()=>void enviar(pendente)}>Confirmar novamente</button></div></article>}
 {abrir&&!pendente&&catalogo&&<form className="fin-panel fin-form" onSubmit={submeter}><h3>Transferência entre contas</h3>
 <label>Origem<select required value={origem} onChange={e=>setOrigem(e.target.value)}><option value="">Selecione</option>{catalogo.itens.map(c=><option key={c.id} value={c.id}>{c.nome}</option>)}</select></label>
 <label>Destino<select required value={destino} onChange={e=>setDestino(e.target.value)}><option value="">Selecione</option>{catalogo.itens.filter(c=>c.id!==origem).map(c=><option key={c.id} value={c.id}>{c.nome}</option>)}</select></label>
 <label>Valor (R$)<input required inputMode="decimal" value={valor} onChange={e=>setValor(e.target.value)}/></label>
 <label>Data efetiva<input required type="date" min={catalogo.abertura} max={hoje} value={data} onChange={e=>setData(e.target.value)}/></label>
 <label>Descrição<input value={descricao} maxLength={250} onChange={e=>setDescricao(e.target.value)}/></label>
 <p className="fin-nota">Registrar transferência efetivamente realizada. O sistema não movimenta sua conta bancária.</p>
 <div className="fin-filtros"><button type="button" className="fin-secundario" onClick={()=>setAbrir(false)}>Cancelar</button><button type="submit" disabled={bloqueado||!origem||!destino||origem===destino}>Registrar</button></div></form>}
 {catalogo&&<div className="fin-kpis">{catalogo.itens.map(c=><article className="fin-kpi" key={c.id}><span>{c.nome}</span><strong>{dinheiro(c.saldo)}</strong><small>Saldo gerencial atual</small></article>)}</div>}
 {catalogo?.itens.length===0&&<p className="fin-nota">Nenhuma conta configurada.</p>}
 <article className="fin-panel"><h3>Extrato por conta</h3><div className="fin-filtros"><label>Conta<select value={conta} onChange={e=>setConta(e.target.value)}><option value="">Selecione</option>{catalogo?.itens.map(c=><option value={c.id} key={c.id}>{c.nome}</option>)}</select></label><label>De<input type="date" value={inicio} max={fim} onChange={e=>setInicio(e.target.value)}/></label><label>Até<input type="date" value={fim} min={inicio} max={hoje} onChange={e=>setFim(e.target.value)}/></label><button type="button" onClick={()=>setVersao(v=>v+1)}>Atualizar</button></div>
 {carregando&&!dados&&<p role="status">Consultando extrato…</p>}
 {dados&&<><dl><div><dt>Saldo anterior ao período</dt><dd>{dinheiro(dados.saldoInicial)}</dd></div><div><dt>Saldo no final do período</dt><dd>{dinheiro(dados.saldoFinal)}</dd></div></dl><div className="fin-table-wrap"><table className="fin-table"><thead><tr><th>Data</th><th>Descrição</th><th>Movimento</th></tr></thead><tbody>{dados.itens.map(m=><tr key={m.id}><td>{m.data.split('-').reverse().join('/')}</td><td>{m.descricao}</td><td>{dinheiro(m.valor)}</td></tr>)}</tbody></table>{dados.itens.length===0&&<p>Nenhum movimento no período.</p>}</div>{dados.mais&&<div className="fin-filtros"><button type="button" disabled={carregando} onClick={()=>void mais()}>Carregar mais</button></div>}</>}
 </article></section>
}
