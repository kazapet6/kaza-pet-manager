import { lazy, Suspense, useContext, useEffect, useMemo, useRef, useState, type ContextType, type ReactNode } from 'react'
import EditorPet from '../components/EditorPet'
import CadastroClienteAgenda from './CadastroClienteAgenda.tsx'
import Button from '../components/ui/Button.tsx'
import Input from '../components/ui/Input.tsx'
import Modal from '../components/ui/Modal.tsx'
import { confirmacaoAgendamentoClient, carregarVersoesConfirmacao } from '../confirmacao/clienteSupabase.ts'
import { valorValidoAtendimento, type ConfirmacaoAgendamentoResposta } from '../confirmacao/contrato.ts'
import { montarIntencaoConfirmacao, type TentativaConfirmacao } from '../confirmacao/dev.ts'
import { AgendaContext } from '../context/AgendaContext.tsx'
import { SistemaContext } from '../context/SistemaContext.tsx'
import { ciclosAtivosNaData } from '../lib/ciclosTaxidog.ts'
import { supabase } from '../lib/supabase.ts'
import { calcularPrecificacao, ErroCadastroPetIncompleto, exigirResponsavelUnico, funcionarioResponsavelDaOpcao, carregarDadosPrecificacaoComCliente, consultarDisponibilidade, minutosParaHora, resumirDisponibilidadeDoCiclo, rotuloEtapaComAcoplamentos } from '../motorDisponibilidade/index.ts'
import type { OpcaoDisponibilidade, ResultadoDisponibilidade, ResultadoDisponibilidadeCiclo } from '../motorDisponibilidade/tipos.ts'
import type { Cliente } from '../types/Cliente.ts'
import type { Pet } from '../types/Pet.ts'
import { buscarClientes, construirEntradaNovoAgendamento, criarControleConsultas, diasDoCalendario, deslocarMes, pendenciasPet, petsDoCliente } from './novoAgendamento.ts'
import { horario, type ContextoGrade } from './gradeTemporal.ts'
import { listarCreditosDoPet, fluxo044 } from '../contratos/clienteReaproveitamento.ts'
import { adicionaisDePacoteVisiveis, confirmarComCredito, creditosUsaveis, montarLinhasRevisao, montarPedidoCredito, motivoNaoPodeMarcar, normalizarSelecao, type CreditoUsavel, type LinhaRevisao } from './usoCredito.ts'
import { camposNecessariosDisponibilidade, camposNecessariosPrecificacao } from '../../../supabase/functions/_shared/motor/cadastroPet.ts'
import { ErroProcedimentoIncluso, ROTULOS_PROCEDIMENTOS } from '../../../supabase/functions/_shared/motor/procedimentos.ts'
import { resolverServicos } from '../../../supabase/functions/_shared/motor/regras.ts'

const VendaAgenda = lazy(() => import('../contratos/Contratos').then(m => ({ default: m.VendaAgenda })))
type Props = { aberto: boolean; dataInicial: string; contextoInicial?: ContextoGrade; onClose: () => void; onConfirmado: (data: string, origem?: 'contrato' | 'contrato_pendente') => Promise<void> }
type EtapaFluxo = 1 | 2 | 3 | 4 | 5 | 6
type ModalidadeSelecionada = '' | 'sem_transporte' | 'taxidog'
type AgendaContextType = ContextType<typeof AgendaContext>
type EstadoPreco = { status: 'inativo' | 'carregando' } | { status: 'pronto'; valor: number; servicos: { servicoId: string; servicoNome: string; valorCalculado: number }[] } | { status: 'erro'; mensagem?:string }

