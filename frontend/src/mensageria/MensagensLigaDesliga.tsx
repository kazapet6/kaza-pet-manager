import { useEffect, useRef, useState } from 'react'
import { supabase } from '../lib/supabase'
import Modal from '../components/ui/Modal'
import { prepararCorpoMeta } from '../../../supabase/functions/_shared/whatsapp-eventos/templates'
import { extrairTags } from './motor'
import { MENSAGENS_COM_CHAVE, pedidoDeConfirmacao, situacaoDaChave, type RegraChave, type SituacaoChave } from './chavesMensagens'
import { avisoDoCartao, estadoDoTexto, type SubmissaoMeta } from './estadoDoTexto'
import { previaComExemplos } from './previaTexto'
import { CONFIRMACAO_FIXA, previaConfirmacaoFixa } from './confirmacaoFixa'
import { BOTOES_RAPIDOS_COBRANCA } from './modelosMetaEditorial'
import './MensagensGrade.css'

// Etapa 1 (padrão): somente leitura. A Etapa 2 libera chaves e Salvar texto ao construir com VITE_MENSAGERIA_ETAPA2=true.
export const SOMENTE_LEITURA_PADRAO = import.meta.env.VITE_MENSAGERIA_ETAPA2 !== 'true'

type Escopo = { p_empresa: string; p_unidade: string }
type Evento = { codigo: string; label: string; contexto: string }
type Tag = { codigo: string; label: string; contextos: string[]; exemplo: string | null }
type Rascunho = { evento_codigo: string; nome: string; texto: string; versao: number }
type ModeloSistema = { evento_codigo: string; modelo_nome: string; texto: string }
type Regra = RegraChave & { evento_codigo: string }
type Config = { regras: Regra[]; modelos_publicados: { evento_codigo: string; texto: string; versao: number }[] }

export type Cartao = {
  codigo: string; nome: string; situacao: SituacaoChave; previa: string; aviso: string | null
  botoes?: readonly string[]; controle?: string
  // Texto fixo (só leitura, sem Editar): etiqueta e botões do modelo aprovado na Meta.
  fixo?: { etiqueta: string; botoes: readonly string[] }
}

export function CartaoMensagem({ cartao, ocupado, somenteLeitura, onAlternar, onEditar }: {
  cartao: Cartao; ocupado: boolean; somenteLeitura: boolean; onAlternar: () => void; onEditar: () => void
}) {
  const ligada = cartao.situacao.estado === 'ligada'
  const bloqueada = !cartao.situacao.podeLigar && !cartao.situacao.podeDesligar
  const semChave = Boolean(cartao.situacao.semChave)
  return <article className={'msg-cartao' + (bloqueada ? ' bloqueado' : '')} aria-label={cartao.nome}>
    <header className="msg-cartao-topo">
      <strong>{cartao.nome}</strong>
      {semChave
        ? <span className="msg-selo">{cartao.controle ?? 'Administrador'}</span>
        : <button type="button" role="switch" aria-checked={ligada} aria-label={'Chave: ' + cartao.nome}
          title={somenteLeitura ? 'Somente leitura nesta etapa' : undefined}
          className={'msg-chave' + (ligada ? ' ligada' : '')} disabled={ocupado || bloqueada || somenteLeitura} onClick={onAlternar}>
          {ligada ? 'Ligada' : 'Desligada'}
        </button>}
    </header>
    {bloqueada
      ? <p className="msg-cartao-motivo">🔒 {cartao.situacao.texto}</p>
      : <p className="msg-cartao-estado">{cartao.situacao.texto}</p>}
    <div className="msg-cartao-previa" aria-label="Prévia no WhatsApp">
      <p className="msg-bubble">{cartao.previa || 'Sem texto cadastrado ainda.'}</p>
      {(cartao.fixo || cartao.botoes?.length) && <div className="msg-botoes-modelo" aria-label="Botões da mensagem">
        {(cartao.fixo?.botoes ?? cartao.botoes ?? []).map(b => <span key={b} className="msg-botao-modelo">{b}</span>)}
      </div>}
    </div>
    {cartao.fixo && <p className="msg-cartao-fixo">🔒 {cartao.fixo.etiqueta}</p>}
    {cartao.aviso && <p className="msg-cartao-aviso" role="status">⏳ {cartao.aviso}</p>}
    {!cartao.fixo && <footer><button type="button" className="msg-quiet" onClick={onEditar}>Editar</button></footer>}
  </article>
}

