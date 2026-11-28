import { ModelosMetaPublicados } from './ModelosMetaPublicados'
import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import { prepararCorpoMeta } from '../../../supabase/functions/_shared/whatsapp-eventos/templates'

import { modelosParaRevisao, montarSubmissaoModelo } from '../../../supabase/functions/_shared/whatsapp-eventos/modelosParaRevisao'

type Escopo = { p_empresa: string; p_unidade: string }
type Evento = { codigo: string; label: string; contexto: string }
type Tag = { codigo: string; contextos: string[] }
type Rascunho = { evento_codigo: string; texto: string; versao: number }
type Meta = { id: string; name: string; language: string; status: string }
type Regra = {
  evento_codigo: string; ativo: boolean; meta_template_id: string | null;
  meta_nome: string | null; meta_idioma: string | null; modo_confirmacao: string | null;
  antecedencia_minutos: number | null; hora_local: string | null; janela_inicio: string | null;
  janela_fim: string | null; servico_banho_id: string | null
}
type Config = { regras: Regra[]; servicos: { id: string; nome: string }[]; modelos_publicados: Rascunho[]; envio_habilitado: boolean }
type Cliente = { id: string; nome: string; final: string | null; estado: string }
const eventosConfiguraveis = ['COMPROVANTE_AGENDAMENTO', 'CONFIRMACAO_AGENDAMENTO', 'RESUMO_USO_PACOTE',
  'AGENDAMENTO_REMARCADO', 'AGENDAMENTO_CANCELADO']
const estadoTelefone: Record<string, string> = {
  autorizado: 'Autorizado', revogado: 'Revogado', telefone_invalido: 'Telefone inválido',
  telefone_coincidente: 'Telefone em outro cadastro', telefone_alterado: 'Telefone alterado',
  sem_evidencia: 'Sem evidência válida', sem_autorizacao: 'Sem autorização',
}

