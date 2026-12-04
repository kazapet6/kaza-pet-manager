import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react'
import { supabase } from '../lib/supabase'
import { interpretarReais } from '../financeiro/dominio/fundacao'
import { formatarCentavos, hojeSaoPaulo } from '../financeiro/dominio/painel'
import '../financeiro/Financeiro.css'

type Opcao = {id:string;nome:string}
type Catalogo = {fornecedores:Opcao[];categorias:Opcao[];contas:Opcao[]}
type Despesa = {id:string;descricao:string;vencimento:string;competencia:string;valor:string;saldo:string;situacao:'pendente'|'atrasada'|'paga';fornecedor:string;categoria:string}
type Pagina = {itens:Despesa[];mais:boolean}
type Tentativa = {acao:'fornecedor'|'despesa'|'pagar';dados:Record<string,string|number>}
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i
const dataISO=/^\d{4}-\d{2}-\d{2}$/
const centavos=/^\d{1,30}$/
const objeto=(v:unknown):Record<string,unknown>=>{if(!v||typeof v!=='object'||Array.isArray(v))throw Error('RESPOSTA_INVALIDA');return v as Record<string,unknown>}
const texto=(v:unknown):string=>{if(typeof v!=='string')throw Error('RESPOSTA_INVALIDA');return v}
function opcao(v:unknown):Opcao{const x=objeto(v);const id=texto(x.id);if(!uuid.test(id))throw Error('RESPOSTA_INVALIDA');return{id,nome:texto(x.nome)}}
function catalogo(v:unknown):Catalogo{const x=objeto(v);if(!Array.isArray(x.fornecedores)||!Array.isArray(x.categorias)||!Array.isArray(x.contas))throw Error('RESPOSTA_INVALIDA');return{fornecedores:x.fornecedores.map(opcao),categorias:x.categorias.map(opcao),contas:x.contas.map(opcao)}}
function pagina(v:unknown):Pagina{const x=objeto(v);if(!Array.isArray(x.itens)||x.itens.length>100||typeof x.mais!=='boolean')throw Error('RESPOSTA_INVALIDA');return{mais:x.mais,itens:x.itens.map(y=>{const d=objeto(y);const id=texto(d.id),vencimento=texto(d.vencimento),competencia=texto(d.competencia),valor=texto(d.valor),saldo=texto(d.saldo),situacao=texto(d.situacao);if(!uuid.test(id)||!dataISO.test(vencimento)||!dataISO.test(competencia)||!centavos.test(valor)||!centavos.test(saldo)||!['pendente','atrasada','paga'].includes(situacao))throw Error('RESPOSTA_INVALIDA');return{id,vencimento,competencia,valor,saldo,situacao:situacao as Despesa['situacao'],descricao:texto(d.descricao),fornecedor:texto(d.fornecedor),categoria:texto(d.categoria)}})}}
async function rpc(acao:string,dados:Record<string,unknown>,signal?:AbortSignal):Promise<unknown>{
 const chamada=supabase.rpc('financeiro_despesas_f08b',{p_acao:acao,p_dados:dados})
 const {data,error}=await(signal?chamada.abortSignal(signal):chamada)
 if(error)throw error
 return data
}
function restaurar(chave:string):Tentativa|null{
 try{
  const raw=sessionStorage.getItem(chave);if(!raw)return null
  const x=objeto(JSON.parse(raw));const dados=objeto(x.dados)
  if(x.acao!=='fornecedor'&&x.acao!=='despesa'&&x.acao!=='pagar')return null
  const id=texto(dados[x.acao==='fornecedor'?'id':'chave']);if(!uuid.test(id))return null
  if(Object.values(dados).some(v=>typeof v!=='string'&&typeof v!=='number'))return null
  return{acao:x.acao,dados:dados as Tentativa['dados']}
 }catch{return null}
}
function OpcaoSelect({rotulo,valor,onChange,opcoes,disabled}:{rotulo:string;valor:string;onChange:(s:string)=>void;opcoes:Opcao[];disabled:boolean}){
 return <label>{rotulo}<select required value={valor} onChange={e=>onChange(e.target.value)} disabled={disabled}><option value="">Selecione</option>{opcoes.map(o=><option key={o.id} value={o.id}>{o.nome}</option>)}</select></label>
}

