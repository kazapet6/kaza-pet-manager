import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import './MensageriaCentral.css'

type Tentativa = { numero: number; status: string; detalhe: string | null; codigo_externo: string | null }
type Registro = {
  id: string
  atendimento_id: string | null
  evento_codigo: string
  status: string
  status_meta: string | null
  criada_em: string
  cancelamento_motivo: string | null
  tentativas: Tentativa[]
}
type Cobranca = {
  ativo: boolean; revisao: number; atraso_dias: number; intervalo_dias: number
  inicio: string; fim: string; template: string | null; rascunho: string; versao_id: string | null
}
const modos = ['confirmacao', 'vespera', 'mesmo_dia', 'antecedencia'] as const
type Modo = typeof modos[number]
type Lembretes = {
  ativo: boolean; modo: Modo; modos: Modo[]; antecedencia_minutos: number
  hora_local: string; inicio_permitido: string; fim_permitido: string
}
const modeloInicial: Cobranca = {
  ativo: false, revisao: 0, atraso_dias: 1, intervalo_dias: 7, inicio: '09:00', fim: '18:00',
  template: null, rascunho: '', versao_id: null,
}
const lembreteInicial: Lembretes = {
  ativo: false, modo: 'antecedencia', modos: [], antecedencia_minutos: 120,
  hora_local: '09:00', inicio_permitido: '08:00', fim_permitido: '20:00',
}
const tags = ['NOME_TUTOR', 'NOME_PET', 'NOME_EMPRESA', 'VALOR_EM_ABERTO', 'DATA_REFERENCIA']
const rotulos: Record<Modo, string> = {
  confirmacao: 'Solicitação de confirmação', vespera: 'Véspera', mesmo_dia: 'Mesmo dia', antecedencia: 'Antecedência personalizada',
}
const escopo = {
  p_empresa: import.meta.env.VITE_MENSAGERIA_PRODUCAO_EMPRESA,
  p_unidade: import.meta.env.VITE_MENSAGERIA_PRODUCAO_UNIDADE,
}

