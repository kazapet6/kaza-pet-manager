import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import { prepararCorpoMeta } from '../../../supabase/functions/_shared/whatsapp-eventos/templates'
import { MENSAGENS_COM_CHAVE, pedidoDeConfirmacao, situacaoDaChave, type RegraChave, type SituacaoChave } from './chavesMensagens'

type Escopo = { p_empresa: string; p_unidade: string }
type Evento = { codigo: string; label: string; contexto: string }
type Tag = { codigo: string; contextos: string[] }
type Rascunho = { evento_codigo: string; texto: string; versao: number }
type Regra = RegraChave & { evento_codigo: string }
type Config = { regras: Regra[]; modelos_publicados: Rascunho[] }

export type ItemChave = { codigo: string; nome: string; situacao: SituacaoChave }

export function ListaChaves({ itens, ocupado, aviso, erro, onAlternar }: {
  itens: ItemChave[]; ocupado: boolean; aviso: string; erro: string; onAlternar: (item: ItemChave) => void
}) {
  return <section className="msg-editor">
    <h2>Mensagens automáticas</h2>
    <p className="msg-hint">Use texto informativo (utilidade): avisos sobre agendamento, pacote e atendimento. Não use promoções, ofertas ou propaganda, senão a Meta pode pausar o modelo.</p>
    {erro && <p role="alert">{erro}</p>}
    {aviso && <p role="status">{aviso}</p>}
    <ul style={{ listStyle: 'none', padding: 0, display: 'grid', gap: 12 }}>
      {itens.map(item => <li key={item.codigo} style={{ display: 'flex', alignItems: 'center', gap: 12, justifyContent: 'space-between' }}>
        <span><strong>{item.nome}</strong><br /><small>{item.situacao.texto}</small></span>
        <button type="button" role="switch" aria-checked={item.situacao.estado === 'ligada'}
          aria-label={item.nome}
          className={item.situacao.estado === 'ligada' ? 'msg-primary' : 'msg-quiet'}
          disabled={ocupado || !(item.situacao.podeLigar || item.situacao.podeDesligar)}
          onClick={() => onAlternar(item)}>{item.situacao.estado === 'ligada' ? 'Ligada' : 'Desligada'}</button>
      </li>)}
    </ul>
  </section>
}

export function MensagensLigaDesliga({ escopo, eventos, tags, rascunhos, publicacoes }: {
  escopo: Escopo; eventos: Evento[]; tags: Tag[]; rascunhos: Rascunho[]; publicacoes: Record<string, number>
}) {
  const [config, setConfig] = useState<Config | null>(null)
  const [ativacao, setAtivacao] = useState<boolean | null>(null)
  const [erro, setErro] = useState('')
  const [aviso, setAviso] = useState('')
  const [ocupado, setOcupado] = useState(false)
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
        if (error || !Array.isArray(data?.regras)) setErro('Não foi possível carregar as mensagens desta unidade.')
        else setConfig(data)
      })
    return () => abort.abort()
  }, [escopo.p_empresa, escopo.p_unidade, revisao])

  const publicado = (codigo: string) => config?.modelos_publicados?.find(r => r.evento_codigo === codigo) ??
    rascunhos.find(r => r.evento_codigo === codigo && r.versao === publicacoes[codigo])

  const itens: ItemChave[] = MENSAGENS_COM_CHAVE.flatMap(codigo => {
    const evento = eventos.find(e => e.codigo === codigo)
    if (!evento || !config) return []
    const rascunho = publicado(codigo)
    let modeloValido = false
    if (rascunho) {
      try {
        prepararCorpoMeta(rascunho.texto, tags.filter(t => t.contextos.includes(evento.contexto)).map(t => t.codigo))
        modeloValido = true
      } catch { /* texto inválido: a chave não liga */ }
    }
    const regra = config.regras.find(r => r.evento_codigo === codigo)
    return [{ codigo, nome: evento.label, situacao: situacaoDaChave({
      codigo, regra, versaoPublicada: rascunho?.versao, modeloValido, ativacaoHabilitada: ativacao,
    }) }]
  })

  async function alternar(item: ItemChave) {
    const ligar = item.situacao.podeLigar
    if (ocupado || !window.confirm(pedidoDeConfirmacao(item.nome, ligar))) return
    const regra = config?.regras.find(r => r.evento_codigo === item.codigo)
    const versao = publicado(item.codigo)?.versao
    setOcupado(true); setErro(''); setAviso('')
    try {
      const { error } = ligar
        ? await supabase.functions.invoke('mensageria-templates-meta', { body: {
          empresa: escopo.p_empresa, unidade: escopo.p_unidade, acao: 'ativar', evento: item.codigo,
          metaId: regra?.meta_template_id, metaNome: regra?.meta_nome, versao,
        } })
        : await supabase.rpc('mensageria_admin_automacoes', {
          ...escopo, p_acao: 'desativar', p_dados: { evento: item.codigo },
        })
      if (error) setErro('Não foi possível alterar. Nada foi mudado. Peça ajuda ao administrador.')
      else { setAviso(ligar ? 'Mensagem ligada.' : 'Mensagem desligada.'); atualizar(n => n + 1) }
    } finally { setOcupado(false) }
  }

  if (!config) return <p role={erro ? 'alert' : 'status'}>{erro || 'Carregando mensagens…'}</p>
  return <ListaChaves itens={itens} ocupado={ocupado} aviso={aviso} erro={erro} onAlternar={item => void alternar(item)} />
}
