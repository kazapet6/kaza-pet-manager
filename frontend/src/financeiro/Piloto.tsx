import { useCallback, useEffect, useState } from 'react'
import { chamarPiloto, lerBusca, lerLiberados, type ClienteBusca, type Liberados } from './clienteFinanceiro.ts'
import { pilotoEtiqueta } from './cobranca.ts'
import { dataBR } from './periodos.ts'

/** Modo piloto: enquanto estiver LIGADO, só os clientes desta lista recebem cobrança/lembrete automáticos. */
export function PilotoBloco({ onMudou }: { onMudou?: () => void }) {
  const [dados, setDados] = useState<Liberados | null>(null)
  const [erro, setErro] = useState('')
  const [texto, setTexto] = useState('')
  const [achados, setAchados] = useState<ClienteBusca[]>([])
  const [ocupado, setOcupado] = useState(false)
  const [confirmarDesligar, setConfirmarDesligar] = useState(false)

  const carregar = useCallback(async () => {
    setErro('')
    try { const r = lerLiberados(await chamarPiloto({ acao: 'liberados_listar' })); if (!r) throw new Error('Resposta do piloto não reconhecida.'); setDados(r) }
    catch (e) { setDados(null); setErro(e instanceof Error ? e.message : 'Não foi possível carregar o piloto.') }
  }, [])
  useEffect(() => { void carregar() }, [carregar])

  const executar = async (corpo: Parameters<typeof chamarPiloto>[0]) => {
    if (ocupado) return
    setOcupado(true); setErro('')
    try {
      const r = await chamarPiloto(corpo) as { status?: string; mensagem?: string }
      if (r?.status !== 'ok') setErro(r?.mensagem ?? 'Não foi possível concluir.')
      await carregar(); onMudou?.()
    } catch (e) { setErro(e instanceof Error ? e.message : 'Não foi possível concluir.') } finally { setOcupado(false) }
  }
  const buscar = async () => {
    setErro('')
    try { const r = lerBusca(await chamarPiloto({ acao: 'clientes_buscar', texto })); if (!r) throw new Error('Resposta da busca não reconhecida.'); setAchados(r) }
    catch (e) { setAchados([]); setErro(e instanceof Error ? e.message : 'Não foi possível buscar.') }
  }
  return <section className="financeiro-bloco"><div className="financeiro-bloco-topo"><h2>Modo piloto</h2>{dados && <span className={'financeiro-etiqueta ' + (dados.piloto ? 'piloto-ligado' : 'piloto-desligado')}>{pilotoEtiqueta(dados.piloto)}</span>}</div>
    {erro && <p className="financeiro-erro" role="alert">{erro}</p>}
    {dados && <>
      <p className="aviso-suave">{dados.piloto
        ? 'Enquanto o piloto estiver ligado, só os clientes da lista recebem cobrança e lembretes.'
        : 'O piloto está desligado: todos os clientes com dívida podem receber cobrança automática (quando a regra estiver ligada).'}</p>
      {dados.liberados.length === 0 ? <p className="aviso-suave">Nenhum cliente liberado ainda.</p>
        : <div className="tabela-rolagem"><table><thead><tr><th>Cliente liberado</th><th>Desde</th><th></th></tr></thead><tbody>
          {dados.liberados.map(l => <tr key={l.clienteId}><td>{l.nome ?? l.clienteId}</td><td>{dataBR(l.desde.slice(0, 10))}</td><td><button type="button" className="secundario" disabled={ocupado} onClick={() => void executar({ acao: 'liberado_remover', clienteId: l.clienteId })}>Remover</button></td></tr>)}
        </tbody></table></div>}
      <div className="financeiro-datas"><label>Buscar cliente para liberar<input value={texto} onChange={e => setTexto(e.target.value)} maxLength={60} placeholder="Nome do cliente" onKeyDown={e => { if (e.key === 'Enter') void buscar() }} /></label>
        <button type="button" disabled={ocupado || texto.trim().length < 2} onClick={() => void buscar()}>Buscar</button></div>
      {achados.length > 0 && <ul className="financeiro-lista-categorias">{achados.map(c => <li key={c.clienteId}><span>{c.nome}</span>{c.liberado
        ? <span className="financeiro-tag">já liberado</span>
        : <button type="button" disabled={ocupado} onClick={() => { void executar({ acao: 'liberado_adicionar', clienteId: c.clienteId }).then(() => setAchados([])) }}>Liberar</button>}</li>)}</ul>}
      <p className="aviso-suave">Quando o teste der certo, desligue o piloto para cobrar todos.</p>
      {dados.piloto
        ? <button type="button" className="perigo" disabled={ocupado} onClick={() => setConfirmarDesligar(true)}>Desligar piloto</button>
        : <button type="button" disabled={ocupado} onClick={() => void executar({ acao: 'piloto_definir', ligado: true })}>Ligar piloto</button>}
      {confirmarDesligar && <div className="financeiro-modal-fundo" role="dialog" aria-modal="true" aria-label="Desligar modo piloto"><div className="financeiro-modal">
        <h2>Desligar o modo piloto?</h2>
        <p>Com o piloto desligado, <strong>todos os clientes</strong> com dívida passam a poder receber cobrança automática quando a cobrança estiver ligada.</p>
        <div className="financeiro-modal-botoes"><button type="button" className="secundario" onClick={() => setConfirmarDesligar(false)}>Manter ligado</button>
          <button type="button" className="perigo" onClick={() => { setConfirmarDesligar(false); void executar({ acao: 'piloto_definir', ligado: false }) }}>Desligar piloto</button></div>
      </div></div>}
    </>}
  </section>
}
