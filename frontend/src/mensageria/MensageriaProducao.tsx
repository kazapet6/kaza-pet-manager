import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import { AutomacoesProducao, IntegracoesProducao } from './AdministracaoProducao'
import { dataSimples, estadoSimples, explicacaoDoEstado, nomeDaMensagem, opcoesDeFiltro, rotuloEstado, type EstadoSimples } from './historicoSimples'
import { montarNomes, textoDeQuem, type NomesDoAtendimento } from './nomesHistorico'
import { MensagensLigaDesliga } from './MensagensLigaDesliga'
import './MensageriaCentral.css'

type Unidade = { empresa_id: string; unidade_id: string; nome: string }
type Evento = { codigo: string; label: string; contexto: string; descricao: string | null }
type Tag = { codigo: string; label: string; contextos: string[]; exemplo: string | null }
type Rascunho = { evento_codigo: string; nome: string; texto: string; versao: number; criado_em: string }
type Modelo = { evento_codigo: string; modelo_nome: string; texto: string; estado: string }
type Catalogo = {
  eventos: Evento[]; tags: Tag[]; rascunhos: Rascunho[]; modelos_sistema: Modelo[];
  envio_comercial_ativo: boolean; publicacao_habilitada: boolean; historico_rascunhos_habilitado?: boolean;
  publicacoes_internas?: Record<string, number>
}
type Tentativa = { numero: number; status: string; detalhe: string | null }
type Registro = {
  id: string; atendimento_id: string | null; evento_codigo: string; status: string;
  status_meta: string | null; criada_em: string; tentativas: Tentativa[]; cancelamento_motivo?: string | null
}

// A tela do dono tem duas telas: Mensagens e Histórico. O Avançado é um atalho (engrenagem).
const abas = ['Mensagens', 'Histórico'] as const
type Aba = typeof abas[number] | 'Avançado'
// Seções antigas, mantidas dentro de Avançado (nada foi removido).
const secoesAvancadas = ['Automações', 'Confirmações', 'Integrações'] as const
type SecaoAvancada = typeof secoesAvancadas[number]
const estados: Record<string, string> = {
  pendente: 'Pendente', processando: 'Em processamento', enviada: 'Enviada', sent: 'Enviada',
  delivered: 'Entregue', read: 'Lida', failed: 'Falha', falhou: 'Falha',
  resultado_incerto: 'Resultado incerto', cancelada: 'Cancelada',
}
const dataHora = new Intl.DateTimeFormat('pt-BR', {
  dateStyle: 'short', timeStyle: 'short', timeZone: 'America/Sao_Paulo',
})

export function HistoricoSimples({ registros, erro, nomes }: {
  registros: Registro[] | null; erro: boolean; nomes?: Map<string, NomesDoAtendimento>
}) {
  const [filtro, setFiltro] = useState<EstadoSimples | ''>('')
  const itens = registros?.map(r => ({ r, estado: estadoSimples(r.status, r.status_meta) }))
    .filter(i => !filtro || i.estado === filtro)
  return <section className="msg-editor">
    <h2>Histórico de mensagens</h2>
    {erro ? <p role="alert">Não foi possível consultar as mensagens desta unidade.</p> :
      !itens ? <p role="status">Consultando mensagens…</p> : <>
        <label className="msg-label">Mostrar
          <select className="msg-input" value={filtro} onChange={e => setFiltro(e.target.value as EstadoSimples | '')}>
            <option value="">Todas</option>
            {opcoesDeFiltro().map(o => <option key={o.valor} value={o.valor}>{o.rotulo}</option>)}
          </select>
        </label>
        {!itens.length && <p>Nenhuma mensagem encontrada.</p>}
        <ul>{itens.map(({ r, estado }) => <li key={r.id}>
          <strong>{nomeDaMensagem(r.evento_codigo)}</strong>
          {textoDeQuem(nomes?.get(r.atendimento_id ?? '')) && <> · {textoDeQuem(nomes?.get(r.atendimento_id ?? ''))}</>}
          {' '}· {rotuloEstado(estado, r.cancelamento_motivo)} · {dataSimples(r.criada_em)}
          {explicacaoDoEstado(estado) && <p className="msg-hint">{explicacaoDoEstado(estado)}</p>}
          <details><summary>Detalhes técnicos</summary>
            {r.atendimento_id && <p>Atendimento {r.atendimento_id}</p>}
            <ul>{r.tentativas.map(t => <li key={t.numero}>Tentativa {t.numero} · {estados[t.status] ?? t.status}{t.detalhe && ' · ' + t.detalhe}</li>)}</ul>
          </details>
        </li>)}</ul>
      </>}
  </section>
}

