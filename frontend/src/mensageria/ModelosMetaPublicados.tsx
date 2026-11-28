import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'

type Escopo = { p_empresa: string; p_unidade: string }
type Registro = {
  id: string; nome: string; evento_codigo: string; versao: number; meta_id: string | null
  estados: { id: number; estado: string; observado_em: string }[]
}

export function ModelosMetaPublicados({ escopo, evento, versao }: {
  escopo: Escopo; evento: string; versao: number
}) {
  const [historico, setHistorico] = useState<Registro[] | null>(null)
  const [revisado, setRevisado] = useState(false)
  const [ocupado, setOcupado] = useState(false)
  const [aviso, setAviso] = useState('')
  async function carregar() {
    const { data, error } = await supabase.rpc('mensageria_modelos_meta_leitura', { ...escopo, p_acao: 'historico' })
    if (error || !Array.isArray(data)) {
      setHistorico(null)
      return
    }
    setHistorico(data)
  }
  useEffect(() => {
    const abort = new AbortController()
    void supabase.rpc('mensageria_modelos_meta_leitura', { ...escopo, p_acao: 'historico' }).abortSignal(abort.signal)
      .then(({ data, error }) => {
        if (!abort.signal.aborted && !error && Array.isArray(data)) setHistorico(data)
      })
    return () => abort.abort()
  }, [escopo.p_empresa, escopo.p_unidade])

  async function executar(acao: string, dados: object) {
    setOcupado(true)
    setAviso('')
    try {
      const { data, error } = await supabase.functions.invoke('mensageria-templates-meta', {
        body: { empresa: escopo.p_empresa, unidade: escopo.p_unidade, acao, ...dados },
      })
      if (error) setAviso('A operação não foi confirmada. Consulte o histórico antes de tentar novamente.')
      else if (data?.pendente) setAviso('A Meta ainda não retornou um resultado para esta submissão.')
      else setAviso('Estado atualizado na Central.')
      setRevisado(false)
      await carregar()
    } finally { setOcupado(false) }
  }
  if (!historico) return null
  const destaVersao = historico.some(v => v.evento_codigo === evento && v.versao === versao)
  return <section>
    <h3>Histórico de submissões à Meta</h3>
    {aviso && <p role="status">{aviso}</p>}
    {!destaVersao && <>
      <label className="msg-label"><span><input type="checkbox" checked={revisado} disabled={ocupado}
        onChange={e => setRevisado(e.target.checked)} /> Revisei a versão {versao} publicada neste editor</span></label>
      <button className="msg-quiet" type="button" disabled={!revisado || ocupado} onClick={() =>
        void executar('submeter_versao', { evento, versao, revisado: true })}>Submeter esta versão</button>
    </>}
    {historico.filter(v => v.evento_codigo === evento).map(v => <details key={v.id}>
      <summary>Versão {v.versao} · {v.estados[0]?.estado} · {v.meta_id ?? v.nome}</summary>
      <ol>{v.estados.map(e => <li key={e.id}>{e.estado} · {new Date(e.observado_em).toLocaleString('pt-BR', {
        timeZone: 'America/Sao_Paulo',
      })}</li>)}</ol>
      <button className="msg-quiet" type="button" disabled={ocupado} onClick={() =>
        void executar('sincronizar', { submissao: v.id })}>Atualizar estado na Meta</button>
    </details>)}
  </section>
}
