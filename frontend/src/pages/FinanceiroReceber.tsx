import { useEffect, useRef, useState, type FormEvent } from 'react'
import { supabase } from '../lib/supabase'
import { interpretarReais } from '../financeiro/dominio/fundacao'
import { formatarCentavos as dinheiro, hojeSaoPaulo } from '../financeiro/dominio/painel'
import '../financeiro/Financeiro.css'

type Tutor={clienteId:string;nome:string;saldo:string;atraso:string;quantidade:number}
type Divida={id:string;origem:'atendimento'|'ciclo';vencimento:string;valor:string;saldo:string;situacao:string;pet:string|null;agrupavel:boolean}
type Conta={id:string;nome:string}
type Pagina={itens:Tutor[];mais:boolean}
type Detalhe={clienteId:string;itens:Divida[];creditoLivre:string}
type Intencao={chave:string;clienteId:string;contaId:string;forma:'pix'|'dinheiro'|'outro';data:string;centavos:number;selecao:string[]|null}
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const obj=(v:unknown):Record<string,unknown>=>{if(!v||typeof v!=='object'||Array.isArray(v))throw Error('RESPOSTA_INVALIDA');return v as Record<string,unknown>}
const str=(v:unknown):string=>{if(typeof v!=='string')throw Error('RESPOSTA_INVALIDA');return v}
const id=(v:unknown):string=>{const s=str(v);if(!uuid.test(s))throw Error('RESPOSTA_INVALIDA');return s}
const valor=(v:unknown):string=>{const s=str(v);if(!/^\d{1,30}$/.test(s))throw Error('RESPOSTA_INVALIDA');return s}
function validarPagina(v:unknown):Pagina{
 const x=obj(v)
 if(!Array.isArray(x.itens)||x.itens.length>100||typeof x.mais!=='boolean')throw Error('RESPOSTA_INVALIDA')
 return{mais:x.mais,itens:x.itens.map(z=>{const t=obj(z);if(typeof t.quantidade!=='number'||!Number.isSafeInteger(t.quantidade)||t.quantidade<1)throw Error('RESPOSTA_INVALIDA');return{clienteId:str(t.clienteId),nome:str(t.nome),saldo:valor(t.saldo),atraso:valor(t.atraso),quantidade:t.quantidade}})}
}
function validarDetalhe(v:unknown):Detalhe{
 const x=obj(v)
 if(!Array.isArray(x.itens)||x.itens.length>100)throw Error('RESPOSTA_INVALIDA')
 return{clienteId:str(x.clienteId),creditoLivre:valor(x.creditoLivre),itens:x.itens.map(z=>{const d=obj(z);if((d.origem!=='atendimento'&&d.origem!=='ciclo')||typeof d.agrupavel!=='boolean'||!/^\d{4}-\d{2}-\d{2}$/.test(str(d.vencimento)))throw Error('RESPOSTA_INVALIDA');return{id:id(d.id),origem:d.origem,vencimento:str(d.vencimento),valor:valor(d.valor),saldo:valor(d.saldo),situacao:str(d.situacao),pet:d.pet===null?null:str(d.pet),agrupavel:d.agrupavel}})}
}
function validarContas(v:unknown):Conta[]{const x=obj(v);if(!Array.isArray(x.contas))throw Error('RESPOSTA_INVALIDA');return x.contas.map(z=>{const c=obj(z);return{id:id(c.id),nome:str(c.nome)}})}
async function rpc(acao:string,dados:Record<string,unknown>,signal?:AbortSignal):Promise<unknown>{
 const q=supabase.rpc('financeiro_receber_f08c',{p_acao:acao,p_dados:dados})
 const {data,error}=await(signal?q.abortSignal(signal):q)
 if(error)throw error
 return data
}
function restaurar(key:string):Intencao|null{
 try{
  const s=sessionStorage.getItem(key);if(!s)return null
  const x=obj(JSON.parse(s))
  if(x.forma!=='pix'&&x.forma!=='dinheiro'&&x.forma!=='outro')return null
  if(typeof x.centavos!=='number'||!Number.isSafeInteger(x.centavos)||x.centavos<1||x.centavos>1_000_000_000_000)return null
  if(x.selecao!==null&&!Array.isArray(x.selecao))return null
  return{chave:id(x.chave),clienteId:str(x.clienteId),contaId:id(x.contaId),forma:x.forma,data:str(x.data),centavos:x.centavos,selecao:x.selecao===null?null:x.selecao.map(id)}
 }catch{return null}
}
function entrada(v:bigint){return String(v/100n)+','+String(v%100n).padStart(2,'0')}
export default function FinanceiroReceber({usuarioId}:{usuarioId:string}){
 const key='kaza.financeiro.hml.receber.pendente.'+usuarioId
 const hoje=hojeSaoPaulo()
 const [busca,setBusca]=useState(''),[lista,setLista]=useState<Pagina|null>(null),[tutor,setTutor]=useState<Tutor|null>(null)
 const [detalhe,setDetalhe]=useState<Detalhe|null>(null),[contas,setContas]=useState<Conta[]>([]),[conta,setConta]=useState('')
 const [modo,setModo]=useState<'fifo'|'selecao'>('fifo'),[selecao,setSelecao]=useState<string[]>([])
 const [forma,setForma]=useState<Intencao['forma']>('pix'),[data,setData]=useState(hoje),[valorInput,setValorInput]=useState('')
 const [pendente,setPendente]=useState<Intencao|null>(()=>restaurar(key)),[enviando,setEnviando]=useState(false)
 const [reciboId,setReciboId]=useState(''),[textoRecibo,setTextoRecibo]=useState(''),[msg,setMsg]=useState(''),[erro,setErro]=useState(''),[carregando,setCarregando]=useState(false),[versao,setVersao]=useState(0)
 const lock=useRef(false),seq=useRef(0),ativo=useRef(true)
 useEffect(()=>{ativo.current=true;return()=>{ativo.current=false;seq.current++}},[])
 useEffect(()=>{
  const ctrl=new AbortController(),n=++seq.current
  setLista(null);setCarregando(true);setErro('')
  void rpc('listar',{busca:busca.trim()},ctrl.signal).then(x=>{if(!ctrl.signal.aborted&&n===seq.current)setLista(validarPagina(x))})
  .catch(()=>{if(!ctrl.signal.aborted&&n===seq.current)setErro('Não foi possível consultar os devedores.')})
  .finally(()=>{if(!ctrl.signal.aborted&&n===seq.current)setCarregando(false)})
  return()=>ctrl.abort()
 },[busca,versao])
 useEffect(()=>{
  const ctrl=new AbortController()
  setContas([])
  void rpc('contas',{},ctrl.signal).then(x=>{if(!ctrl.signal.aborted)setContas(validarContas(x))}).catch(()=>{})
  return()=>ctrl.abort()
 },[versao])
 const clienteId=tutor?.clienteId
 useEffect(()=>{
  const ctrl=new AbortController()
  setDetalhe(null);setSelecao([]);setModo('fifo');setValorInput('');setConta('')
  if(clienteId)void rpc('detalhe',{clienteId},ctrl.signal).then(x=>{const d=validarDetalhe(x);if(!ctrl.signal.aborted&&d.clienteId===clienteId){setDetalhe(d);setValorInput(entrada(d.itens.reduce((n,i)=>n+BigInt(i.saldo),0n)))}})
  .catch(()=>{if(!ctrl.signal.aborted)setMsg('Não foi possível consultar as dívidas deste tutor.')})
  return()=>ctrl.abort()
 },[clienteId,versao])
 async function mais(){
  if(!lista?.mais||carregando||!lista.itens.length)return
  const n=++seq.current;setCarregando(true);setErro('')
  try{const p=validarPagina(await rpc('listar',{busca:busca.trim(),cursorCliente:lista.itens.at(-1)!.clienteId}))
   if(ativo.current&&n===seq.current)setLista({mais:p.mais,itens:[...lista.itens,...p.itens.filter(x=>!lista.itens.some(y=>y.clienteId===x.clienteId))]})
  }catch{if(ativo.current&&n===seq.current)setErro('Não foi possível carregar a próxima página.')}
  finally{if(ativo.current&&n===seq.current)setCarregando(false)}
 }
 const alvo=detalhe?.itens.filter(d=>modo==='fifo'||selecao.includes(d.id))??[]
 const saldo=alvo.reduce((n,d)=>n+BigInt(d.saldo),0n)
 const permite=alvo.length>0&&alvo.every(d=>d.agrupavel)
 let informado=0n
 try{informado=BigInt(interpretarReais(valorInput))}catch{/* entrada ainda inválida */}
 async function enviar(t:Intencao){
  if(lock.current)return
  const primeira=!pendente;lock.current=true;setEnviando(true);setMsg('')
  try{sessionStorage.setItem(key,JSON.stringify(t))}catch{lock.current=false;setEnviando(false);setMsg('Não foi possível preservar a chave. Nenhum pagamento foi enviado.');return}
  setPendente(t)
  try{
   const r=obj(await rpc('receber',t))
   if(r.status!=='registrado'||r.id!==t.chave||!Array.isArray(r.itens))throw Error('RESPOSTA_INVALIDA')
   const bruto=valor(r.bruto),baixado=valor(r.baixado),credito=valor(r.creditoGerado)
   if(BigInt(bruto)!==BigInt(t.centavos)||BigInt(baixado)+BigInt(credito)!==BigInt(bruto))throw Error('RESPOSTA_INVALIDA')
   sessionStorage.removeItem(key)
   if(ativo.current){setPendente(null);setTutor(null);setReciboId(t.chave);setTextoRecibo('');setMsg('Recebimento registrado: '+dinheiro(bruto)+'. Dívidas baixadas: '+dinheiro(baixado)+'. Crédito gerado: '+dinheiro(credito)+'.');setVersao(v=>v+1)}
  }catch(e){
   const codigo=e&&typeof e==='object'&&'code' in e?String(e.code):''
   if(primeira&&['22023','22P02','23514','23503','23502','55000','55P03'].includes(codigo)){
    try{sessionStorage.removeItem(key);if(ativo.current){setPendente(null);setMsg('Pagamento recusado e revertido. Atualize os saldos e confira a seleção.');setVersao(v=>v+1)}}catch{if(ativo.current)setMsg('Confira a tentativa pendente antes de registrar outro recebimento.')}
   }else if(ativo.current)setMsg('Operação sem confirmação. Repita com a mesma chave; não registre um novo pagamento.')
  }finally{lock.current=false;if(ativo.current)setEnviando(false)}
 }
 async function consultarRecibo(){
  if(!reciboId)return
  try{
   const r=obj(await rpc('recibo',{id:reciboId}))
   if(r.id!==reciboId||!Array.isArray(r.itens)||typeof r.possuiEstorno!=='boolean')throw Error('RESPOSTA_INVALIDA')
   const itens=r.itens.map(x=>{const i=obj(x);return (i.pet===null?'Atendimento':str(i.pet))+' — '+dinheiro(valor(i.valor))})
   const formas={pix:'PIX',dinheiro:'Dinheiro',outro:'Outro'} as const
   if(r.forma!=='pix'&&r.forma!=='dinheiro'&&r.forma!=='outro')throw Error('RESPOSTA_INVALIDA')
   const linhas=['KAZA PET — COMPROVANTE DE RECEBIMENTO','Referência: '+reciboId,'Tutor: '+str(r.cliente),'Data: '+str(r.dataEfetiva).split('-').reverse().join('/'),'Forma: '+formas[r.forma],'',...itens,'','Recebido: '+dinheiro(valor(r.bruto)),'Dívidas baixadas: '+dinheiro(valor(r.baixado)),'Crédito gerado: '+dinheiro(valor(r.creditoGerado))]
   if(r.possuiEstorno)linhas.unshift('ATENÇÃO: HÁ ESTORNO VINCULADO — CONSULTE O FINANCEIRO')
   if(ativo.current)setTextoRecibo(linhas.join('\n'))
  }catch{if(ativo.current)setMsg('Não foi possível consultar o comprovante. Confira sua permissão e tente novamente.')}
 }
 async function copiarRecibo(){
  if(!textoRecibo)return
  try{await navigator.clipboard.writeText(textoRecibo);if(ativo.current)setMsg('Comprovante copiado. Confira o destinatário antes de compartilhar.')}
  catch{if(ativo.current)setMsg('Selecione e copie o texto do comprovante manualmente.')}
 }
 function submeter(e:FormEvent<HTMLFormElement>){
  e.preventDefault()
  if(!tutor||!detalhe||!permite||!conta||informado<=0n||!data||data>hoje||pendente||lock.current)return
  void enviar({chave:crypto.randomUUID(),clienteId:tutor.clienteId,contaId:conta,forma,data,centavos:Number(informado),selecao:modo==='fifo'?null:[...selecao]})
 }
 const bloqueado=!!pendente||enviando
 return <section className="financeiro-v1" aria-label="Contas a receber">
  <header className="fin-cabecalho"><div><span className="fin-eyebrow">HOMOLOGAÇÃO • RECEBIMENTOS</span><h2>Contas a receber</h2><p>Dívidas consolidadas por tutor, de todos os pets.</p></div></header>
  {msg&&<p className="fin-feedback" role="status">{msg}</p>}
  {reciboId&&!pendente&&<article className="fin-panel"><h3>Comprovante do último recebimento</h3><p>Referência: {reciboId}</p><div className="fin-filtros"><button type="button" onClick={()=>void consultarRecibo()}>Consultar comprovante</button>{textoRecibo&&<button type="button" onClick={()=>void copiarRecibo()}>Copiar para compartilhar</button>}</div>{textoRecibo&&<pre className="fin-recibo-texto">{textoRecibo}</pre>}</article>}
  {pendente&&<article className="fin-panel"><h3>Recebimento aguardando confirmação</h3><p>{dinheiro(String(pendente.centavos))}. A mesma chave será reutilizada. Não registre novamente como uma nova operação.</p><div className="fin-filtros"><button type="button" disabled={enviando} onClick={()=>void enviar(pendente)}>Confirmar novamente</button></div></article>}
  {!pendente&&tutor&&<article className="fin-panel">
   <div className="fin-cabecalho"><div><h3>{tutor.nome}</h3><p>Selecione as dívidas ou use a ordem de vencimento.</p></div><div className="fin-filtros"><button type="button" className="fin-secundario" onClick={()=>{setTutor(null);setMsg('')}} disabled={bloqueado}>Fechar</button></div></div>
   {!detalhe&&<p role="status">Consultando dívidas…</p>}
   {detalhe&&<>
    <p>Crédito livre: <strong>{dinheiro(detalhe.creditoLivre)}</strong> — uso de crédito neste agrupador ainda não habilitado.</p>
    <div className="fin-filtros"><label>Distribuição<select value={modo} onChange={e=>{setModo(e.target.value as 'fifo'|'selecao');setSelecao([])}}><option value="fifo">Mais antigas primeiro</option><option value="selecao">Selecionar dívidas</option></select></label></div>
    <div className="fin-table-wrap"><table className="fin-table"><thead><tr><th>Selecionar</th><th>Pet / origem</th><th>Vencimento</th><th>Saldo</th></tr></thead><tbody>{detalhe.itens.map(d=><tr key={d.id}><td><input aria-label={'Selecionar dívida '+d.id} type="checkbox" disabled={modo==='fifo'||!d.agrupavel||bloqueado} checked={modo==='fifo'||selecao.includes(d.id)} onChange={e=>setSelecao(s=>e.target.checked?[...s,d.id]:s.filter(x=>x!==d.id))}/></td><td>{d.pet??'Pet não localizado'}<small>{d.origem==='ciclo'?'Pacote':'Atendimento avulso'}{!d.agrupavel?' • requer fluxo específico':''}</small></td><td>{d.vencimento.split('-').reverse().join('/')}</td><td>{dinheiro(d.saldo)}</td></tr>)}</tbody></table></div>
    {!permite&&<p className="fin-nota">Selecione somente dívidas elegíveis de serviços avulsos. Ciclos e adicionais de pacote exigem fluxo próprio.</p>}
    <form className="fin-form" onSubmit={submeter}>
     <p>Total das dívidas selecionadas: <strong>{dinheiro(String(saldo))}</strong></p>
     <label>Conta de entrada<select required value={conta} onChange={e=>setConta(e.target.value)}><option value="">Selecione</option>{contas.map(c=><option value={c.id} key={c.id}>{c.nome}</option>)}</select></label>
     <label>Forma de pagamento<select value={forma} onChange={e=>setForma(e.target.value as Intencao['forma'])}><option value="pix">PIX</option><option value="dinheiro">Dinheiro</option><option value="outro">Outro</option></select></label>
     <label>Data efetiva<input type="date" value={data} max={hoje} required onChange={e=>setData(e.target.value)}/></label>
     <label>Valor recebido (R$)<input inputMode="decimal" required value={valorInput} onChange={e=>setValorInput(e.target.value)}/></label>
     {informado>saldo&&permite&&<p className="fin-nota">Excedente a virar crédito financeiro: {dinheiro(String(informado-saldo))}.</p>}
     <div className="fin-filtros"><button type="button" className="fin-secundario" onClick={()=>setValorInput(entrada(saldo))}>Preencher saldo selecionado</button><button type="submit" disabled={!permite||!conta||informado<=0n||bloqueado||!data||data>hoje}>Registrar recebimento</button></div>
    </form>
   </>}
  </article>}
  <article className="fin-panel"><div className="fin-filtros"><label>Buscar tutor<input maxLength={120} value={busca} onChange={e=>setBusca(e.target.value)} placeholder="Nome ou código"/></label><button type="button" disabled={carregando} onClick={()=>setVersao(v=>v+1)}>Atualizar</button></div>
   {erro&&<p role="alert">{erro}</p>}{carregando&&!lista&&<p role="status">Carregando…</p>}
   {lista&&<div className="fin-table-wrap"><table className="fin-table"><thead><tr><th>Tutor</th><th>Contas</th><th>Saldo</th><th>Em atraso</th><th>Ação</th></tr></thead><tbody>{lista.itens.map(t=><tr key={t.clienteId}><td><strong>{t.nome}</strong><small>{t.clienteId}</small></td><td>{t.quantidade}</td><td>{dinheiro(t.saldo)}</td><td>{dinheiro(t.atraso)}</td><td><button type="button" disabled={bloqueado} onClick={()=>{setMsg('');setTutor(t)}}>Receber</button></td></tr>)}</tbody></table>{lista.itens.length===0&&<p>Nenhuma dívida encontrada.</p>}</div>}
   {lista?.mais&&<div className="fin-filtros"><button type="button" disabled={carregando} onClick={()=>void mais()}>Carregar mais</button></div>}
  </article>
 </section>
}