export default function NovoAgendamentoModal({ aberto, dataInicial, contextoInicial, onClose, onConfirmado }: Props) {
  const sistema = useContext(SistemaContext)
  const agenda = useContext(AgendaContext)
  const [etapa, setEtapa] = useState<EtapaFluxo>(1)
  const [buscaCliente, setBuscaCliente] = useState('')
  const [clienteId, setClienteId] = useState('')
  const [petId, setPetId] = useState('')
  const [editandoPet, setEditandoPet] = useState(false)
  const [cadastrandoCliente, setCadastrandoCliente] = useState(false)
  const [editandoCliente, setEditandoCliente] = useState(false)
  const [vendendoContrato, setVendendoContrato] = useState(false)
  const [cadastrandoPet, setCadastrandoPet] = useState(false)
  const [servicoIds, setServicoIds] = useState<string[]>([])
  const [data, setData] = useState('')
  const [modalidade, setModalidade] = useState<ModalidadeSelecionada>('')
  const [cicloTaxidogId, setCicloTaxidogId] = useState('')
  const [funcionarioSelecionadoId, setFuncionarioSelecionadoId] = useState('')
  const [funcionarioResponsavelId, setFuncionarioResponsavelId] = useState('')
  const [resultado, setResultado] = useState<ResultadoDisponibilidade | null>(null)
  const [resultadosCiclos, setResultadosCiclos] = useState<Record<string, ResultadoDisponibilidadeCiclo> | null>(null)
  const [opcao, setOpcao] = useState<OpcaoDisponibilidade | null>(null)
  const [consultando, setConsultando] = useState(false)
  const [erro, setErro] = useState<string | null>(null)
  const [versoes, setVersoes] = useState<{ versaoConfiguracaoConsultada: number; versaoOcupacaoConsultada: number } | null>(null)
  const [tentativa, setTentativa] = useState<TentativaConfirmacao | null>(null)
  const [confirmando, setConfirmando] = useState(false)
  const [erroConfirmacao, setErroConfirmacao] = useState<string | null>(null)
  const [respostaConfirmacao, setRespostaConfirmacao] = useState<ConfirmacaoAgendamentoResposta | null>(null)
  const [formaPrevista, setFormaPrevista] = useState<import('../confirmacao/contrato.ts').FormaPagamentoPrevista | ''>('')
  const [valoresDigitados, setValoresDigitados] = useState<Record<string, string>>({})
  const [preco, setPreco] = useState<EstadoPreco>({ status: 'inativo' })
  const [creditosPet, setCreditosPet] = useState<{ creditos: CreditoUsavel[]; adicionaisSuportados: boolean; funcionarios: { id: string; nome: string }[] } | null>(null)
  const [creditosMarcados, setCreditosMarcados] = useState<string[]>([])
  const [creditoConfirmado, setCreditoConfirmado] = useState(false)
  const consultas = useRef(criarControleConsultas())
  const consultaPreco = useRef(0)
  const confirmacaoEmAndamento = useRef(false)
  useEffect(() => () => { consultas.current.invalidar(); consultaPreco.current += 1 }, [])
  const recarregarCatalogo = sistema.recarregarDados
  useEffect(() => {
    if (aberto) void recarregarCatalogo?.(true).catch(() => {})
  }, [aberto, recarregarCatalogo])

  const cliente = sistema.clientes.find((item) => item.id === clienteId)
  const pet = sistema.pets.find((item) => item.id === petId)
  const camposPet = pet ? pendenciasPet(pet) : []
  const clientesEncontrados = useMemo(() => buscarClientes(sistema.clientes, buscaCliente), [sistema.clientes, buscaCliente])
  const pets = useMemo(() => petsDoCliente(sistema.pets, clienteId), [sistema.pets, clienteId])
  const servicos = agenda.servicos.filter((item) => item.ativo && !item.exigeCreditoDeServicoId)
  const prevalidacao = useMemo(() => {
    if (!pet || !servicoIds.length || agenda.carregandoAgenda) return { campos: [], erro: null }
    try {
      const resolvidos = resolverServicos({ servicoIds }, { servicos: agenda.servicos, dependencias: agenda.servicoDependencias })
      const campos = [...new Set([
        ...camposNecessariosPrecificacao(pet, resolvidos, { regrasPreco: agenda.servicoRegrasPreco }),
        ...camposNecessariosDisponibilidade(pet, resolvidos, {
          elegibilidade: { especies: agenda.servicoEspecies, portes: agenda.servicoPortes, racasBloqueadas: agenda.servicoRacasBloqueadas },
          modificadoresDuracao: agenda.servicoModificadores, etapas: agenda.servicoEtapas, recursosEtapas: agenda.servicoEtapaRecursos,
        }),
      ])]
      return { campos, erro: null }
    } catch (error) { return { campos: [], erro: error instanceof ErroProcedimentoIncluso ? error.message : "A configuração de dependências dos serviços selecionados precisa ser revisada." } }
  }, [agenda, pet, servicoIds])
  const servicosSelecionados = agenda.servicos.filter((item) => item.ativo && servicoIds.includes(item.id))
  const creditosDoPet = creditosPet?.creditos ?? []
  const selecaoCredito = normalizarSelecao({ servicoIds, marcados: creditosMarcados, creditos: creditosDoPet, catalogo: agenda.servicos, somenteCreditos: creditosPet ? !creditosPet.adicionaisSuportados : false })
  const creditosEscolhidos = creditosDoPet.filter((item) => selecaoCredito.marcados.includes(item.chave))
  const usandoCredito = creditosEscolhidos.length > 0
  const modalidadeDoCredito = creditosEscolhidos[0]?.modalidade ?? null
  const ciclos = useMemo(() => data ? ciclosAtivosNaData(agenda.taxidogCiclos.map((ciclo) => ({ ...ciclo, diasSemana: agenda.taxidogCicloDias.filter((dia) => dia.cicloId === ciclo.id && dia.ativo).map((dia) => dia.diaSemana) })), data).sort((a, b) => a.ordem - b.ordem).filter((ciclo) => !(modalidadeDoCredito === 'taxidog' && creditosEscolhidos[0]?.taxidogCicloId) || ciclo.id === creditosEscolhidos[0]?.taxidogCicloId) : [], [agenda.taxidogCiclos, agenda.taxidogCicloDias, data, modalidadeDoCredito, creditosEscolhidos])
  useEffect(() => {
    setCreditosPet(null); setCreditosMarcados([]); setServicoIds([])
    if (!aberto || !petId) return
    let vivo = true
    // Servidor antigo ou erro: o bloco de crédito simplesmente não aparece e o agendamento avulso segue como sempre.
    void listarCreditosDoPet(petId).then((r) => { if (vivo) setCreditosPet({ creditos: creditosUsaveis(r.ciclos), adicionaisSuportados: r.adicionaisSuportados, funcionarios: r.funcionarios }) }).catch(() => {})
    return () => { vivo = false }
  }, [aberto, petId])

  const cicloSelecionado = ciclos.find((item) => item.id === cicloTaxidogId)

  function alternarCredito(chave: string) {
    const novos = creditosMarcados.includes(chave) ? creditosMarcados.filter((item) => item !== chave) : [...creditosMarcados, chave]
    const n = normalizarSelecao({ servicoIds, marcados: novos, creditos: creditosDoPet, catalogo: agenda.servicos, somenteCreditos: creditosPet ? !creditosPet.adicionaisSuportados : false })
    setCreditosMarcados(n.marcados); setServicoIds(n.servicoIds); setModalidade(''); setCicloTaxidogId(''); invalidarResultado()
  }
  function invalidarResultado() { setCreditoConfirmado(false); consultas.current.invalidar(); consultaPreco.current += 1; setResultado(null); setResultadosCiclos(null); setOpcao(null); setFuncionarioResponsavelId(''); setVersoes(null); setTentativa(null); setRespostaConfirmacao(null); setErroConfirmacao(null); setPreco({ status: 'inativo' }); setValoresDigitados({}); setErro(null); setConsultando(false) }
  function selecionarCliente(item: Cliente) {
    setBuscaCliente(item.nome)
    if (item.id === clienteId) return
    setClienteId(item.id)
    setPetId('')
    setServicoIds([])
    invalidarResultado()
  }
  function alterarServico(id: string) {
    const atuais = servicoIds.includes(id) ? servicoIds.filter((item) => item !== id) : [...servicoIds, id]
    const n = normalizarSelecao({ servicoIds: atuais, marcados: creditosMarcados, creditos: creditosDoPet, catalogo: agenda.servicos, somenteCreditos: creditosPet ? !creditosPet.adicionaisSuportados : false })
    setServicoIds(n.servicoIds); setModalidade(''); setCicloTaxidogId(''); invalidarResultado()
  }

  async function consultar(dataConsulta = data, modalidadeConsulta = modalidade, cicloConsulta = cicloTaxidogId) {
    if (!pet || !servicoIds.length || !dataConsulta) return setErro('Revise pet, serviços e data antes de consultar.')
    if (prevalidacao.campos.length || prevalidacao.erro) return
    if (!modalidadeConsulta) return setErro('Escolha como o pet chegará até nós.')
    const token = consultas.current.iniciar()
    setConsultando(true); setErro(null); setResultado(null); setResultadosCiclos(null); setOpcao(null); setFuncionarioResponsavelId(''); setVersoes(null)
    try {
      const entrada = construirEntradaNovoAgendamento({ petId, servicoIds, data: dataConsulta, modalidade: modalidadeConsulta, cicloTaxidogId: cicloConsulta, funcionarioSelecionadoId })
      if (modalidadeConsulta === 'taxidog') {
        if (!ciclos.length) { if (consultas.current.atual(token)) setErro(`Não há ciclos TaxiDog disponíveis em ${dataCurta(dataConsulta)}.`); return }
        const [respostas, versoesConsulta] = await Promise.all([
          Promise.all(ciclos.map(async (ciclo) => {
            const resultadoDisponibilidade = exigirResponsavelUnico(await consultarDisponibilidade({ ...entrada, cicloTaxidogId: ciclo.id }))
            return [ciclo.id, resumirDisponibilidadeDoCiclo(resultadoDisponibilidade)] as const
          })),
          carregarVersoesConfirmacao(),
        ])
        if (consultas.current.atual(token)) { setResultadosCiclos(Object.fromEntries(respostas)); setVersoes(versoesConsulta) }
      } else {
        const [resposta, versoesConsulta] = await Promise.all([consultarDisponibilidade(entrada), carregarVersoesConfirmacao()])
        if (consultas.current.atual(token)) {
          const validada = exigirResponsavelUnico(resposta)
          setResultado(validada); setVersoes(versoesConsulta)
          if (dataConsulta === dataInicial && validada.estado === 'OK') selecionarOpcao(validada.opcoes.find(item => item.horarioApresentado === contextoInicial?.horario) ?? null)
        }
      }
    } catch (error) {
      if (consultas.current.atual(token)) setErro(mensagemErro(error))
    } finally {
      if (consultas.current.atual(token)) setConsultando(false)
    }
  }

  function escolherData(novaData: string) {
    setData(novaData)
    setModalidade('')
    setCicloTaxidogId('')
    invalidarResultado()
  }

  function escolherFuncionario(id: string) {
    setFuncionarioSelecionadoId(id)
    setModalidade('')
    setCicloTaxidogId('')
    invalidarResultado()
  }

  function selecionarOpcao(novaOpcao: OpcaoDisponibilidade | null) {
    const responsavel = novaOpcao ? funcionarioResponsavelDaOpcao(novaOpcao) : null
    setOpcao(responsavel ? novaOpcao : null)
    setFuncionarioResponsavelId(responsavel ?? '')
    if (novaOpcao && !responsavel) setErro('Nenhum funcionário pode assumir o atendimento completo nesta opção.')
  }

  function escolherCiclo(id: string) {
    const disponibilidade = resultadosCiclos?.[id]
    if (!disponibilidade?.disponivel || !disponibilidade.opcao) return
    setCicloTaxidogId(id)
    selecionarOpcao(disponibilidade.opcao)
  }

  async function confirmar() {
    if (confirmacaoEmAndamento.current || !opcao || !versoes || !modalidade || preco.status !== 'pronto') return
    const valoresNegociados = preco.servicos.flatMap(servico => {
      const valor = valoresDigitados[servico.servicoId]?.trim()
      if (!valor || !servicoIds.includes(servico.servicoId)) return []
      const final = Number(valor.replace(',', '.'))
      return final === servico.valorCalculado ? [] : [{ servicoId: servico.servicoId, original: servico.valorCalculado, final }]
    })
    if (valoresNegociados.some(ajuste => !valorValidoAtendimento(ajuste.final))) {
      setErroConfirmacao('Informe valores válidos, com até duas casas decimais.')
      return
    }
    const montada = montarIntencaoConfirmacao({
      valoresNegociados,
      formaPagamentoPrevista: formaPrevista || undefined,
      ...(modalidade === 'taxidog' ? { inicioTaxiDogConsultado: opcao.horarioApresentado } : {}),
      petId, servicoIds, data, horarioEscolhido: opcao.horarioApresentado,
      modalidade, cicloTaxidogId: modalidade === 'taxidog' ? cicloTaxidogId : null,
      preferenciaFuncionario: funcionarioSelecionadoId ? 'obrigatorio' : 'automatico', funcionarioPreferidoId: funcionarioSelecionadoId || null, funcionarioResponsavelId,
      ...versoes,
    }, tentativa)
    if (montada.erros.length) { setErroConfirmacao('Os dados da confirmação ficaram inválidos. Consulte novamente.'); return }
    setTentativa(montada.tentativa); setConfirmando(true); setErroConfirmacao(null); setRespostaConfirmacao(null); confirmacaoEmAndamento.current = true
    let confirmou = false
    try {
      const resposta = await confirmacaoAgendamentoClient.confirmar(montada.intencao)
      setRespostaConfirmacao(resposta)
      if (resposta.status === 'confirmado') {
        confirmou = true
        await onConfirmado(data)
        return
      }
      if (resposta.status === 'disponibilidade_alterada' || resposta.status === 'configuracao_alterada') {
        const mensagem = resposta.status === 'configuracao_alterada'
          ? resposta.mensagem
          : modalidade === 'taxidog'
            ? 'Não há mais disponibilidade neste ciclo para a data selecionada.'
            : 'Este horário não está mais disponível.'
        invalidarResultado(); setErro(mensagem); setEtapa(5); return
      }
      if (resposta.codigo === 'IDEMPOTENCIA_CONFLITANTE') setTentativa(null)
      setErroConfirmacao(mensagemConfirmacao(resposta))
    } catch (erro) {
      setErroConfirmacao(erro instanceof Error ? erro.message : 'A confirmação não retornou um resultado verificável.')
    } finally {
      if (!confirmou) { confirmacaoEmAndamento.current = false; setConfirmando(false) }
    }
  }
  async function confirmarCredito() {
    if (confirmacaoEmAndamento.current || !opcao || !usandoCredito || preco.status !== 'pronto') return
    const inicio = modalidade === 'taxidog' ? opcao.cicloTaxidog?.coletaInicio : opcao.horarioApresentado
    if (inicio === undefined || !funcionarioResponsavelId) { setErroConfirmacao('Os dados da confirmação ficaram inválidos. Consulte novamente.'); return }
    setConfirmando(true); setErroConfirmacao(null); confirmacaoEmAndamento.current = true
    let confirmou = false
    try {
      await confirmarComCredito(fluxo044, montarPedidoCredito({ marcados: creditosEscolhidos, adicionalIds: selecaoCredito.adicionalIds, data, horario: minutosParaHora(inicio), funcionarioResponsavelId }))
      confirmou = true; setCreditoConfirmado(true)
      await onConfirmado(data)
    } catch (erro) {
      if (!confirmou) setErroConfirmacao(erro instanceof Error ? erro.message : 'Não foi possível usar o crédito. Nada foi criado.')
    } finally {
      if (!confirmou) { confirmacaoEmAndamento.current = false; setConfirmando(false) }
    }
  }
  async function calcularValorRevisao(opcaoAtual: OpcaoDisponibilidade) {
    const token = ++consultaPreco.current
    setPreco({ status: 'carregando' })
    try {
      const dadosPreco = await carregarDadosPrecificacaoComCliente(petId, supabase)
      const calculada = calcularPrecificacao(dadosPreco.pet, opcaoAtual.servicos, dadosPreco.dados)
      if (consultaPreco.current === token) setPreco({ status: 'pronto', valor: calculada.valorCalculadoAtendimento, servicos: calculada.servicos })
    } catch(error) {
      if (consultaPreco.current === token) setPreco({ status: 'erro',mensagem:error instanceof ErroCadastroPetIncompleto?error.message:undefined })
    }
  }
  function voltar() { if (etapa > 1) setEtapa((etapa - 1) as EtapaFluxo) }
  function avancar() {
    if (etapa === 1 && cliente) setEtapa(2)
    else if (etapa === 2 && pet) setEtapa(3)
    else if (etapa === 3 && servicoIds.length && !prevalidacao.campos.length && !prevalidacao.erro) setEtapa(4)
    else if (etapa === 4 && data) { setEtapa(5); if (modalidadeDoCredito) { setModalidade(modalidadeDoCredito); void consultar(data, modalidadeDoCredito, '') } else if (modalidade) void consultar(data, modalidade, '') }
    else if (etapa === 5 && opcao) { setEtapa(6); void calcularValorRevisao(opcao) }
  }

  const carregando = sistema.carregando || agenda.carregandoAgenda
  const erroCatalogo = sistema.erro || agenda.erroAgenda
  if (aberto && vendendoContrato && cliente && pet) return <Suspense fallback={<Modal aberto titulo="Vender contrato" onClose={() => setVendendoContrato(false)}><p role="status">Carregando venda de contrato…</p></Modal>}>
    <VendaAgenda clienteId={cliente.id} petId={pet.id} dataInicial={data || dataInicial} onClose={() => setVendendoContrato(false)} onConcluido={(dataVenda, pendente) => { void onConfirmado(dataVenda, pendente ? 'contrato_pendente' : 'contrato').catch(() => onClose()) }} />
  </Suspense>
  return <Modal aberto={aberto} titulo={<span className="novo-agendamento-titulo"><strong>Novo agendamento</strong><small>Crie um novo atendimento</small></span>} onClose={confirmando ? () => undefined : onClose} maxWidth="min(92vw, 1180px)" className="novo-agendamento-modal">
    <div className="novo-agendamento">
      <ResumoLateral etapa={etapa} cliente={cliente} pet={pet} servicos={servicosSelecionados.map((item) => selecaoCredito.creditoServicoIds.includes(item.id) ? item.nome + ' (crédito)' : item.nome)} modalidade={modalidade} cicloNome={ciclos.find((item) => item.id === cicloTaxidogId)?.nome} funcionarioNome={agenda.funcionarios.find((item)=>item.id===funcionarioResponsavelId)?.nome} funcionarioAutomatico={!funcionarioSelecionadoId} data={data} opcao={opcao} />
      <main className={`novo-agendamento-principal${etapa === 3 ? ' novo-agendamento-principal--servicos' : ''}`}>
        {contextoInicial && <p className="agenda-sugestao-contexto">{etapa === 3 && <IconeBarraAgenda tipo="calendario" />}Sugestão: {dataCurta(dataInicial)}{contextoInicial.horario !== undefined ? ` às ${horario(contextoInicial.horario)}` : ''}{contextoInicial.funcionarioNome ? ` · referência visual de ${contextoInicial.funcionarioNome}` : ''}. Escolha explicitamente a data e o funcionário antes de consultar a disponibilidade.</p>}
        {etapa === 3 && cliente && pet && <BarraServicosAgenda cliente={cliente} pet={pet} editarCliente={() => setEditandoCliente(true)} editarPet={() => setEditandoPet(true)} venderContrato={() => setVendendoContrato(true)} />}
        {etapa < 3 && cliente && <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, marginBottom: 12 }}>
          <Button variant="secondary" onClick={() => setEditandoCliente(true)}>Editar cliente</Button>
          {etapa >= 2 && pet && <Button variant="secondary" onClick={() => setEditandoPet(true)}>Editar pet</Button>}
        </div>}
        {etapa === 2 && pet && camposPet.length > 0 && <div role="status" className="novo-agendamento-erro">
          <p>Dados ausentes no cadastro de {pet.nome}: {camposPet.join(', ')}. A necessidade depende dos serviços escolhidos.</p>
          <Button variant="secondary" onClick={() => setEditandoPet(true)}>Editar cadastro do pet</Button>
        </div>}
        {etapa >= 3 && pet && prevalidacao.campos.length > 0 && <div role="alert" className="novo-agendamento-erro">
          <p>Complete o cadastro de {pet.nome}: {prevalidacao.campos.join(', ')}.</p>
          <Button variant="secondary" onClick={() => setEditandoPet(true)}>Editar cadastro do pet</Button>
        </div>}
        {etapa === 3 && prevalidacao.erro && <p role="alert">{prevalidacao.erro}</p>}
        {editandoCliente && cliente && <CadastroClienteAgenda key={cliente.id} buscaInicial={cliente.nome} clienteEmEdicao={cliente} onClose={() => setEditandoCliente(false)} onSelecionado={(item) => { setBuscaCliente(item.nome); setEditandoCliente(false) }} />}
        {cadastrandoCliente && <CadastroClienteAgenda buscaInicial={buscaCliente} onClose={() => setCadastrandoCliente(false)} onSelecionado={(item, novo) => { selecionarCliente(item); setCadastrandoCliente(false); setEtapa(2); if (novo) setCadastrandoPet(true) }} />}
        {cadastrandoPet && clienteId && <EditorPet key={`novo-${clienteId}`} clienteInicialId={clienteId} fixarCliente onClose={() => setCadastrandoPet(false)} onCreated={(novo) => { setPetId(novo.id); setServicoIds([]); invalidarResultado(); setEtapa(3) }} />}
        {editandoPet && pet && <EditorPet key={pet.id} pet={pet} fixarCliente onClose={() => setEditandoPet(false)} onSaved={invalidarResultado} />}
        {etapa === 5 && modalidade === 'sem_transporte' && data === dataInicial && contextoInicial?.horario !== undefined && resultado && !consultando && <p role="status" className="agenda-sugestao-contexto">{resultado.estado === 'OK' && resultado.opcoes.some(item => item.horarioApresentado === contextoInicial.horario) ? 'O horário sugerido foi validado. Confira a equipe e as etapas na revisão.' : 'O horário sugerido não foi validado. Escolha uma das opções permitidas abaixo ou consulte outra data.'}</p>}
        {carregando ? <Estado titulo="Carregando dados..." texto="Preparando clientes, pets e serviços." />
          : erroCatalogo ? <Estado titulo="Não foi possível preparar o agendamento" texto={erroCatalogo} />
            : etapa === 1 ? <EtapaCliente busca={buscaCliente} alterarBusca={(valor) => { setBuscaCliente(valor); if (cliente && valor !== cliente.nome) { setClienteId(''); setPetId(''); setServicoIds([]); invalidarResultado() } }} encontrados={clientesEncontrados} cliente={cliente} selecionar={selecionarCliente} cadastrar={() => setCadastrandoCliente(true)} />
              : etapa === 2 ? <EtapaPet cliente={cliente!} pets={pets} petId={petId} selecionar={(id) => { setPetId(id); invalidarResultado() }} cadastrar={() => setCadastrandoPet(true)} />
                : etapa === 3 ? <EtapaServicos servicos={servicos} selecionados={servicoIds} alterar={alterarServico} creditos={creditosDoPet} marcados={selecaoCredito.marcados} alternarCredito={alternarCredito} creditoServicoIds={selecaoCredito.creditoServicoIds} adicionaisDePacote={creditosPet?.adicionaisSuportados ? adicionaisDePacoteVisiveis(agenda.servicos, selecaoCredito.creditoServicoIds) : []} extrasBloqueados={Boolean(creditosPet && !creditosPet.adicionaisSuportados && usandoCredito)} />
                  : etapa === 4 ? <EtapaDataFuncionario data={data} dataVisivelInicial={dataInicial} escolherData={escolherData} funcionarios={agenda.funcionarios.filter((item)=>item.ativo)} funcionarioId={funcionarioSelecionadoId} alterarFuncionario={escolherFuncionario} />
                    : etapa === 5 ? <EtapaTransporteDisponibilidade data={data} modalidade={modalidade} modalidadeFixa={modalidadeDoCredito} alterarModalidade={(valor) => { setModalidade(valor); setCicloTaxidogId(''); invalidarResultado(); void consultar(data, valor, '') }} ciclos={ciclos} resultadosCiclos={resultadosCiclos} cicloId={cicloTaxidogId} alterarCiclo={escolherCiclo} resultado={resultado} opcao={opcao} consultando={consultando} erro={erro} consultar={() => void consultar()} selecionar={selecionarOpcao} />
                      : opcao && cliente && pet ? <EtapaRevisao cliente={cliente} pet={pet} funcionarioNome={agenda.funcionarios.find((item)=>item.id===funcionarioResponsavelId)?.nome ?? 'Não identificado'} data={data} modalidade={modalidade} cicloNome={cicloSelecionado?.nome} opcao={opcao} preco={preco} valoresDigitados={valoresDigitados} editarValor={(id, valor) => setValoresDigitados(atuais => ({ ...atuais, [id]: valor }))} formaPrevista={formaPrevista} editarFormaPrevista={setFormaPrevista} confirmarEmAndamento={confirmando} tentarPreco={() => void calcularValorRevisao(opcao)} credito={usandoCredito && preco.status === 'pronto' ? { creditoServicoIds: selecaoCredito.creditoServicoIds, ...montarLinhasRevisao({ solicitados: opcao.servicos.filter((item) => item.origem === 'solicitado'), valoresCalculados: preco.servicos, creditoServicoIds: selecaoCredito.creditoServicoIds, catalogo: agenda.servicos }) } : undefined} usandoCredito={usandoCredito} /> : <Estado titulo="Opção desatualizada" texto="Volte e consulte novamente a disponibilidade." />}
        {etapa === 6 && erroConfirmacao && <div className="novo-confirmacao-feedback erro" role="alert"><strong>Não foi possível concluir</strong><p>{erroConfirmacao}</p></div>}
        {etapa === 6 && (respostaConfirmacao?.status === 'confirmado' || creditoConfirmado) && <div className="novo-confirmacao-feedback sucesso" role="status"><strong>Agendamento confirmado com sucesso.</strong>{modalidade === "taxidog" && <span>Confira a janela de coleta e as previsões na revisão acima.</span>}</div>}
      </main>
      {!carregando && !erroCatalogo && (etapa === 6
        ? <RodapeConfirmacao pet={pet} servicos={servicosSelecionados.map((item) => selecaoCredito.creditoServicoIds.includes(item.id) ? item.nome + ' (crédito)' : item.nome)} data={data} voltar={voltar} confirmando={confirmando} podeConfirmar={preco.status === 'pronto'} confirmar={() => void (usandoCredito ? confirmarCredito() : confirmar())} />
        : <Rodape etapa={etapa} mostrarAvisoValor={etapa === 5} cliente={cliente} pet={pet} servicos={servicosSelecionados.map((item) => item.nome)} data={data} opcao={modalidade === 'taxidog' ? null : opcao} voltar={voltar} avancar={avancar} cancelar={onClose} podeAvancar={Boolean(etapa === 1 ? cliente : etapa === 2 ? pet : etapa === 3 ? servicoIds.length && !prevalidacao.campos.length && !prevalidacao.erro : etapa === 4 ? data : etapa === 5 ? opcao && funcionarioResponsavelId : false)} />)}
    </div>
  </Modal>
}

