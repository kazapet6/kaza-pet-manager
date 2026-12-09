// Nomes para o histórico: só o PRIMEIRO nome do tutor e o nome do pet. Nunca telefone.
export type NomesDoAtendimento = { tutor: string | null; pet: string | null }

export function primeiroNome(nome: unknown): string | null {
  if (typeof nome !== 'string') return null
  const primeiro = nome.trim().split(/\s+/)[0]
  return primeiro ? primeiro : null
}

type Linha = Record<string, unknown>
export function montarNomes(atendimentos: Linha[], grupos: Linha[], clientes: Linha[]) {
  const nomeCliente = new Map(clientes.map(c => [String(c.id), primeiroNome(c.nome)]))
  const clienteDoGrupo = new Map(grupos.map(g => [String(g.id), String(g.cliente_id)]))
  const resultado = new Map<string, NomesDoAtendimento>()
  for (const a of atendimentos) {
    const pet = typeof a.pet_nome_snapshot === 'string' && a.pet_nome_snapshot.trim() ? a.pet_nome_snapshot.trim() : null
    const cliente = clienteDoGrupo.get(String(a.grupo_agendamento_id))
    resultado.set(String(a.id), { tutor: cliente ? nomeCliente.get(cliente) ?? null : null, pet })
  }
  return resultado
}

export function textoDeQuem(nomes: NomesDoAtendimento | undefined) {
  if (!nomes || (!nomes.tutor && !nomes.pet)) return null
  return [nomes.tutor, nomes.pet].filter(Boolean).join(' · ')
}
