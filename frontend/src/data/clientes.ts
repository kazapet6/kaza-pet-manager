import { paginarCatalogo } from './paginarCatalogo.ts'
import { supabase } from '../lib/supabase'
import type { Cliente } from '../types/Cliente'

type DadosCliente = Omit<Cliente, 'id' | 'criadoEm'>

type ClienteRow = {
  id: string
  nome: string
  whatsapp: string
  endereco: string
  bairro: string
  cidade: string
  observacoes: string
  created_at: string
}

function paraCliente(row: ClienteRow): Cliente {
  return {
    id: row.id,
    nome: row.nome,
    whatsapp: row.whatsapp,
    endereco: row.endereco,
    bairro: row.bairro,
    cidade: row.cidade,
    observacoes: row.observacoes,
    criadoEm: row.created_at,
  }
}

function paraRegistro(cliente: DadosCliente) {
  return {
    nome: cliente.nome,
    whatsapp: cliente.whatsapp,
    endereco: cliente.endereco,
    bairro: cliente.bairro,
    cidade: cliente.cidade,
    observacoes: cliente.observacoes,
    ...(cliente.autorizarWhatsappCompartilhado ? { autorizar_whatsapp_compartilhado: true } : {}),
  }
}

export async function listarClientes() {
  const data = await paginarCatalogo<ClienteRow>((inicio, fim) => supabase
    .from('clientes')
    .select('*')
    .order('created_at', { ascending: true })
    .order('id', { ascending: true })
    .range(inicio, fim))
  return data.map(paraCliente)
}

async function salvarComConsentimento(cliente: DadosCliente, id: string | null) {
  const consentimento = cliente.consentimentoWhatsApp!
  const { data, error } = await supabase.rpc('salvar_cliente_com_consentimento_whatsapp', {
    p_cliente: paraRegistro(cliente), p_id: id,
    p_empresa: consentimento.empresaId, p_unidade: consentimento.unidadeId,
    p_origem: consentimento.origem, p_referencia: consentimento.referencia,
    p_obtido_em: consentimento.obtidoEm,
  }).single()
  if (error) throw error
  return paraCliente(data as ClienteRow)
}

export async function inserirCliente(cliente: DadosCliente) {
  if (cliente.consentimentoWhatsApp) return salvarComConsentimento(cliente, null)
  const { data, error } = await supabase
    .from('clientes')
    .insert(paraRegistro(cliente))
    .select('*')
    .single()

  if (error) throw error

  return paraCliente(data as ClienteRow)
}

export async function editarCliente(id: string, cliente: DadosCliente) {
  if (cliente.consentimentoWhatsApp) return salvarComConsentimento(cliente, id)
  const { data, error } = await supabase
    .from('clientes')
    .update(paraRegistro(cliente))
    .eq('id', id)
    .select('*')
    .single()

  if (error) throw error

  return paraCliente(data as ClienteRow)
}