function ResumoLateral({ etapa, cliente, pet, servicos, modalidade, cicloNome, funcionarioNome, funcionarioAutomatico, data, opcao }: { etapa: EtapaFluxo; cliente?: Cliente; pet?: Pet; servicos: string[]; modalidade: ModalidadeSelecionada; cicloNome?: string; funcionarioNome?: string; funcionarioAutomatico: boolean; data: string; opcao: OpcaoDisponibilidade | null }) {
  const itens = [
    { titulo: 'Cliente', valor: cliente?.nome }, { titulo: 'Pet', valor: pet?.nome },
    { titulo: 'Serviços', valor: servicos.join(', ') },
    { titulo: 'Data e funcionário', valor: [data ? dataCurta(data) : '', funcionarioAutomatico ? funcionarioNome ? `Automático · ${funcionarioNome}` : 'Automático' : funcionarioNome].filter(Boolean).join(' · ') },
    { titulo: 'Transporte e disponibilidade', valor: `${modalidade === 'taxidog' ? `TaxiDog${cicloNome ? ` · ${cicloNome}` : ''}` : modalidade === 'sem_transporte' ? 'Sem transporte' : ''}${modalidade !== 'taxidog' && opcao ? ` · ${minutosParaHora(opcao.horarioApresentado)}` : ''}` },
    { titulo: 'Revisão', valor: etapa === 6 ? 'Pronta para conferir' : '' },
  ]
  return <aside className="novo-agendamento-resumo"><header><span>Resumo</span><strong>{pet?.nome || cliente?.nome || 'Novo atendimento'}</strong></header><ol>{itens.map((item, indice) => <li key={item.titulo} className={etapa === indice + 1 ? 'atual' : etapa > indice + 1 ? 'concluida' : ''}><i>{etapa > indice + 1 ? '✓' : indice + 1}</i><div><strong>{item.titulo}</strong><span>{item.valor || 'Não selecionado'}</span></div></li>)}</ol></aside>
}