function Mensagens({ escopo, confirmacoes }: {
  escopo: { p_empresa: string; p_unidade: string }; confirmacoes: boolean;
}) {
  const [registros, setRegistros] = useState<Registro[] | null>(null)
  const [erro, setErro] = useState(false)
  const [filtro, setFiltro] = useState('')
  useEffect(() => {
    const abort = new AbortController()
    void supabase.rpc('mensageria_central_producao', { ...escopo, p_acao: 'consultar' })
      .abortSignal(abort.signal).then(({ data, error }) => {
        if (abort.signal.aborted) return
        if (error || !Array.isArray(data?.historico)) setErro(true)
        else setRegistros(data.historico)
      })
    return () => abort.abort()
  }, [escopo.p_empresa, escopo.p_unidade])
  // Nomes para o histórico: só o primeiro nome do tutor e o nome do pet (nunca telefone).
  // Se a consulta não for permitida, o histórico aparece normalmente, só sem os nomes.
  const [nomes, setNomes] = useState<Map<string, NomesDoAtendimento>>()
  useEffect(() => {
    if (!registros) return
    const ids = [...new Set(registros.map(r => r.atendimento_id).filter((v): v is string => Boolean(v)))]
    if (!ids.length) return
    let cancelado = false
    void (async () => {
      try {
        const at = await supabase.from('atendimentos').select('id, grupo_agendamento_id, pet_nome_snapshot').in('id', ids)
        if (at.error || !at.data) return
        const gruposIds = [...new Set(at.data.map(x => String(x.grupo_agendamento_id)))]
        const gr = await supabase.from('grupos_agendamento').select('id, cliente_id').in('id', gruposIds)
        if (gr.error || !gr.data) return
        const cl = await supabase.from('clientes').select('id, nome').in('id', [...new Set(gr.data.map(x => String(x.cliente_id)))])
        if (!cancelado) setNomes(montarNomes(at.data, gr.data, cl.error ? [] : cl.data ?? []))
      } catch { /* sem nomes: o histórico continua útil */ }
    })()
    return () => { cancelado = true }
  }, [registros])
  const visiveis = registros?.filter(item =>
    (!confirmacoes || ['NOVO_AGENDAMENTO', 'CONFIRMACAO_AGENDAMENTO', 'AGENDAMENTO_CONFIRMADO_WHATSAPP'].includes(item.evento_codigo)) &&
    (!filtro || (item.status_meta ?? item.status) === filtro))
  if (!confirmacoes) return <HistoricoSimples registros={registros} erro={erro} nomes={nomes} />
  return <section className="msg-editor">
    <h2>Solicitações e respostas</h2>
    {erro ? <p role="alert">Não foi possível consultar os registros desta unidade.</p> :
      !visiveis ? <p role="status">Consultando mensagens…</p> : <>
        <label className="msg-label">Filtrar por estado
          <select className="msg-input" value={filtro} onChange={e => setFiltro(e.target.value)}>
            <option value="">Todos</option>
            {[...new Set(registros?.map(r => r.status_meta ?? r.status))].map(item =>
              <option key={item} value={item}>{estados[item] ?? item}</option>)}
          </select>
        </label>
        {!visiveis.length && <p>Nenhum registro encontrado.</p>}
        {visiveis.map(item => <details key={item.id}>
          <summary>{item.evento_codigo} · {estados[item.status_meta ?? item.status] ?? item.status} · {dataHora.format(new Date(item.criada_em))}</summary>
          {item.atendimento_id && <p>Atendimento {item.atendimento_id}</p>}
          <ul>{item.tentativas.map(t => <li key={t.numero}>Tentativa {t.numero} · {estados[t.status] ?? t.status}{t.detalhe && ' · ' + t.detalhe}</li>)}</ul>
        </details>)}
      </>}
  </section>
}

