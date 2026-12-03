import { useContext, useRef, useState, type FormEvent } from 'react'
import { createPortal } from 'react-dom'
import { SistemaContext } from '../context/SistemaContext'
import type { Cliente } from '../types/Cliente'
import Button from '../components/ui/Button'
import Input from '../components/ui/Input'
import Modal from '../components/ui/Modal'
import { normalizarTelefoneAgenda } from './novoAgendamento'
import { ClientesMesmoWhatsApp } from '../components/ClientesMesmoWhatsApp'

export default function CadastroClienteAgenda({ buscaInicial, onClose, onSelecionado }: {
  buscaInicial: string
  onClose: () => void
  onSelecionado: (cliente: Cliente, novo: boolean) => void
}) {
  const { clientes, adicionarCliente, recarregarDados } = useContext(SistemaContext)
  const buscaTelefone = /^[+\d()\s.-]+$/.test(buscaInicial) && /\d/.test(buscaInicial)
  const [nome, setNome] = useState(buscaTelefone ? '' : buscaInicial.trim())
  const [whatsapp, setWhatsapp] = useState(buscaTelefone ? buscaInicial.trim() : '')
  const [endereco, setEndereco] = useState('')
  const [bairro, setBairro] = useState('')
  const [cidade, setCidade] = useState('')
  const [observacoes, setObservacoes] = useState('')
  const [salvando, setSalvando] = useState(false)
  const [erro, setErro] = useState('')
  const [compartilhado, setCompartilhado] = useState(false)
  const trava = useRef(false)
  const telefone = normalizarTelefoneAgenda(whatsapp)
  const duplicados = telefone.length >= 10 ? clientes.filter(c => normalizarTelefoneAgenda(c.whatsapp || '') === telefone) : []

  async function salvar(evento: FormEvent<HTMLFormElement>) {
    evento.preventDefault()
    if (trava.current) return
    setErro('')
    if (!nome.trim() || !/^[1-9]\d{9,10}$/.test(telefone)) {
      setErro('Informe o nome e um WhatsApp com DDD válido.')
      return
    }
    if (duplicados.length && !compartilhado) {
      setErro('Já existe cadastro com esse telefone. Selecione o tutor existente.')
      return
    }
    trava.current = true
    setSalvando(true)
    try {
      const cliente = await adicionarCliente({ nome: nome.trim(), whatsapp: telefone, endereco: endereco.trim(), bairro: bairro.trim(), cidade: cidade.trim(), observacoes: observacoes.trim(), autorizarWhatsappCompartilhado: compartilhado && duplicados.length > 0 })
      onSelecionado(cliente, true)
    } catch (e) {
      const mensagem = e instanceof Error ? e.message : typeof e === 'object' && e && 'message' in e ? String(e.message) : ''
      if (mensagem === 'CLIENTE_WHATSAPP_DUPLICADO') {
        setErro('Outro cadastro já usa esse WhatsApp. Selecione o tutor existente ou confirme o compartilhamento.')
        await recarregarDados?.(true).catch(() => {})
      } else setErro(mensagem || 'Não foi possível cadastrar o cliente. Confira os dados e tente novamente.')
      trava.current = false
      setSalvando(false)
    }
  }

  return createPortal(<Modal aberto titulo="Cadastrar cliente" onClose={() => { if (!trava.current) onClose() }}>
    <form onSubmit={salvar} style={{ display: 'grid', gap: 14 }}>
      <p>Cadastre o tutor sem sair do agendamento.</p>
      <label>Nome do tutor *<Input value={nome} onChange={e => setNome(e.target.value)} placeholder="Nome completo" /></label>
      <label>WhatsApp com DDD *<Input value={whatsapp} onChange={e => { setWhatsapp(e.target.value); setCompartilhado(false) }} placeholder="(31) 99999-9999" /></label>
      <ClientesMesmoWhatsApp clientes={duplicados} salvando={salvando} compartilhado={compartilhado}
        alterar={setCompartilhado} selecionar={cliente => onSelecionado(cliente, false)} />
      <details><summary>Endereço e outras informações (opcional)</summary><div style={{ display: 'grid', gap: 12, marginTop: 12 }}>
        <label>Endereço<Input value={endereco} onChange={e => setEndereco(e.target.value)} /></label>
        <label>Bairro<Input value={bairro} onChange={e => setBairro(e.target.value)} /></label>
        <label>Cidade<Input value={cidade} onChange={e => setCidade(e.target.value)} /></label>
        <label>Observações<Input value={observacoes} onChange={e => setObservacoes(e.target.value)} /></label>
      </div></details>
      {erro && <p role="alert">{erro}</p>}
      <div style={{ display: 'flex', flexWrap: 'wrap', justifyContent: 'flex-end', gap: 8 }}>
        <Button variant="secondary" disabled={salvando} onClick={onClose}>Cancelar</Button>
        <Button type="submit" disabled={salvando || (duplicados.length > 0 && !compartilhado)}>{salvando ? 'Salvando…' : 'Salvar e cadastrar pet'}</Button>
      </div>
    </form>
  </Modal>, document.body)
}
