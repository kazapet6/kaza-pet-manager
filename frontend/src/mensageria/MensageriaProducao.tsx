import { useEffect, useRef, useState } from 'react'
import { supabase } from '../lib/supabase'
import { extrairTags } from './motor'
import { AutomacoesProducao, IntegracoesProducao } from './AdministracaoProducao'
import { dataSimples, estadoSimples, nomeDaMensagem, opcoesDeFiltro, rotuloEstado, type EstadoSimples } from './historicoSimples'
import { MensagensLigaDesliga } from './MensagensLigaDesliga'
import { MENSAGENS_COM_CHAVE } from './chavesMensagens'
import { estadoDoTexto, type SubmissaoMeta } from './estadoDoTexto'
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
  status_meta: string | null; criada_em: string; tentativas: Tentativa[]
}

const modelosPacotesPropostos: Record<string, { nome: string; texto: string }> = {
  "PACOTE_ATIVADO": {
    "nome": "Pacote ativado",
    "texto": "Olá, {{NOME_TUTOR}}! 💚\n\nO pacote {{NOME_PACOTE}} de {{NOME_PET}} foi ativado com pagamento confirmado.\n\n📅 Início do ciclo: {{DATA_INICIO_CICLO}}.\n\nAgradecemos pela confiança!"
  },
  "PACOTE_RENOVADO": {
    "nome": "Pacote renovado",
    "texto": "Olá, {{NOME_TUTOR}}! 💚\n\nO pacote {{NOME_PACOTE}} de {{NOME_PET}} foi renovado com pagamento confirmado.\n\n📅 Início do novo ciclo: {{DATA_INICIO_CICLO}}.\n\nAgradecemos pela confiança!"
  },
  "ULTIMO_BANHO_PACOTE": {
    "nome": "Último banho do pacote",
    "texto": "Olá, {{NOME_TUTOR}}! 💚\n\nO último banho do pacote de {{NOME_PET}} foi concluído!\n\n📋 *Resumo do pacote*\n• Pacote: {{NOME_PACOTE}}\n• Banhos utilizados: {{BANHOS_UTILIZADOS}} de {{TOTAL_BANHOS_PACOTE}}\n• Banhos restantes: {{BANHOS_RESTANTES}}\n\nAgradecemos pela confiança!"
  }
}

const abas = ['Mensagens', 'Modelos e tags', 'Histórico', 'Avançado'] as const
type Aba = typeof abas[number]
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

