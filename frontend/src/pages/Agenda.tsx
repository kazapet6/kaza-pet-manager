import { useCallback, useEffect, useRef, useState } from 'react'
import NovoAgendamentoModal from '../agenda/NovoAgendamentoModal.tsx'
import RemarcarAtendimentoModal from '../agenda/RemarcarAtendimentoModal.tsx'
import GradeAgenda from '../agenda/GradeAgenda.tsx'
import '../agenda/AcoesAtendimento.css'
import type { ContextoGrade, Expediente } from '../agenda/gradeTemporal.ts'
import { carregarBlocosEstabelecimento } from '../data/funcionamentoAgenda.ts'
import { obterAcaoRapidaAtendimento } from '../agenda/acaoRapidaAtendimento.ts'
import Button from '../components/ui/Button.tsx'
import Modal from '../components/ui/Modal.tsx'
import { carregarAgendaDiaria } from '../data/agendaDiaria.ts'
import { supabase } from '../lib/supabase.ts'
import { alterarStatusAtendimento, previaPuloBanho } from '../statusAtendimento/clienteSupabase.ts'
import { diaDaSemana, formatarDiaMes, textoPreviaPulo } from '../remarcacao/puloDiaEscolhido.ts'
import ObservacoesAtendimentoModal from '../observacoesAtendimento/ObservacoesAtendimentoModal.tsx'
import EditarFormaPrevista from '../conclusaoAtendimento/EditarFormaPrevista.tsx'
import FinanceiroPacotePainel from '../agenda/FinanceiroPacotePainel.tsx'
import ConclusaoAtendimentoModal from '../conclusaoAtendimento/ConclusaoAtendimentoModal.tsx'
import { podeAbrirConclusao } from '../conclusaoAtendimento/contrato.ts'
import { executarDadosConclusao } from '../conclusaoAtendimento/clienteSupabase.ts'
import { FORMAS_PAGAMENTO, dataEfetivaValida, hojeFinanceiro, type FormaPagamento } from '../conclusaoAtendimento/contrato.ts'
import { financeiroDaResposta, textoFinanceiro } from '../agenda/financeiroAtendimento.ts'
import { statusAtendimento, type AcaoExcepcionalAtendimento, type AlterarStatusIntent, type AlterarStatusResposta, type PreviaPulo, type StatusOperacionalEditavel } from '../statusAtendimento/contrato.ts'
import { opcoesStatusOperacional, podeEditarStatus, podeExecutarAcaoExcepcional, rotuloStatusAtendimento } from '../statusAtendimento/politica.ts'
import { ROTULOS_PROCEDIMENTOS } from '../../../supabase/functions/_shared/motor/procedimentos.ts'
import type {
  AgendaDiariaAtendimento,
  AgendaDiariaResultado,
} from '../types/AgendaDiaria.ts'