function EtapaCliente({ busca, alterarBusca, encontrados, cliente, selecionar, cadastrar }: { busca: string; alterarBusca: (v: string) => void; encontrados: Cliente[]; cliente?: Cliente; selecionar: (c: Cliente) => void; cadastrar: () => void }) {
  return <EtapaCabecalho numero="01" titulo="Selecione o cliente" texto="Busque pelo nome ou telefone do tutor."><div style={{ marginBottom: 12 }}><Button variant="secondary" onClick={cadastrar}>＋ Cadastrar cliente</Button></div><div className="novo-busca-grande"><span aria-hidden="true">⌕</span><Input value={busca} placeholder="Buscar cliente por nome ou telefone..." onChange={(evento) => alterarBusca(evento.target.value)} /></div>{busca && !cliente && (encontrados.length ? <div className="novo-cliente-resultados">{encontrados.map((item) => <button type="button" key={item.id} onClick={() => selecionar(item)}><span><strong>{item.nome}</strong><small>{item.whatsapp || 'Telefone não informado'}</small></span><i>Selecionar</i></button>)}</div> : <p className="novo-agendamento-vazio">Nenhum cliente encontrado.</p>)}{cliente && <div className="novo-selecionado"><span>{inicial(cliente.nome)}</span><div><small>Cliente selecionado</small><strong>✓ {cliente.nome}</strong><p>{cliente.whatsapp || 'Telefone não informado'}</p></div></div>}</EtapaCabecalho>
}