export function HistoricoSimples({ registros, erro }: { registros: Registro[] | null; erro: boolean }) {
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
          <strong>{nomeDaMensagem(r.evento_codigo)}</strong> · {rotuloEstado(estado)} · {dataSimples(r.criada_em)}
          {estado === 'falhou' && <p className="msg-hint">Não foi entregue. Peça ajuda ao administrador.</p>}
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
  const visiveis = registros?.filter(item =>
    (!confirmacoes || ['NOVO_AGENDAMENTO', 'CONFIRMACAO_AGENDAMENTO', 'AGENDAMENTO_CONFIRMADO_WHATSAPP'].includes(item.evento_codigo)) &&
    (!filtro || (item.status_meta ?? item.status) === filtro))
  if (!confirmacoes) return <HistoricoSimples registros={registros} erro={erro} />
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
  const [codigo, setCodigo] = useState('')
  const [nome, setNome] = useState('')
  const [texto, setTexto] = useState('')
  const [versao, setVersao] = useState(0)
  const [erro, setErro] = useState('')
  const [aviso, setAviso] = useState('')
  const [salvando, setSalvando] = useState(false)
  const [reler, setReler] = useState(0)
  const [avancado, setAvancado] = useState<SecaoAvancada>('Automações')
  const [versoes, setVersoes] = useState<Rascunho[]>([])
  const [submissoes, setSubmissoes] = useState<SubmissaoMeta[] | null>(null)
  const campo = useRef<HTMLTextAreaElement>(null)
  const executar = (acao: string, dados: Record<string, unknown> = {}) =>
    supabase.rpc('mensageria_editor_producao', { ...escopo, p_acao: acao, p_dados: dados })

  function abrir(evento: Evento, dados: Catalogo) {
    const rascunho = dados.rascunhos.find(r => r.evento_codigo === evento.codigo)
    const modelo = dados.modelos_sistema.find(m => m.evento_codigo === evento.codigo)
    setCodigo(evento.codigo)
    const proposta = modelosPacotesPropostos[evento.codigo]
    setNome(rascunho?.nome ?? modelo?.modelo_nome ?? proposta?.nome ?? evento.label)
    setTexto(rascunho?.texto ?? modelo?.texto ?? proposta?.texto ?? '')
    setVersao(rascunho?.versao ?? 0)
    setVersoes([])
    setAviso('')
  }

  useEffect(() => {
    const abort = new AbortController()
    void executar('consultar').abortSignal(abort.signal).then(({ data, error }) => {
      if (abort.signal.aborted) return
      if (error || !Array.isArray(data?.eventos) || !Array.isArray(data.tags) ||
          !Array.isArray(data.rascunhos) || !Array.isArray(data.modelos_sistema)) {
        setErro('Não foi possível carregar a Central desta unidade.')
        return
      }
      setErro('')
      setCatalogo(data)
      const doDono = data.eventos.filter((item: Evento) => (MENSAGENS_COM_CHAVE as readonly string[]).includes(item.codigo))
      const evento = doDono.find((item: Evento) => item.codigo === codigo) ?? doDono[0] ?? data.eventos[0]
      if (evento) abrir(evento, data)
    })
    return () => abort.abort()
  }, [unidade.empresa_id, unidade.unidade_id, reler])

  useEffect(() => {
    const abort = new AbortController()
    void supabase.rpc('mensageria_modelos_meta_leitura', { ...escopo, p_acao: 'historico' })
      .abortSignal(abort.signal).then(({ data, error }) => {
        if (!abort.signal.aborted) setSubmissoes(!error && Array.isArray(data) ? data : null)
      })
    return () => abort.abort()
  }, [unidade.empresa_id, unidade.unidade_id, reler])

  if (!catalogo) return <p role={erro ? 'alert' : 'status'}>{erro || 'Carregando catálogo da unidade…'}</p>
  if (aba === 'Histórico') return <Mensagens escopo={escopo} confirmacoes={false} />
  if (aba === 'Mensagens') return <MensagensLigaDesliga escopo={escopo} eventos={catalogo.eventos}
    tags={catalogo.tags} rascunhos={catalogo.rascunhos} publicacoes={catalogo.publicacoes_internas ?? {}} />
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
      const escolhido = catalogo.eventos.find(e => e.codigo === codigoModelo)
      if (!escolhido) return
      abrir(escolhido, catalogo)
      setAba('Modelos e tags')
    }} />}
  </>

  const evento = catalogo.eventos.find(e => e.codigo === codigo)
  const tags = catalogo.tags.filter(tag => evento && tag.contextos.includes(evento.contexto))
  const tagsInvalidas = extrairTags(texto).filter(tag => !tags.some(t => t.codigo === tag))
  const previa = texto.replace(/{{\s*([^{}]*?)\s*}}/g, (_, tag: string) =>
    tags.find(t => t.codigo === tag.trim())?.exemplo ?? '[' + tag.trim() + ']')

  async function salvar() {
    if (!nome.trim() || salvando) return
    setSalvando(true)
    setErro('')
    setAviso('')
    try {
      const { data, error } = await executar('salvar_rascunho', {
        evento_codigo: codigo, nome: nome.trim(), texto, versao_esperada: versao,
      })
      if (error || !data) {
        setErro(error?.code === '40001' ? 'Outra edição foi salva. Copie suas alterações antes de recarregar a versão atual.' : 'Não foi possível salvar o rascunho.')
        return
      }
      setVersao(data.versao)
      setCatalogo(atual => atual && { ...atual, rascunhos: [...atual.rascunhos.filter(r => r.evento_codigo !== codigo), data] })
      setVersoes([])
      setAviso('Rascunho salvo na versão ' + data.versao + '.')
    } finally {
      setSalvando(false)
    }
  }

  async function consultarVersoes() {
    const selecionado = codigo
    setSalvando(true)
    setErro('')
    try {
      const { data, error } = await executar('historico_rascunhos', { evento_codigo: selecionado })
      if (error || !Array.isArray(data)) setErro('Não foi possível consultar as versões anteriores.')
      else setVersoes(data)
    } finally {
      setSalvando(false)
    }
  }

  function inserirTag(tag: Tag) {
    const inicio = campo.current?.selectionStart ?? texto.length
    const fim = campo.current?.selectionEnd ?? inicio
    const marcador = '{{' + tag.codigo + '}}'
    const novo = texto.slice(0, inicio) + marcador + texto.slice(fim)
    if (novo.length > 4096) return
    setTexto(novo)
    requestAnimationFrame(() => {
      campo.current?.focus()
      campo.current?.setSelectionRange(inicio + marcador.length, inicio + marcador.length)
    })
  }

  async function publicar() {
    setSalvando(true)
    setErro('')
    setAviso('')
    try {
      const { data, error } = await executar('publicar_internamente', {
        evento_codigo: codigo, versao_esperada: versao,
      })
      if (error || data?.estado !== 'publicacao_interna') {
        setErro(error?.code === '40001' ? 'O rascunho mudou. Recarregue antes de publicar.' : 'Revise o texto e as tags do rascunho salvo.')
        return
      }
      setCatalogo(atual => atual && { ...atual, publicacoes_internas: { ...atual.publicacoes_internas, [codigo]: versao } })
      setAviso('Versão publicada internamente. O envio comercial e a aprovação na Meta são independentes.')
    } finally {
      setSalvando(false)
    }
  }

  const rascunhoAtual = catalogo.rascunhos.find(r => r.evento_codigo === codigo)
  const publicada = catalogo.publicacoes_internas?.[codigo]
  const eventosDoDono = catalogo.eventos.filter(e => (MENSAGENS_COM_CHAVE as readonly string[]).includes(e.codigo))
  const situacaoTexto = estadoDoTexto({
    evento: codigo, temRascunho: Boolean(rascunhoAtual), versaoRascunho: rascunhoAtual?.versao ?? 0,
    versaoPublicada: publicada, submissoes,
  })
  return <>
    {erro && <p role="alert">{erro} <button type="button" onClick={() => setReler(r => r + 1)}>Recarregar</button></p>}
    {aviso && <p className="msg-save-status" role="status">{aviso}</p>}
    <div className="msg-workspace">
      <aside className="msg-sidebar">
        <label className="msg-label">Evento
          <select className="msg-input" value={codigo} disabled={salvando} onChange={e => {
            const proximo = catalogo.eventos.find(item => item.codigo === e.target.value)
            if (proximo) { setErro(''); abrir(proximo, catalogo) }
          }}><option value="" disabled>Selecione o evento</option>
            {eventosDoDono.map(item => <option key={item.codigo} value={item.codigo}>{item.label}</option>)}
          </select>
        </label>
        {evento?.descricao && <p>{evento.descricao}</p>}
        <p role="status" data-estado-texto={situacaoTexto.estado}><strong>{situacaoTexto.texto}</strong></p>
      </aside>
      <section className="msg-editor">
        <h2>Editar mensagem</h2>
        <p className="msg-hint">Escreva um texto informativo (utilidade), sem promoção, oferta ou propaganda. Textos promocionais podem fazer a Meta pausar o modelo. O texto novo só passa a valer depois de aprovado pela Meta.</p>
        <label className="msg-label">Texto
          <textarea className="msg-textarea" ref={campo} value={texto} maxLength={4096} onChange={e => setTexto(e.target.value)} disabled={salvando} />
        </label>
        <div className="msg-tags" aria-label="Tags disponíveis">
          {tags.map(tag => <button type="button" className="msg-tag" key={tag.codigo} disabled={salvando} onClick={() => inserirTag(tag)}>{tag.label}</button>)}
        </div>
        {tagsInvalidas.length > 0 && <p className="msg-issues">Tags incompatíveis com o evento: {tagsInvalidas.join(', ')}.</p>}
        <div className="msg-controls">
          <button className="msg-primary" type="button" disabled={!evento || !nome.trim() || salvando} onClick={() => void salvar()}>Salvar texto</button>
        </div>
        <details><summary>Avançado (administrador)</summary>
          <label className="msg-label">Nome interno <input className="msg-input" value={nome} maxLength={120} onChange={e => setNome(e.target.value)} disabled={salvando} /></label>
          {catalogo.publicacao_habilitada && rascunhoAtual && publicada !== versao &&
            <button className="msg-quiet" type="button" onClick={() => void publicar()}
              disabled={salvando || !texto.trim() || tagsInvalidas.length > 0 || rascunhoAtual.nome !== nome || rascunhoAtual.texto !== texto}>Publicar internamente</button>}
          {!catalogo.publicacao_habilitada && <p className="msg-hint">Publicação indisponível. Salvar um texto não altera o envio.</p>}
          {catalogo.historico_rascunhos_habilitado && Boolean(versao) &&
            <button className="msg-quiet" type="button" disabled={salvando} onClick={() => void consultarVersoes()}>Consultar versões</button>}
          {versoes.length > 0 && <ul>{versoes.map(v => <li key={v.versao}>
            <button className="msg-quiet" type="button" disabled={salvando} onClick={() => {
              setNome(v.nome); setTexto(v.texto); setAviso('Versão ' + v.versao + ' carregada. Salve para criar um novo rascunho.')
            }}>Usar versão {v.versao}</button>
          </li>)}</ul>}
        </details>
      </section>
      <aside className="msg-preview" aria-label="Prévia WhatsApp">
        <div className="msg-phone">
          <div className="msg-phone-top">WhatsApp <span>Exemplo</span></div>
          <p className="msg-bubble">{previa || 'Digite uma mensagem para visualizar.'}</p>
        </div>
      </aside>
    </div>
  </>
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
      </nav>
      <CentralUnidade key={unidade.empresa_id + unidade.unidade_id} unidade={unidade} aba={aba} setAba={setAba} />
    </>}
  </section>
}
