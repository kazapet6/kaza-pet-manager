import { AReceberTela } from './AReceber.tsx'
import { CobrancaTela } from './Cobranca.tsx'
import { DespesasTela, DreTela } from './Despesas.tsx'
import { EntradasTela } from './Entradas.tsx'
import { ResumoTela } from './Resumo.tsx'
import type { DestinoLinha } from './periodos.ts'

/** As 5 telas do Financeiro (cada uma é um item do menu). A lista completa de entradas só se alcança pelo "Ver todas" do Resumo. */
export default function Financeiro({ pagina, onAbrir, onIr }: { pagina: string; onAbrir: (destino: NonNullable<DestinoLinha>) => void; onIr: (pagina: string) => void }) {
  switch (pagina) {
    case 'financeiro-a-receber': return <AReceberTela onAbrir={onAbrir} />
    case 'financeiro-despesas': return <DespesasTela />
    case 'financeiro-dre': return <DreTela />
    case 'financeiro-cobranca': return <CobrancaTela />
    case 'financeiro-entradas': return <EntradasTela onAbrir={onAbrir} onIr={onIr} />
    default: return <ResumoTela onAbrir={onAbrir} onIr={onIr} />
  }
}