export function AutomacoesProducao({ escopo, eventos, tags, rascunhos, publicacoes, comercial }: {
  escopo: Escopo; eventos: Evento[]; tags: Tag[]; rascunhos: Rascunho[];
  publicacoes: Record<string, number>; comercial: boolean
}) {
  const [config, setConfig] = useState<Config | null>(null)
  const [selecionado, setSelecionado] = useState('')
  const [erro, setErro] = useState('')
  const [status, setStatus] = useState('')
  const [ocupado, setOcupado] = useState(false)
  const [ativacao, setAtivacao] = useState<boolean | null>(null)
  const [revisao, atualizar] = useState(0)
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
        if (error || !Array.isArray(data?.regras)) setErro('A configuração de novas automações ainda não está disponível.')
        else setConfig(data)
      })
    return () => abort.abort()
  }, [escopo.p_empresa, escopo.p_unidade, revisao])
  const evento = eventos.find(e => e.codigo === selecionado)
  const regra = config?.regras.find(r => r.evento_codigo === selecionado)
  const rascunho = config?.modelos_publicados?.find(r => r.evento_codigo === selecionado) ??
    rascunhos.find(r => r.evento_codigo === selecionado && r.versao === publicacoes[selecionado])
  const versao = rascunho?.versao
  let modelo: { corpo: string; tags: string[] } | undefined
  if (evento && rascunho) {
    try {
      modelo = prepararCorpoMeta(rascunho.texto, tags.filter(t => t.contextos.includes(evento.contexto)).map(t => t.codigo))
    } catch { /* O editor continua exibindo o texto original para correção. */ }
  }
  async function executar(acao: string, dados: object) {
    setOcupado(true)
    setErro('')
    setStatus('')
    try {
      const { error } = (acao === 'vincular' || acao === 'ativar')
        ? await supabase.functions.invoke('mensageria-templates-meta', {
          body: { empresa: escopo.p_empresa, unidade: escopo.p_unidade, acao,
            evento: selecionado, ...dados },
        })
        : await supabase.rpc('mensageria_admin_automacoes', {
        ...escopo, p_acao: acao, p_dados: { ...dados, evento: selecionado },
      })
      if (error) setErro('A configuração não foi aceita. Revise os campos e a publicação interna.')
      else {
        setStatus(acao === 'ativar' ? 'Automação ativada.' : acao === 'vincular' ? 'Template aprovado vinculado. O envio continua desativado.' : acao === 'desativar' ? 'Automação desativada.' : 'Configuração salva com o envio desativado.')
        atualizar(n => n + 1)
      }
    } finally { setOcupado(false) }
  }
  return <section className="msg-editor">
    <h2>Automações</h2>
    <p>{comercial ? 'O envio comercial existente está ativo.' : 'O envio comercial existente está inativo nesta unidade.'} Cobranças desativadas.</p>
    {erro && <p role="alert">{erro}</p>}
    {status && <p role="status">{status}</p>}
    {config && <>
      <label className="msg-label">Evento
        <select className="msg-input" value={selecionado} disabled={ocupado} onChange={e => setSelecionado(e.target.value)}>
          <option value="">Selecione</option>
          {eventos.filter(e => eventosConfiguraveis.includes(e.codigo)).map(e =>
            <option key={e.codigo} value={e.codigo}>{e.label}</option>)}
        </select>
      </label>
      {evento && <form key={selecionado + ':' + revisao} onSubmit={e => {
        e.preventDefault()
        const valores = new FormData(e.currentTarget)
        const dados = Object.fromEntries([...valores].map(([k, v]) => [k, v || null]))
        const botao = (e.nativeEvent as SubmitEvent).submitter
        if (botao instanceof HTMLButtonElement && botao.value === 'vincular') {
          void executar('vincular', { configuracao: dados, metaId: dados.meta_template_id, metaNome: dados.meta_nome, versao })
        } else void executar('salvar', { ...dados, versao })
      }}>
        <p>{regra?.ativo ? 'Ativa' : 'Desativada'}</p>
        {modelo && <details><summary>Conteúdo preparado para submissão na Meta</summary>
          <p className="msg-bubble">{modelo.corpo}</p>
          <ol>{modelo.tags.map((tag, i) => <li key={i}>{tag}</li>)}</ol>
        </details>}
        {!modelo && <p>Publique internamente um modelo válido em Modelos e tags para preparar o conteúdo.</p>}
        <fieldset className="msg-fields" disabled={!modelo || ocupado || regra?.ativo}>
          <label>Nome do template <input className="msg-input" name="meta_nome" pattern="[a-z0-9_]+" maxLength={128} required defaultValue={regra?.meta_nome ?? ''} /></label>
          <label>Idioma <input className="msg-input" name="meta_idioma" required defaultValue={regra?.meta_idioma ?? 'pt_BR'} /></label>
          <label>ID na Meta, se já cadastrado <input className="msg-input" name="meta_template_id" pattern="[0-9]+" defaultValue={regra?.meta_template_id ?? ''} /></label>
          <label>Início da janela <input className="msg-input" type="time" name="janela_inicio" required defaultValue={regra?.janela_inicio?.slice(0, 5) ?? '08:00'} /></label>
          <label>Fim da janela <input className="msg-input" type="time" name="janela_fim" required defaultValue={regra?.janela_fim?.slice(0, 5) ?? '19:00'} /></label>
          {selecionado === 'CONFIRMACAO_AGENDAMENTO' && <>
            <label>Momento da confirmação <select className="msg-input" name="modo_confirmacao" defaultValue={regra?.modo_confirmacao ?? 'imediata'}>
              <option value="imediata">No agendamento</option><option value="vespera">Na véspera</option>
              <option value="mesmo_dia">No mesmo dia</option><option value="antecedencia">Com antecedência</option>
            </select></label>
            <label>Horário em dias definidos <input className="msg-input" type="time" name="hora_local" defaultValue={regra?.hora_local?.slice(0, 5) ?? '09:00'} /></label>
            <label>Antecedência em minutos <input className="msg-input" name="antecedencia_minutos" type="number" min={1} max={10080} defaultValue={regra?.antecedencia_minutos ?? 120} /></label>
          </>}
          {selecionado === 'RESUMO_USO_PACOTE' && <label>Serviço de banho
            <select className="msg-input" name="servico_banho_id" required defaultValue={regra?.servico_banho_id ?? ''}>
              <option value="">Selecione</option>
              {config.servicos.map(s => <option value={s.id} key={s.id}>{s.nome}</option>)}
            </select>
          </label>}
          <button type="submit" className="msg-primary">Salvar configuração</button>
          {ativacao !== null && selecionado !== 'CONFIRMACAO_AGENDAMENTO' &&
            <button type="submit" value="vincular" className="msg-quiet" formNoValidate>Verificar aprovação e vincular</button>}
        </fieldset>
        {modelo && versao && selecionado !== 'CONFIRMACAO_AGENDAMENTO' &&
          <ModelosMetaPublicados key={selecionado + ':' + versao} escopo={escopo} evento={selecionado} versao={versao} />}
        {regra?.ativo && <button type="button" className="msg-quiet" disabled={ocupado} onClick={() => void executar('desativar', {})}>Desativar</button>}
        {ativacao && regra?.meta_template_id && !regra.ativo && modelo && versao &&
          selecionado !== 'CONFIRMACAO_AGENDAMENTO' && <button type="button" className="msg-primary"
          disabled={ocupado} onClick={() => void executar('ativar', {
            metaId: regra.meta_template_id, metaNome: regra.meta_nome, versao,
          })}>Ativar automação</button>}
        {!ativacao && <p>Ativação disponível após a validação do envio desta automação.</p>}
      </form>}
    </>}
  </section>
}

