import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import { BOTOES_RAPIDOS_COBRANCA, EVENTOS_META_EDITORIAIS, prepararRevisaoMeta, versaoPublicada } from './modelosMetaEditorial'

type Escopo = { p_empresa: string; p_unidade: string }
type Registro = {
  id: string; nome: string; evento_codigo: string; versao: number; meta_id: string | null
  estados: { id: number; estado: string; observado_em: string }[]
}
type Revisao = ReturnType<typeof prepararRevisaoMeta>
type Props = { escopo: Escopo; evento?: string; versao?: number; editarModelo?: (evento: string) => void; botoes?: readonly string[] | null }

// Compatível com a chamada existente em Automações e com a aba Integrações.
// Integrações: <ModelosMetaPublicados escopo={escopo} />
export function ModelosMetaPublicados(props: Props) {
  const { escopo, evento, versao } = props
  return <ListaEditorial key={`${escopo.p_empresa}:${escopo.p_unidade}:${evento ?? 'lista'}:${versao ?? 'ultima'}`} {...props} />
}

function ListaEditorial({ escopo, evento, versao, editarModelo, botoes }: Props) {
  const [selecionado, setSelecionado] = useState<string>(evento ?? EVENTOS_META_EDITORIAIS[0].codigo)
  const [recarga, setRecarga] = useState(0)
  const [consulta, setConsulta] = useState<{ chave: string; revisao: Revisao | null; erro: string } | null>(null)
  const [historico, setHistorico] = useState<Registro[] | null>(null)
  const [ocupado, setOcupado] = useState(false)
  const chave = `${selecionado}:${versao ?? 'ultima'}:${recarga}`
  const permitido = EVENTOS_META_EDITORIAIS.some(e => e.codigo === selecionado)

  useEffect(() => {
    const abort = new AbortController()
    if (!permitido) return () => abort.abort()
    async function carregar() {
      try {
        const { data, error } = await supabase.rpc('mensageria_editor_producao', {
          ...escopo, p_acao: 'consultar', p_dados: {},
        }).abortSignal(abort.signal)
        if (abort.signal.aborted) return
        if (error) throw new Error('CONSULTA_EDITOR_FALHOU')
        const ultima = versaoPublicada(data, selecionado)
        if (!ultima || (versao !== undefined && versao !== ultima)) {
          setConsulta({ chave, revisao: null, erro: 'Publique a versão atual no editor interno antes de submetê-la.' })
          return
        }
        const { data: modelo, error: erroModelo } = await supabase.rpc('mensageria_modelos_meta_leitura', {
          ...escopo, p_acao: 'modelo', p_dados: { evento: selecionado, versao: ultima },
        }).abortSignal(abort.signal)
        if (abort.signal.aborted) return
        if (erroModelo) throw new Error('CONSULTA_MODELO_FALHOU')
        const revisao = prepararRevisaoMeta(modelo, selecionado, ultima)
        const { data: registros, error: erroHistorico } = await supabase.rpc('mensageria_modelos_meta_leitura', {
          ...escopo, p_acao: 'historico',
        }).abortSignal(abort.signal)
        if (abort.signal.aborted) return
        if (erroHistorico || !Array.isArray(registros)) throw new Error('HISTORICO_INDISPONIVEL')
        setHistorico(registros)
        setConsulta({ chave, revisao, erro: '' })
      } catch {
        if (!abort.signal.aborted) setConsulta({ chave, revisao: null, erro: 'Não foi possível conferir a publicação, os parâmetros ou o histórico. Atualize antes de submeter.' })
      }
    }
    void carregar()
    return () => abort.abort()
  }, [escopo.p_empresa, escopo.p_unidade, selecionado, versao, recarga, chave, permitido])

  if (!permitido) return null
  const atual = consulta?.chave === chave ? consulta : null
  const botoesDoEvento = botoes === undefined ? BOTOES_RAPIDOS_COBRANCA[selecionado] ?? [] : botoes
  return <section>
    <h3>Modelos para revisão</h3>
    {!evento && <label className="msg-label">Modelo publicado
      <select className="msg-input" value={selecionado} disabled={ocupado} onChange={e => { setSelecionado(e.target.value); setRecarga(n => n + 1) }}>
        {EVENTOS_META_EDITORIAIS.map(e => <option key={e.codigo} value={e.codigo}>{e.nome}</option>)}
      </select>
    </label>}
    <button className="msg-quiet" type="button" disabled={ocupado} onClick={() => setRecarga(n => n + 1)}>Atualizar versões publicadas</button>
    {editarModelo && <button className="msg-quiet" type="button" disabled={ocupado} onClick={() => editarModelo(selecionado)}>Abrir no editor interno</button>}
    {!atual && <p role="status">Consultando a versão publicada no Supabase…</p>}
    {atual?.erro && <p role="alert">{atual.erro}</p>}
    {atual?.revisao && historico && <RevisarVersao key={`${chave}:${atual.revisao.modelo.id}`} escopo={escopo}
      revisao={atual.revisao} historico={historico} setHistorico={setHistorico} setOcupadoPai={setOcupado}
      recarregar={() => setRecarga(n => n + 1)} botoes={botoesDoEvento} />}
  </section>
}

