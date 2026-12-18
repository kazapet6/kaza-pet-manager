import { useContext, useEffect, useMemo, useRef, useState } from 'react'
import Button from '../components/ui/Button.tsx'
import Modal from '../components/ui/Modal.tsx'
import { carregarVersoesConfirmacao } from '../confirmacao/clienteSupabase.ts'
import { AgendaContext } from '../context/AgendaContext.tsx'
import { ciclosAtivosNaData } from '../lib/ciclosTaxidog.ts'
import { supabase } from '../lib/supabase.ts'
import { calcularPrecificacao, carregarDadosPrecificacaoComCliente } from '../motorDisponibilidade/index.ts'
import { valorValidoAtendimento } from '../confirmacao/contrato.ts'
import { calcularDisponibilidade } from '../motorDisponibilidade/motor.ts'
import { carregarDadosDisponibilidadeComCliente } from '../motorDisponibilidade/supabase.ts'
import type { OpcaoDisponibilidade } from '../motorDisponibilidade/tipos.ts'
import { remarcarAtendimento } from '../remarcacao/clienteSupabase.ts'
import type { RemarcacaoIntent } from '../remarcacao/contrato.ts'
import { mesmaSemanaContrato } from '../remarcacao/semanaContrato.ts'
import type { AgendaDiariaAtendimento } from '../types/AgendaDiaria.ts'
import { Calendario, EtapaServicos, Horarios } from './NovoAgendamentoModal.tsx'

