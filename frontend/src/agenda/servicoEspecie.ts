import type { ServicoEspecie } from '../types/Agenda.ts'

/** Regra única "este serviço atende esta espécie?". Usada pelas telas e pelas funções do servidor. */
export type EspecieServico = 'cao' | 'gato'

export function rotuloEspecieServico(especie: string | null | undefined): string {
  return especie === 'gato' ? 'gato' : especie === 'cao' ? 'cão' : 'a espécie do pet'
}

/** Serviço atende a espécie só quando existe linha ATIVA para ela. Sem linha ou linha inativa = não atende. */
export function servicoAtendeEspecie(servicoId: string, especie: string | null | undefined, linhas: readonly ServicoEspecie[]): boolean {
  return linhas.some((linha) => linha.servicoId === servicoId && linha.especie === especie && linha.ativo)
}

/**
 * Filtra a lista de escolha pela espécie do pet. Pet sem espécie cadastrada (cadastro incompleto) vê todos:
 * o servidor exige completar o cadastro. `manter` são serviços que já estão no atendimento e continuam visíveis.
 */
export function servicosDaEspecie<T extends { id: string }>(servicos: readonly T[], especie: string | null | undefined, linhas: readonly ServicoEspecie[], manter: readonly string[] = []): T[] {
  if (especie !== 'cao' && especie !== 'gato') return [...servicos]
  return servicos.filter((servico) => manter.includes(servico.id) || servicoAtendeEspecie(servico.id, especie, linhas))
}

export function textoServicoIncompativel(nomeServico: string, especie: string | null | undefined): string {
  return `O serviço ${nomeServico} não atende ${rotuloEspecieServico(especie)}.`
}

export function mensagemServicoIncompativel(nomeServico: string, especie: string | null | undefined): string {
  return `${textoServicoIncompativel(nomeServico, especie)} Nada foi alterado.`
}

/** Pacote sem espécie definida (cadastro antigo) continua valendo para qualquer pet. */
export function pacoteAtendeEspecie(especiePacote: string | null | undefined, especiePet: string | null | undefined): boolean {
  return !especiePacote || !especiePet || especiePacote === especiePet
}