function EtapaPet({ cliente, pets, petId, selecionar, cadastrar }: { cliente: Cliente; pets: Pet[]; petId: string; selecionar: (id: string) => void; cadastrar: () => void }) {
  return <EtapaCabecalho numero="02" titulo="Qual pet será atendido?" texto={`Pets cadastrados para ${cliente.nome}.`}><div style={{ marginBottom: 12 }}><Button variant="secondary" onClick={cadastrar}>＋ Cadastrar pet</Button></div>{pets.length ? <div className="novo-pets-visuais">{pets.map((pet) => <button type="button" className={petId === pet.id ? 'selecionada' : ''} key={pet.id} onClick={() => selecionar(pet.id)}><span>{inicial(pet.nome)}</span><div><strong>{pet.nome}</strong><small>{rotuloEspecie(pet.especie)} · {pet.racaNome || 'Raça não informada'}</small><small>{pet.porte ? `Porte ${pet.porte}` : 'Porte não informado'}{cadastroIncompleto(pet) ? ' · Cadastro incompleto' : ''}</small></div>{petId === pet.id && <i>✓</i>}</button>)}</div> : <p className="novo-agendamento-vazio">Este cliente não possui pets cadastrados.</p>}</EtapaCabecalho>
}

function IconeBarraAgenda({ tipo }: { tipo: 'cliente' | 'pet' | 'editar' | 'pacote' | 'calendario' }) {
  return <svg aria-hidden="true" focusable="false" viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
    {tipo === 'cliente' ? <><circle cx="12" cy="7" r="4" /><path d="M4 21v-2a8 8 0 0 1 16 0v2z" /></> :
      tipo === 'pet' ? <g fill="currentColor" stroke="none"><ellipse cx="5" cy="10" rx="2.5" ry="3.5" transform="rotate(-25 5 10)" /><ellipse cx="10" cy="5" rx="2.5" ry="3.5" /><ellipse cx="16" cy="6" rx="2.5" ry="3.5" transform="rotate(15 16 6)" /><ellipse cx="20" cy="11" rx="2.5" ry="3.5" transform="rotate(25 20 11)" /><path d="M12 11c-3 0-4 3-6 5-3 4 1 6 4 4 2-1 2-1 4 0 3 2 7 0 4-4-2-2-3-5-6-5z" /></g> :
      tipo === 'editar' ? <><path d="m14 5 5 5M4 20l5-1 12-12-5-5L4 14z" /></> :
      tipo === 'pacote' ? <><path d="m12 2 9 5v10l-9 5-9-5V7zM3 7l9 5 9-5M12 12v10M7.5 4.5l9 5" /></> :
      <><rect x="3" y="5" width="18" height="16" rx="2" /><path d="M7 3v4M17 3v4M3 10h18" /></>}
  </svg>
}

function BarraServicosAgenda({ cliente, pet, editarCliente, editarPet, venderContrato }: { cliente: Cliente; pet: Pet; editarCliente: () => void; editarPet: () => void; venderContrato: () => void }) {
  return <div className="novo-barra-servicos">
    <div className="novo-barra-servicos-identidade">
      <div className="novo-barra-servicos-pessoa"><IconeBarraAgenda tipo="cliente" /><div><small>Cliente</small><strong title={cliente.nome}>{cliente.nome}</strong></div></div>
      <div className="novo-barra-servicos-pessoa novo-barra-servicos-pet"><IconeBarraAgenda tipo="pet" /><div><small>Pet</small><strong title={pet.nome}>{pet.nome}</strong></div></div>
    </div>
    <div className="novo-barra-servicos-acoes">
      <button type="button" onClick={editarCliente}><IconeBarraAgenda tipo="editar" /><span>Editar cliente</span></button>
      <button type="button" onClick={editarPet}><IconeBarraAgenda tipo="pet" /><span>Editar pet</span></button>
      <button type="button" className="novo-barra-servicos-venda" onClick={venderContrato}><IconeBarraAgenda tipo="pacote" /><span>+ Vender pacote</span></button>
    </div>
  </div>
}

function BlocoCreditoPacote({ creditos, marcados, alternar }: { creditos: CreditoUsavel[]; marcados: string[]; alternar: (chave: string) => void }) {
  if (!creditos.length) return null
  return <section className="novo-credito-pacote" aria-label="Crédito de pacote disponível"><h4>Este pet tem crédito de pacote disponível</h4><p>Marque para usar o crédito neste agendamento (não será cobrado de novo). O serviço do crédito entra sozinho na lista.</p>{creditos.map((credito) => { const motivo = marcados.includes(credito.chave) ? null : motivoNaoPodeMarcar(creditos, marcados, credito); return <label key={credito.chave} className={marcados.includes(credito.chave) ? 'selecionada' : ''}><input type="checkbox" checked={marcados.includes(credito.chave)} disabled={Boolean(motivo)} onChange={() => alternar(credito.chave)} /><span><strong>{credito.servicoNome}</strong><small>Data original: {dataCurta(credito.dataOriginal)} · {credito.pacoteNome}</small><small>{motivo ?? 'Usar este crédito neste agendamento'}</small></span></label> })}</section>
}

function EtapaServicos(props: { servicos: AgendaContextType['servicos']; selecionados: string[]; alterar: (id: string) => void; creditos: CreditoUsavel[]; marcados: string[]; alternarCredito: (chave: string) => void; creditoServicoIds: string[]; adicionaisDePacote: AgendaContextType['servicos']; extrasBloqueados: boolean }) {
  return <EtapaCabecalho numero="03" titulo="Selecione os serviços" texto="Escolha serviços avulsos ou venda um contrato para o pet selecionado."><BlocoCreditoPacote creditos={props.creditos} marcados={props.marcados} alternar={props.alternarCredito} />{props.adicionaisDePacote.length > 0 && <section className="novo-credito-pacote" aria-label="Adicionais do pacote"><h4>Adicionais do pacote</h4><div className="novo-servicos-visuais">{props.adicionaisDePacote.map((servico) => <label className={props.selecionados.includes(servico.id) ? 'selecionada' : ''} key={servico.id}><input type="checkbox" checked={props.selecionados.includes(servico.id)} onChange={() => props.alterar(servico.id)} /><div className="novo-servico-titulo"><strong title={servico.nome}>{servico.nome}</strong><small>Adicional · {moeda(servico.precoBase)} (preço base)</small></div></label>)}</div></section>}{props.extrasBloqueados && <p className="agenda-sugestao-contexto" role="status">Com crédito marcado, outros serviços ainda não podem ser somados neste agendamento.</p>}<div className="novo-servicos-visuais">{props.servicos.map((servico) => <label className={props.selecionados.includes(servico.id) ? 'selecionada' : ''} key={servico.id}><input type="checkbox" checked={props.selecionados.includes(servico.id)} disabled={props.creditoServicoIds.includes(servico.id) || (props.extrasBloqueados && !props.selecionados.includes(servico.id))} onChange={() => props.alterar(servico.id)} /><div className="novo-servico-titulo"><strong title={servico.nome}>{servico.nome}</strong><small>{props.creditoServicoIds.includes(servico.id) ? 'Incluso no pacote (crédito)' : 'Preço-base: ' + moeda(servico.precoBase)}</small></div><span aria-hidden="true">✦</span>{Boolean(servico.procedimentosInclusos?.length) && <small className="novo-servico-inclusos">Inclusos sem cobrança adicional: {servico.procedimentosInclusos!.map(c => ROTULOS_PROCEDIMENTOS[c]).join(', ')}</small>}</label>)}</div></EtapaCabecalho>
}