function CentralUnidade({ unidade, aba, setAba }: { unidade: Unidade; aba: Aba; setAba: (aba: Aba) => void }) {
  const escopo = { p_empresa: unidade.empresa_id, p_unidade: unidade.unidade_id }
  const [catalogo, setCatalogo] = useState<Catalogo | null>(null)
  const [erro, setErro] = useState('')
  const [reler, setReler] = useState(0)
  const [avancado, setAvancado] = useState<SecaoAvancada>('Automações')
  const [pedidoEdicao, setPedidoEdicao] = useState<string | null>(null)

  useEffect(() => {
    const abort = new AbortController()
    void supabase.rpc('mensageria_editor_producao', { ...escopo, p_acao: 'consultar', p_dados: {} })
      .abortSignal(abort.signal).then(({ data, error }) => {
        if (abort.signal.aborted) return
        if (error || !Array.isArray(data?.eventos) || !Array.isArray(data.tags) ||
            !Array.isArray(data.rascunhos) || !Array.isArray(data.modelos_sistema)) {
          setErro('Não foi possível carregar a Central desta unidade.')
          return
        }
        setErro('')
        setCatalogo(data)
      })
    return () => abort.abort()
  }, [unidade.empresa_id, unidade.unidade_id, reler])

  if (!catalogo) return <p role={erro ? 'alert' : 'status'}>{erro || 'Carregando mensagens…'}</p>
  if (aba === 'Histórico') return <Mensagens escopo={escopo} confirmacoes={false} />
  if (aba === 'Avançado') return <>
    <p className="msg-hint">Área do administrador: configuração técnica, integração com a Meta e consentimento de clientes. Não é necessária para o dia a dia.</p>
    <nav className="msg-tabs" aria-label="Seções avançadas">
      {secoesAvancadas.map(item => <button type="button" key={item} aria-pressed={avancado === item}
        className={avancado === item ? 'ativo' : ''} onClick={() => setAvancado(item)}>{item}</button>)}
    </nav>
    {avancado === 'Automações' && <AutomacoesProducao escopo={escopo} eventos={catalogo.eventos}
      tags={catalogo.tags} rascunhos={catalogo.rascunhos} publicacoes={catalogo.publicacoes_internas ?? {}}
      comercial={catalogo.envio_comercial_ativo} />}
    {avancado === 'Confirmações' && <Mensagens escopo={escopo} confirmacoes />}
    {avancado === 'Integrações' && <IntegracoesProducao escopo={escopo} editarModelo={codigoModelo => {
      setPedidoEdicao(codigoModelo)
      setAba('Mensagens')
    }} />}
  </>
  return <MensagensLigaDesliga escopo={escopo} eventos={catalogo.eventos} tags={catalogo.tags}
    rascunhos={catalogo.rascunhos} modelosSistema={catalogo.modelos_sistema} publicacoes={catalogo.publicacoes_internas ?? {}}
    publicacaoHabilitada={catalogo.publicacao_habilitada} pedidoEdicao={pedidoEdicao}
    onPedidoAtendido={() => setPedidoEdicao(null)} onAtualizar={() => setReler(r => r + 1)} />
}

export default function MensageriaProducao() {
  const [unidades, setUnidades] = useState<Unidade[] | null>(null)
  const [indice, setIndice] = useState(0)
  const [aba, setAba] = useState<Aba>('Mensagens')
  const [erro, setErro] = useState(false)
  useEffect(() => {
    const abort = new AbortController()
    void supabase.rpc('mensageria_editor_unidades_producao').abortSignal(abort.signal).then(({ data, error }) => {
      if (abort.signal.aborted) return
      if (error || !Array.isArray(data)) setErro(true)
      else setUnidades(data)
    })
    return () => abort.abort()
  }, [])
  const unidade = unidades?.[indice]
  return <section className="msg-central" aria-labelledby="msg-producao-titulo">
    <header className="msg-head"><h1 id="msg-producao-titulo">Mensageria</h1>
      {unidades && unidades.length > 1 && <label className="msg-label">Unidade
        <select className="msg-input" value={indice} onChange={e => setIndice(Number(e.target.value))}>
          {unidades.map((u, i) => <option key={u.empresa_id + u.unidade_id} value={i}>{u.nome}</option>)}
        </select>
      </label>}
    </header>
    {erro && <p role="alert">Não foi possível verificar o acesso à Central.</p>}
    {!erro && !unidades && <p role="status">Verificando acesso…</p>}
    {unidades?.length === 0 && <p role="status">Sua conta não tem acesso a nenhuma unidade da Central.</p>}
    {unidade && <>
      <nav className="msg-tabs" aria-label="Seções de Mensageria">
        {abas.map(item => <button type="button" key={item} aria-pressed={aba === item}
          className={aba === item ? 'ativo' : ''} onClick={() => setAba(item)}>{item}</button>)}
        <button type="button" className={'msg-engrenagem' + (aba === 'Avançado' ? ' ativo' : '')} aria-pressed={aba === 'Avançado'}
          aria-label="Avançado (administrador)" title="Avançado (administrador)"
          onClick={() => setAba(aba === 'Avançado' ? 'Mensagens' : 'Avançado')}>⚙</button>
      </nav>
      <CentralUnidade key={unidade.empresa_id + unidade.unidade_id} unidade={unidade} aba={aba} setAba={setAba} />
    </>}
  </section>
}
