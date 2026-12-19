import { useContext, useEffect, useMemo, useRef, useState } from 'react'
import Button from '../components/ui/Button.tsx'
import Modal from '../components/ui/Modal.tsx'
import { carregarVersoesConfirmacao } from '../confirmacao/clienteSupabase.ts'
import { AgendaContext } from '../context/AgendaContext.tsx'
import { SistemaContext } from '../context/SistemaContext.tsx'
import { servicosDaEspecie } from './servicoEspecie.ts'
import { ciclosAtivosNaData } from '../lib/ciclosTaxidog.ts'
import { supabase } from '../lib/supabase.ts'
import { calcularPrecificacao, carregarDadosPrecificacaoComCliente } from '../motorDisponibilidade/index.ts'
import { valorValidoAtendimento } from '../confirmacao/contrato.ts'
import { calcularDisponibilidade } from '../motorDisponibilidade/motor.ts'
import { carregarDadosDisponibilidadeComCliente } from '../motorDisponibilidade/supabase.ts'
import type { OpcaoDisponibilidade } from '../motorDisponibilidade/tipos.ts'
import { remarcarAtendimento } from '../remarcacao/clienteSupabase.ts'
import type { RemarcacaoIntent } from '../remarcacao/contrato.ts'
import { LIMITE_PULOS_SEM_ADMIN, classificarMudancaData, diasDaSemanaSeguinte, motivoBloqueioData, semanasDeDistancia } from '../remarcacao/puloDiaEscolhido.ts'
import { previaPuloBanho } from '../statusAtendimento/clienteSupabase.ts'
import type { AgendaDiariaAtendimento } from '../types/AgendaDiaria.ts'
import CalendarioRemarcar from './CalendarioRemarcar.tsx'
import { analisarSelecao, avisoCalendario, avisoSaldo, diaMes, faltaParaConfirmar, moeda, resumoRemarcacao, textoAviso } from './remarcarUmaTela.ts'