export default function Agenda({ onVerContrato, alvo = null, onAlvoConsumido }: { onVerContrato: (contratoId: string) => void; alvo?: { id: string; data: string } | null; onAlvoConsumido?: () => void }) {
  const [data, setData] = useState('')
  const [visao, setVisao] = useState<'cards' | 'grade'>('cards')
  const [agenda, setAgenda] = useState<AgendaDiariaResultado | null>(null)
  const [carregando, setCarregando] = useState(true)
  const [erro, setErro] = useState<string | null>(null)
  const [detalhe, setDetalhe] = useState<AgendaDiariaAtendimento | null>(null)
  const [blocos, setBlocos] = useState<Expediente[]>([])
  const [contextoNovo, setContextoNovo] = useState<ContextoGrade>({})
  const detalheConsulta = useRef(0)
  const [novoAberto, setNovoAberto] = useState(false)
  const [remarcando, setRemarcando] = useState<AgendaDiariaAtendimento | null>(null)
  const [adicionando, setAdicionando] = useState<AgendaDiariaAtendimento | null>(null)
  const [concluindo, setConcluindo] = useState<AgendaDiariaAtendimento | null>(null)
  const [sucesso, setSucesso] = useState<string | null>(null)
  const [aviso, setAviso] = useState<string | null>(null)
  const [acaoRapidaAtualizandoId, setAcaoRapidaAtualizandoId] = useState<string | null>(null)
  const [agora, setAgora] = useState(() => new Date())
  const requisicao = useRef(0)
  const ultimaAgenda = useRef<AgendaDiariaResultado | null>(null)
  const alvoTratado = useRef('')
  const acaoRapidaEmAndamento = useRef<string | null>(null)

  const carregar = useCallback(async (dataDesejada?: string) => {
    const atual = ++requisicao.current
    setCarregando(true); setErro(null); setDetalhe(null)
    try {
      const [resultado, expediente] = await Promise.all([carregarAgendaDiaria(supabase, dataDesejada), carregarBlocosEstabelecimento()])
      if (atual !== requisicao.current) return
      setBlocos(expediente); setAgenda(resultado); setData(resultado.dataOperacional); ultimaAgenda.current = resultado
      return true
    } catch (error) {
      if (atual !== requisicao.current) return
      setErro(mensagemErro(error))
      return false
    } finally {
      if (atual === requisicao.current) setCarregando(false)
    }
  }, [])

  useEffect(() => { void carregar() }, [carregar])
  // Abrir um agendamento vindo de outra tela (ex.: crédito do contrato): vai para a data e abre o detalhe.
  useEffect(() => {
    if (!alvo || alvoTratado.current === alvo.id + alvo.data) return
    alvoTratado.current = alvo.id + alvo.data
    void (async () => {
      const ok = await carregar(alvo.data)
      onAlvoConsumido?.()
      if (!ok || !ultimaAgenda.current) return
      const item = encontrarAtendimento(ultimaAgenda.current, alvo.id)
      if (!item) setAviso('Não encontramos este agendamento na Agenda desta data.')
      else if (item.status === 'cancelado') setAviso('Este agendamento foi cancelado.')
      else void abrirDetalhe(item)
    })()
  }, [alvo, carregar, onAlvoConsumido])
  useEffect(() => {
    const intervalo = window.setInterval(() => setAgora(new Date()), 60_000)
    return () => window.clearInterval(intervalo)
  }, [])
  function mudarData(novaData: string) { if (novaData) void carregar(novaData) }
  function abrirNovo(contexto: ContextoGrade = {}) { setContextoNovo(contexto); setNovoAberto(true) }
  async function abrirDetalhe(item: AgendaDiariaAtendimento) {
    const consulta = ++detalheConsulta.current
    setDetalhe(item)
    // O painel financeiro do pacote já consulta o ciclo e os adicionais em conjunto.
    if (item.vinculoContrato && (item.status === 'agendado' || item.status === 'confirmado')) return
    try {
      const resposta = await executarDadosConclusao({ operacao: 'carregar', atendimentoId: item.id })
      if (consulta === detalheConsulta.current) setDetalhe(atual => atual?.id === item.id ? { ...atual, financeiro: financeiroDaResposta(resposta) } : atual)
    } catch { /* O detalhe permanece acessível quando o financeiro está indisponível. */ }
  }
  async function concluirNovoAgendamento(dataConfirmada: string, origem?: 'contrato' | 'contrato_pendente') {
    if (origem) {
      setNovoAberto(false)
      setSucesso(origem === 'contrato' ? 'Contrato vendido e atendimentos criados com sucesso.' : 'Contrato registrado. Confira a preparação dos atendimentos.')
      try {
        if (!await carregar(dataConfirmada)) setAviso('Contrato registrado, mas a agenda não foi atualizada. Atualize a agenda antes de criar outro atendimento.')
      } catch {
        setAviso('Contrato registrado, mas a agenda não foi atualizada. Atualize a agenda antes de criar outro atendimento.')
      }
      return
    }
    setNovoAberto(false)
    setData(dataConfirmada)
    setSucesso('Agendamento confirmado com sucesso.')
    setAviso(null)
    if (await carregar(dataConfirmada) === false) {
      setAviso('O agendamento foi gravado. Atualize a Agenda da data selecionada para vê-lo.')
    }
  }
  async function concluirRemarcacao(dataConfirmada: string) {
    const atualizada = await carregar(dataConfirmada)
    if (!atualizada) throw new Error('Agenda nao atualizada apos remarcacao.')
    setRemarcando(null); setSucesso('Atendimento remarcado com sucesso.')
  }
  async function concluirAdicionais(dataConfirmada: string) {
    const atualizada = await carregar(dataConfirmada)
    if (!atualizada) throw new Error('Agenda nao atualizada apos os adicionais.')
    setAdicionando(null); setSucesso('Adicionais do atendimento atualizados.')
  }
  async function executarAcaoStatus(atendimento: AgendaDiariaAtendimento, alteracao: StatusOperacionalEditavel | AcaoExcepcionalAtendimento, atualizarDetalhe = true, statusEsperado = atendimento.status): Promise<AlterarStatusResposta> {
    if (!statusAtendimento(statusEsperado)) return { status: 'invalido', codigo: 'TRANSICAO_INVALIDA', mensagem: 'Status desconhecido.' }
    const base = { atendimentoId: atendimento.id, statusEsperado }
    const intencao: AlterarStatusIntent = alteracao === 'cancelar' || alteracao === 'registrar_falta'
      ? { ...base, acao: alteracao }
      : { ...base, novoStatus: alteracao }
    const resposta = await alterarStatusAtendimento(intencao)
    if (resposta.status === 'atualizado' && resposta.renovacaoPendente) {
      setAviso('Atendimento concluído. A renovação automática ficou pendente de conferência.')
    }
    if (resposta.status === 'atualizado' || resposta.status === 'conflito') {
      const atualizada = await carregarAgendaDiaria(supabase, atendimento.dataOperacional)
      setAgenda(atualizada); setData(atualizada.dataOperacional)
      if (atualizarDetalhe) setDetalhe(encontrarAtendimento(atualizada, atendimento.id))
    }
    return resposta
  }
  async function executarAcaoRapida(atendimento: AgendaDiariaAtendimento) {
    const acao = obterAcaoRapidaAtendimento(atendimento)
    if (!acao || acaoRapidaEmAndamento.current) return
    if (acao.novoStatus === 'concluido' && podeAbrirConclusao(atendimento.status)) { setConcluindo(atendimento); return }
    acaoRapidaEmAndamento.current = atendimento.id
    setAcaoRapidaAtualizandoId(atendimento.id); setAviso(null); setSucesso(null)
    try {
      const resposta = await executarAcaoStatus(atendimento, acao.novoStatus, false)
      if (resposta.status === 'conflito') setAviso('Não foi possível alterar o status porque a disponibilidade operacional mudou.')
      else if (resposta.status === 'invalido') setAviso(resposta.mensagem)
      else setSucesso(`Atendimento atualizado: ${acao.rotulo}.`)
    } catch {
      setAviso('Não foi possível atualizar o atendimento. Tente novamente.')
    } finally {
      acaoRapidaEmAndamento.current = null; setAcaoRapidaAtualizandoId(null)
    }
  }

  async function pularBanho(atendimento: AgendaDiariaAtendimento, motivo: string, senha?: string, escolha?: EscolhaPulo) {
    if (!statusAtendimento(atendimento.status)) throw new Error('Status desconhecido.')
    const resposta = await alterarStatusAtendimento({
      atendimentoId: atendimento.id, statusEsperado: atendimento.status, acao: 'pular_banho', motivo, senha, inicioOperacionalEsperado: atendimento.inicio,
      ...(escolha ? { dataEscolhida: escolha.dataEscolhida, horarioEscolhido: escolha.horarioEscolhido } : {}),
    })
    if (resposta.status !== 'atualizado') throw Object.assign(new Error(resposta.mensagem), { codigo: resposta.codigo })
    setSucesso(null); setAviso(null)
    const atualizada = await carregar(atendimento.dataOperacional)
    if (resposta.reutilizado) {
      setAviso(atualizada ? 'Este banho já foi reprogramado. A agenda foi atualizada; nenhum novo pulo foi realizado.' : 'Este banho já foi reprogramado. Nenhum novo pulo foi realizado. Atualize a agenda.')
    } else if (atualizada) {
      setSucesso(escolha ? `Banho pulado para ${formatarDiaMes(escolha.dataEscolhida)} às ${escolha.horarioEscolhido}. O ciclo foi reprogramado, sem gerar créditos livres.` : 'Banho pulado. O ciclo foi reprogramado automaticamente, sem gerar créditos livres.')
    } else {
      setAviso('Banho pulado, mas não foi possível atualizar a agenda. Recarregue antes de continuar.')
    }
  }

  return <section className="agenda-diaria">
    {sucesso && <div className="agenda-sucesso" role="status"><span>✓</span><strong>{sucesso}</strong><button type="button" aria-label="Fechar aviso" onClick={() => setSucesso(null)}>×</button></div>}
    {aviso && <div className="agenda-aviso" role="alert"><strong>{aviso}</strong><button type="button" aria-label="Fechar aviso" onClick={() => setAviso(null)}>×</button></div>}

    {carregando ? <EstadoTela titulo="Carregando agenda..." texto="Buscando os atendimentos desta data." />
      : erro ? <EstadoTela titulo="Não foi possível carregar a Agenda" texto={erro}><Button variant="secondary" onClick={() => void carregar(data || undefined)}>Tentar novamente</Button></EstadoTela>
        : agenda && <GradeAgenda key={agenda.dataOperacional} visao={visao} mudarVisao={setVisao} agenda={agenda} blocos={blocos} agora={agora} mudarData={mudarData} hoje={() => void carregar()} abrir={item => void abrirDetalhe(item)} novo={abrirNovo} acao={item => void executarAcaoRapida(item)} atualizandoId={acaoRapidaAtualizandoId} />}

    <Detalhes atendimento={detalhe} timezone={agenda?.timezone ?? 'America/Sao_Paulo'} fechar={() => setDetalhe(null)} executarAcao={executarAcaoStatus} pularBanho={pularBanho} remarcar={(item) => { setDetalhe(null); setRemarcando(item) }} adicionais={(item) => { setDetalhe(null); setAdicionando(item) }} concluir={(item) => { setDetalhe(null); setConcluindo(item) }} verContrato={onVerContrato} notificar={(mensagem) => setSucesso(mensagem ?? 'Observacoes do atendimento salvas.')} atualizarFinanceiro={(id, financeiro) => setDetalhe(atual => atual?.id === id ? { ...atual, financeiro } : atual)} />
    {novoAberto && <NovoAgendamentoModal aberto dataInicial={data} contextoInicial={contextoNovo} onClose={() => setNovoAberto(false)} onConfirmado={concluirNovoAgendamento} />}
    {remarcando && <RemarcarAtendimentoModal atendimento={remarcando} onClose={() => setRemarcando(null)} onRemarcado={concluirRemarcacao} />}
    {adicionando && <RemarcarAtendimentoModal modo="adicionais" atendimento={adicionando} onClose={() => setAdicionando(null)} onRemarcado={concluirAdicionais} />}
    {concluindo && <ConclusaoAtendimentoModal atendimento={concluindo} statusEsperado={concluindo.status} onClose={() => setConcluindo(null)} onConcluir={(item, statusEsperado) => executarAcaoStatus(item, 'concluido', false, statusEsperado)} />}
  </section>
}

