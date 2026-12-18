import { useState } from 'react'
import { deslocarMes, diasDoCalendario } from './novoAgendamento.ts'

function hojeCivil() {
  const agora = new Date()
  return `${agora.getFullYear()}-${String(agora.getMonth() + 1).padStart(2, '0')}-${String(agora.getDate()).padStart(2, '0')}`
}

/** Calendário pequeno do Remarcar. Dias para os quais `permitido` devolve false ficam apagados e não clicáveis; o resto da semana permitida ganha um fundo leve. */
export default function CalendarioRemarcar({ data, selecionar, permitido, destacarPermitidos, motivo, bloqueadoClicado }: { data: string; selecionar: (valor: string) => void; permitido?: (valor: string) => boolean; destacarPermitidos?: boolean; motivo?: (valor: string) => string | null; bloqueadoClicado?: (motivo: string) => void }) {
  const [ano, mes] = data.split('-').map(Number)
  const [visivel, setVisivel] = useState({ ano, mes: mes - 1 })
  const dias = diasDoCalendario(visivel.ano, visivel.mes)
  const hoje = hojeCivil()
  const titulo = new Intl.DateTimeFormat('pt-BR', { month: 'long', year: 'numeric', timeZone: 'UTC' }).format(new Date(Date.UTC(visivel.ano, visivel.mes, 1)))
  return <section className="rm-calendario" aria-label="Calendário">
    <header>
      <button type="button" aria-label="Mês anterior" onClick={() => setVisivel(deslocarMes(visivel.ano, visivel.mes, -1))}>‹</button>
      <strong>{titulo}</strong>
      <button type="button" aria-label="Próximo mês" onClick={() => setVisivel(deslocarMes(visivel.ano, visivel.mes, 1))}>›</button>
    </header>
    <div className="rm-calendario-semana">{['D', 'S', 'T', 'Q', 'Q', 'S', 'S'].map((letra, indice) => <span key={indice}>{letra}</span>)}</div>
    <div className="rm-calendario-dias">{dias.map((dia) => {
      const porque = motivo ? motivo(dia.data) : null
      const liberado = porque === null && (permitido ? permitido(dia.data) : true)
      const classes = [dia.mesAtual ? '' : 'outro-mes', dia.data === hoje ? 'hoje' : '', dia.data === data ? 'selecionado' : '', liberado && destacarPermitidos ? 'semana' : '', liberado ? '' : 'apagado'].filter(Boolean).join(' ')
      return <button type="button" key={dia.data} className={classes} disabled={!liberado && !porque} aria-disabled={!liberado} title={porque ?? undefined} aria-pressed={dia.data === data} aria-label={dia.data.split('-').reverse().join('/')}
        onClick={() => { if (!liberado) { if (porque) bloqueadoClicado?.(porque); return } selecionar(dia.data); if (!dia.mesAtual) { const [a, m] = dia.data.split('-').map(Number); setVisivel({ ano: a, mes: m - 1 }) } }}>{dia.dia}</button>
    })}</div>
  </section>
}