function RevisarVersao({ escopo, revisao, historico, setHistorico, setOcupadoPai, recarregar, botoes }: {
  escopo: Escopo; revisao: Revisao; historico: Registro[]; setHistorico: (v: Registro[]) => void
  setOcupadoPai: (v: boolean) => void; recarregar: () => void; botoes?: readonly string[] | null
}) {
  const { modelo, corpo, parametros, nomeMeta } = revisao
  const [revisado, setRevisado] = useState(false)
  const [ocupado, setOcupado] = useState(false)
  const [aviso, setAviso] = useState('')
  const [bloqueado, setBloqueado] = useState(false)
  const destaVersao = historico.some(v => v.evento_codigo === modelo.evento && v.versao === modelo.versao)
  async function executar(acao: 'submeter_versao' | 'sincronizar', submissao?: string) {
    if (ocupado || bloqueado || (acao === 'submeter_versao' && (!revisado || destaVersao || botoes === null))) return
    setOcupado(true); setOcupadoPai(true); setAviso(''); setRevisado(false)
    try {
      if (acao === 'submeter_versao') {
        const { data, error } = await supabase.rpc('mensageria_editor_producao', { ...escopo, p_acao: 'consultar', p_dados: {} })
        if (error || versaoPublicada(data, modelo.evento) !== modelo.versao) {
          setAviso('A versão publicada mudou ou não pôde ser conferida. Atualize e revise novamente.'); setBloqueado(true); return
        }
      }
      const { data, error } = await supabase.functions.invoke('mensageria-templates-meta', {
        body: { empresa: escopo.p_empresa, unidade: escopo.p_unidade, acao,
          ...(acao === 'submeter_versao' ? { evento: modelo.evento, versao: modelo.versao, revisado: true, ...(botoes?.length ? { botoes } : {}) } : { submissao }) },
      })
      if (error) { setAviso('Operação não confirmada. Atualize o histórico antes de tentar novamente.'); setBloqueado(true) }
      else if (data?.pendente) setAviso('A Meta ainda não retornou um resultado para esta submissão.')
      else setAviso('Estado atualizado na Central.')
      const { data: registros, error: falha } = await supabase.rpc('mensageria_modelos_meta_leitura', { ...escopo, p_acao: 'historico' })
      if (!falha && Array.isArray(registros)) setHistorico(registros)
      else { setBloqueado(true); setAviso('Histórico indisponível. Atualize antes de executar outra operação.') }
    } catch { setBloqueado(true); setAviso('Operação não confirmada. Atualize e consulte o histórico.') }
    finally { setOcupado(false); setOcupadoPai(false) }
  }
  return <div>
    <p><strong>Publicação interna · versão {modelo.versao}</strong> · pt_BR · Utilidade</p>
    <p style={{ overflowWrap: 'anywhere' }}>{nomeMeta}</p>
    <div style={{ whiteSpace: 'pre-wrap', background: '#d8f3d7', color: '#20382a', borderRadius: 12, padding: 14 }}>{modelo.texto}</div>
    <details><summary>Corpo e parâmetros que serão enviados à Meta</summary>
      <div style={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>{corpo}</div>
      <ol>{parametros.map((p, i) => <li key={i}>{p.tag} — exemplo: {p.exemplo}</li>)}</ol>
    </details>
    {aviso && <p role="status">{aviso}</p>}
    {!destaVersao && <>
      {botoes === null && <p role="alert">Preencha a quantidade exigida de botões rápidos antes de submeter este modelo.</p>}
      <label className="msg-label"><span><input type="checkbox" checked={revisado} disabled={ocupado || bloqueado}
        onChange={e => setRevisado(e.target.checked)} /> Revisei o texto e autorizo a submissão da versão {modelo.versao} à Meta</span></label>
      <button className="msg-quiet" type="button" disabled={!revisado || ocupado || bloqueado || botoes === null}
        onClick={() => void executar('submeter_versao')}>Submeter esta versão à Meta</button>
    </>}
    {bloqueado && <button className="msg-quiet" type="button" disabled={ocupado} onClick={recarregar}>Atualizar histórico e versão</button>}
    <h3>Histórico de submissões à Meta</h3>
    {historico.filter(v => v.evento_codigo === modelo.evento).map(v => <details key={v.id}>
      <summary>Versão {v.versao} · {v.estados[0]?.estado} · {v.meta_id ?? v.nome}</summary>
      <ol>{v.estados.map(e => <li key={e.id}>{e.estado} · {new Date(e.observado_em).toLocaleString('pt-BR', {
        timeZone: 'America/Sao_Paulo',
      })}</li>)}</ol>
      <button className="msg-quiet" type="button" disabled={ocupado || bloqueado} onClick={() => void executar('sincronizar', v.id)}>Atualizar estado na Meta</button>
    </details>)}
  </div>
}