function Detalhes({ atendimento, timezone, fechar, executarAcao, pularBanho, remarcar, adicionais, concluir, verContrato, notificar, atualizarFinanceiro }: { atendimento: AgendaDiariaAtendimento | null; timezone: string; fechar: () => void; executarAcao: (atendimento: AgendaDiariaAtendimento, alteracao: StatusOperacionalEditavel | AcaoExcepcionalAtendimento) => Promise<AlterarStatusResposta>; pularBanho: (atendimento: AgendaDiariaAtendimento, motivo: string, senha?: string, escolha?: EscolhaPulo) => Promise<void>; remarcar: (atendimento: AgendaDiariaAtendimento) => void; adicionais: (atendimento: AgendaDiariaAtendimento) => void; concluir: (atendimento: AgendaDiariaAtendimento) => void; verContrato: (contratoId: string) => void; notificar: (mensagem?: string) => void; atualizarFinanceiro: (id: string, financeiro: AgendaDiariaAtendimento['financeiro']) => void }) {
  const [atualizando, setAtualizando] = useState(false)
  const [statusAtualizando, setStatusAtualizando] = useState<StatusOperacionalEditavel | null>(null)
  const [confirmacao, setConfirmacao] = useState<AcaoExcepcionalAtendimento | null>(null)
  const [acaoAtualizando, setAcaoAtualizando] = useState<AcaoExcepcionalAtendimento | null>(null)
  const [mensagem, setMensagem] = useState<string | null>(null)
  const [observacoesAberto, setObservacoesAberto] = useState(false)
  const [puloAberto, setPuloAberto] = useState(false)
  const emAndamento = useRef(false)
  useEffect(() => { setMensagem(null); setConfirmacao(null); setAcaoAtualizando(null); setObservacoesAberto(false); setPuloAberto(false); emAndamento.current = false; setAtualizando(false); setStatusAtualizando(null) }, [atendimento?.id, atendimento?.status])
  const status = atendimento && statusAtendimento(atendimento.status) ? atendimento.status : null
  const editavel = status ? status !== 'concluido' && podeEditarStatus(status) : false
  const podeRemarcar = status === 'agendado' || status === 'confirmado'
  const podePular = Boolean(atendimento?.vinculoContrato && podeRemarcar)
  const podeFalta = Boolean(status && podeExecutarAcaoExcepcional(status, 'registrar_falta'))
  const podeCancelar = Boolean(status && podeExecutarAcaoExcepcional(status, 'cancelar'))
  async function executarPulo(motivo: string, senha?: string, escolha?: EscolhaPulo) {
    if (!atendimento || emAndamento.current) return
    emAndamento.current = true; setAtualizando(true); setMensagem(null)
    try { await pularBanho(atendimento, motivo, senha, escolha) }
    finally { emAndamento.current = false; setAtualizando(false) }
  }
  async function alterar(novoStatus: string) {
    if (!atendimento || !status || !podeEditarStatus(novoStatus) || novoStatus === status || emAndamento.current) return
    if (novoStatus === 'concluido' && podeAbrirConclusao(status)) { concluir(atendimento); return }
    emAndamento.current = true; setAtualizando(true); setStatusAtualizando(novoStatus); setMensagem(null)
    try {
      const resposta = await executarAcao(atendimento, novoStatus)
      if (resposta.status === 'conflito') setMensagem('Não foi possível alterar o status porque a disponibilidade operacional mudou.')
      else if (resposta.status === 'invalido') setMensagem(resposta.mensagem)
    } catch { setMensagem('Não foi possível atualizar o atendimento. Tente novamente.') }
    finally { emAndamento.current = false; setAtualizando(false); setStatusAtualizando(null) }
  }
  async function confirmarAcaoExcepcional() {
    if (!atendimento || !status || !confirmacao || !podeExecutarAcaoExcepcional(status, confirmacao) || emAndamento.current) return
    emAndamento.current = true; setAtualizando(true); setAcaoAtualizando(confirmacao); setMensagem(null)
    try {
      const resposta = await executarAcao(atendimento, confirmacao)
      if (resposta.status === 'conflito') setMensagem('Não foi possível alterar o status porque a disponibilidade operacional mudou.')
      else if (resposta.status === 'invalido') setMensagem(resposta.mensagem)
      else setConfirmacao(null)
    } catch { setMensagem('Não foi possível atualizar o atendimento. Tente novamente.') }
    finally { emAndamento.current = false; setAtualizando(false); setAcaoAtualizando(null) }
  }
  return <><Modal aberto={Boolean(atendimento)} titulo={atendimento ? <span className="agenda-modal-identidade"><span className="agenda-modal-avatar">{inicialPet(atendimento.petNome)}</span><span><strong>{atendimento.petNome}</strong><small>Tutor: {atendimento.tutorNome}</small></span><Status valor={atendimento.status} /></span> : 'Atendimento'} onClose={() => { if (!emAndamento.current) fechar() }} maxWidth="900px" className="agenda-modal">
    {atendimento && <div className="agenda-detalhes">
      {atendimento.vinculoContrato && <section className="agenda-vinculo-pacote" aria-label="Origem contratual do atendimento">
        <span className="agenda-vinculo-icone" aria-hidden="true">📦</span>
        <div><small>Atendimento de pacote</small><strong>{atendimento.vinculoContrato.pacoteNome}</strong><p><span>Ciclo {atendimento.vinculoContrato.cicloNumero}</span><span>{dataDiaMes(atendimento.vinculoContrato.periodoInicio)} → {dataDiaMes(atendimento.vinculoContrato.periodoFim)}</span><span>Atendimento {atendimento.vinculoContrato.ocorrenciaOrdem} de {atendimento.vinculoContrato.totalOcorrencias} do ciclo</span></p></div>
        <button type="button" onClick={() => verContrato(atendimento.vinculoContrato!.contratoId)}>Ver contrato →</button>
      </section>}
      <div className="agenda-detalhes-resumo">
        <div className="agenda-resumo-horario"><span>{atendimento.taxidog ? "Atendimento previsto" : "Horário previsto"}</span><strong>{hora(atendimento.inicio, timezone)} <i>→</i> {hora(atendimento.conclusao, timezone)}</strong></div>
        <Item rotulo="Data" valor={dataCurta(atendimento.dataOperacional)} />
        <Item rotulo="Modalidade" valor={atendimento.modalidade === 'taxidog' ? 'TaxiDog' : 'Sem transporte'} />
        <Item rotulo={atendimento.vinculoContrato ? 'Valor de referência' : 'Valor final'} valor={moeda(atendimento.valorFinal)} />
        {!atendimento.vinculoContrato && <FinanceiroAvulsoResumo key={atendimento.id} atendimento={atendimento} atualizar={financeiro => atualizarFinanceiro(atendimento.id, financeiro)} />}
      </div>
      {!atendimento.vinculoContrato && (status === 'agendado' || status === 'confirmado')
        && atendimento.financeiro?.versao !== undefined
        && <EditarFormaPrevista key={atendimento.id} atendimentoId={atendimento.id}
          forma={atendimento.financeiro.formaPagamentoPrevista ?? null} versao={atendimento.financeiro.versao} />}
      <section className="agenda-status-operacional">
        <span className="agenda-status-titulo">Status do atendimento</span>
        {editavel ? <div className="agenda-status-opcoes" role="group" aria-label="Status do atendimento">
          {opcoesStatusOperacional.map((opcao) => <button type="button" className={`status-${opcao.valor}${status === opcao.valor ? ' atual' : ''}${statusAtualizando === opcao.valor ? ' processando' : ''}`} aria-pressed={status === opcao.valor} disabled={atualizando || puloAberto || Boolean(confirmacao)} onClick={() => void alterar(opcao.valor)} key={opcao.valor}>{statusAtualizando === opcao.valor ? <><i className="agenda-status-spinner" aria-hidden="true" />Atualizando...</> : <>{status === opcao.valor && <span aria-hidden="true">✓</span>}{opcao.rotulo}</>}</button>)}
        </div> : <span className={`agenda-status-somente-leitura status-${atendimento.status}`}>{rotuloStatus(atendimento.status)}</span>}
        {!editavel && <small>{status ? 'Este status possui fluxo específico e está disponível somente para leitura.' : 'Status histórico desconhecido. Nenhuma alteração disponível.'}</small>}
        {mensagem && !confirmacao && <p role="alert">{mensagem}</p>}
      </section>
      <div className="agenda-detalhes-tags" aria-label="Serviços">{atendimento.servicos.map((item, indice) => <span key={`${item.nome}-${indice}`}>{item.nome}{item.contratado ? ' · Pacote' : item.origem === 'dependencia' ? ' · dependência' : ''}</span>)}</div>
      {Boolean(atendimento.procedimentosInclusos?.length) && <Bloco titulo="Procedimentos inclusos"><p>Checklist previsto no serviço, sem cobrança adicional. Não indica execução concluída.</p><ul aria-label="Procedimentos previstos">{atendimento.procedimentosInclusos!.map(c => <li key={c}>{ROTULOS_PROCEDIMENTOS[c]}</li>)}</ul></Bloco>}
      <Bloco titulo="Etapas do atendimento"><div className="agenda-etapas">{atendimento.etapas.map((etapa) => <article key={etapa.id}><time>{hora(etapa.inicio, timezone)}</time><i aria-hidden="true" /><div><header><strong>{etapa.nome}</strong><time>{hora(etapa.fim, timezone)}</time></header>{etapa.funcionarios.length > 0 && <p><span className="agenda-recurso-tipo">Equipe</span>{etapa.funcionarios.map((item) => item.nome).join(', ')}</p>}{etapa.equipamentos.length > 0 && <p><span className="agenda-recurso-tipo">Equipamento</span>{etapa.equipamentos.map((item) => `${item.nome} · ${item.unidade}`).join(', ')}</p>}{!etapa.funcionarios.length && !etapa.equipamentos.length && <p>Sem recurso exclusivo</p>}</div></article>)}</div></Bloco>
      {atendimento.historicoOperacional.length > 0 && <Bloco titulo="Histórico do atendimento"><div className="agenda-historico-operacional">{atendimento.historicoOperacional.map((evento) => <span key={evento.tipo}><strong>{evento.rotulo}</strong><time>{hora(evento.ocorridoEm, timezone)}</time></span>)}</div></Bloco>}
      <div className="agenda-complementos">
        {atendimento.esperas.length > 0 && <Bloco titulo="Intervalos operacionais"><div className="agenda-esperas">{atendimento.esperas.map((item) => <span key={item.id}><time>{hora(item.inicio, timezone)}–{hora(item.fim, timezone)}</time><strong>Espera</strong> · {item.motivo}</span>)}</div></Bloco>}
        {atendimento.taxidog && <Bloco titulo="TaxiDog"><div className="agenda-taxidog-resumo"><Item rotulo="Ciclo" valor={atendimento.taxidog.cicloNome} /><Item rotulo="Janela de coleta" valor={`${horaSimples(atendimento.taxidog.coletaInicio)}–${horaSimples(atendimento.taxidog.coletaFim)}`} /><Item rotulo="Limite operacional de conclusão" valor={horaSimples(atendimento.taxidog.conclusaoLimite)} /></div></Bloco>}
        {atendimento.observacoes && <Bloco titulo="Observações"><p className="agenda-observacoes">{atendimento.observacoes}</p></Bloco>}
      </div>
      {atendimento.vinculoContrato && status && podeEditarStatus(status) && status !== 'concluido' && <FinanceiroPacotePainel key={atendimento.id} atendimentoId={atendimento.id} />}
      <section className="agenda-acoes-painel" aria-label="Ações do atendimento">
        {puloAberto && podePular ? <PuloBanho key={atendimento.id} executar={executarPulo} previa={(data, horario) => previaPuloBanho({ atendimentoId: atendimento.id, statusEsperado: atendimento.status as 'agendado' | 'confirmado', acao: 'pular_previa', inicioOperacionalEsperado: atendimento.inicio, ...(data ? { dataEscolhida: data } : {}), ...(data && horario ? { horarioEscolhido: horario } : {}) })} voltar={() => setPuloAberto(false)} />
          : confirmacao ? <div className="agenda-acao-confirmar" role="group" aria-labelledby="agenda-confirmacao-titulo">
            <div className="agenda-acao-cabecalho">
              <span className="agenda-acao-icone agenda-acao-icone--perigo"><IconeAcao nome={confirmacao === 'cancelar' ? 'cancelar' : 'falta'} /></span>
              <div><h4 id="agenda-confirmacao-titulo">{confirmacao === 'cancelar' ? 'Cancelar atendimento?' : 'Registrar falta?'}</h4>
                <p>{confirmacao === 'cancelar' ? 'O horário deixará de ocupar a agenda.' : 'O atendimento será marcado como falta e deixará de ocupar a agenda.'}</p></div>
            </div>
            {mensagem && <p className="agenda-acao-feedback" role="alert">{mensagem}</p>}
            <div className="agenda-acao-confirmacao-botoes">
              <AcaoModal disabled={atualizando} onClick={() => { setConfirmacao(null); setMensagem(null) }}>Voltar</AcaoModal>
              <AcaoModal variante="perigo-forte" disabled={atualizando} onClick={() => void confirmarAcaoExcepcional()}>{acaoAtualizando === confirmacao ? <><i className="agenda-status-spinner" aria-hidden="true" />Atualizando...</> : confirmacao === 'cancelar' ? 'Confirmar cancelamento' : 'Confirmar falta'}</AcaoModal>
            </div>
          </div> : <>
            <header><h3>Ações do atendimento</h3><p>Gerencie o agendamento e as ocorrências operacionais.</p></header>
            <div className="agenda-acoes-grupo"><small>Gestão do atendimento</small><div className="agenda-acoes-linha">
              <AcaoModal icone="observacoes" disabled={atualizando} onClick={() => setObservacoesAberto(true)}>Observações</AcaoModal>
              {podeRemarcar && <AcaoModal variante="primario" icone="remarcar" disabled={atualizando} onClick={() => remarcar(atendimento)}>Remarcar atendimento</AcaoModal>}
              {podeRemarcar && <AcaoModal icone="observacoes" disabled={atualizando} onClick={() => adicionais(atendimento)}>Adicionais</AcaoModal>}
            </div></div>
            {podePular && <div className="agenda-acoes-grupo"><small>Rotina do pacote</small><div className="agenda-acoes-linha">
              <AcaoModal variante="especial" icone="pular" disabled={atualizando} onClick={() => { setMensagem(null); remarcar(atendimento) }}>Pular banho</AcaoModal>
            </div><small>Reprograma o ciclo sem liberar créditos.</small></div>}
            {(podeFalta || podeCancelar) && <div className="agenda-acoes-grupo"><small>Ocorrências</small><div className="agenda-acoes-linha">
              {podeFalta && <AcaoModal variante="perigo" icone="falta" disabled={atualizando} onClick={() => { setMensagem(null); setConfirmacao('registrar_falta') }}>Registrar falta</AcaoModal>}
              {podeCancelar && <AcaoModal variante="perigo" icone="cancelar" disabled={atualizando} onClick={() => { setMensagem(null); setConfirmacao('cancelar') }}>Cancelar atendimento</AcaoModal>}
            </div></div>}
          </>}
      </section>
      {!puloAberto && !confirmacao && <footer className="agenda-fechar-rodape"><AcaoModal disabled={atualizando} onClick={fechar}>Fechar</AcaoModal></footer>}
    </div>}
  </Modal>{atendimento && observacoesAberto && <ObservacoesAtendimentoModal atendimento={atendimento} onClose={() => setObservacoesAberto(false)} onSalvo={notificar} />}</>
}