function EtapaDataFuncionario(props: { data: string; dataVisivelInicial: string; escolherData: (v: string) => void; funcionarios: AgendaContextType['funcionarios']; funcionarioId: string; alterarFuncionario: (id: string) => void }) {
  return <EtapaCabecalho numero="04" titulo="Data e funcionário" texto="Escolha a data real do atendimento antes de consultar a disponibilidade."><div className="novo-data-horarios"><Calendario data={props.data} dataVisivelInicial={props.dataVisivelInicial} selecionar={props.escolherData} /><label className="novo-funcionario-responsavel"><strong>Funcionário responsável</strong><small>{props.funcionarioId ? 'O Motor considerará somente a pessoa escolhida.' : 'Escolheremos automaticamente um funcionário com disponibilidade para o atendimento completo.'}</small><select value={props.funcionarioId} onChange={(evento) => props.alterarFuncionario(evento.target.value)}><option value="">Automático</option>{props.funcionarios.map((item) => <option key={item.id} value={item.id}>{item.nome}</option>)}</select></label></div></EtapaCabecalho>
}

function EtapaTransporteDisponibilidade(props: { modalidadeFixa?: 'sem_transporte' | 'taxidog' | null; data: string; modalidade: ModalidadeSelecionada; alterarModalidade: (v: 'sem_transporte' | 'taxidog') => void; ciclos: AgendaContextType['taxidogCiclos']; resultadosCiclos: Record<string, ResultadoDisponibilidadeCiclo> | null; cicloId: string; alterarCiclo: (id: string) => void; resultado: ResultadoDisponibilidade | null; opcao: OpcaoDisponibilidade | null; consultando: boolean; erro: string | null; consultar: () => void; selecionar: (o: OpcaoDisponibilidade | null) => void }) {
  const motivosCiclos = [...new Set(Object.values(props.resultadosCiclos ?? {}).flatMap((resultado) => resultado.motivos))]
  const ciclosDisponiveis = props.ciclos.filter((ciclo) => props.resultadosCiclos?.[ciclo.id]?.disponivel)
  return <EtapaCabecalho numero="05" titulo="Transporte e disponibilidade" texto="A disponibilidade usa a data e o funcionário definidos na etapa anterior."><section className="novo-modalidade-inline novo-transporte-opcoes">{props.modalidadeFixa && <p className="agenda-sugestao-contexto" role="status">Com crédito de pacote, o transporte segue o do pacote: {props.modalidadeFixa === 'taxidog' ? 'TaxiDog' : 'sem transporte'}.</p>}<div><label className={props.modalidade === 'sem_transporte' ? 'selecionada' : ''}><input type="radio" name="novo-modalidade" disabled={props.modalidadeFixa === 'taxidog'} checked={props.modalidade === 'sem_transporte'} onChange={() => props.alterarModalidade('sem_transporte')} /><span><strong>Sem transporte</strong><small>O tutor leva e busca o pet</small></span></label><label className={props.modalidade === 'taxidog' ? 'selecionada' : ''}><input type="radio" name="novo-modalidade" disabled={props.modalidadeFixa === 'sem_transporte'} checked={props.modalidade === 'taxidog'} onChange={() => props.alterarModalidade('taxidog')} /><span><strong>TaxiDog</strong><small>Buscamos e levamos o pet</small></span></label></div></section>{props.consultando ? <Estado titulo="Calculando disponibilidade..." texto="Avaliando serviços, equipe, equipamentos e transporte." /> : props.erro ? <div className="novo-agendamento-erro"><strong>Não foi possível consultar</strong><p>{props.erro}</p><Button variant="secondary" onClick={props.consultar}>Tentar novamente</Button></div> : props.modalidade === 'sem_transporte' ? <section className="novo-horarios-painel"><header><span>Horários disponíveis</span><strong>{dataCurta(props.data)}</strong></header>{props.resultado?.estado === 'OK' ? <Horarios opcoes={props.resultado.opcoes} selecionada={props.opcao} selecionar={props.selecionar} /> : props.resultado ? <div className="novo-sem-horarios"><strong>{rotuloEstado(props.resultado.estado)}</strong>{props.resultado.motivos.map((motivo) => <p key={motivo}>{motivo}</p>)}</div> : null}</section> : props.modalidade === 'taxidog' ? <section className="novo-ciclos"><h4>Ciclos TaxiDog disponíveis em {dataCurta(props.data)}</h4>{ciclosDisponiveis.length ? <div>{ciclosDisponiveis.map((ciclo) => <button type="button" className={props.cicloId === ciclo.id ? 'selecionada' : ''} key={ciclo.id} onClick={() => props.alterarCiclo(ciclo.id)}><strong>{ciclo.nome}</strong><small>Coleta {horaSimples(ciclo.coletaInicio)}–{horaSimples(ciclo.coletaFim)}</small><small>{rotuloPrevisaoCiclo(props.resultadosCiclos?.[ciclo.id]?.opcao)}</small></button>)}</div> : props.resultadosCiclos ? <div className="novo-agendamento-vazio"><p>Não há ciclos TaxiDog disponíveis em {dataCurta(props.data)}.</p>{motivosCiclos.map((motivo) => <p key={motivo}>{motivo}</p>)}</div> : null}</section> : <Estado titulo="Escolha o transporte" texto="Depois da escolha, o Motor calculará a disponibilidade para a data selecionada." />}</EtapaCabecalho>
}

function rotuloPrevisaoCiclo(opcao: OpcaoDisponibilidade | null | undefined) {
  return opcao ? 'Atendimento previsto ' + minutosParaHora(opcao.inicioOperacional) + '–' + minutosParaHora(opcao.conclusaoPrevista) : null
}

export function PainelHorariosTaxidog({ ciclo, horarios, resultado, selecionada, consultando, erro, consultar, selecionar, linguagem = 'tecnica' }: { ciclo?: { nome: string; coletaInicio: string; coletaFim: string }; horarios: ResultadoDisponibilidade | null; resultado: ResultadoDisponibilidadeCiclo | null; selecionada: OpcaoDisponibilidade | null; consultando: boolean; erro: string | null; consultar: () => void; selecionar: (o: OpcaoDisponibilidade) => void; linguagem?: 'tecnica' | 'operacional' }) {
  if (consultando) return <section className="novo-horarios-painel"><Estado titulo="Verificando horários..." texto={linguagem === 'operacional' ? 'O Motor está avaliando a capacidade real para esta coleta.' : 'O Motor está avaliando capacidade real e a janela logística.'} /></section>
  if (erro) return <section className="novo-horarios-painel"><div className="novo-agendamento-erro"><strong>Não foi possível consultar</strong><p>{erro}</p><Button variant="secondary" onClick={consultar}>Tentar novamente</Button></div></section>
  const janela = ciclo ? Number(ciclo.coletaInicio.slice(0,2))*60+Number(ciclo.coletaInicio.slice(3,5)) : -1
  const relevantes = horarios?.opcoes ?? []
  const horariosVisiveis=[...new Set([...relevantes.map(item=>item.horarioApresentado),janela].filter(item=>item>=0))].sort((a,b)=>a-b)
  const operacional = linguagem === 'operacional'
  return <section className={`novo-horarios-painel ${operacional ? 'taxidog-operacional' : ''}`}><header><span>{operacional ? 'Disponibilidade para a coleta' : 'Horários e janelas'}</span><strong>{ciclo?.nome || 'TaxiDog'}</strong></header><div className="novo-horarios-taxidog">{horariosVisiveis.map(horario=>{const ehJanela=horario===janela;const habilitado=ehJanela&&Boolean(resultado?.disponivel&&resultado.opcao);const estado=habilitado?'disponivel':ehJanela?'sem-capacidade':'fora-janela';const explicacao=habilitado?'Disponível':ehJanela?'Coleta indisponível':operacional?'Indisponível para esta coleta':'Fora da janela do TaxiDog';return <button type="button" key={horario} disabled={!habilitado} aria-label={ehJanela ? `Coleta ${minutosParaHora(horario)}–${horaSimples(ciclo?.coletaFim ?? '')} · ${explicacao}` : `${minutosParaHora(horario)} · ${explicacao}`} title={explicacao} className={`${estado} ${selecionada&&habilitado?'selecionado':''}`} onClick={()=>resultado?.opcao&&selecionar(resultado.opcao)}><strong>{minutosParaHora(horario)}</strong>{(!operacional||estado!=='fora-janela')&&<small>{operacional?explicacao:habilitado?'Janela TaxiDog disponível':ehJanela?'Coleta indisponível':'Fora da janela do TaxiDog'}</small>}</button>})}</div>{operacional && ciclo && resultado?.opcao && <p>Coleta {horaSimples(ciclo.coletaInicio)}–{horaSimples(ciclo.coletaFim)} · Início previsto do atendimento {minutosParaHora(resultado.opcao.inicioOperacional)} · Conclusão prevista {minutosParaHora(resultado.opcao.conclusaoPrevista)}</p>}{operacional&&horariosVisiveis.length>0&&<div className="taxidog-operacional-legenda"><span><i className="indisponivel"/>Esmaecido: indisponível para esta coleta</span><span><i className="lotado"/>Tracejado: coleta indisponível</span></div>}{resultado && !resultado.disponivel && (
    <div className="novo-taxidog-motivo" role="status">
      {resultado.motivos.length
        ? [...new Set(resultado.motivos)].map((motivo) => <p key={motivo}>{motivo}</p>)
        : <p>O motor não encontrou disponibilidade para esta coleta.</p>}
    </div>
  )}</section>
}

