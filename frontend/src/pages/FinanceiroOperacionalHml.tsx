import { useState } from 'react'
import Financeiro from './Financeiro'
import FinanceiroDespesas from './FinanceiroDespesas'
import FinanceiroReceber from './FinanceiroReceber'
import FinanceiroCaixa from './FinanceiroCaixa'
import '../financeiro/Financeiro.css'

export default function FinanceiroOperacionalHml({usuarioId}:{usuarioId:string}){
 const [aba,setAba]=useState<'visao'|'despesas'|'receber'|'caixa'>('visao')
 return <div className="financeiro-v1">
  <nav className="fin-abas" aria-label="Seções do Financeiro">
   <button type="button" aria-pressed={aba==='visao'} onClick={()=>setAba('visao')}>Visão geral</button>
   <button type="button" aria-pressed={aba==='receber'} onClick={()=>setAba('receber')}>Contas a receber</button>
   <button type="button" aria-pressed={aba==='caixa'} onClick={()=>setAba('caixa')}>Caixa e extratos</button>
   <button type="button" aria-pressed={aba==='despesas'} onClick={()=>setAba('despesas')}>Despesas e contas a pagar</button>
  </nav>
  {aba==='visao'?<Financeiro/>:aba==='receber'?<FinanceiroReceber key={usuarioId} usuarioId={usuarioId}/>:aba==='caixa'?<FinanceiroCaixa key={usuarioId} usuarioId={usuarioId}/>:<FinanceiroDespesas key={usuarioId} usuarioId={usuarioId}/>}
 </div>
}