function FinanceiroAvulsoResumo({ atendimento, atualizar }: { atendimento: AgendaDiariaAtendimento; atualizar: (financeiro: AgendaDiariaAtendimento['financeiro']) => void }) {
  const [aberto, setAberto] = useState(false)
  const [valor, setValor] = useState('')
  const [forma, setForma] = useState<FormaPagamento>('pix')
  const [dia, setDia] = useState(hojeFinanceiro)
  const [ocupado, setOcupado] = useState(false)
  const [mensagem, setMensagem] = useState('')
  const [erro, setErro] = useState(false)
  const [incerto, setIncerto] = useState(false)
  const chave = useRef<string | null>(null)
  const trava = useRef(false)
  const financeiro = atendimento.financeiro
  const elegivel = Boolean(financeiro && financeiro.saldo > 0 && financeiro.situacao !== 'isento' && atendimento.status !== 'cancelado' && atendimento.status !== 'faltou')
  const numero = Number(valor.replace(',', '.'))
  async function consultar() {
    const resposta = await executarDadosConclusao({ operacao: 'carregar', atendimentoId: atendimento.id })
    if (resposta.status !== 'carregado' || resposta.financeiro.cicloPacoteId) throw new Error('Financeiro avulso indisponível.')
    atualizar(financeiroDaResposta(resposta))
    return resposta.financeiro.saldo
  }
  async function receber() {
    if (trava.current || (!incerto && !elegivel) || !Number.isFinite(numero) || numero <= 0 || (!incerto && numero > (financeiro?.saldo ?? 0)) || !dataEfetivaValida(dia)) return
    trava.current = true; setOcupado(true); setMensagem(''); setErro(false)
    chave.current ??= crypto.randomUUID()
    try {
      const resposta = await executarDadosConclusao({ operacao: 'receber', atendimentoId: atendimento.id, chaveIdempotencia: chave.current, valor: numero, formaPagamento: forma, dataEfetiva: dia })
      if (resposta.status !== 'registrado') {
        chave.current = null; setIncerto(false); setErro(true)
        setMensagem('mensagem' in resposta && typeof resposta.mensagem === 'string' ? resposta.mensagem : 'Recebimento não registrado.')
        try {
          const saldoAtual = await consultar()
          if ('codigo' in resposta && resposta.codigo === 'VALOR_SUPERA_SALDO') {
            setMensagem(saldoAtual === 0 ? 'Este atendimento já está pago. Nenhum novo pagamento foi registrado.' : `O saldo foi alterado. Saldo atual: ${moeda(saldoAtual)}. Nenhum pagamento foi registrado.`)
            if (saldoAtual === 0) setAberto(false)
          }
        } catch { /* manter mensagem da rejeição */ }
        return
      }
      const reutilizado = resposta.reutilizado === true
      setIncerto(true)
      await consultar()
      chave.current = null; setIncerto(false); setAberto(false)
      setMensagem(reutilizado ? 'Pagamento já registrado anteriormente. Nenhum novo lançamento realizado.' : 'Pagamento registrado com sucesso.')
    } catch {
      setIncerto(true); setErro(true)
      setMensagem('Resultado ainda não confirmado. Repita com os mesmos dados para evitar duplicidade.')
    } finally { trava.current = false; setOcupado(false) }
  }
  return <div>
    <span>Financeiro</span><strong>{textoFinanceiro(financeiro)}</strong>
    {elegivel && !aberto && <AcaoModal variante="primario" onClick={() => { setValor((financeiro?.saldo ?? 0).toFixed(2).replace('.', ',')); setDia(hojeFinanceiro()); setMensagem(''); setErro(false); setAberto(true) }}>Registrar pagamento</AcaoModal>}
    {aberto && (elegivel || incerto) && <form className="conclusao-receber" onSubmit={evento => { evento.preventDefault(); void receber() }}>
      <label>Valor a receber<input inputMode="decimal" value={valor} disabled={ocupado || incerto} onChange={evento => setValor(evento.target.value)} required /></label>
      <label>Data efetiva<input type="date" value={dia} max={hojeFinanceiro()} disabled={ocupado || incerto} onChange={evento => setDia(evento.target.value)} required /></label>
      <label>Forma de pagamento<select value={forma} disabled={ocupado || incerto} onChange={evento => setForma(evento.target.value as FormaPagamento)}>{FORMAS_PAGAMENTO.map(item => <option key={item} value={item}>{({pix:'Pix',dinheiro:'Dinheiro',debito:'Débito',credito:'Crédito',outro:'Outro'})[item]}</option>)}</select></label>
      <AcaoModal variante="primario" type="submit" disabled={ocupado || !Number.isFinite(numero) || numero <= 0 || (!incerto && numero > (financeiro?.saldo ?? 0)) || !dataEfetivaValida(dia)}>{ocupado ? 'Registrando...' : incerto ? 'Confirmar resultado' : 'Confirmar pagamento'}</AcaoModal>
      <AcaoModal disabled={ocupado || incerto} onClick={() => setAberto(false)}>Voltar</AcaoModal>
    </form>}
    {mensagem && <p role={erro ? 'alert' : 'status'} style={{ color: erro ? '#991b1b' : '#166534', background: erro ? '#fef2f2' : '#f0fdf4', border: `1px solid ${erro ? '#fecaca' : '#bbf7d0'}`, borderRadius: 8, padding: '10px 12px', fontWeight: 600 }}>{mensagem}</p>}
  </div>
}