export default function RemarcarAtendimentoModal({ atendimento, onClose, onRemarcado, modo = 'remarcar' }: { atendimento: AgendaDiariaAtendimento; onClose: () => void; onRemarcado: (data: string) => Promise<void>; modo?: 'remarcar' | 'adicionais' }) {
  // modo 'adicionais': mesma janela, mas SEM mudar dia, horário nem funcionário; só inclui, troca ou retira serviços adicionais.
  const modoAd = modo === 'adicionais'
  const agenda = useContext(AgendaContext)
  const especiePet = useContext(SistemaContext).pets?.find(item => item.id === atendimento.petId)?.especie ?? null
  const [originalAdicional, setOriginalAdicional] = useState<number | null>(null)
  const [valorAdicional, setValorAdicional] = useState('')
  const [data, setData] = useState(atendimento.dataOperacional)
  const [dataEscolhida, setDataEscolhida] = useState(modoAd)
  const [cicloId, setCicloId] = useState(modoAd && atendimento.taxidog ? atendimento.taxidog.cicloId : '')
  const [pulosUsados, setPulosUsados] = useState<number | null>(null)
  const [motivoPulo, setMotivoPulo] = useState('')
  const [motivoDia, setMotivoDia] = useState<string | null>(null)
  const [funcionarioResponsavelId, setFuncionarioResponsavelId] = useState(atendimento.funcionarioResponsavelId ?? '')
  const [opcoes, setOpcoes] = useState<OpcaoDisponibilidade[]>([])
  const [opcao, setOpcao] = useState<OpcaoDisponibilidade | null>(null)
  const [versoes, setVersoes] = useState<{ versaoConfiguracaoConsultada: number; versaoOcupacaoConsultada: number } | null>(null)
  const [servicoIdsSel, setServicoIdsSel] = useState<string[]>(() => atendimento.servicos.map(item => item.servicoId))
  const [mantemTaxi, setMantemTaxi] = useState(true)
  const [valoresAtuais, setValoresAtuais] = useState<{ servicoId: string; valorFinal: number }[] | null>(null)
  const [novoTotal, setNovoTotal] = useState<number | null>(null)
  const [carregando, setCarregando] = useState(false)
  const [erro, setErro] = useState<string | null>(null)
  const chave = useRef(crypto.randomUUID())
  useEffect(() => {
    let vivo = true
    void supabase.from('atendimento_servicos').select('servico_id, valor_final').eq('atendimento_id', atendimento.id).eq('ativo', true)
      .then(({ data: linhas, error }) => { if (vivo && !error && linhas) setValoresAtuais(linhas.map(l => ({ servicoId: String(l.servico_id), valorFinal: Number(l.valor_final) }))) })
    return () => { vivo = false }
  }, [atendimento.id])
  const ehPacoteCarga = Boolean(atendimento.vinculoContrato)
  useEffect(() => {
    if (!ehPacoteCarga) return
    let vivo = true
    // A prévia do pulo devolve quantos pulos o ciclo já usou (a data usada aqui é só para a consulta).
    void previaPuloBanho({ atendimentoId: atendimento.id, statusEsperado: atendimento.status as 'agendado' | 'confirmado', acao: 'pular_previa', inicioOperacionalEsperado: atendimento.inicio, dataEscolhida: proximaSegunda(atendimento.dataOperacional) })
      .then((r) => { if (vivo && r.status === 'previa') setPulosUsados(r.pulosAntes ?? r.pulosUsados) })
      .catch(() => undefined)
    return () => { vivo = false }
  }, [atendimento.id, atendimento.status, atendimento.inicio, atendimento.dataOperacional, ehPacoteCarga])
  const minutosAtuais = (() => { const [h, m] = hora(atendimento.inicio).split(':').map(Number); return h * 60 + m })()
  const emAndamento = useRef(false)
  const sequenciaConsulta = useRef(0)
  const ciclos = useMemo(() => ciclosAtivosNaData(agenda.taxidogCiclos.map((ciclo) => ({ ...ciclo, diasSemana: agenda.taxidogCicloDias.filter((dia) => dia.cicloId === ciclo.id && dia.ativo).map((dia) => dia.diaSemana) })), data).sort((a, b) => a.ordem - b.ordem), [agenda.taxidogCiclos, agenda.taxidogCicloDias, data])

  const taxiOriginal = atendimento.modalidade === 'taxidog'
  const ehPacote = Boolean(atendimento.vinculoContrato)
  const contratadosIds = atendimento.servicos.filter(item => item.contratado).map(item => item.servicoId)
  const idsOriginais = atendimento.servicos.filter(item => item.origem === 'solicitado').map(item => item.servicoId)
  const analisar = (ids: string[], mantem: boolean) => analisarSelecao({ ehPacote, taxiOriginal, servicos: atendimento.servicos, ids, mantemTaxi: mantem })
  const atual = analisar(servicoIdsSel, mantemTaxi)
  const { adicional: adicionalId, retirada: removerId, troca: trocaServicos, taxiFinal, removerTaxi } = atual
  const mudouAlgo = Boolean(adicionalId || removerId || trocaServicos || removerTaxi)
  const classe = ehPacote ? classificarMudancaData(atendimento.dataOperacional, data) : 'remarcacao'
  const ehPulo = classe === 'pulo'
  const semanasPulo = ehPulo ? semanasDeDistancia(atendimento.dataOperacional, data) : 0
  const motivoBloqueio = (valor: string) => ehPacote ? motivoBloqueioData({ original: atendimento.dataOperacional, destino: valor, pulosJaUsados: pulosUsados ?? 0, houveMudancaDeServico: mudouAlgo }) : null
  const adicionalComPrecoFixo = agenda.servicos.some(item => item.id === adicionalId && item.exigeCreditoDeServicoId)
  const listaServicos = ehPacote
    ? agenda.servicos.filter(item => contratadosIds.includes(item.id))
    : servicosDaEspecie(agenda.servicos.filter(item => (item.ativo && !item.exigeCreditoDeServicoId) || idsOriginais.includes(item.id)), especiePet, agenda.servicoEspecies, idsOriginais)
  const listaAdicionais = ehPacote ? servicosDaEspecie(agenda.servicos.filter(item => item.ativo && item.exigeCreditoDeServicoId && contratadosIds.includes(item.exigeCreditoDeServicoId)), especiePet, agenda.servicoEspecies, idsOriginais) : []
  const nomeServico = (id: string) => agenda.servicos.find(item => item.id === id)?.nome ?? ''
  const servicosDepois = (trocaServicos ? servicoIdsSel.map(nomeServico) : atendimento.servicos.map(item => item.nome)).filter(Boolean)

  function invalidar() {
    sequenciaConsulta.current += 1; chave.current = crypto.randomUUID()
    setOpcoes([]); setOpcao(null); setVersoes(null); setCarregando(false); setNovoTotal(null); setOriginalAdicional(null); setValorAdicional(''); setErro(null)
  }
  async function consultar(p: { data: string; ciclo: string; funcionarioId: string; ids: string[]; mantem: boolean }) {
    const a = analisar(p.ids, p.mantem)
    if (a.erro) return setErro(a.erro)
    const bloqueio = motivoBloqueio(p.data)
    if (bloqueio) return setErro(bloqueio)
    if (!p.funcionarioId) return setErro('Selecione o funcionário responsável.')
    if (a.taxiFinal && !p.ciclo) return setErro('Selecione um ciclo TaxiDog.')
    if (a.troca && valoresAtuais === null) return setErro('Não foi possível ler os valores atuais. Feche e abra a remarcação de novo.')
    const consultaAtual = ++sequenciaConsulta.current
    setCarregando(true); setErro(null); setOpcao(null); setOpcoes([]); setOriginalAdicional(null); setNovoTotal(null)
    try {
      const solicitados = a.troca ? [...p.ids] : atendimento.servicos.filter(item => item.origem === 'solicitado' && item.id !== a.retirada).map(item => item.servicoId)
      const extra = a.adicional
      const entrada = { petId: atendimento.petId, servicoIds: extra ? [...solicitados, extra] : solicitados, data: p.data,
        preferenciaFuncionario: 'obrigatorio' as const,
        funcionarioPreferidoId: p.funcionarioId,
        tipoPlanejamento: 'normal' as const,
        modalidade: a.taxiFinal ? 'taxidog' as const : 'sem_transporte' as const,
        cicloTaxidogId: a.taxiFinal ? p.ciclo : null }
      const [dados, atuais] = await Promise.all([
        carregarDadosDisponibilidadeComCliente(entrada, supabase, undefined, atendimento.id),
        carregarVersoesConfirmacao(),
      ])
      const resultado = calcularDisponibilidade(entrada, dados)
      if (extra && resultado.opcoes.length) {
        const servicosExistentes = new Set(atendimento.servicos.map(item => item.servicoId))
        const servico = resultado.opcoes[0].servicos.find(item => item.id === extra)
        if (!servico || resultado.opcoes[0].servicos.some(item => item.id !== extra && !servicosExistentes.has(item.id))) {
          throw new Error('Este adicional depende de outro serviço que não faz parte do atendimento.')
        }
        const preco = await carregarDadosPrecificacaoComCliente(atendimento.petId, supabase)
        const valor = calcularPrecificacao(preco.pet, [servico], preco.dados).valorCalculadoAtendimento
        if (consultaAtual !== sequenciaConsulta.current) return
        setOriginalAdicional(valor)
      }
      if (a.troca && resultado.opcoes.length) {
        const existentes = new Set(atendimento.servicos.map(item => item.servicoId))
        const finais = new Set(resultado.opcoes[0].servicos.map(item => item.id))
        const criar = resultado.opcoes[0].servicos.filter(item => !existentes.has(item.id))
        if (criar.some(item => item.origem !== 'solicitado')) throw new Error('Este serviço depende de outro serviço. Para trocar, cancele e agende de novo.')
        const preco = await carregarDadosPrecificacaoComCliente(atendimento.petId, supabase)
        const novos = calcularPrecificacao(preco.pet, criar, preco.dados).servicos.reduce((t, item) => t + Math.round(item.valorCalculado * 100), 0)
        const mantidos = (valoresAtuais ?? []).filter(item => finais.has(item.servicoId)).reduce((t, item) => t + Math.round(item.valorFinal * 100), 0)
        if (consultaAtual !== sequenciaConsulta.current) return
        setNovoTotal((novos + mantidos) / 100)
      }
      if (consultaAtual !== sequenciaConsulta.current) return
      setVersoes(atuais); setOpcoes(resultado.opcoes)
      if (modoAd && !a.taxiFinal && resultado.opcoes.length) {
        // Adicionais não mudam o horário: só vale se o MESMO horário ainda comporta a nova duração.
        const igual = resultado.opcoes.find(item => item.horarioApresentado === minutosAtuais)
        if (igual) setOpcao(igual)
        else { setErro('Com esse serviço a duração aumenta e o horário atual não comporta. Nada foi alterado.'); return }
      }
      if (a.taxiFinal) setOpcao(resultado.opcoes[0] ?? null)
      if (!resultado.opcoes.length) setErro(resultado.motivos[0] ?? 'Nenhuma disponibilidade encontrada.')
    } catch (e) { if (consultaAtual === sequenciaConsulta.current) setErro(e instanceof Error ? e.message : 'Não foi possível consultar a disponibilidade.') }
    finally { if (consultaAtual === sequenciaConsulta.current) setCarregando(false) }
  }
  /** Muda serviços e/ou TaxiDog; consulta de novo se a data já foi escolhida. */
  function alterarSelecao(ids: string[], mantem: boolean) {
    const a = analisar(ids, mantem)
    if (a.erro) { setErro(a.erro); return }
    if (ehPacote && classificarMudancaData(atendimento.dataOperacional, data) === 'pulo' && (a.adicional || a.retirada || a.troca || a.removerTaxi)) {
      setErro('Bloqueado: para outra semana (pulo de banho) só mudam data e horário. Escolha uma data desta semana para trocar serviços.'); return
    }
    invalidar(); setServicoIdsSel(ids); setMantemTaxi(mantem); setCicloId(modoAd ? cicloId : '')
    if (dataEscolhida && (!a.taxiFinal || modoAd)) void consultar({ data, ciclo: a.taxiFinal ? cicloId : '', funcionarioId: funcionarioResponsavelId, ids, mantem })
  }
  function alternarServico(id: string) { alterarSelecao(servicoIdsSel.includes(id) ? servicoIdsSel.filter(item => item !== id) : [...servicoIdsSel, id], mantemTaxi) }
  function escolherData(valor: string) {
    const bloqueio = motivoBloqueio(valor)
    if (bloqueio) { setMotivoDia(bloqueio); return }
    setMotivoDia(null)
    invalidar(); setData(valor); setDataEscolhida(true)
    const outraSemana = ehPacote && classificarMudancaData(atendimento.dataOperacional, valor) === 'pulo'
    if (!taxiFinal) void consultar({ data: valor, ciclo: '', funcionarioId: funcionarioResponsavelId, ids: servicoIdsSel, mantem: mantemTaxi })
    else if (outraSemana && atendimento.taxidog) { setCicloId(atendimento.taxidog.cicloId); void consultar({ data: valor, ciclo: atendimento.taxidog.cicloId, funcionarioId: funcionarioResponsavelId, ids: servicoIdsSel, mantem: mantemTaxi }) }
    else setCicloId('')
  }
  function escolherFuncionario(valor: string) {
    invalidar(); setFuncionarioResponsavelId(valor)
    if (!valor) return setErro('Selecione o funcionário responsável.')
    if (!taxiFinal && dataEscolhida) void consultar({ data, ciclo: '', funcionarioId: valor, ids: servicoIdsSel, mantem: mantemTaxi })
    else if (taxiFinal && cicloId) void consultar({ data, ciclo: cicloId, funcionarioId: valor, ids: servicoIdsSel, mantem: mantemTaxi })
  }
  function escolherCiclo(id: string) {
    invalidar(); setCicloId(id)
    void consultar({ data, ciclo: id, funcionarioId: funcionarioResponsavelId, ids: servicoIdsSel, mantem: mantemTaxi })
  }
  async function confirmar() {
    if (!opcao || !versoes || emAndamento.current) return
    const bloqueio = motivoBloqueio(data)
    if (bloqueio) { setErro(bloqueio); return }
    if (ehPulo && motivoPulo.trim().length < 3) { setErro('Informe o motivo do pulo de banho.'); return }
    const valor = valorAdicional.trim() ? Number(valorAdicional.replace(',', '.')) : originalAdicional
    if (adicionalId && (originalAdicional === null || !valorValidoAtendimento(valor))) {
      setErro('Informe um valor válido para o adicional.')
      return
    }
    emAndamento.current = true; setCarregando(true); setErro(null)
    const intencao: RemarcacaoIntent = {
      chaveIdempotencia: chave.current, atendimentoId: atendimento.id,
      grupoAgendamentoIdEsperado: atendimento.grupoId,
      statusEsperado: atendimento.status as 'agendado' | 'confirmado',
      inicioOperacionalEsperado: atendimento.inicio,
      funcionarioResponsavelIdEsperado: atendimento.funcionarioResponsavelId,
      funcionarioResponsavelId,
      data,
      horarioEscolhido: taxiFinal ? null : opcao.horarioApresentado,
      modalidade: taxiFinal ? 'taxidog' : 'sem_transporte',
      cicloTaxidogId: taxiFinal ? cicloId : null,
      ...(removerId ? { removerAdicionalId: removerId } : {}),
      ...(removerTaxi ? { removerTaxidog: true as const } : {}),
      ...(trocaServicos ? { servicoIds: servicoIdsSel, ...(novoTotal !== null ? { totalEsperado: novoTotal } : {}) } : {}),
      ...(ehPulo ? { motivoPulo: motivoPulo.trim() } : {}),
      ...(modoAd ? { viaAdicionais: true as const } : {}),
      ...(adicionalId && originalAdicional !== null && valor !== null ? { adicional: { servicoId: adicionalId, original: originalAdicional, valor } } : {}),
      ...versoes,
    }
    try {
      const resposta = await remarcarAtendimento(intencao)
      if (resposta.status === 'remarcado') { await onRemarcado(data); return }
      if (resposta.status === 'disponibilidade_alterada' || resposta.status === 'configuracao_alterada') { setOpcao(null); setOpcoes([]) }
      setErro(resposta.mensagem)
    } catch { setErro('Não foi possível remarcar o atendimento. Tente novamente.') }
    finally { emAndamento.current = false; setCarregando(false) }
  }

  const ciclo = ciclos.find((item) => item.id === cicloId)
  const recebido = atendimento.financeiro?.totalRecebido ?? 0
  const aviso = avisoSaldo({ ehPacote, troca: trocaServicos, novoTotal, recebido })
  const faltaBase = faltaParaConfirmar({ funcionarioId: funcionarioResponsavelId, taxiFinal, cicloId, dataEscolhida, carregando, temOpcao: Boolean(opcao), temVersoes: Boolean(versoes),
    calculandoValor: (Boolean(adicionalId) && originalAdicional === null) || (trocaServicos && novoTotal === null) || (ehPacote && pulosUsados === null) })
  const falta = (modoAd && !mudouAlgo ? 'Marque ou retire um adicional.' : '') || faltaBase || (ehPulo && motivoPulo.trim().length < 3 ? 'Informe o motivo do pulo.' : '')
  const valorDigitado = valorAdicional.trim() ? Number(valorAdicional.replace(',', '.')) : originalAdicional
  const quando = taxiFinal ? (ciclo?.nome ?? 'escolha o ciclo') : opcao ? minutos(opcao.horarioApresentado) : 'escolha o horário'
  const resumo = resumoRemarcacao({
    antes: `${diaMes(atendimento.dataOperacional)} ${taxiOriginal ? (atendimento.taxidog?.cicloNome ?? '') : hora(atendimento.inicio)}`.trim(),
    depois: `${diaMes(data)} ${quando}`,
    taxiOriginal, taxiFinal, cicloNome: ciclo?.nome, ehPacote, troca: trocaServicos, servicosDepois,
    adicionalNome: adicionalId ? nomeServico(adicionalId) : undefined, retiradaNome: removerId ? atendimento.servicos.find(item => item.id === removerId)?.nome : undefined,
    valorAdicional: adicionalId && valorDigitado !== null && Number.isFinite(valorDigitado) ? valorDigitado : null,
    valorAtual: atendimento.valorFinal, valorNovo: trocaServicos ? novoTotal : atendimento.valorFinal,
    pulo: ehPulo ? { usa: (pulosUsados ?? 0) + semanasPulo, limite: LIMITE_PULOS_SEM_ADMIN } : null,
  })
  const resumoAd = modoAd ? { linha1: `${diaMes(data)} ${hora(atendimento.inicio)} (mesmo dia e horário)`, linha2: resumo.linha2.replace(/^Remarcação · /, 'Adicionais · ') } : resumo
  const manha = opcoes.filter(item => item.horarioApresentado < 720)
  const tarde = opcoes.filter(item => item.horarioApresentado >= 720)
  const subtitulo = [atendimento.tutorNome, atendimento.vinculoContrato ? atendimento.vinculoContrato.pacoteNome : '', atendimento.vinculoContrato ? `ciclo ${atendimento.vinculoContrato.cicloNumero}` : ''].filter(Boolean).join(' · ')
  const confirmando = carregando && Boolean(opcao)
  const dataExtenso = (() => { const [a, m, d] = data.split('-').map(Number); return new Intl.DateTimeFormat('pt-BR', { weekday: 'short', day: '2-digit', month: '2-digit' }).format(new Date(a, m - 1, d)).replace('.', '').replace(/^./, c => c.toUpperCase()) })()
  const botaoHorario = (item: OpcaoDisponibilidade) => <button type="button" key={item.horarioApresentado} className={'rm-horario' + (opcao?.horarioApresentado === item.horarioApresentado ? ' selecionado' : '')} aria-pressed={opcao?.horarioApresentado === item.horarioApresentado}
    onClick={() => { chave.current = crypto.randomUUID(); setOpcao(item) }}>{minutos(item.horarioApresentado)}</button>

  return <Modal aberto titulo={<span className="novo-agendamento-titulo"><strong>{modoAd ? 'Adicionais' : 'Remarcar'} · {atendimento.petNome}</strong><small>{subtitulo}</small></span>} onClose={carregando ? () => undefined : onClose} maxWidth="min(96vw, 860px)" className="novo-agendamento-modal remarcar-janela">
    <div className="rm">
      <div className="rm-meio">
        <div className="rm-servicos" aria-label="Serviços">
          <span className="rm-rotulo">Serviços</span>
          {ehPacote
            ? listaServicos.map(servico => <span key={servico.id} className="rm-chip travado" title="Serviço do pacote: não pode ser trocado"><span aria-hidden="true">🔒</span>{servico.nome}</span>)
            : listaServicos.map(servico => <button type="button" key={servico.id} className={'rm-chip' + (servicoIdsSel.includes(servico.id) ? ' marcado' : '')} aria-pressed={servicoIdsSel.includes(servico.id)} onClick={() => alternarServico(servico.id)}>{servico.nome}</button>)}
          {listaAdicionais.map(servico => { const marcado = servicoIdsSel.includes(servico.id); return <button type="button" key={servico.id} className={'rm-chip adicional' + (marcado ? ' marcado' : '')} aria-pressed={marcado} onClick={() => alternarServico(servico.id)}>{marcado ? '✓' : '+'} {servico.nome}{servico.precoBase ? ` · ${moeda(servico.precoBase).replace(',00', '')}` : ''}</button> })}
          {taxiOriginal && !modoAd && <label className="rm-taxi"><span>TaxiDog</span><button type="button" role="switch" aria-checked={mantemTaxi} aria-label="TaxiDog (buscar e levar o pet)" className={'rm-interruptor' + (mantemTaxi ? ' ligado' : '')} onClick={(evento) => { evento.stopPropagation(); alterarSelecao(servicoIdsSel, !mantemTaxi) }}><i /></button></label>}
        </div>
        <div className={'rm-colunas' + (modoAd ? ' sem-calendario' : '')}>
          {!modoAd && <div className="rm-esquerda">
            <CalendarioRemarcar data={data} selecionar={escolherData} motivo={ehPacote ? motivoBloqueio : undefined} bloqueadoClicado={setMotivoDia} />
            {ehPacote && <p className={'rm-legenda' + (motivoDia ? ' bloqueio' : '')} role={motivoDia ? 'alert' : 'status'}>{motivoDia ?? avisoCalendario({ classe, semanas: semanasPulo, pulosUsados, limite: LIMITE_PULOS_SEM_ADMIN })}</p>}
          </div>}
          <div className="rm-direita">
            {modoAd && <p className="rm-legenda" role="status">Mesmo dia e horário: {diaMes(data)} às {hora(atendimento.inicio)}. Aqui só mudam os adicionais.</p>}
            {!modoAd && <div className="rm-linha">
              <label className="rm-funcionario">Funcionário
                <select value={funcionarioResponsavelId} onChange={(evento) => escolherFuncionario(evento.target.value)}><option value="">Selecione</option>{agenda.funcionarios.filter((item) => item.ativo).map((item) => <option key={item.id} value={item.id}>{item.nome}</option>)}</select>
              </label>
              <strong className="rm-data">{dataEscolhida || taxiFinal ? dataExtenso : ''}</strong>
            </div>}
            {adicionalId && originalAdicional !== null && <label className="rm-valor-adicional">Valor do adicional
              <input inputMode="decimal" placeholder={originalAdicional.toFixed(2)} value={valorAdicional} disabled={carregando || adicionalComPrecoFixo} onChange={evento => { setValorAdicional(evento.target.value); chave.current = crypto.randomUUID() }} /></label>}
            {modoAd ? null : taxiFinal
              ? <div className="rm-ciclos" role="group" aria-label="Ciclo TaxiDog">{ciclos.map((item) => <button type="button" key={item.id} className={cicloId === item.id ? 'selecionado' : ''} aria-pressed={cicloId === item.id} onClick={() => escolherCiclo(item.id)}><strong>{item.nome}</strong><small>Coleta {item.coletaInicio}–{item.coletaFim}</small></button>)}</div>
              : !dataEscolhida ? <p className="rm-vazio">Escolha a nova data no calendário.</p>
              : carregando && !opcoes.length ? <p className="rm-vazio">Consultando horários…</p>
              : !opcoes.length ? <p className="rm-vazio">Sem horário nesta data</p>
              : <div className="rm-horarios">{manha.length > 0 && <section><h4>Manhã</h4><div>{manha.map(botaoHorario)}</div></section>}{tarde.length > 0 && <section><h4>Tarde</h4><div>{tarde.map(botaoHorario)}</div></section>}</div>}
            {ehPulo && <label className="rm-motivo-pulo">Motivo do pulo<input value={motivoPulo} maxLength={500} placeholder="Ex.: cliente viaja nesta semana" disabled={carregando} onChange={(evento) => setMotivoPulo(evento.target.value)} /></label>}
            {erro && <p className="novo-agendamento-erro rm-erro" role="alert">{erro}</p>}
          </div>
        </div>
      </div>
      {aviso && <p className="rm-aviso" role="alert">{textoAviso(aviso)}</p>}
      <footer className="rm-rodape">
        <div className="rm-resumo" aria-live="polite"><strong>{resumoAd.linha1}</strong><small>{falta || resumoAd.linha2}</small></div>
        <div className="rm-acoes"><Button variant="secondary" onClick={onClose} disabled={carregando}>Cancelar</Button><Button disabled={Boolean(falta) || carregando} onClick={() => void confirmar()}>{confirmando ? (modoAd ? 'Salvando...' : 'Remarcando...') : modoAd ? 'Salvar adicionais' : 'Confirmar remarcação'}</Button></div>
      </footer>
    </div>
  </Modal>
}
function minutos(valor: number) { return `${String(Math.floor(valor / 60)).padStart(2,'0')}:${String(valor % 60).padStart(2,'0')}` }
function hora(valor: string) { const data = new Date(valor); return `${String(data.getHours()).padStart(2,'0')}:${String(data.getMinutes()).padStart(2,'0')}` }
function proximaSegunda(dataIso: string) { return diasDaSemanaSeguinte(dataIso)[0] }