export function Calendario({ data, dataVisivelInicial = data || hojeLocal(), selecionar }: { data: string; dataVisivelInicial?: string; selecionar: (v: string) => void }) {
  const [anoInicial, mesInicial] = dataVisivelInicial.split('-').map(Number)
  const [mesVisivel, setMesVisivel] = useState({ ano: anoInicial, mes: mesInicial - 1 })
  const dias = diasDoCalendario(mesVisivel.ano, mesVisivel.mes)
  const hoje = hojeLocal()
  function mover(deslocamento: number) { setMesVisivel(deslocarMes(mesVisivel.ano, mesVisivel.mes, deslocamento)) }
  return <section className="novo-calendario"><header><button type="button" aria-label="Mês anterior" onClick={() => mover(-1)}>‹</button><strong>{nomeMes(mesVisivel.ano, mesVisivel.mes)}</strong><button type="button" aria-label="Próximo mês" onClick={() => mover(1)}>›</button></header><div className="novo-calendario-semana">{['Dom', 'Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb'].map((dia) => <span key={dia}>{dia}</span>)}</div><div className="novo-calendario-dias">{dias.map((dia) => <button type="button" key={dia.data} aria-label={dataCurta(dia.data)} title={dataCurta(dia.data)} aria-pressed={dia.data === data} className={`${dia.mesAtual ? '' : 'outro-mes'} ${dia.data === hoje ? 'hoje' : ''} ${dia.data === data ? 'selecionado' : ''}`} onClick={() => { selecionar(dia.data); if (!dia.mesAtual) { const [a, m] = dia.data.split('-').map(Number); setMesVisivel({ ano: a, mes: m - 1 }) } }}>{dia.dia}</button>)}</div></section>
}

export function Horarios({ opcoes, selecionada, selecionar }: { opcoes: OpcaoDisponibilidade[]; selecionada: OpcaoDisponibilidade | null; selecionar: (o: OpcaoDisponibilidade) => void }) {
  const grupos = [{ titulo: 'Manhã', itens: opcoes.filter((item) => item.horarioApresentado < 720) }, { titulo: 'Tarde', itens: opcoes.filter((item) => item.horarioApresentado >= 720) }]
  if (!opcoes.length) return <div className="novo-sem-horarios"><strong>Nenhum horário disponível para esta data.</strong></div>
  return <div className="novo-horarios-grupos">{grupos.filter((grupo) => grupo.itens.length).map((grupo) => <section key={grupo.titulo}><h4>{grupo.titulo}</h4><div>{grupo.itens.map((item) => <button type="button" className={selecionada?.horarioApresentado === item.horarioApresentado ? 'selecionado' : ''} key={item.horarioApresentado} onClick={() => selecionar(item)}><strong>{minutosParaHora(item.horarioApresentado)}</strong><small>até {minutosParaHora(item.conclusaoPrevista)}</small></button>)}</div></section>)}</div>
}

function EtapaRevisao({ cliente, pet, funcionarioNome, data, modalidade, cicloNome, opcao, preco, valoresDigitados, editarValor, formaPrevista, editarFormaPrevista, confirmarEmAndamento, tentarPreco, credito, usandoCredito }: { credito?: { creditoServicoIds: string[]; linhas: LinhaRevisao[]; total: number; nadaACobrar: boolean }; usandoCredito: boolean; cliente: Cliente; pet: Pet; funcionarioNome: string; data: string; modalidade: ModalidadeSelecionada; cicloNome?: string; opcao: OpcaoDisponibilidade; preco: EstadoPreco; valoresDigitados: Record<string, string>; editarValor: (id: string, valor: string) => void; formaPrevista: import('../confirmacao/contrato.ts').FormaPagamentoPrevista | ''; editarFormaPrevista: (forma: import('../confirmacao/contrato.ts').FormaPagamentoPrevista | '') => void; confirmarEmAndamento: boolean; tentarPreco: () => void }) {
  const chegada = modalidade === 'taxidog' ? `TaxiDog${cicloNome ? ` · Ciclo: ${cicloNome}` : ''}` : 'Sem transporte'
  const rotuloServico = (servico: OpcaoDisponibilidade['servicos'][number]) => servico.nome + (credito?.creditoServicoIds.includes(servico.id) ? ' · Incluso no pacote (crédito)' : servico.origem === 'dependencia' ? ' · dependência' : '')
  const valor = usandoCredito ? <><div className="novo-revisao-chegada"><small>Funcionário responsável</small><strong>{funcionarioNome}</strong></div>{credito ? <BlocoValorCredito credito={credito} /> : <BlocoValor preco={preco} tentar={tentarPreco} />}</> : <><div className="novo-revisao-chegada"><small>Funcionário responsável</small><strong>{funcionarioNome}</strong></div><BlocoValor preco={preco} tentar={tentarPreco} /><label>Forma de pagamento prevista
    <select value={formaPrevista} disabled={confirmarEmAndamento} onChange={(event) => {
      const forma = event.target.value
      editarFormaPrevista(forma === 'dinheiro' || forma === 'pix' || forma === 'cartao' ? forma : '')
    }}>
      <option value="">Não definida</option>
      <option value="dinheiro">Dinheiro</option>
      <option value="pix">PIX</option>
      <option value="cartao">Cartão</option>
    </select>
  </label>{preco.status === 'pronto' && <ValoresNegociados preco={preco} opcao={opcao} digitados={valoresDigitados} editar={editarValor} desabilitado={confirmarEmAndamento} />}</>
  if (modalidade === 'taxidog') return <EtapaCabecalho numero="06" titulo="Revisar agendamento" texto="Confira o ciclo, os serviços e o valor antes de confirmar."><div className="novo-revisao-identidade"><span>{inicial(pet.nome)}</span><div><strong>{pet.nome}</strong><small>Tutor: {cliente.nome}</small></div><div><strong>{dataCurta(data)}</strong><small>Data operacional</small></div></div><div className="novo-revisao-servicos">{opcao.servicos.map((servico) => <span key={servico.id}>{rotuloServico(servico)}</span>)}</div><div className="novo-revisao-chegada"><small>Como o pet chegará até nós</small><strong>{chegada}</strong></div>{opcao.cicloTaxidog && <div className="novo-revisao-taxidog"><strong>{opcao.cicloTaxidog.nome}</strong><span>Coleta {minutosParaHora(opcao.cicloTaxidog.coletaInicio)}–{minutosParaHora(opcao.cicloTaxidog.coletaFim)}</span><span>Início previsto do atendimento: {minutosParaHora(opcao.inicioOperacional)}</span><span>Conclusão prevista: {minutosParaHora(opcao.conclusaoPrevista)}</span></div>}{valor}</EtapaCabecalho>
  return <EtapaCabecalho numero="06" titulo="Revisar agendamento" texto="Confira o planejamento e o valor antes de confirmar."><div className="novo-revisao-identidade"><span>{inicial(pet.nome)}</span><div><strong>{pet.nome}</strong><small>Tutor: {cliente.nome}</small></div><div><strong>{minutosParaHora(opcao.horarioApresentado)} → {minutosParaHora(opcao.conclusaoPrevista)}</strong><small>{dataCurta(data)}</small></div></div><div className="novo-revisao-servicos">{opcao.servicos.map((servico) => <span key={servico.id}>{rotuloServico(servico)}</span>)}</div><div className="novo-revisao-chegada"><small>Como o pet chegará até nós</small><strong>{chegada}</strong></div><section><h4>Planejamento operacional</h4><div className="novo-revisao-etapas">{opcao.etapas.map((etapa) => { const espera = opcao.esperas.find((item) => item.antesDaEtapaId === etapa.etapaId); return <div key={etapa.etapaId}>{espera && <aside><time>{minutosParaHora(espera.inicio)}–{minutosParaHora(espera.fim)}</time><span>Espera · {espera.duracaoMinutos} min</span></aside>}<article><time>{minutosParaHora(etapa.inicio)}</time><i /><div><strong>{rotuloEtapaComAcoplamentos(etapa, etapa.nome)}</strong><span>{[...etapa.funcionarios.map((item) => `Equipe: ${item.nome}`), ...etapa.equipamentos.map((item) => `Equipamento: ${item.equipamentoNome} · ${item.unidadeNome}`)].join(', ') || 'Sem recurso exclusivo'}</span></div><time>{minutosParaHora(etapa.fim)}</time></article></div> })}</div></section>{opcao.cicloTaxidog && <div className="novo-revisao-taxidog"><strong>TaxiDog · {opcao.cicloTaxidog.nome}</strong><span>Coleta {minutosParaHora(opcao.cicloTaxidog.coletaInicio)}–{minutosParaHora(opcao.cicloTaxidog.coletaFim)} · conclusão limite {minutosParaHora(opcao.cicloTaxidog.conclusaoLimite)}</span></div>}{valor}</EtapaCabecalho>
}