export function GradeCartoes({ cartoes, ocupado, somenteLeitura, aviso, erro, onAlternar, onEditar }: {
  cartoes: Cartao[]; ocupado: boolean; somenteLeitura: boolean; aviso: string; erro: string
  onAlternar: (cartao: Cartao) => void; onEditar: (cartao: Cartao) => void
}) {
  return <section className="msg-grade-tela">
    <p className="msg-aviso-fixo">ℹ️ Use texto informativo, sem promoção: a Meta pode pausar mensagens com propaganda.</p>
    {somenteLeitura && <p className="msg-aviso-leitura" role="status">🔒 Modo leitura: as chaves e o Salvar texto estão travados por enquanto. Nada é alterado e nenhum cliente é afetado.</p>}
    {erro && <p role="alert">{erro}</p>}
    {aviso && <p role="status">{aviso}</p>}
    <div className="msg-grade">
      {cartoes.map(c => <CartaoMensagem key={c.codigo} cartao={c} ocupado={ocupado} somenteLeitura={somenteLeitura}
        onAlternar={() => onAlternar(c)} onEditar={() => onEditar(c)} />)}
    </div>
  </section>
}

function JanelaEdicao({ escopo, evento, tags, rascunho, textoInicial, publicada, publicacaoHabilitada, somenteLeitura, aviso, onFechar, onSalvo }: {
  escopo: Escopo; evento: Evento; tags: Tag[]; rascunho?: Rascunho; textoInicial: string; publicada?: number
  publicacaoHabilitada: boolean; somenteLeitura: boolean; aviso: string | null; onFechar: () => void; onSalvo: (publicado: boolean) => void
}) {
  const [texto, setTexto] = useState(textoInicial)
  const [nome, setNome] = useState(rascunho?.nome ?? evento.label)
  const [versao, setVersao] = useState(rascunho?.versao ?? 0)
  const [erro, setErro] = useState('')
  const [info, setInfo] = useState('')
  const [salvando, setSalvando] = useState(false)
  const [versoes, setVersoes] = useState<Rascunho[]>([])
  const campo = useRef<HTMLTextAreaElement>(null)
  const executar = (acao: string, dados: Record<string, unknown>) =>
    supabase.rpc('mensageria_editor_producao', { ...escopo, p_acao: acao, p_dados: dados })
  const tagsDoEvento = tags.filter(t => t.contextos.includes(evento.contexto))
  const invalidas = extrairTags(texto).filter(t => !tagsDoEvento.some(x => x.codigo === t))
  const alterado = texto !== textoInicial

  function fechar() {
    if (alterado && !window.confirm('Descartar as alterações deste texto?')) return
    onFechar()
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
  async function salvar() {
    if (somenteLeitura || !nome.trim() || !texto.trim() || invalidas.length || salvando) return
    setSalvando(true); setErro(''); setInfo('')
    try {
      const { data, error } = await executar('salvar_rascunho', {
        evento_codigo: evento.codigo, nome: nome.trim(), texto, versao_esperada: versao,
      })
      if (error || !data) {
        setErro(error?.code === '40001' ? 'Outra edição foi salva. Copie suas alterações antes de recarregar.' : 'Não foi possível salvar o texto.')
        return
      }
      setVersao(data.versao)
      // Salvar já publica internamente (o envio à Meta continua com o administrador).
      if (publicacaoHabilitada) {
        const { data: pub, error: erroPub } = await executar('publicar_internamente', {
          evento_codigo: evento.codigo, versao_esperada: data.versao,
        })
        if (erroPub || pub?.estado !== 'publicacao_interna') {
          setErro('O texto foi salvo, mas não foi publicado. Revise as etiquetas ou peça ajuda ao administrador.')
          onSalvo(false)
          return
        }
      }
      onSalvo(true)
    } finally { setSalvando(false) }
  }
  async function publicar() {
    if (somenteLeitura) return
    setSalvando(true); setErro(''); setInfo('')
    try {
      const { data, error } = await executar('publicar_internamente', { evento_codigo: evento.codigo, versao_esperada: versao })
      if (error || data?.estado !== 'publicacao_interna') setErro('Revise o texto e as etiquetas do texto salvo.')
      else { setInfo('Texto publicado internamente. A aprovação na Meta é feita pelo administrador.'); onSalvo(false) }
    } finally { setSalvando(false) }
  }
  async function consultarVersoes() {
    setSalvando(true); setErro('')
    try {
      const { data, error } = await executar('historico_rascunhos', { evento_codigo: evento.codigo })
      if (error || !Array.isArray(data)) setErro('Não foi possível consultar as versões anteriores.')
      else setVersoes(data)
    } finally { setSalvando(false) }
  }

  return <Modal aberto titulo={'Editar: ' + evento.label} onClose={fechar} maxWidth="1000px">
    {somenteLeitura && <p className="msg-aviso-leitura" role="status">🔒 Modo leitura: você pode ver e testar a prévia, mas Salvar texto está travado por enquanto.</p>}
    {aviso && <p className="msg-cartao-aviso" role="status">⏳ {aviso}</p>}
    {erro && <p role="alert">{erro}</p>}
    {info && <p role="status">{info}</p>}
    <div className="msg-janela">
      <div>
        <p className="msg-hint">Texto informativo, sem promoção, oferta ou propaganda. O texto novo só passa a valer depois de aprovado pela Meta.</p>
        <label className="msg-label">Texto da mensagem
          <textarea className="msg-textarea" ref={campo} value={texto} maxLength={4096} disabled={salvando}
            onChange={e => setTexto(e.target.value)} />
        </label>
        <div className="msg-tags" aria-label="Etiquetas disponíveis">
          {tagsDoEvento.map(t => <button type="button" className="msg-tag" key={t.codigo} disabled={salvando}
            onClick={() => inserirTag(t)}>{t.label}</button>)}
        </div>
        {invalidas.length > 0 && <p className="msg-issues">Etiquetas que não servem para esta mensagem: {invalidas.join(', ')}.</p>}
        <div className="msg-controls">
          <button type="button" className="msg-primary" disabled={somenteLeitura || salvando || !texto.trim() || invalidas.length > 0}
            onClick={() => void salvar()}>Salvar texto</button>
          <button type="button" className="msg-quiet" disabled={salvando} onClick={fechar}>Cancelar</button>
        </div>
        <details><summary>Avançado (administrador)</summary>
          <label className="msg-label">Nome interno <input className="msg-input" value={nome} maxLength={120} disabled={salvando} onChange={e => setNome(e.target.value)} /></label>
          {publicacaoHabilitada && rascunho && publicada !== versao &&
            <button type="button" className="msg-quiet" disabled={somenteLeitura || salvando || alterado || invalidas.length > 0} onClick={() => void publicar()}>Publicar internamente</button>}
          {Boolean(versao) && <button type="button" className="msg-quiet" disabled={salvando} onClick={() => void consultarVersoes()}>Consultar versões</button>}
          {versoes.length > 0 && <ul>{versoes.map(v => <li key={v.versao}>
            <button type="button" className="msg-quiet" disabled={salvando} onClick={() => { setNome(v.nome); setTexto(v.texto) }}>Usar versão {v.versao}</button>
          </li>)}</ul>}
        </details>
      </div>
      <aside className="msg-phone" aria-label="Prévia no WhatsApp">
        <div className="msg-phone-top">WhatsApp <span>Exemplo</span></div>
        <p className="msg-bubble">{previaComExemplos(texto, tagsDoEvento) || 'Digite uma mensagem para visualizar.'}</p>
      </aside>
    </div>
  </Modal>
}

export function MensagensLigaDesliga({ escopo, eventos, tags, rascunhos, modelosSistema, publicacoes, publicacaoHabilitada, pedidoEdicao, onPedidoAtendido, onAtualizar, somenteLeitura = SOMENTE_LEITURA_PADRAO }: {
  escopo: Escopo; eventos: Evento[]; tags: Tag[]; rascunhos: Rascunho[]; modelosSistema: ModeloSistema[]
  publicacoes: Record<string, number>; publicacaoHabilitada: boolean
  pedidoEdicao?: string | null; onPedidoAtendido?: () => void; onAtualizar: () => void; somenteLeitura?: boolean
}) {
  const [config, setConfig] = useState<Config | null>(null)
  const [ativacao, setAtivacao] = useState<boolean | null>(null)
  const [submissoes, setSubmissoes] = useState<SubmissaoMeta[] | null>(null)
  const [erro, setErro] = useState('')
  const [aviso, setAviso] = useState('')
  const [ocupado, setOcupado] = useState(false)
  const [revisao, atualizar] = useState(0)
  const [editando, setEditando] = useState<string | null>(null)

  useEffect(() => {
    if (pedidoEdicao) { setEditando(pedidoEdicao); onPedidoAtendido?.() }
  }, [pedidoEdicao])

  useEffect(() => {
    const abort = new AbortController()
    void supabase.functions.invoke('mensageria-templates-meta', { body: {
      empresa: escopo.p_empresa, unidade: escopo.p_unidade, acao: 'status_ativacao',
    }}).then(({ data, error }) => {
      if (!abort.signal.aborted && !error && typeof data?.habilitada === 'boolean') setAtivacao(data.habilitada)
    })
    void supabase.rpc('mensageria_admin_automacoes', { ...escopo, p_acao: 'consultar' }).abortSignal(abort.signal)
      .then(({ data, error }) => {
        if (abort.signal.aborted) return
        if (error || !Array.isArray(data?.regras)) setErro('Não foi possível carregar as mensagens desta unidade.')
        else setConfig(data)
      })
    return () => abort.abort()
  }, [escopo.p_empresa, escopo.p_unidade, revisao])

  useEffect(() => {
    const abort = new AbortController()
    void supabase.rpc('mensageria_modelos_meta_leitura', { ...escopo, p_acao: 'historico' })
      .abortSignal(abort.signal).then(({ data, error }) => {
        if (!abort.signal.aborted) setSubmissoes(!error && Array.isArray(data) ? data : null)
      })
    return () => abort.abort()
  }, [escopo.p_empresa, escopo.p_unidade, rascunhos])

  const publicado = (codigo: string) => config?.modelos_publicados?.find(r => r.evento_codigo === codigo) ??
    rascunhos.find(r => r.evento_codigo === codigo && r.versao === publicacoes[codigo])

  const textoAtual = (codigo: string) =>
    rascunhos.find(r => r.evento_codigo === codigo)?.texto ?? modelosSistema.find(m => m.evento_codigo === codigo)?.texto ?? ''
  const avisoPendente = (codigo: string) => {
    const r = rascunhos.find(x => x.evento_codigo === codigo)
    const regra = config?.regras.find(x => x.evento_codigo === codigo)
    // Há texto antigo em uso só se a mensagem está ligada com um modelo vinculado.
    const emUso = Boolean(regra?.ativo && regra.meta_template_id)
    return avisoDoCartao(estadoDoTexto({
      evento: codigo, temRascunho: Boolean(r), versaoRascunho: r?.versao ?? 0, versaoPublicada: publicacoes[codigo], submissoes,
    }).estado, emUso)
  }

  const cartoes: Cartao[] = MENSAGENS_COM_CHAVE.flatMap((codigo): Cartao[] => {
    const evento = eventos.find(e => e.codigo === codigo)
    if (!evento || !config) return []
    const rascunho = publicado(codigo)
    const tagsDoEvento = tags.filter(t => t.contextos.includes(evento.contexto))
    let modeloValido = false
    if (rascunho) {
      try { prepararCorpoMeta(rascunho.texto, tagsDoEvento.map(t => t.codigo)); modeloValido = true } catch { /* texto inválido: não liga */ }
    }
    const regra = config.regras.find(r => r.evento_codigo === codigo)
    if (codigo === 'CONFIRMACAO_AGENDAMENTO') {
      return [{
        codigo, nome: 'Solicitação de confirmação',
        situacao: situacaoDaChave({ codigo, regra, versaoPublicada: rascunho?.versao, modeloValido, ativacaoHabilitada: ativacao }),
        previa: previaConfirmacaoFixa(), aviso: null, fixo: { etiqueta: CONFIRMACAO_FIXA.etiqueta, botoes: CONFIRMACAO_FIXA.botoes },
      }]
    }
    return [{
      codigo, nome: evento.label,
      situacao: situacaoDaChave({ codigo, regra, versaoPublicada: rascunho?.versao, modeloValido, ativacaoHabilitada: ativacao }),
      previa: previaComExemplos(textoAtual(codigo), tagsDoEvento), aviso: avisoPendente(codigo),
    }]
  })

  const cobrancas: Cartao[] = [
    'COBRANCA_PACOTE_LEMBRETE', 'COBRANCA_PACOTE_VENCIMENTO',
    'COBRANCA_DIVIDA_DIARIA', 'COBRANCA_RESPOSTA_RECEBIDA',
  ].flatMap((codigo): Cartao[] => {
    const evento = eventos.find(e => e.codigo === codigo)
    if (!evento || !config) return []
    const regra = config.regras.find(r => r.evento_codigo === codigo)
    const ativo = regra?.ativo === true
    const situacao: SituacaoChave = {
      estado: 'administrador', podeLigar: false, podeDesligar: false, semChave: true,
      texto: ativo
        ? 'Ativada. O controle fica em Financeiro > Cobrança automática.'
        : 'Desativada. O controle fica em Financeiro > Cobrança automática.',
    }
    const tagsDoEvento = tags.filter(t => t.contextos.includes(evento.contexto))
    return [{
      codigo, nome: evento.label, situacao, controle: 'Financeiro',
      previa: previaComExemplos(textoAtual(codigo), tagsDoEvento), aviso: avisoPendente(codigo),
      botoes: BOTOES_RAPIDOS_COBRANCA[codigo] ?? [],
    }]
  })
  cartoes.push(...cobrancas)

  async function alternar(cartao: Cartao) {
    const ligar = cartao.situacao.podeLigar
    if (somenteLeitura || ocupado || !window.confirm(pedidoDeConfirmacao(cartao.nome, ligar))) return
    const regra = config?.regras.find(r => r.evento_codigo === cartao.codigo)
    const versao = publicado(cartao.codigo)?.versao
    setOcupado(true); setErro(''); setAviso('')
    try {
      const { error } = ligar
        ? await supabase.functions.invoke('mensageria-templates-meta', { body: {
          empresa: escopo.p_empresa, unidade: escopo.p_unidade, acao: 'ativar', evento: cartao.codigo,
          metaId: regra?.meta_template_id, metaNome: regra?.meta_nome, versao,
        } })
        : await supabase.rpc('mensageria_admin_automacoes', {
          ...escopo, p_acao: 'desativar', p_dados: { evento: cartao.codigo },
        })
      if (error) setErro('Não foi possível alterar. Nada foi mudado. Peça ajuda ao administrador.')
      else { setAviso(ligar ? 'Mensagem ligada.' : 'Mensagem desligada.'); atualizar(n => n + 1) }
    } finally { setOcupado(false) }
  }

  if (!config) return <p role={erro ? 'alert' : 'status'}>{erro || 'Carregando mensagens…'}</p>
  const evento = eventos.find(e => e.codigo === editando)
  return <>
    <GradeCartoes cartoes={cartoes} ocupado={ocupado} somenteLeitura={somenteLeitura} aviso={aviso} erro={erro}
      onAlternar={c => void alternar(c)} onEditar={c => setEditando(c.codigo)} />
    {evento && <JanelaEdicao key={evento.codigo} escopo={escopo} evento={evento} tags={tags}
      rascunho={rascunhos.find(r => r.evento_codigo === evento.codigo)} textoInicial={textoAtual(evento.codigo)}
      publicada={publicacoes[evento.codigo]} publicacaoHabilitada={publicacaoHabilitada} somenteLeitura={somenteLeitura} aviso={avisoPendente(evento.codigo)}
      onFechar={() => setEditando(null)}
      onSalvo={publicado => {
        onAtualizar()
        if (!publicado) return
        setAviso('Texto salvo e publicado. O administrador envia para aprovação da Meta; até lá o texto antigo continua sendo enviado.')
        setEditando(null)
      }} />}
  </>
}
