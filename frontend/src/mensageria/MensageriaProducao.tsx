import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import './MensageriaCentral.css'

type Registro = {
  id: string
  atendimento_id: string
  evento: string
  status: string
  status_meta: string | null
  criado_em: string
}

export default function MensageriaProducao() {
  const [itens, setItens] = useState<Registro[]>([])
  const [estado, setEstado] = useState<'carregando' | 'erro' | 'ok'>('carregando')
  const [revisao, setRevisao] = useState(0)

  useEffect(() => {
    const controller = new AbortController()
    void supabase.rpc('mensageria_listar_confirmacoes', {
      p_empresa: import.meta.env.VITE_MENSAGERIA_PRODUCAO_EMPRESA,
      p_unidade: import.meta.env.VITE_MENSAGERIA_PRODUCAO_UNIDADE,
      p_limite: 30,
    }).abortSignal(controller.signal).then(({ data, error }) => {
      if (controller.signal.aborted) return
      setItens(error || !Array.isArray(data) ? [] : data as Registro[])
      setEstado(error ? 'erro' : 'ok')
    })
    return () => controller.abort()
  }, [revisao])

  return (
    <section aria-labelledby="msg-producao-titulo">
      <h1 id="msg-producao-titulo">Mensageria</h1>
      <h2>Solicitações de confirmação</h2>
      <button type="button" disabled={estado === 'carregando'} onClick={() => {
        setEstado('carregando')
        setRevisao(revisao + 1)
      }}>Atualizar</button>
      {estado === 'carregando' && <p role="status">Carregando solicitações…</p>}
      {estado === 'erro' && <p role="alert">Não foi possível consultar as confirmações desta unidade.</p>}
      {estado === 'ok' && (itens.length === 0 ? <p>Nenhuma solicitação encontrada.</p> : (
        <table>
          <thead><tr><th scope="col">Atendimento</th><th scope="col">Criado em</th><th scope="col">Fila</th><th scope="col">Meta</th></tr></thead>
          <tbody>{itens.map(item => <tr key={item.id}>
            <td>{item.atendimento_id}</td>
            <td>{new Date(item.criado_em).toLocaleString('pt-BR', { timeZone: 'America/Sao_Paulo' })}</td>
            <td>{item.status}</td><td>{item.status_meta ?? 'Sem atualização'}</td>
          </tr>)}</tbody>
        </table>
      ))}
    </section>
  )
}