export default function MensageriaProducao() {
  const [auditoria, setAuditoria] = useState<{ id: number; acao: string; ocorrido_em: string; operador_id: string }[]>([])
  const [itens, setItens] = useState<Registro[]>([])
  const [cobranca, setCobranca] = useState(modeloInicial)
  const [lembretes, setLembretes] = useState(lembreteInicial)
  const [previa, setPrevia] = useState<Record<string, string>>({})
  const [filtro, setFiltro] = useState('todos')
  const [aba, setAba] = useState<'historico' | 'cobrancas' | 'lembretes'>('historico')
  const [carregando, setCarregando] = useState(true)
  const [salvando, setSalvando] = useState(false)
  const [erro, setErro] = useState('')
  const [resposta, setResposta] = useState('')
  const [revisao, setRevisao] = useState(0)

  useEffect(() => {
    const controller = new AbortController()
    void supabase.rpc('mensageria_central_producao', {
      ...escopo, p_acao: 'consultar',
    }).abortSignal(controller.signal).then(({ data, error }) => {
      if (controller.signal.aborted) return
      if (error || !data) setErro('Não foi possível consultar a Central desta unidade.')
      else {
        setItens(data.historico)
        setAuditoria(data.auditoria)
        setCobranca(data.config?.empresa_id ? data.config as Cobranca : modeloInicial)
        setLembretes(data.lembretes ?? lembreteInicial)
      }
      setCarregando(false)
    })
    return () => controller.abort()
  }, [revisao])

  function atualizar() {
    setErro('')
    setCarregando(true)
    setRevisao(r => r + 1)
  }

  async function executar(acao: string, dados: object) {
    if (salvando || carregando) return
    setSalvando(true)
    setErro('')
    setResposta('')
    try {
      const { data, error } = await supabase.rpc('mensageria_central_producao', {
        ...escopo, p_acao: acao, p_dados: dados,
      })
      if (error) {
        setErro(error.code === '40001' ? 'A configuração mudou. Atualize a Central.' : 'A operação foi recusada.')
        return
      }
      setResposta(data?.estado ?? 'Operação concluída.')
      atualizar()
    } finally {
      setSalvando(false)
    }
  }

  const visiveis = itens.filter(item => filtro === 'todos' || filtro === item.status ||
    filtro === item.status_meta || (filtro === 'cobrancas' && item.evento_codigo === 'CLIENTE_ENTROU_INADIMPLENCIA'))
  const bloqueado = carregando || salvando
  const textoPrevisto = cobranca.rascunho.replace(/\{\{([A-Z_]+)\}\}/g, (tag, chave: string) => previa[chave] || tag)
  const editar = <K extends keyof Cobranca>(campo: K, valor: Cobranca[K]) =>
    setCobranca(atual => ({ ...atual, [campo]: valor }))

  return (
    <section className="msg-central" aria-labelledby="msg-producao-titulo">
      <header className="msg-head"><h1 id="msg-producao-titulo">Mensageria</h1>
        <button type="button" disabled={bloqueado} onClick={atualizar}>Atualizar</button>
      </header>
      <nav className="msg-tabs" aria-label="Seções da mensageria">
        {(['historico', 'cobrancas', 'lembretes'] as const).map((id, i) => (
          <button type="button" key={id} aria-pressed={aba === id} className={aba === id ? 'ativo' : ''}
            onClick={() => setAba(id)}>{['Histórico', 'Cobranças', 'Lembretes'][i]}</button>
        ))}
      </nav>
      {carregando && <p role="status">Carregando Central…</p>}
      {erro && <p role="alert">{erro}</p>}
      {resposta && <p role="status">{resposta}</p>}
      {aba === 'historico' && (
        <section className="msg-editor">
          <h2>Histórico e tentativas</h2>
          <label>Estado <select value={filtro} onChange={e => setFiltro(e.target.value)}>
            <option value="todos">Todos</option><option value="pendente">Pendentes</option>
            <option value="enviada">Enviadas</option><option value="delivered">Entregues</option>
            <option value="read">Lidas</option><option value="falhou">Falhas</option>
            <option value="resultado_incerto">Resultados incertos</option><option value="cobrancas">Cobranças</option>
          </select></label>
          {!carregando && !erro && visiveis.length === 0 && <p>Nenhuma mensagem encontrada.</p>}
          {visiveis.map(item => (
            <details key={item.id}>
              <summary>{item.evento_codigo} · {item.status_meta ?? item.status} · {new Date(item.criada_em).toLocaleString('pt-BR', { timeZone: 'America/Sao_Paulo' })}</summary>
              {item.atendimento_id && <p>Atendimento {item.atendimento_id}</p>}
              {item.cancelamento_motivo && <p>{item.cancelamento_motivo}</p>}
              <ul>{item.tentativas.map(t => <li key={t.numero}>{t.numero} · {t.status} · {t.detalhe ?? 'Sem detalhe'} {t.codigo_externo && <code>{t.codigo_externo}</code>}</li>)}</ul>
              {item.tentativas.some(t => t.status === 'enviada') && (
                <button type="button" disabled={bloqueado} onClick={() => void executar('reprocessar_status', { mensagem: item.id })}>Reprocessar status elegível</button>
              )}
            </details>
          ))}
          <h2>Auditoria administrativa</h2>
          {!carregando && !erro && auditoria.length === 0 && <p>Nenhuma operação registrada.</p>}
          <ul>{auditoria.map(a => <li key={a.id}>{a.acao} · {a.operador_id} · {new Date(a.ocorrido_em).toLocaleString('pt-BR', { timeZone: 'America/Sao_Paulo' })}</li>)}</ul>
        </section>
      )}
      {aba === 'cobrancas' && (
        <section className="msg-editor">
          <h2>Modelo e regra de cobrança</h2>
          <fieldset disabled={bloqueado}>
            <label><input type="checkbox" checked={cobranca.ativo} onChange={e => editar('ativo', e.target.checked)} /> Cobrança ativa</label>
            <label>Template Meta <input className="msg-input" value={cobranca.template ?? ''} onChange={e => editar('template', e.target.value)} /></label>
            <label>Atraso após a data de referência, em dias <input type="number" min={1} max={90} value={cobranca.atraso_dias} onChange={e => editar('atraso_dias', e.target.valueAsNumber)} /></label>
            <label>Intervalo, em dias <input type="number" min={1} max={30} value={cobranca.intervalo_dias} onChange={e => editar('intervalo_dias', e.target.valueAsNumber)} /></label>
            <label>Início <input type="time" value={cobranca.inicio.slice(0, 5)} onChange={e => editar('inicio', e.target.value)} /></label>
            <label>Fim <input type="time" value={cobranca.fim.slice(0, 5)} onChange={e => editar('fim', e.target.value)} /></label>
            <label>Mensagem <textarea className="msg-input" rows={5} maxLength={1024} value={cobranca.rascunho} onChange={e => editar('rascunho', e.target.value)} /></label>
            {tags.map(tag => <button type="button" key={tag} onClick={() => editar('rascunho', cobranca.rascunho + '{{' + tag + '}}')}>{tag}</button>)}
            <p><button className="msg-primary" type="button" onClick={() => void executar('salvar_cobranca', cobranca)}>Salvar rascunho e regra</button>
              <button type="button" onClick={() => void executar('publicar_cobranca', { revisao: cobranca.revisao })}>Publicar rascunho salvo</button></p>
            <h3>Prévia com valores informados</h3>
            {tags.filter(tag => cobranca.rascunho.includes('{{' + tag + '}}')).map(tag => (
              <label key={tag}>{tag} <input value={previa[tag] ?? ''} onChange={e => setPrevia({ ...previa, [tag]: e.target.value })} /></label>
            ))}
            <p style={{ whiteSpace: 'pre-wrap' }}>{textoPrevisto}</p>
          </fieldset>
        </section>
      )}
      {aba === 'lembretes' && (
        <section className="msg-editor">
          <h2>Horários e ocorrências</h2>
          <fieldset disabled={bloqueado}>
            <label><input type="checkbox" checked={lembretes.ativo} onChange={e => setLembretes({ ...lembretes, ativo: e.target.checked })} /> Lembretes ativos</label>
            {modos.map(modo => <label key={modo}><input type="checkbox" checked={lembretes.modos.includes(modo)} onChange={e => setLembretes({
              ...lembretes, modos: e.target.checked ? [...lembretes.modos, modo] : lembretes.modos.filter(m => m !== modo),
            })} /> {rotulos[modo]}</label>)}
            <label>Antecedência, em minutos <input type="number" min={15} max={10080} value={lembretes.antecedencia_minutos} onChange={e => setLembretes({ ...lembretes, antecedencia_minutos: e.target.valueAsNumber })} /></label>
            <label>Horário da véspera e do mesmo dia <input type="time" value={lembretes.hora_local.slice(0, 5)} onChange={e => setLembretes({ ...lembretes, hora_local: e.target.value })} /></label>
            <label>Início <input type="time" value={lembretes.inicio_permitido.slice(0, 5)} onChange={e => setLembretes({ ...lembretes, inicio_permitido: e.target.value })} /></label>
            <label>Fim <input type="time" value={lembretes.fim_permitido.slice(0, 5)} onChange={e => setLembretes({ ...lembretes, fim_permitido: e.target.value })} /></label>
            <p><button type="button" className="msg-primary" onClick={() => void executar('configurar_lembrete', {
              ativo: lembretes.ativo && lembretes.modos.length > 0, modos: lembretes.modos, modo: 'antecedencia', antecedencia: lembretes.antecedencia_minutos,
              hora: lembretes.hora_local, inicio: lembretes.inicio_permitido, fim: lembretes.fim_permitido,
            })}>Salvar lembretes</button></p>
          </fieldset>
        </section>
      )}
    </section>
  )
}