function ValoresNegociados({ preco, opcao, digitados, editar, desabilitado }: {
  preco: Extract<EstadoPreco, { status: 'pronto' }>
  opcao: OpcaoDisponibilidade
  digitados: Record<string, string>
  editar: (id: string, valor: string) => void
  desabilitado: boolean
}) {
  const solicitados = preco.servicos.filter(servico => opcao.servicos.some(item => item.id === servico.servicoId && item.origem === 'solicitado'))
  const totalCentavos = preco.servicos.reduce((total, servico) => {
    const digitado = digitados[servico.servicoId]?.trim()
    const final = digitado ? Number(digitado.replace(',', '.')) : servico.valorCalculado
    return valorValidoAtendimento(final) ? total + Math.round(final * 100) : NaN
  }, 0)
  return <details className="novo-revisao-valor">
    <summary>Negociar valores dos serviços</summary>
    {solicitados.map(servico => <label key={servico.servicoId}>
      <span>{servico.servicoNome} · original {moeda(servico.valorCalculado)}</span>
      <Input inputMode="decimal" placeholder="Valor negociado em R$"
        value={digitados[servico.servicoId] ?? ''} disabled={desabilitado}
        onChange={evento => editar(servico.servicoId, evento.target.value)} />
    </label>)}
    <strong>Valor final: {Number.isFinite(totalCentavos) ? moeda(totalCentavos / 100) : 'Revise os valores'}</strong>
  </details>
}

function BlocoValorCredito({ credito }: { credito: { linhas: LinhaRevisao[]; total: number; nadaACobrar: boolean } }) {
  return <div className="novo-revisao-valor pronto novo-revisao-credito"><span>O que será cobrado</span><ul>{credito.linhas.map((linha) => <li key={linha.servicoId}><span>{linha.nome}<small>{linha.rotulo}</small></span><strong>{linha.tipo === 'credito' ? 'R$ 0,00 · Pago pelo pacote' : moeda(linha.valor)}</strong></li>)}</ul><strong>Total a cobrar: {moeda(credito.total)}</strong>{credito.nadaACobrar && <p role="status">Nada a cobrar neste atendimento.</p>}</div>
}

function BlocoValor({ preco, tentar }: { preco: EstadoPreco; tentar: () => void }) {
  return <div className={`novo-revisao-valor ${preco.status}`}><span>Valor original do atendimento</span>{preco.status === 'pronto' ? <strong>{moeda(preco.valor)}</strong> : preco.status === 'erro' ? <><strong>{preco.mensagem??'Não foi possível calcular o valor do atendimento.'}</strong><Button variant="secondary" onClick={tentar}>Tentar novamente</Button></> : <strong>Calculando valor...</strong>}</div>
}

function RodapeConfirmacao({ pet, servicos, data, voltar, confirmando, podeConfirmar, confirmar }: { pet?: Pet; servicos: string[]; data: string; voltar: () => void; confirmando: boolean; podeConfirmar: boolean; confirmar: () => void }) {
  return <footer className="novo-agendamento-acoes"><div className="novo-rodape-resumo"><strong>{[pet?.nome, servicos.join(' + ')].filter(Boolean).join(' • ')}</strong><span>{dataCurta(data)}</span></div><div><Button variant="secondary" onClick={voltar} disabled={confirmando}>Voltar</Button><Button onClick={confirmar} disabled={confirmando || !podeConfirmar}>{confirmando ? 'Confirmando agendamento...' : 'Confirmar agendamento'}</Button></div></footer>
}

function Rodape({ etapa, mostrarAvisoValor, cliente, pet, servicos, data, opcao, voltar, avancar, cancelar, podeAvancar }: { etapa: EtapaFluxo; mostrarAvisoValor: boolean; cliente?: Cliente; pet?: Pet; servicos: string[]; data: string; opcao: OpcaoDisponibilidade | null; voltar: () => void; avancar: () => void; cancelar: () => void; podeAvancar: boolean }) {
  const resumo = [pet?.nome || cliente?.nome, servicos.join(' + ')].filter(Boolean).join(' • ')
  return <footer className="novo-agendamento-acoes"><div className="novo-rodape-resumo"><strong>{resumo || 'Novo agendamento'}</strong><span>{data ? dataCurta(data) : ''}{opcao ? ` • ${minutosParaHora(opcao.horarioApresentado)} → ${minutosParaHora(opcao.conclusaoPrevista)}` : ''}</span>{mostrarAvisoValor && <small>O valor será confirmado na próxima etapa.</small>}</div><div>{etapa === 1 ? <Button variant="secondary" onClick={cancelar}>Cancelar</Button> : <Button variant="secondary" onClick={voltar}>Voltar</Button>}<Button disabled={!podeAvancar} onClick={avancar}>Continuar →</Button></div></footer>
}

function EtapaCabecalho({ numero, titulo, texto, children }: { numero: string; titulo: string; texto: string; children: ReactNode }) { return <section className="novo-agendamento-conteudo"><header><span>Etapa {numero}</span><h3>{titulo}</h3><p>{texto}</p></header>{children}</section> }
function Estado({ titulo, texto }: { titulo: string; texto: string }) { return <div className="novo-agendamento-estado"><span>🐾</span><strong>{titulo}</strong><p>{texto}</p></div> }
function inicial(nome: string) { return nome.trim().charAt(0).toUpperCase() || 'P' }
function rotuloEspecie(especie: Pet['especie']) { return especie === 'cao' ? 'Cão' : especie === 'gato' ? 'Gato' : 'Espécie não informada' }
function cadastroIncompleto(pet:Pet){return [pet.especie,pet.racaId,pet.sexo,pet.porte,pet.pelagem,pet.temperamento,pet.castrado].some((v)=>v===null)}
function horaSimples(valor: string) { return valor.slice(0, 5) }
function moeda(valor: number) { return valor.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' }) }
function dataCurta(data: string) { const [ano, mes, dia] = data.split('-').map(Number); return new Intl.DateTimeFormat('pt-BR').format(new Date(ano, mes - 1, dia)) }
function hojeLocal() { const agora = new Date(); const deslocamento = agora.getTimezoneOffset() * 60_000; return new Date(agora.getTime() - deslocamento).toISOString().slice(0, 10) }
function nomeMes(ano: number, mes: number) { return new Intl.DateTimeFormat('pt-BR', { month: 'long', year: 'numeric', timeZone: 'UTC' }).format(new Date(Date.UTC(ano, mes, 1))) }
function mensagemErro(error: unknown) { return typeof error === 'object' && error && 'message' in error ? String(error.message) : 'Não foi possível consultar a disponibilidade.' }
function mensagemConfirmacao(resposta: Exclude<ConfirmacaoAgendamentoResposta, { status: 'confirmado' }>) { return resposta.status === 'configuracao_alterada' ? 'A configuração da agenda mudou. Consulte novamente.' : resposta.status === 'disponibilidade_alterada' ? 'A disponibilidade mudou. Consulte novamente.' : resposta.mensagem }
function rotuloEstado(estado: ResultadoDisponibilidade['estado']) { return { AGENDA_NAO_CONFIGURADA: 'Agenda ainda não configurada', LOJA_FECHADA: 'Estabelecimento fechado', CADASTRO_PET_INCOMPLETO:'Complete os dados necessários do pet', PET_INELEGIVEL: 'Serviço incompatível com o pet', SERVICO_INVALIDO: 'Configuração do serviço inválida', SEM_DISPONIBILIDADE: 'Nenhum horário disponível para esta data.', OK: 'Disponível' }[estado] }
