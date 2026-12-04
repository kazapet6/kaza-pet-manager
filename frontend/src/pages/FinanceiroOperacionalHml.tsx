import { useState } from 'react'
import Financeiro from './Financeiro'
import FinanceiroDespesas from './FinanceiroDespesas'
import '../financeiro/Financeiro.css'

export default function FinanceiroOperacionalHml({usuarioId}:{usuarioId:string}){
 const [aba,setAba]=useState<'visao'|'despesas'>('visao')
 return <div className="financeiro-v1">
  <nav className="fin-abas" aria-label="Seções do Financeiro">
   <button type="button" aria-pressed={aba==='visao'} onClick={()=>setAba('visao')}>Visão geral</button>
   <button type="button" aria-pressed={aba==='despesas'} onClick={()=>setAba('despesas')}>Despesas e contas a pagar</button>
  </nav>
  {aba==='visao'?<Financeiro/>:<FinanceiroDespesas key={usuarioId} usuarioId={usuarioId}/>}
 </div>
}