type NomeAcao = 'observacoes' | 'remarcar' | 'pular' | 'falta' | 'cancelar'
function IconeAcao({ nome }: { nome: NomeAcao }) {
  const caminhos: Record<NomeAcao, React.ReactNode> = {
    observacoes: <><path d="M4 4h16v12H9l-5 4V4Z"/><path d="M8 8h8M8 12h5"/></>,
    remarcar: <><rect x="3" y="5" width="18" height="16" rx="2"/><path d="M8 3v4M16 3v4M3 10h18M9 15h6m-2-2 2 2-2 2"/></>,
    pular: <><rect x="3" y="5" width="18" height="16" rx="2"/><path d="M8 3v4M16 3v4M3 10h18m-12 5h6m-3-3 3 3-3 3"/></>,
    falta: <><circle cx="12" cy="12" r="9"/><path d="M12 7v5m0 4h.01"/></>,
    cancelar: <><circle cx="12" cy="12" r="9"/><path d="m9 9 6 6m0-6-6 6"/></>,
  }
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{caminhos[nome]}</svg>
}
function AcaoModal({ children, variante, icone, type = 'button', disabled, onClick }: { children: React.ReactNode; variante?: 'primario' | 'especial' | 'especial-forte' | 'perigo' | 'perigo-forte'; icone?: NomeAcao; type?: 'button' | 'submit'; disabled?: boolean; onClick?: () => void }) {
  return <button type={type} className={`agenda-operacao-btn${variante ? ' agenda-operacao-btn--' + variante : ''}`} disabled={disabled} onClick={onClick}>{icone && <IconeAcao nome={icone}/>} {children}</button>
}

