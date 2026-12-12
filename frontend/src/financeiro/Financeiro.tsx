import { useCallback, useEffect, useState } from 'react'
import { DespesasTela, DreTela } from './Despesas.tsx'
import { PilotoBloco } from './Piloto.tsx'
import { carregarFinanceiro, executarAcaoFinanceiro } from './clienteFinanceiro.ts'
import { FORMAS, ROTULO_FORMA, dataBR, destinoDaLinha, hojeSaoPaulo, moeda, periodoDe, periodoValido, rotuloDias, rotuloVence, ROTULO_BLOQUEIO, type Aviso, type Devedor, type DestinoLinha, type Periodo, type ResumoFinanceiro, type TipoPeriodo } from './periodos.ts'

const ABAS: [TipoPeriodo, string][] = [['hoje', 'Hoje'], ['semana', 'Semana'], ['mes', 'Este mês'], ['datas', 'Escolher datas']]

function VisaoGeral({ onAbrir }: { onAbrir: (destino: NonNullable<DestinoLinha>) => void }) {
  const [tipo, setTipo] = useState<TipoPeriodo>('mes')
  const [custom, setCustom] = useState<Periodo>(() => { const h = hojeSaoPaulo(); return { inicio: h, fim: h } })
  const [dados, setDados] = useState<ResumoFinanceiro | null>(null)
  const [erro, setErro] = useState('')
  const [carregando, setCarregando] = useState(false)
  const periodo = periodoDe(tipo, hojeSaoPaulo(), custom)
  const valido = periodoValido(periodo)

  const carregar = useCallback(async (p: Periodo) => {
    setCarregando(true); setErro('')
    try { setDados(await carregarFinanceiro(p)) } catch (e) { setDados(null); setErro(e instanceof Error ? e.message : 'Não foi possível carregar o financeiro.') } finally { setCarregando(false) }
  }, [])
  useEffect(() => { if (valido) void carregar({ inicio: periodo.inicio, fim: periodo.fim }) }, [valido, periodo.inicio, periodo.fim, carregar])

  const [perdao, setPerdao] = useState<Devedor | null>(null)
  const [motivo, setMotivo] = useState('')
  const [senha, setSenha] = useState('')
  const [chave, setChave] = useState('')
  const [msgAcao, setMsgAcao] = useState('')
  const [enviando, setEnviando] = useState(false)
  const [resolvendo, setResolvendo] = useState<Aviso | null>(null)
  const abrirPerdao = (d: Devedor) => { setPerdao(d); setMotivo(''); setSenha(''); setMsgAcao(''); setChave(crypto.randomUUID()) }
  const fecharPerdao = () => { setPerdao(null); setSenha('') }
  const confirmarPerdao = async () => {
    if (!perdao || enviando) return
    setEnviando(true); setMsgAcao('')
    try {
      const r = await executarAcaoFinanceiro({ acao: 'perdoar', tipo: perdao.origem, id: perdao.origem === 'pacote' ? perdao.ciclo_id ?? '' : perdao.atendimento_id ?? '', motivo, senha, chaveIdempotencia: chave })
      if (r.status === 'ok' || r.status === 'ja_registrado') { fecharPerdao(); await carregar(periodo) } else setMsgAcao(r.mensagem ?? 'Não foi possível perdoar.')
    } catch (e) { setMsgAcao(e instanceof Error ? e.message : 'Não foi possível perdoar.') } finally { setSenha(''); setEnviando(false) }
  }
  const acao = async (corpo: Parameters<typeof executarAcaoFinanceiro>[0]) => {
    setErro('')
    try { await executarAcaoFinanceiro(corpo); await carregar(periodo) } catch (e) { setErro(e instanceof Error ? e.message : 'Não foi possível concluir a ação.') }
  }
  const abrir = (l: Parameters<typeof destinoDaLinha>[0]) => { const d = destinoDaLinha(l); if (d) onAbrir(d) }
  return <div className="financeiro-page">
    <header className="financeiro-topo"><div><p className="servicos-kicker">Administrador</p><h1>Financeiro</h1><p>Os pagamentos continuam sendo registrados na Agenda. Aqui você acompanha, avisa e perdoa dívidas.</p></div>
      <nav className="financeiro-periodos" aria-label="Período">{ABAS.map(([id, rotulo]) => <button type="button" key={id} className={tipo === id ? 'ativa' : ''} onClick={() => setTipo(id)}>{rotulo}</button>)}</nav></header>
    {tipo === 'datas' && <div className="financeiro-datas"><label>De<input type="date" value={custom.inicio} onChange={e => setCustom({ ...custom, inicio: e.target.value })} /></label><label>Até<input type="date" value={custom.fim} onChange={e => setCustom({ ...custom, fim: e.target.value })} /></label></div>}
    <p className="financeiro-periodo-texto">{valido ? `Período: ${dataBR(periodo.inicio)} a ${dataBR(periodo.fim)}` : 'Escolha um período válido (até 1 ano).'}</p>
    {erro && <p className="financeiro-erro" role="alert">{erro} <button type="button" onClick={() => void carregar(periodo)}>Tentar de novo</button></p>}
    {carregando && !dados && <p>Carregando…</p>}
    {dados && <>
      <section className="financeiro-cartoes" aria-busy={carregando}>
        <div className="financeiro-cartao destaque"><span>Entrou no período</span><strong>{moeda(dados.entrou)}</strong></div>
        <div className="financeiro-cartao"><span>Pacotes</span><strong>{moeda(dados.pacotes)}</strong></div>
        <div className="financeiro-cartao"><span>Avulsos e adicionais</span><strong>{moeda(dados.avulsos)}</strong></div>
        <div className="financeiro-cartao alerta"><span>Está devendo</span><strong>{moeda(dados.devendo)}</strong><small>{dados.quantidadeDevedores} {dados.quantidadeDevedores === 1 ? 'cobrança vencida' : 'cobranças vencidas'} (hoje)</small></div>
        <div className="financeiro-cartao"><span>A vencer</span><strong>{moeda(dados.aVencerTotal)}</strong><small>{dados.quantidadeAVencer} {dados.quantidadeAVencer === 1 ? 'pacote' : 'pacotes'} ainda no prazo (não é dívida)</small></div>
      </section>
      <section className="financeiro-formas" aria-label="Total por forma de pagamento">{FORMAS.map(f => <div key={f}><span>{ROTULO_FORMA[f]}</span><strong>{moeda(dados.porForma[f] ?? 0)}</strong></div>)}</section>
      {dados.avisos.length > 0 && <section className="financeiro-bloco financeiro-avisos"><h2>Avisos dos clientes</h2>
        {dados.avisos.map(a => <div key={a.id} className="financeiro-aviso"><div><strong>{a.texto}</strong><small>{dataBR(a.criado_em.slice(0, 10))} · {moeda(a.valor_total)} · {a.dividas.length} {a.dividas.length === 1 ? 'dívida' : 'dívidas'} · cobrança automática pausada</small></div>
          <div><button type="button" onClick={() => void acao({ acao: 'retomar', avisoId: a.id })}>Retomar cobrança</button><button type="button" className="secundario" onClick={() => setResolvendo(a)}>Marcar como resolvido</button></div></div>)}
      </section>}
      <section className="financeiro-bloco"><h2>Quem está devendo</h2>
        {dados.devedores.length === 0 ? <p className="aviso-suave">Ninguém está devendo.</p> : <table><thead><tr><th>Cliente</th><th>Pet</th><th>O quê</th><th>Data</th><th>Há quanto tempo</th><th>Valor</th><th></th></tr></thead><tbody>
          {dados.devedores.map(d => <tr key={d.origem + d.id} className={destinoDaLinha(d) ? 'clicavel' : ''} onClick={() => abrir(d)}><td>{d.cliente ?? '—'}</td><td>{d.pet ?? '—'}</td><td>{d.descricao ?? '—'}{d.origem === 'pacote' && <em className="servico-etiqueta-adicional">Pacote</em>}</td><td>{dataBR(d.data_ref)}</td><td>{rotuloDias(d.dias)}</td><td>{moeda(d.saldo)}</td><td className="financeiro-acoes-linha" onClick={e => e.stopPropagation()}>{d.pausada && <em className="financeiro-pausada">Cobrança pausada</em>}{d.pausada && <button type="button" className="secundario" onClick={() => void acao({ acao: 'retomar', cicloId: d.ciclo_id ?? undefined, atendimentoId: d.atendimento_id ?? undefined })}>Retomar</button>}<button type="button" className="perigo" onClick={() => abrirPerdao(d)}>Perdoar dívida</button></td></tr>)}</tbody></table>}
      </section>
      {dados.cobrancaHoje && <section className="financeiro-bloco"><h2>Prévia da cobrança de hoje</h2>
        <p className="aviso-suave">Só mostra o que SERIA enviado hoje, entre {dados.cobrancaHoje.janela}. Nada é enviado por esta tela. {dados.cobrancaHoje.regraLigada ? 'Cobrança automática: LIGADA.' : 'Cobrança automática: desligada (nenhuma mensagem sai).'} {dados.cobrancaHoje.piloto ? `Modo piloto LIGADO: só clientes liberados (${dados.cobrancaHoje.liberados ?? 0}).` : 'Modo piloto desligado.'}</p>
        {dados.cobrancaHoje.bloqueio ? <p className="aviso-suave">{ROTULO_BLOQUEIO[dados.cobrancaHoje.bloqueio] ?? 'Hoje não se cobra.'}</p>
          : dados.cobrancaHoje.clientes.length === 0 && dados.cobrancaHoje.lembretes.length === 0 ? <p className="aviso-suave">Nenhuma mensagem seria enviada hoje.</p>
          : <table><thead><tr><th>Mensagem</th><th>Cliente</th><th>Quando vence</th><th>Valor</th></tr></thead><tbody>
            {dados.cobrancaHoje.clientes.map(c => <tr key={'c' + c.clienteId}><td>Cobrança diária ({c.quantidade} {c.quantidade === 1 ? 'pendência' : 'pendências'})</td><td>{c.cliente ?? '—'}</td><td>mais antiga: {dataBR(c.maisAntigo)}</td><td>{moeda(c.valor)}</td></tr>)}
            {dados.cobrancaHoje.lembretes.map(l => <tr key={l.tipo + l.clienteId + l.vencimento}><td>{l.tipo === 'lembrete' ? 'Lembrete (2 dias antes)' : 'Vence hoje'}</td><td>{l.cliente ?? '—'}</td><td>{dataBR(l.vencimento)}</td><td>{moeda(l.valor)}</td></tr>)}</tbody></table>}
      </section>}
      <PilotoBloco />
      <section className="financeiro-bloco"><h2>A vencer</h2>
        {dados.aVencer.length === 0 ? <p className="aviso-suave">Nenhum pacote a vencer.</p> : <table><thead><tr><th>Cliente</th><th>Pet</th><th>O quê</th><th>Vencimento</th><th>Prazo</th><th>Valor</th></tr></thead><tbody>
          {dados.aVencer.map(v => <tr key={v.id} className={destinoDaLinha({ origem: 'pacote', contrato_id: v.contrato_id, atendimento_id: null }) ? 'clicavel' : ''} onClick={() => abrir({ origem: 'pacote', contrato_id: v.contrato_id, atendimento_id: null })}><td>{v.cliente ?? '—'}</td><td>{v.pet ?? '—'}</td><td>{v.descricao ?? '—'}<em className="servico-etiqueta-adicional">Pacote</em></td><td>{dataBR(v.data_vencimento)}</td><td>{rotuloVence(v.dias_para_vencer)}</td><td>{moeda(v.valor)}</td></tr>)}</tbody></table>}
      </section>
      <section className="financeiro-bloco"><h2>Entradas</h2>
        {dados.entradas.length === 0 ? <p className="aviso-suave">Nenhuma entrada neste período.</p> : <table><thead><tr><th>Data</th><th>Cliente</th><th>Pet</th><th>O quê</th><th>Forma</th><th>Valor</th></tr></thead><tbody>
          {dados.entradas.map(e => <tr key={e.origem + e.id} className={destinoDaLinha(e) ? 'clicavel' : ''} onClick={() => abrir(e)}><td>{dataBR(e.dia)}</td><td>{e.cliente ?? '—'}</td><td>{e.pet ?? '—'}</td><td>{e.descricao ?? '—'}{e.origem === 'pacote' && <em className="servico-etiqueta-adicional">Pacote</em>}</td><td>{ROTULO_FORMA[e.forma as keyof typeof ROTULO_FORMA] ?? 'Outro'}</td><td>{moeda(e.valor)}</td></tr>)}</tbody></table>}
        {dados.entradas.length >= 500 && <p className="aviso-suave">Mostrando as 500 entradas mais recentes; os totais acima consideram todas.</p>}
      </section>
    </>}
    {resolvendo && <div className="financeiro-modal-fundo" role="dialog" aria-modal="true" aria-label="Resolver aviso"><div className="financeiro-modal">
      <h2>Resolver aviso</h2><p><strong>{resolvendo.texto}</strong><br />A cobrança automática desses débitos está pausada. O que fazer ao resolver?</p>
      <div className="financeiro-modal-botoes"><button type="button" className="secundario" onClick={() => setResolvendo(null)}>Cancelar</button>
        <button type="button" className="secundario" onClick={() => { const a = resolvendo; setResolvendo(null); void acao({ acao: 'resolver', avisoId: a.id, retomar: false }) }}>Resolver e manter pausada</button>
        <button type="button" onClick={() => { const a = resolvendo; setResolvendo(null); void acao({ acao: 'resolver', avisoId: a.id, retomar: true }) }}>Resolver e retomar cobrança</button></div>
    </div></div>}
    {perdao && <div className="financeiro-modal-fundo" role="dialog" aria-modal="true" aria-label="Perdoar dívida"><div className="financeiro-modal">
      <h2>Perdoar dívida</h2>
      <p><strong>{perdao.cliente ?? 'Cliente'}</strong> · {perdao.descricao ?? ''}<br />Valor que será perdoado: <strong>{moeda(perdao.saldo)}</strong></p>
      <p className="aviso-suave">A dívida sai de "Quem está devendo", a cobrança automática deixa de valer e o valor é registrado como perda. Isso não pode ser desfeito por esta tela.</p>
      <label>Motivo (obrigatório)<textarea value={motivo} onChange={e => setMotivo(e.target.value)} maxLength={500} rows={3} /></label>
      <label>Sua senha, para confirmar<input type="password" autoComplete="current-password" value={senha} onChange={e => setSenha(e.target.value)} /></label>
      {msgAcao && <p className="financeiro-erro" role="alert">{msgAcao}</p>}
      <div className="financeiro-modal-botoes"><button type="button" className="secundario" onClick={fecharPerdao} disabled={enviando}>Cancelar</button><button type="button" className="perigo" onClick={() => void confirmarPerdao()} disabled={enviando || motivo.trim().length < 5 || !senha}>{enviando ? 'Perdoando…' : 'Perdoar dívida'}</button></div>
    </div></div>}
  </div>
}

export default function Financeiro({ onAbrir }: { onAbrir: (destino: NonNullable<DestinoLinha>) => void }) {
  const [aba, setAba] = useState<'geral' | 'despesas' | 'dre'>('geral')
  return <>
    <nav className="financeiro-periodos financeiro-secoes" aria-label="Seções do financeiro">{([['geral', 'Visão geral'], ['despesas', 'Despesas'], ['dre', 'DRE']] as const).map(([id, rotulo]) => <button type="button" key={id} className={aba === id ? 'ativa' : ''} onClick={() => setAba(id)}>{rotulo}</button>)}</nav>
    {aba === 'geral' ? <VisaoGeral onAbrir={onAbrir} /> : aba === 'despesas' ? <DespesasTela /> : <DreTela />}
  </>
}
