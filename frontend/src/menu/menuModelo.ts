// Regras puras do menu lateral: grupos, itens, o que fica aberto e qual é a tela inicial. Sem tela e sem rede.
export type ItemMenu = { id: string; rotulo: string; badge?: 'devendo' }
export type Submenu = { id: string; rotulo: string; icone: string; itens: ItemMenu[] }
export type EntradaMenu = { tipo: 'item'; id: string; rotulo: string; icone: string } | ({ tipo: 'submenu' } & Submenu)
export type SecaoMenu = { id: string; titulo: string; entradas: EntradaMenu[] }
export type OpcoesMenu = { admin: boolean; mensageria: boolean; rotuloMensageria?: string }

export const PAGINA_INICIAL = 'agenda'
/** Telas que não aparecem no menu mas pertencem a um item dele (a lista completa de entradas fica sob "Financeiro"). */
const PAGINAS_FILHAS: Record<string, string> = { 'financeiro-entradas': 'financeiro-resumo', financeiro: 'financeiro-resumo' }

export function montarMenu(o: OpcoesMenu): SecaoMenu[] {
  const item = (id: string, rotulo: string, icone: string): EntradaMenu => ({ tipo: 'item', id, rotulo, icone })
  const sub = (id: string, rotulo: string, icone: string, itens: ItemMenu[]): EntradaMenu => ({ tipo: 'submenu', id, rotulo, icone, itens })
  const vendas: EntradaMenu[] = [
    sub('pacotes-grupo', 'Pacotes', '📦', [{ id: 'pacotes', rotulo: 'Modelos de pacote' }, { id: 'contratos', rotulo: 'Contratos' }]),
  ]
  if (o.admin) vendas.push(sub('financeiro-grupo', 'Financeiro', '💰', [
    { id: 'financeiro-resumo', rotulo: 'Resumo' }, { id: 'financeiro-a-receber', rotulo: 'A receber', badge: 'devendo' },
    { id: 'financeiro-despesas', rotulo: 'Despesas' }, { id: 'financeiro-dre', rotulo: 'DRE' }, { id: 'financeiro-cobranca', rotulo: 'Cobrança automática' },
  ]))
  if (o.mensageria) vendas.push(item('mensageria', o.rotuloMensageria ?? 'Mensageria', '✉️'))
  const administracao: ItemMenu[] = [{ id: 'configuracoes', rotulo: 'Configurações' }, { id: 'importacao', rotulo: 'Importação de dados' }]
  if (o.admin) administracao.push({ id: 'teste-motor', rotulo: 'Teste do Motor' })
  return [
    { id: 'dia-a-dia', titulo: 'Dia a dia', entradas: [item('dashboard', 'Visão geral', '🏠'), item('agenda', 'Agenda', '📅'),
      sub('clientes-grupo', 'Clientes', '👥', [{ id: 'clientes', rotulo: 'Clientes' }, { id: 'pets', rotulo: 'Pets' }])] },
    { id: 'vendas', titulo: 'Vendas e dinheiro', entradas: vendas },
    { id: 'cadastros', titulo: 'Cadastros', entradas: [sub('catalogo-grupo', 'Catálogo', '🧼', [{ id: 'servicos', rotulo: 'Serviços' }]),
      sub('equipe-grupo', 'Equipe e equipamentos', '👤', [{ id: 'funcionarios', rotulo: 'Funcionários' }, { id: 'equipamentos', rotulo: 'Equipamentos' }])] },
    { id: 'sistema', titulo: 'Sistema', entradas: [sub('administracao-grupo', 'Administração', '🔧', administracao)] },
  ]
}

export function paginasDoMenu(o: OpcoesMenu): string[] {
  const ids: string[] = []
  for (const s of montarMenu(o)) for (const e of s.entradas) { if (e.tipo === 'item') ids.push(e.id); else e.itens.forEach(i => ids.push(i.id)) }
  return [...ids, ...Object.keys(PAGINAS_FILHAS)]
}

/** Item do menu que fica destacado para uma tela (telas "filhas" destacam o item pai). */
export function itemAtivo(pagina: string): string { return PAGINAS_FILHAS[pagina] ?? pagina }

/** Seção e submenu que contêm a tela atual. */
export function localizar(menu: SecaoMenu[], pagina: string): { secao: string | null; submenu: string | null } {
  const alvo = itemAtivo(pagina)
  for (const s of menu) for (const e of s.entradas) {
    if (e.tipo === 'item' && e.id === alvo) return { secao: s.id, submenu: null }
    if (e.tipo === 'submenu' && e.itens.some(i => i.id === alvo)) return { secao: s.id, submenu: e.id }
  }
  return { secao: null, submenu: null }
}

/** O que fica aberto ao entrar numa tela: só a seção e o submenu dela. "Dia a dia" começa aberto. */
export function abertosPara(menu: SecaoMenu[], pagina: string): string[] {
  const { secao, submenu } = localizar(menu, pagina)
  return [secao ?? 'dia-a-dia', ...(submenu ? [submenu] : [])]
}
/** Abre/fecha um grupo do menu; ao abrir, fecha os outros grupos (e seus submenus) para o menu caber na altura da tela. */
export function alternarSecao(abertos: string[], id: string, menu: SecaoMenu[]): string[] {
  if (abertos.includes(id)) return abertos.filter(x => x !== id)
  const doutras = new Set(menu.filter(m => m.id !== id).flatMap(m => [m.id, ...m.entradas.filter(e => e.tipo !== 'item').map(e => e.id)]))
  return [...abertos.filter(x => !doutras.has(x)), id]
}
export function alternar(abertos: string[], id: string): string[] { return abertos.includes(id) ? abertos.filter(x => x !== id) : [...abertos, id] }

/** Primeira tela ao abrir ou atualizar (F5): a Agenda. Exceção: link que aponta para uma tela existente (ex.: #/financeiro-dre). */
export function paginaInicial(hash: string, validas: string[]): string {
  let alvo = (hash ?? '').replace(/^#\/?/, '')
  try { alvo = decodeURIComponent(alvo) } catch { return PAGINA_INICIAL } // link torto nunca derruba o sistema
  alvo = alvo.trim()
  return alvo && validas.includes(alvo) ? alvo : PAGINA_INICIAL
}

/** Texto da bolinha vermelha de "A receber": some quando não há dívida vencida; 99+ para números grandes. */
export function textoBolinha(qtd: number | null | undefined): string | null {
  if (!qtd || qtd <= 0 || !Number.isFinite(qtd)) return null
  return qtd > 99 ? '99+' : String(Math.floor(qtd))
}