type EscolhaPulo = { dataEscolhida: string; horarioEscolhido: string }
const NOMES_DIA = ['dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sáb']
type PreviaTela = { estado: 'carregando' } | { estado: 'legado' } | { estado: 'pronta'; dados: PreviaPulo }

// Pulo de banho com dia e horário escolhidos. Se o servidor ainda não conhece a prévia
// (função nova ausente ou borda antiga), a tela cai no pulo anterior, sem seletor, para não parar o fluxo.
function PuloBanho({ executar, previa, voltar }: { executar(motivo: string, senha?: string, escolha?: EscolhaPulo): Promise<void>; previa(data?: string, horario?: string): Promise<PreviaPulo | { status: 'invalido'; codigo: string; mensagem: string }>; voltar(): void }) {
  const [motivo, setMotivo] = useState('')
  const [senha, setSenha] = useState('')
  const [administrativo, setAdministrativo] = useState(false)
  const [exigeAdmin, setExigeAdmin] = useState(false)
  const [erro, setErro] = useState('')
  const [ocupado, setOcupado] = useState(false)
  const [tela, setTela] = useState<PreviaTela>({ estado: 'carregando' })
  const [dia, setDia] = useState('')
  const [horario, setHorario] = useState('')
  const [consultando, setConsultando] = useState(false)
  const [avisoPrevia, setAvisoPrevia] = useState('')
  const enviando = useRef(false)
  const consulta = useRef(0)

  async function consultar(data?: string, hora?: string) {
    const numero = ++consulta.current
    setConsultando(true); setAvisoPrevia('')
    try {
      const resposta = await previa(data, hora)
      if (numero !== consulta.current) return
      if (resposta.status === 'invalido') {
        if (!data) { setTela({ estado: 'legado' }); return }
        setAvisoPrevia(resposta.mensagem); return
      }
      setTela({ estado: 'pronta', dados: resposta })
      if (resposta.exigeAdmin) setExigeAdmin(true)
    } catch {
      if (numero !== consulta.current) return
      if (!data) setTela({ estado: 'legado' }); else setAvisoPrevia('Não foi possível consultar os horários. Tente novamente.')
    } finally { if (numero === consulta.current) setConsultando(false) }
  }
  useEffect(() => { void consultar() }, []) // eslint-disable-line react-hooks/exhaustive-deps

  const dados = tela.estado === 'pronta' ? tela.dados : null
  const novo = tela.estado === 'pronta'
  const horarioLivre = Boolean(dados && horario && dados.horarios.includes(horario))
  const pronto = !novo || Boolean(dia && horarioLivre && dados && dados.horarioEscolhido === horario && !dados.conflito)
  const bloqueadoPorLimite = Boolean(dados && dados.exigeAdmin && !administrativo)

  function escolherDia(valor: string) { setDia(valor); setHorario(''); setErro(''); if (valor) void consultar(valor); else void consultar() }
  function escolherHorario(valor: string) { setHorario(valor); setErro(''); if (valor) void consultar(dia, valor) }

  async function confirmar() {
    if (enviando.current || !motivo.trim() || (exigeAdmin && !administrativo) || (administrativo && !senha) || !pronto) return
    enviando.current = true
    setOcupado(true)
    setErro('')
    try { await executar(motivo, administrativo ? senha : undefined, novo ? { dataEscolhida: dia, horarioEscolhido: horario } : undefined) }
    catch (error) {
      const codigo = typeof error === 'object' && error !== null && 'codigo' in error ? error.codigo : null
      if (codigo === 'PULO_EXIGE_ADMIN' || codigo === 'AUTORIZACAO_PULO_INVALIDA') setExigeAdmin(true)
      setErro(mensagemErro(error))
    }
    finally { setSenha(''); enviando.current = false; setOcupado(false) }
  }
  const previaTexto = dados && dados.horarioEscolhido && dados.dataEscolhida && dados.cicloTermina && !dados.conflito
    ? textoPreviaPulo({ dataEscolhida: dados.dataEscolhida, horario: dados.horarioEscolhido, proximas: dados.alvos.filter((a) => !a.escolhido).map((a) => a.dataNova), cicloTermina: dados.cicloTermina, pulosUsados: dados.pulosUsados })
    : ''
  return <form className="agenda-pulo-form" onSubmit={(evento) => { evento.preventDefault(); void confirmar() }} aria-labelledby="agenda-pulo-titulo">
    <div className="agenda-acao-cabecalho">
      <span className="agenda-acao-icone"><IconeAcao nome="pular" /></span>
      <div><h4 id="agenda-pulo-titulo">Pular banho e reprogramar o ciclo</h4><p>{novo ? 'Escolha o dia e o horário deste banho na semana seguinte. Os próximos mantêm o dia e o horário fixos da rotina.' : 'O banho será transferido para o dia fixo da próxima semana, e os atendimentos seguintes serão recalculados.'}</p></div>
    </div>
    <div className="agenda-pulo-regra"><strong>Nenhum crédito será liberado.</strong> Todos os serviços contratados serão mantidos. A partir do terceiro pulo, é necessária autorização administrativa.</div>
    {tela.estado === 'carregando' && <p className="agenda-pulo-aviso" role="status">Consultando os dias e horários disponíveis...</p>}
    {dados && <div className="agenda-pulo-escolha">
      <label className="agenda-pulo-campo">Dia do banho
        <select value={dia} disabled={ocupado} onChange={(evento) => escolherDia(evento.target.value)} required>
          <option value="">Escolha um dia</option>
          {dados.dias.map((d) => <option key={d} value={d}>{NOMES_DIA[diaDaSemana(d)]} {formatarDiaMes(d)}</option>)}
        </select></label>
      <label className="agenda-pulo-campo">Horário
        <select value={horario} disabled={ocupado || !dia || consultando || dados.horarios.length === 0} onChange={(evento) => escolherHorario(evento.target.value)} required>
          <option value="">{!dia ? 'Escolha o dia primeiro' : consultando ? 'Consultando...' : dados.horarios.length ? 'Escolha um horário' : 'Sem horário livre neste dia'}</option>
          {dados.horarios.map((h) => <option key={h} value={h}>{h}</option>)}
        </select></label>
    </div>}
    {dados && dia && !consultando && dados.horarios.length === 0 && <p className="agenda-acao-feedback" role="alert">Não há horário livre em {formatarDiaMes(dia)}. Escolha outro dia. Nada foi alterado.</p>}
    {dados?.conflito && <p className="agenda-acao-feedback" role="alert">{dados.conflito.mensagem}</p>}
    {dados && dados.exigeAdmin && <p className="agenda-pulo-aviso" role="status">Este ciclo já usou {dados.limitePulos} pulos. Para pular de novo, autorize como administrador.</p>}
    {avisoPrevia && <p className="agenda-acao-feedback" role="alert">{avisoPrevia}</p>}
    {previaTexto && <p className="agenda-pulo-previa" role="status">{previaTexto}</p>}
    <label className="agenda-pulo-campo">Motivo do pulo<input value={motivo} maxLength={500} placeholder="Ex.: cliente não poderá comparecer nesta semana" disabled={ocupado} onChange={(evento) => setMotivo(evento.target.value)} required /></label>
    {exigeAdmin && <><label className="agenda-pulo-admin"><input type="checkbox" checked={administrativo} disabled={ocupado} onChange={(evento) => { setAdministrativo(evento.target.checked); setSenha('') }} /><span>Autorizar como administrador<small>Confirme com sua senha administrativa para continuar.</small></span></label>
      {administrativo && <label className="agenda-pulo-campo">Senha administrativa<input type="password" autoComplete="current-password" value={senha} disabled={ocupado} onChange={(evento) => setSenha(evento.target.value)} required /></label>}</>}
    {erro && <p className="agenda-acao-feedback" role="alert">{erro}</p>}
    <div className="agenda-acao-confirmacao-botoes">
      <AcaoModal disabled={ocupado} onClick={() => { setSenha(''); voltar() }}>Voltar</AcaoModal>
      <AcaoModal type="submit" variante="especial-forte" disabled={ocupado || tela.estado === 'carregando' || !pronto || bloqueadoPorLimite || !motivo.trim() || (exigeAdmin && !administrativo) || (administrativo && !senha)}>{ocupado ? <><i className="agenda-status-spinner" aria-hidden="true" />Reprogramando...</> : 'Confirmar pulo'}</AcaoModal>
    </div>
  </form>
}