export function IntegracoesProducao({ escopo, editarModelo }: { escopo: Escopo; editarModelo: (evento: string, texto: string) => void }) {
  const [templates, setTemplates] = useState<Meta[]>([])
  const [nomeModelo, setNomeModelo] = useState('')
  const [revisado, setRevisado] = useState(false)
  const [envioMeta, setEnvioMeta] = useState(false)
  const [resultadoMeta, setResultadoMeta] = useState('')
  const candidato = modelosParaRevisao.find(m => m.nome === nomeModelo)
  const payload = nomeModelo && montarSubmissaoModelo(nomeModelo)
  const [proxima, setProxima] = useState<string | null>(null)
  const [carregado, setCarregado] = useState(false)
  const [metaErro, setMetaErro] = useState(false)
  const [metaCarregando, setMetaCarregando] = useState(false)
  const [clientes, setClientes] = useState<Cliente[] | null>(null)
  const [revisao, setRevisao] = useState(true)
  const [busca, setBusca] = useState('')
  const [selecionado, setSelecionado] = useState<Cliente | null>(null)
  const [status, setStatus] = useState('')
  const [ocupado, setOcupado] = useState(false)

  async function consultarMeta(pagina?: string) {
    setMetaCarregando(true)
    setMetaErro(false)
    try {
      const { data, error } = await supabase.functions.invoke('mensageria-templates-meta', {
        body: { empresa: escopo.p_empresa, unidade: escopo.p_unidade, pagina },
      })
      if (error || !Array.isArray(data?.templates)) setMetaErro(true)
      else {
        setTemplates(anteriores => pagina ? [...anteriores, ...data.templates] : data.templates)
        setProxima(data.proxima)
        setCarregado(true)
      }
    } finally { setMetaCarregando(false) }
  }

  async function submeterMeta() {
    if (!candidato || !revisado || envioMeta) return
    setEnvioMeta(true)
    setResultadoMeta('')
    try {
      const { data, error } = await supabase.functions.invoke('mensageria-templates-meta', {
        body: { empresa: escopo.p_empresa, unidade: escopo.p_unidade,
          acao: 'submeter', revisado: true, nome: candidato.nome },
      })
      const template = data?.template as Meta | undefined
      if (error || !template?.id || !template.status) {
        setResultadoMeta('A submissão não pôde ser confirmada. Consulte a conta oficial antes de tentar novamente.')
        return
      }
      setTemplates(outros => [...outros.filter(t => t.id !== template.id), template])
      setRevisado(false)
      setResultadoMeta(data.existente ? 'Já cadastrado na Meta: ' + template.status : 'Enviado para análise da Meta: ' + template.status)
    } catch {
      setResultadoMeta('A submissão não pôde ser confirmada. Consulte a conta oficial antes de tentar novamente.')
    } finally {
      setEnvioMeta(false)
    }
  }

  async function consultarClientes() {
    setOcupado(true)
    setStatus('')
    setSelecionado(null)
    try {
      const { data, error } = await supabase.rpc('mensageria_admin_automacoes', {
        ...escopo, p_acao: 'clientes', p_dados: { busca },
      })
      if (error || !Array.isArray(data)) setStatus('Não foi possível consultar os cadastros desta unidade.')
      else setClientes(data)
    } finally { setOcupado(false) }
  }

  async function registrar(form: HTMLFormElement) {
    if (!selecionado) return
    const valores = new FormData(form)
    const data = new Date(String(valores.get('obtido_em')))
    if (Number.isNaN(data.valueOf()) || data.getTime() > Date.now()) {
      setStatus('Informe a data e a hora da decisão de consentimento.')
      return
    }
    setOcupado(true)
    setStatus('')
    try {
      const permitido = valores.get('decisao') === 'autorizar'
      const { data: registro, error } = await supabase.rpc('mensageria_admin_automacoes', {
        ...escopo, p_acao: 'consentimento', p_dados: {
          cliente: selecionado.id, permitido, origem: valores.get('origem'),
          referencia: valores.get('referencia'), obtido_em: data.toISOString(),
        },
      })
      if (error || !registro?.ok) setStatus('A decisão não foi registrada. Revise o telefone, a evidência e a data.')
      else {
        await consultarClientes()
        setStatus(permitido ? 'Autorização registrada.' : 'Revogação registrada.')
      }
    } finally { setOcupado(false) }
  }

  const visiveis = clientes?.filter(c => !revisao || ['telefone_invalido', 'telefone_coincidente', 'telefone_alterado'].includes(c.estado))
  return <section className="msg-editor">
    <h2>Templates na Meta</h2>
    <button className="msg-quiet" disabled={metaCarregando} type="button" onClick={() => void consultarMeta()}>Consultar conta oficial</button>
    {metaErro && <p role="alert">A conta Meta não pôde ser consultada.</p>}
    {carregado && !templates.length && <p>Nenhum template encontrado.</p>}
    <ul>{templates.map(t => <li key={t.id}>{t.name} · {t.language} · {t.status} · ID {t.id}</li>)}</ul>
    {proxima && <button className="msg-quiet" disabled={metaCarregando} type="button" onClick={() => void consultarMeta(proxima)}>Carregar próxima página</button>}
    <h3>Modelos para revisão</h3>
    <label className="msg-label">Modelo preparado
      <select className="msg-input" value={nomeModelo} disabled={envioMeta} onChange={e => {
        setNomeModelo(e.target.value)
        setRevisado(false)
        setResultadoMeta('')
      }}>
        <option value="">Selecione</option>
        {modelosParaRevisao.map(m => <option value={m.nome} key={m.nome}>{m.rotulo}</option>)}
      </select>
    </label>
    {candidato && payload && <>
      <p>{payload.name} · pt_BR · Utilidade</p>
      <p className="msg-bubble">{candidato.texto}</p>
      <details><summary>Parâmetros e exemplos que serão enviados à Meta</summary>
        <p>{payload.components[0].text}</p>
        <ol>{payload.components[0].example.body_text[0].map((v, i) => <li key={i}>{v}</li>)}</ol>
      </details>
      <button type="button" className="msg-quiet" disabled={envioMeta} onClick={() => editarModelo(candidato.evento, candidato.texto)}>Abrir no editor interno</button>
      <label className="msg-label"><span><input type="checkbox" checked={revisado} disabled={envioMeta}
        onChange={e => setRevisado(e.target.checked)} /> Revisei o texto e autorizo a submissão deste modelo à Meta</span></label>
      <button className="msg-primary" type="button" disabled={!revisado || envioMeta} onClick={() => void submeterMeta()}>
        Submeter à Meta
      </button>
    </>}
    {resultadoMeta && <p role="status">{resultadoMeta}</p>}
    <h2>Consentimento dos clientes</h2>
    <form onSubmit={e => { e.preventDefault(); void consultarClientes() }}>
      <label className="msg-label">Buscar pelo nome <input className="msg-input" value={busca} maxLength={100} onChange={e => setBusca(e.target.value)} /></label>
      <button className="msg-quiet" type="submit" disabled={ocupado}>Consultar cadastros</button>
    </form>
    <label className="msg-label"><span><input type="checkbox" checked={revisao} onChange={e => setRevisao(e.target.checked)} /> Apenas telefones que precisam de revisão</span></label>
    {status && <p role="status">{status}</p>}
    {visiveis && <p>{visiveis.length} cadastro(s) neste resultado.</p>}
    <ul>{visiveis?.map(c => <li key={c.id}><button type="button" className="msg-quiet" disabled={ocupado} onClick={() => setSelecionado(c)}>
      {c.nome} · {estadoTelefone[c.estado] ?? c.estado}{c.final && ' · final ' + c.final}
    </button></li>)}</ul>
    {selecionado && <form key={selecionado.id} onSubmit={e => { e.preventDefault(); void registrar(e.currentTarget) }}>
      <h3>{selecionado.nome}</h3>
      <fieldset disabled={ocupado}>
        <label className="msg-label">Decisão <select className="msg-input" name="decisao" required defaultValue="">
          <option value="">Selecione</option><option value="revogar">Revogar</option>
          <option value="autorizar" disabled={['telefone_invalido', 'telefone_coincidente'].includes(selecionado.estado)}>Autorizar</option>
        </select></label>
        <label className="msg-label">Origem <select className="msg-input" name="origem" required>
          <option value="whatsapp">WhatsApp</option><option value="presencial">Presencial</option>
          <option value="contrato">Contrato</option><option value="formulario">Formulário</option>
        </select></label>
        <label className="msg-label">Referência da evidência <input className="msg-input" name="referencia" minLength={5} maxLength={250} required /></label>
        <label className="msg-label">Data e hora da decisão <input className="msg-input" name="obtido_em" type="datetime-local" required /></label>
        <button className="msg-primary" type="submit">Registrar decisão</button>
      </fieldset>
    </form>}
  </section>
}
