export async function paginarCatalogo<T>(
  consultar: (inicio: number, fim: number) => PromiseLike<{ data: T[] | null; error: unknown }>,
) {
  const itens: T[] = []
  const tamanho = 200
  for (let inicio = 0; ; inicio += tamanho) {
    const { data, error } = await consultar(inicio, inicio + tamanho - 1)
    if (error) throw error
    if (!data) throw new Error('Resposta incompleta ao consultar o catálogo.')
    itens.push(...data)
    if (data.length < tamanho) return itens
  }
}