function EstadoTela({ titulo, texto, children }: { titulo: string; texto: string; children?: React.ReactNode }) { return <div className="agenda-estado"><div>🐾</div><h2>{titulo}</h2><p>{texto}</p>{children}</div> }
function Status({ valor }: { valor: string }) { return <span className={`agenda-status status-${valor}`}>{rotuloStatus(valor)}</span> }
function Item({ rotulo, valor }: { rotulo: string; valor: string }) { return <div><span>{rotulo}</span><strong>{valor || 'Não informado'}</strong></div> }
function Bloco({ titulo, children }: { titulo: string; children: React.ReactNode }) { return <section><h3>{titulo}</h3>{children}</section> }
function mensagemErro(error: unknown) { return typeof error === 'object' && error && 'message' in error ? String(error.message) : 'Tente novamente em instantes.' }
function dataCurta(data: string) { const [a, m, d] = data.split('-').map(Number); return new Intl.DateTimeFormat('pt-BR').format(new Date(a, m - 1, d)) }
function dataDiaMes(data: string) { const [a, m, d] = data.split('-').map(Number); return data ? new Intl.DateTimeFormat('pt-BR', { day: '2-digit', month: '2-digit' }).format(new Date(a, m - 1, d)) : '—' }
function hora(valor: string, timezone: string) { const instante = Date.parse(valor); if (!Number.isFinite(instante)) return '--:--'; return new Intl.DateTimeFormat('pt-BR', { timeZone: timezone, hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(instante) }
function horaSimples(valor: string) { return valor ? valor.slice(0, 5) : '--:--' }
function moeda(valor: number) { return valor.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' }) }
function inicialPet(nome: string) { return nome.trim().charAt(0).toUpperCase() || 'P' }
function rotuloStatus(valor: string) { return rotuloStatusAtendimento(valor) }
function encontrarAtendimento(agenda: AgendaDiariaResultado, id: string) { return agenda.secoes.flatMap((secao) => secao.atendimentos).find((item) => item.id === id) ?? null }