export default function RemarcarAtendimentoModal({ atendimento, onClose, onRemarcado }: { atendimento: AgendaDiariaAtendimento; onClose: () => void; onRemarcado: (data: string) => Promise<void> }) {
  const agenda = useContext(AgendaContext)
  const [adicionalId, setAdicionalId] = useState('')
  const [removerId, setRemoverId] = useState('')
  const [originalAdicional, setOriginalAdicional] = useState<number | null>(null)
  const [valorAdicional, setValorAdicional] = useState('')
  const [data, setData] = useState(atendimento.dataOperacional)
  const [cicloId, setCicloId] = useState(atendimento.taxidog?.cicloId ?? '')
  const [funcionarioResponsavelId, setFuncionarioResponsavelId] = useState(atendimento.funcionarioResponsavelId ?? '')
  const [opcoes, setOpcoes] = useState<OpcaoDisponibilidade[]>([])
  const [opcao, setOpcao] = useState<OpcaoDisponibilidade | null>(null)
  const [versoes, setVersoes] = useState<{ versaoConfiguracaoConsultada: number; versaoOcupacaoConsultada: number } | null>(null)
  const [revisao, setRevisao] = useState(false)
  // Passo 1: mesma escolha de servicos do Novo agendamento, ja com o que o atendimento tem hoje marcado.
  const [passoServicos, setPassoServicos] = useState(true)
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
  const emAndamento = useRef(false)
  const sequenciaConsulta = useRef(0)
  const ciclos = useMemo(() => ciclosAtivosNaData(agenda.taxidogCiclos.map((ciclo) => ({ ...ciclo, diasSemana: agenda.taxidogCicloDias.filter((dia) => dia.cicloId === ciclo.id && dia.ativo).map((dia) => dia.diaSemana) })), data).sort((a, b) => a.ordem - b.ordem), [agenda.taxidogCiclos, agenda.taxidogCicloDias, data])
  const adicionalComPrecoFixo = agenda.servicos.some(item => item.id === adicionalId && item.exigeCreditoDeServicoId)
  const removiveis = atendimento.servicos.filter(item => item.adicionalPacote && !item.contratado && item.origem === 'solicitado')

  const taxiOriginal = atendimento.modalidade === 'taxidog'
  const taxiFinal = taxiOriginal && mantemTaxi
  const removerTaxi = taxiOriginal && !mantemTaxi
  const ehPacote = Boolean(atendimento.vinculoContrato)
  const idsOriginais = atendimento.servicos.filter(item => item.origem === 'solicitado').map(item => item.servicoId)
  const trocaServicos = !ehPacote && (servicoIdsSel.length !== idsOriginais.length || servicoIdsSel.some(id => !idsOriginais.includes(id)))
  const contratadosIds = atendimento.servicos.filter(item => item.contratado).map(item => item.servicoId)
  const listaServicos = ehPacote
    ? agenda.servicos.filter(item => contratadosIds.includes(item.id))
    : agenda.servicos.filter(item => (item.ativo && !item.exigeCreditoDeServicoId) || idsOriginais.includes(item.id))
  const listaAdicionais = ehPacote ? agenda.servicos.filter(item => item.ativo && item.exigeCreditoDeServicoId && contratadosIds.includes(item.exigeCreditoDeServicoId)) : []
  const servicosAntes = atendimento.servicos.map(item => item.nome)
  const servicosDepois = (ehPacote ? atendimento.servicos.filter(item => item.id !== removerId).map(item => item.nome).concat(adicionalId ? [agenda.servicos.find(item => item.id === adicionalId)?.nome ?? ''] : [])
    : trocaServicos ? servicoIdsSel.map(id => agenda.servicos.find(item => item.id === id)?.nome ?? '') : servicosAntes).filter(Boolean)
  function alternarServico(id: string) { setServicoIdsSel(atuais => atuais.includes(id) ? atuais.filter(item => item !== id) : [...atuais, id]) }
  function continuarDosServicos() {
    setErro(null)
    let adicionalNovo = ''; let adicionalRetirado = ''
    if (ehPacote) {
      const novos = servicoIdsSel.filter(id => !atendimento.servicos.some(item => item.servicoId === id))
      const retirados = atendimento.servicos.filter(item => item.adicionalPacote && !item.contratado && item.origem === 'solicitado' && !servicoIdsSel.includes(item.servicoId))
      if (novos.length + retirados.length > 1) return setErro('Mude um adicional por vez: inclua ou retire só um adicional nesta remarcação.')
      if (novos.length + retirados.length > 0 && removerTaxi) return setErro('Tire o TaxiDog e mude adicionais em remarcações separadas.')
      adicionalNovo = novos[0] ?? ''; adicionalRetirado = retirados[0]?.id ?? ''
    } else {
      if (!servicoIdsSel.length) return setErro('Escolha pelo menos um serviço.')
      if (trocaServicos && valoresAtuais === null) return setErro('Não foi possível ler os valores atuais. Feche e abra a remarcação de novo.')
    }
    sequenciaConsulta.current += 1; chave.current = crypto.randomUUID()
    setAdicionalId(adicionalNovo); setRemoverId(adicionalRetirado); setValorAdicional(''); setOriginalAdicional(null)
    setOpcao(null); setOpcoes([]); setVersoes(null); setNovoTotal(null); setCicloId(taxiOriginal && mantemTaxi ? atendimento.taxidog?.cicloId ?? '' : '')
    setPassoServicos(false)
  }
  async function consultar(novaData = data, novoCiclo = cicloId, novoFuncionarioId = funcionarioResponsavelId, extra = adicionalId, retirada = removerId) {
    if (atendimento.vinculoContrato && !mesmaSemanaContrato(atendimento.dataOperacional, novaData)) return setErro('Remarque dentro da mesma semana. Para a semana seguinte, use Pular banho.')
    if (!novoFuncionarioId) return setErro('Selecione o funcionário responsável.')
    if (taxiFinal && !novoCiclo) return setErro('Selecione um ciclo TaxiDog.')
    const consultaAtual = ++sequenciaConsulta.current
    setCarregando(true); setErro(null); setOpcao(null); setOpcoes([]); setOriginalAdicional(null)
    try {
      const solicitados = trocaServicos ? [...servicoIdsSel] : atendimento.servicos.filter(item => item.origem === 'solicitado' && item.id !== retirada).map(item => item.servicoId)
      const entrada = { petId: atendimento.petId, servicoIds: extra ? [...solicitados, extra] : solicitados, data: novaData,
        preferenciaFuncionario: 'obrigatorio' as const,
        funcionarioPreferidoId: novoFuncionarioId,
        tipoPlanejamento: 'normal' as const,
        modalidade: taxiFinal ? 'taxidog' as const : 'sem_transporte' as const,
        cicloTaxidogId: taxiFinal ? novoCiclo : null }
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
      if (trocaServicos && resultado.opcoes.length) {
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
      if (taxiFinal) setOpcao(resultado.opcoes[0] ?? null)
      if (!resultado.opcoes.length) setErro(resultado.motivos[0] ?? 'Nenhuma disponibilidade encontrada.')
    } catch (e) { if (consultaAtual === sequenciaConsulta.current) setErro(e instanceof Error ? e.message : 'Não foi possível consultar a disponibilidade.') }
    finally { if (consultaAtual === sequenciaConsulta.current) setCarregando(false) }
  }
  function escolherData(valor: string) {
    if (atendimento.vinculoContrato && !mesmaSemanaContrato(atendimento.dataOperacional, valor)) { setErro('Remarque dentro da mesma semana. Para a semana seguinte, use Pular banho.'); return }
    sequenciaConsulta.current += 1; chave.current = crypto.randomUUID(); setData(valor); setRevisao(false); setOpcoes([]); setOpcao(null); setVersoes(null); setCarregando(false)
    if (!taxiFinal) void consultar(valor, '')
    else { setCicloId(''); setErro(null) }
  }
  function escolherFuncionario(valor: string) {
    sequenciaConsulta.current += 1; chave.current = crypto.randomUUID()
    setFuncionarioResponsavelId(valor); setRevisao(false); setOpcoes([]); setOpcao(null); setVersoes(null); setCarregando(false)
    if (!valor) return setErro('Selecione o funcionário responsável.')
    setErro(null)
    if (!taxiFinal) void consultar(data, '', valor)
    else if (cicloId) void consultar(data, cicloId, valor)
  }
  async function confirmar() {
    if (!opcao || !versoes || emAndamento.current) return
    if (atendimento.vinculoContrato && !mesmaSemanaContrato(atendimento.dataOperacional, data)) { setErro('Remarque dentro da mesma semana. Para a semana seguinte, use Pular banho.'); return }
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
      ...(adicionalId && originalAdicional !== null && valor !== null ? { adicional: { servicoId: adicionalId, original: originalAdicional, valor } } : {}),
      ...versoes,
    }
    try {
      const resposta = await remarcarAtendimento(intencao)
      if (resposta.status === 'remarcado') { await onRemarcado(data); return }
      if (resposta.status === 'disponibilidade_alterada' || resposta.status === 'configuracao_alterada') { setRevisao(false); setOpcao(null); setOpcoes([]) }
      setErro(resposta.mensagem)
    } catch { setErro('Não foi possível remarcar o atendimento. Tente novamente.') }
    finally { emAndamento.current = false; setCarregando(false) }
  }
  const ciclo = ciclos.find((item) => item.id === cicloId)
  const valorDepois = !ehPacote && trocaServicos && novoTotal !== null ? novoTotal : atendimento.valorFinal
  const recebido = atendimento.financeiro?.totalRecebido ?? 0
  const saldoPago = !ehPacote && trocaServicos && novoTotal !== null && recebido > valorDepois ? Math.round((recebido - valorDepois) * 100) / 100 : 0
  return <Modal aberto titulo={<span className="novo-agendamento-titulo"><strong>Remarcar atendimento</strong><small>{atendimento.petNome}</small></span>} onClose={carregando ? () => undefined : onClose} maxWidth="min(92vw, 1050px)" className="novo-agendamento-modal remarcar-janela">
    <div className="remarcacao-modal">
      {passoServicos ? <><section className="remarcacao-passo-servicos"><EtapaServicos servicos={listaServicos} selecionados={servicoIdsSel} alterar={alternarServico} creditos={[]} marcados={[]} alternarCredito={() => undefined} creditoServicoIds={contratadosIds} adicionaisDePacote={listaAdicionais} extrasBloqueados={false} />{taxiOriginal && <label className={'remarcacao-taxidog' + (mantemTaxi ? ' selecionada' : '')} onClick={(evento) => evento.stopPropagation()}><input type="checkbox" checked={mantemTaxi} onChange={() => setMantemTaxi(valor => !valor)} /><strong>TaxiDog (buscar e levar o pet)</strong><small>{mantemTaxi ? 'Mantido. Você escolhe o ciclo na próxima etapa.' : 'Será tirado: o tutor traz e busca o pet.'}</small></label>}{ehPacote && <p className="agenda-sugestao-contexto">Serviço do pacote não pode ser trocado; aqui você muda só os adicionais (um por vez) e o TaxiDog.</p>}{erro && <p className="novo-agendamento-erro" role="alert">{erro}</p>}</section>
        <footer className="novo-agendamento-acoes"><Button variant="secondary" onClick={onClose}>Cancelar</Button><Button onClick={continuarDosServicos}>Continuar</Button></footer></>
        : !revisao ? <><div className="novo-data-horarios"><Calendario data={data} selecionar={escolherData} /><section className="novo-horarios-painel">
{atendimento.vinculoContrato && <p>Remarcação permitida dentro da mesma semana (segunda a domingo). Para a próxima semana, use Pular banho.</p>}
<label className="remarcacao-responsavel"><strong>Funcionário responsável</strong><span>O Motor validará a disponibilidade somente para a pessoa escolhida.</span><select value={funcionarioResponsavelId} onChange={(evento) => escolherFuncionario(evento.target.value)}><option value="">Selecione um funcionário</option>{agenda.funcionarios.filter((item) => item.ativo).map((item) => <option key={item.id} value={item.id}>{item.nome}</option>)}</select></label><header><span>{taxiFinal ? 'Ciclo TaxiDog' : 'Horários disponíveis'}</span><strong>{dataCurta(data)}</strong></header>
        {taxiFinal ? <div className="novo-ciclos"><div>{ciclos.map((item) => <button type="button" className={cicloId === item.id ? 'selecionada' : ''} key={item.id} onClick={() => { chave.current = crypto.randomUUID(); setCicloId(item.id); void consultar(data, item.id) }}><strong>{item.nome}</strong><small>Coleta {item.coletaInicio}–{item.coletaFim}</small></button>)}</div></div>
          : carregando ? <p>Consultando disponibilidade...</p> : <Horarios opcoes={opcoes} selecionada={opcao} selecionar={item => { chave.current = crypto.randomUUID(); setOpcao(item) }} />}
        {erro && <p className="novo-agendamento-erro" role="alert">{erro}</p>}</section></div>
        <footer className="novo-agendamento-acoes"><Button variant="secondary" onClick={onClose}>Cancelar</Button><div><Button variant="secondary" onClick={() => { chave.current = crypto.randomUUID(); setPassoServicos(true) }}>Serviços</Button>{taxiFinal && <Button variant="secondary" disabled={!cicloId || !funcionarioResponsavelId || carregando} onClick={() => void consultar()}>Consultar ciclo</Button>}<Button disabled={!funcionarioResponsavelId || !opcao || !versoes} onClick={() => setRevisao(true)}>Revisar remarcação</Button></div></footer></>
        : <><section className="remarcacao-revisao"><h3>{removerId ? 'Revisar retirada de adicional' : adicionalId ? 'Revisar inclusão de adicional' : 'Revisar remarcação'}</h3><p><strong>{atendimento.petNome}</strong> · {atendimento.servicos.map((item) => item.nome).join(' + ')}</p>
{removerId && <p><strong>Retirar: {removiveis.find(item => item.id === removerId)?.nome}</strong>. O banho do pacote e seus créditos permanecem.</p>}
{adicionalId && originalAdicional !== null && <p><strong>{agenda.servicos.find(item => item.id === adicionalId)?.nome}</strong>
  {" · Valor original: "}{originalAdicional.toLocaleString("pt-BR", { style: "currency", currency: "BRL" })}
  <label>Valor final do adicional <input inputMode="decimal" placeholder={originalAdicional.toFixed(2)} value={valorAdicional}
    disabled={carregando || adicionalComPrecoFixo} onChange={evento => { setValorAdicional(evento.target.value); chave.current = crypto.randomUUID() }} /></label>
</p>}<p>Funcionário responsável: <strong>{agenda.funcionarios.find((item) => item.id === funcionarioResponsavelId)?.nome}</strong></p><div><article><small>DE</small><strong>{dataCurta(atendimento.dataOperacional)} · {taxiOriginal ? atendimento.taxidog?.cicloNome : hora(atendimento.inicio)}</strong></article><span>→</span><article><small>PARA</small><strong>{dataCurta(data)} · {taxiFinal ? ciclo?.nome : opcao ? minutos(opcao.horarioApresentado) : ''}</strong></article></div>{(removerTaxi || trocaServicos || removerId || adicionalId) && <div className="remarcacao-antes-depois" aria-label="Antes e depois"><article><small>ANTES</small><ul><li>Serviços: {servicosAntes.join(' + ')}</li><li>Transporte: {taxiOriginal ? 'TaxiDog' + (atendimento.taxidog?.cicloNome ? ' · ' + atendimento.taxidog.cicloNome : '') : 'Sem transporte'}</li><li>Valor: {moeda(atendimento.valorFinal)}</li><li>Quando: {dataCurta(atendimento.dataOperacional)} · {hora(atendimento.inicio)}</li><li>Funcionário: {atendimento.funcionarioResponsavel?.nome ?? 'Não definido'}</li></ul></article><article><small>DEPOIS</small><ul><li>Serviços: {servicosDepois.join(' + ')}</li><li>Transporte: {taxiFinal ? 'TaxiDog' + (ciclo?.nome ? ' · ' + ciclo.nome : '') : 'Sem transporte'}</li><li>Valor: {moeda(valorDepois)}{!ehPacote && trocaServicos && novoTotal === null ? ' (calculando)' : ''}</li><li>Quando: {dataCurta(data)} · {taxiFinal ? ciclo?.nome : opcao ? minutos(opcao.horarioApresentado) : ''}</li><li>Funcionário: {agenda.funcionarios.find((item) => item.id === funcionarioResponsavelId)?.nome}</li></ul></article></div>}{saldoPago > 0 && <p className="novo-agendamento-erro" role="alert"><strong>Atenção:</strong> já foi recebido {moeda(recebido)} e o novo valor é {moeda(valorDepois)}. O sistema não devolve nada sozinho: a diferença de {moeda(saldoPago)} fica registrada para você resolver com o cliente. Os pagamentos já feitos não são alterados.</p>}{erro && <p className="novo-agendamento-erro" role="alert">{erro}</p>}</section>
        <footer className="novo-agendamento-acoes"><Button variant="secondary" disabled={carregando} onClick={() => setRevisao(false)}>Voltar</Button><Button disabled={carregando} onClick={() => void confirmar()}>{carregando ? 'Remarcando...' : removerId ? 'Retirar adicional' : adicionalId ? 'Incluir adicional' : (removerTaxi || trocaServicos) ? 'Confirmar mudanças' : 'Confirmar remarcação'}</Button></footer></>}
    </div>
  </Modal>
}
function moeda(valor: number) { return valor.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' }) }
function dataCurta(data: string) { const [a,m,d] = data.split('-').map(Number); return new Intl.DateTimeFormat('pt-BR').format(new Date(a,m-1,d)) }
function minutos(valor: number) { return `${String(Math.floor(valor / 60)).padStart(2,'0')}:${String(valor % 60).padStart(2,'0')}` }
function hora(valor: string) { const data = new Date(valor); return `${String(data.getHours()).padStart(2,'0')}:${String(data.getMinutes()).padStart(2,'0')}` }