export default function FinanceiroDespesas({usuarioId}:{usuarioId:string}){
 const storageKey='kaza.financeiro.hml.despesa.pendente.'+usuarioId
 const hoje=hojeSaoPaulo()
 const [filtro,setFiltro]=useState('abertas'),[busca,setBusca]=useState('')
 const [lista,setLista]=useState<Pagina|null>(null),[opcoes,setOpcoes]=useState<Catalogo|null>(null)
 const [carregando,setCarregando]=useState(false),[erroLeitura,setErroLeitura]=useState('')
 const [atualizar,setAtualizar]=useState(0)
 const [modo,setModo]=useState<'despesa'|'fornecedor'|'pagar'|null>(null)
 const [alvo,setAlvo]=useState<Despesa|null>(null)
 const [fornecedor,setFornecedor]=useState(''),[categoria,setCategoria]=useState(''),[conta,setConta]=useState('')
 const [descricao,setDescricao]=useState(''),[nome,setNome]=useState('')
 const [competencia,setCompetencia]=useState(hoje),[vencimento,setVencimento]=useState(hoje),[dataPg,setDataPg]=useState(hoje)
 const [valor,setValor]=useState(''),[forma,setForma]=useState('pix')
 const [pendente,setPendente]=useState<Tentativa|null>(()=>restaurar(storageKey))
 const [enviando,setEnviando]=useState(false),[mensagem,setMensagem]=useState('')
 const lock=useRef(false),seq=useRef(0),ativo=useRef(true)
 useEffect(()=>{ativo.current=true;return()=>{ativo.current=false;seq.current++}},[])
 useEffect(()=>{
  const ctrl=new AbortController();const n=++seq.current
  setLista(null);setCarregando(true);setErroLeitura('')
  void rpc('listar',{situacao:filtro,busca:busca.trim()},ctrl.signal).then(x=>{if(!ctrl.signal.aborted&&seq.current===n)setLista(pagina(x))}).catch(()=>{if(!ctrl.signal.aborted&&seq.current===n)setErroLeitura('Não foi possível consultar as despesas. Verifique suas permissões e a conexão.')}).finally(()=>{if(!ctrl.signal.aborted&&seq.current===n)setCarregando(false)})
  return()=>ctrl.abort()
 },[filtro,busca,atualizar])
 useEffect(()=>{
  const ctrl=new AbortController();setOpcoes(null)
  void rpc('opcoes',{},ctrl.signal).then(x=>{if(!ctrl.signal.aborted)setOpcoes(catalogo(x))}).catch(()=>{if(!ctrl.signal.aborted)setOpcoes(null)})
  return()=>ctrl.abort()
 },[atualizar])
 const mais=useCallback(async()=>{
  if(!lista?.mais||carregando||!lista.itens.length)return
  const last=lista.itens.at(-1)!;const n=++seq.current
  setCarregando(true);setErroLeitura('')
  try{const p=pagina(await rpc('listar',{situacao:filtro,busca:busca.trim(),cursorId:last.id,cursorVencimento:last.vencimento}))
   if(ativo.current&&seq.current===n)setLista({itens:[...lista.itens,...p.itens.filter(i=>!lista.itens.some(j=>j.id===i.id))],mais:p.mais})
  }catch{if(ativo.current&&seq.current===n)setErroLeitura('Não foi possível carregar a próxima página.')}
  finally{if(ativo.current&&seq.current===n)setCarregando(false)}
 },[lista,carregando,filtro,busca])
 function abrir(m:'despesa'|'fornecedor'|'pagar',d?:Despesa){
  if(pendente||lock.current)return
  setModo(m);setAlvo(d??null);setMensagem('');setDescricao('');setNome('');setValor(d?formatarCentavos(d.saldo).replace(/[R$\s.]/g,''):'')
  setFornecedor('');setCategoria('');setConta('');setCompetencia(hoje);setVencimento(hoje);setDataPg(hoje);setForma('pix')
 }
 async function enviar(t:Tentativa){
  if(lock.current)return
  const primeiraTentativa=!pendente
  lock.current=true;setEnviando(true);setMensagem('')
  // Persistência somente de sessão HML, vinculada ao usuário. Em falha de rede,
  // repetir EXATAMENTE a mesma intenção, jamais criar uma nova chave.
  try{sessionStorage.setItem(storageKey,JSON.stringify(t))}
  catch{lock.current=false;setEnviando(false);setMensagem('Não foi possível preservar a chave de segurança. Nenhuma operação foi enviada.');return}
  setPendente(t)
  try{
   const r=objeto(await rpc(t.acao,t.dados))
   if(r.status!=='registrado'||!uuid.test(texto(r.id)))throw Error('RESPOSTA_INVALIDA')
   sessionStorage.removeItem(storageKey)
   if(ativo.current){setPendente(null);setModo(null);setAlvo(null);setMensagem('Operação registrada com sucesso.');setAtualizar(n=>n+1)}
  }catch(err){
   const codigo=err&&typeof err==='object'&&'code' in err?String(err.code):''
   // Erro SQL explícito de validação na primeira tentativa é rollback conhecido.
   // Após qualquer resposta incerta, preservar a chave até reconciliação.
   if(primeiraTentativa&&['22023','22P02','23514','23503','23502'].includes(codigo)){
    try{sessionStorage.removeItem(storageKey);if(ativo.current){setPendente(null);setMensagem('Dados recusados pelo servidor. Confira os campos e tente novamente.')}}catch{if(ativo.current)setMensagem('Não foi possível limpar a tentativa. Consulte a listagem.')}
   }else if(ativo.current)setMensagem('Operação não confirmada. Repita com a mesma chave ou consulte a listagem antes de decidir; não registre uma segunda operação.')
  }finally{lock.current=false;if(ativo.current)setEnviando(false)}
 }
 function submeter(e:FormEvent<HTMLFormElement>){
  e.preventDefault();if(!modo||pendente||lock.current)return
  try{
   let t:Tentativa
   if(modo==='fornecedor'){
    if(!nome.trim()||nome.trim().length>160)throw Error('Informe um nome válido.')
    t={acao:modo,dados:{id:crypto.randomUUID(),nome:nome.trim()}}
   }else{
    const v=interpretarReais(valor)
    if(v<=0)throw Error('Informe um valor maior que zero.')
    if(modo==='despesa'){
     if(!fornecedor||!categoria||!descricao.trim()||!competencia||!vencimento||vencimento<competencia)throw Error('Preencha os dados da despesa.')
     t={acao:modo,dados:{chave:crypto.randomUUID(),fornecedorId:fornecedor,categoriaId:categoria,descricao:descricao.trim(),competencia,vencimento,centavos:v}}
    }else{
     if(!alvo||!conta||!dataPg||dataPg<alvo.competencia||dataPg>hoje||BigInt(v)>BigInt(alvo.saldo))throw Error('Informe uma conta, data e valor dentro do saldo pendente.')
     t={acao:modo,dados:{chave:crypto.randomUUID(),despesaId:alvo.id,contaId:conta,forma,data:dataPg,centavos:v}}
    }
   }
   void enviar(t)
  }catch(err){setMensagem(err instanceof Error&&err.message!=='FINANCEIRO_VALOR_INVALIDO'?err.message:'Informe um valor em reais, sem separador de milhar.')}
 }
 const bloqueado=!!pendente||enviando
 return <section className="financeiro-v1" aria-label="Despesas e contas a pagar">
  <header className="fin-cabecalho"><div><span className="fin-eyebrow">HOMOLOGAÇÃO • OPERAÇÕES</span><h2>Despesas e contas a pagar</h2><p>Fornecedores, vencimentos e pagamentos parciais</p></div><div className="fin-filtros"><button type="button" disabled={!opcoes||bloqueado} onClick={()=>abrir('fornecedor')}>Novo fornecedor</button><button type="button" disabled={!opcoes||bloqueado||!opcoes.fornecedores.length||!opcoes.categorias.length} onClick={()=>abrir('despesa')}>Nova despesa</button></div></header>
  {!opcoes&&<p className="fin-nota">Cadastro e pagamentos indisponíveis: carregue os catálogos e confira a permissão de registro.</p>}
  {opcoes&&(!opcoes.categorias.length||!opcoes.contas.length)&&<p className="fin-nota">Configure as categorias e contas financeiras antes de registrar operações.</p>}
  {mensagem&&<p className="fin-feedback" role="status">{mensagem}</p>}
  {pendente&&<article className="fin-panel"><h3>Operação aguardando confirmação</h3><p>Tipo: {pendente.acao}. A mesma chave será reutilizada mesmo após atualizar esta página. Não crie outro lançamento para esta operação.</p><div className="fin-filtros"><button type="button" disabled={enviando} onClick={()=>void enviar(pendente)}>{enviando?'Confirmando…':'Confirmar novamente'}</button></div></article>}
  {modo&&!pendente&&<form className="fin-panel fin-form" onSubmit={submeter}><h3>{modo==='fornecedor'?'Cadastrar fornecedor':modo==='despesa'?'Registrar despesa':'Pagar despesa'}</h3>
   {modo==='fornecedor'?<><label>Nome<input value={nome} maxLength={160} onChange={e=>setNome(e.target.value)} required/></label></>:modo==='despesa'?<>
    <OpcaoSelect rotulo="Fornecedor" valor={fornecedor} onChange={setFornecedor} opcoes={opcoes?.fornecedores??[]} disabled={bloqueado}/>
    <OpcaoSelect rotulo="Categoria" valor={categoria} onChange={setCategoria} opcoes={opcoes?.categorias??[]} disabled={bloqueado}/>
    <label>Descrição<input value={descricao} onChange={e=>setDescricao(e.target.value)} maxLength={250} required/></label>
    <label>Competência<input type="date" value={competencia} onChange={e=>setCompetencia(e.target.value)} required/></label>
    <label>Vencimento<input type="date" value={vencimento} min={competencia} onChange={e=>setVencimento(e.target.value)} required/></label>
    <label>Valor (R$)<input inputMode="decimal" value={valor} onChange={e=>setValor(e.target.value)} required/></label>
   </>:<>
    <p>{alvo?.descricao} · saldo {alvo?formatarCentavos(alvo.saldo):'—'}</p>
    <OpcaoSelect rotulo="Conta de saída" valor={conta} onChange={setConta} opcoes={opcoes?.contas??[]} disabled={bloqueado}/>
    <label>Forma<select value={forma} onChange={e=>setForma(e.target.value)}><option value="pix">PIX</option><option value="dinheiro">Dinheiro</option><option value="outro">Outro</option></select></label>
    <label>Data efetiva<input type="date" value={dataPg} min={alvo?.competencia} max={hoje} onChange={e=>setDataPg(e.target.value)} required/></label>
    <label>Valor (R$)<input inputMode="decimal" value={valor} onChange={e=>setValor(e.target.value)} required/></label>
   </>}
   <div className="fin-filtros"><button type="submit" disabled={bloqueado}>Registrar</button><button type="button" className="fin-secundario" onClick={()=>{setModo(null);setAlvo(null)}} disabled={bloqueado}>Cancelar</button></div>
  </form>}
  <article className="fin-panel"><div className="fin-filtros"><label>Situação<select value={filtro} onChange={e=>setFiltro(e.target.value)}><option value="abertas">Em aberto</option><option value="atrasadas">Em atraso</option><option value="pagas">Pagas</option><option value="todas">Todas</option></select></label><label>Pesquisar<input value={busca} maxLength={120} onChange={e=>setBusca(e.target.value)} placeholder="Fornecedor ou descrição"/></label><button type="button" onClick={()=>setAtualizar(n=>n+1)} disabled={carregando}>Atualizar</button></div>
   {erroLeitura&&<p role="alert">{erroLeitura}</p>}
   {carregando&&!lista&&<p role="status">Carregando despesas…</p>}
   {lista&&<div className="fin-table-wrap"><table className="fin-table"><thead><tr><th>Despesa / fornecedor</th><th>Vencimento</th><th>Valor</th><th>Saldo</th><th>Situação</th><th>Ação</th></tr></thead><tbody>{lista.itens.map(d=><tr key={d.id}><td><strong>{d.descricao}</strong><small>{d.fornecedor} · {d.categoria}</small></td><td>{d.vencimento.split('-').reverse().join('/')}</td><td>{formatarCentavos(d.valor)}</td><td>{formatarCentavos(d.saldo)}</td><td>{d.situacao==='paga'?'Paga':d.situacao==='atrasada'?'Em atraso':'Pendente'}</td><td>{d.situacao!=='paga'&&<button type="button" disabled={!opcoes?.contas.length||bloqueado} onClick={()=>abrir('pagar',d)}>Pagar</button>}</td></tr>)}</tbody></table>{lista.itens.length===0&&<p>Nenhuma despesa encontrada.</p>}</div>}
   {lista?.mais&&<div className="fin-filtros"><button type="button" onClick={()=>void mais()} disabled={carregando}>{carregando?'Carregando…':'Carregar mais'}</button></div>}
  </article>
 </section>
}
