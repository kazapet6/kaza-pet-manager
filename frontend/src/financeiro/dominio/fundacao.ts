// F01: domínio puro para entrada de valores e contratos do motor privado.
// Nenhuma chamada ao banco; a validação definitiva continua no PostgreSQL.
export const LIMITE_CENTAVOS = 1_000_000_000_000
export type Centavos = number & { readonly __centavos: unique symbol }
export type Natureza = 'ativo' | 'passivo' | 'receita' | 'despesa' | 'patrimonio'
export type Classificacao = 'disponivel' | 'liquidacao' | 'a_receber' | 'a_pagar' | 'credito_cliente' | 'resultado' | 'patrimonio'
export type OrigemF01 = 'saldo_inicial' | 'transferencia'
export type LancamentoF01 = Readonly<{
  escopoId: string
  chaveIdempotencia: string
  origemTipo: OrigemF01
  origemId: string
  dataEfetiva: string
  descricao: string
  contaDebitoId: string
  contaCreditoId: string
  centavos: Centavos
}>
export type ResultadoLancamentoF01 = Readonly<{ id: string; reutilizado: boolean }>

export function centavos(valor: number): Centavos {
  if (!Number.isSafeInteger(valor) || valor < 0 || valor > LIMITE_CENTAVOS) {
    throw new Error('FINANCEIRO_VALOR_INVALIDO')
  }
  return valor as Centavos
}

// Entrada brasileira sem separador de milhar: "55", "55,50", "0,01".
// Não aceitar conversões ambíguas, arredondar silenciosamente ou usar parseFloat.
export function interpretarReais(valor: string): Centavos {
  const match = /^(0|[1-9][0-9]{0,10})(?:,([0-9]{1,2}))?$/.exec(valor.trim())
  if (!match) throw new Error('FINANCEIRO_VALOR_INVALIDO')
  return centavos(Number(match[1]) * 100 + Number((match[2] ?? '').padEnd(2, '0')))
}

export function formatarReais(valor: Centavos): string {
  return new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' }).format(centavos(valor) / 100)
}

// Prévia, não autorização de uma transferência. Saldos reais vêm do livro no backend.
export function simularTransferencia(origem: Centavos, destino: Centavos, valor: Centavos) {
  centavos(origem)
  centavos(destino)
  centavos(valor)
  if (valor === 0) throw new Error('FINANCEIRO_LANCAMENTO_INVALIDO')
  return { origem: origem - valor, destino: destino + valor, total: origem + destino }
}
