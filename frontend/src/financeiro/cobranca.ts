// Tela "Cobrança automática": tipos, leitura segura e textos. Sem rede e sem tela.
export type ItemChecklist = { codigo: string; rotulo: string; pronto: boolean; motivo: string | null }
export type RegraCobranca = { codigo: string; rotulo: string; quando: string; ligada: boolean; pronta: boolean; motivo: string | null }
export type LinhaPrevia = { clienteId: string; cliente: string | null; mensagem: 'divida' | 'lembrete' | 'vencimento'; valor: number; motivo: string }
export type PainelCobranca = { geral: boolean; piloto: boolean; liberados: number; feriado: boolean; checklist: ItemChecklist[]; regras: RegraCobranca[]; previa: { data: string; bloqueio: 'DOMINGO' | 'FERIADO' | null; janela: string; linhas: LinhaPrevia[]; receberiam: number } }
export type ItemHistorico = { id: string; quando: string; cliente: string | null; evento: string; resultado: string }

export const MENSAGEM_PREVIA: Record<string, string> = { divida: 'Cobrança diária', lembrete: 'Lembrete do pacote', vencimento: 'Vence hoje' }
export const ROTULO_EVENTO: Record<string, string> = { COBRANCA_DIVIDA_DIARIA: 'Cobrança diária', COBRANCA_PACOTE_LEMBRETE: 'Lembrete do pacote', COBRANCA_PACOTE_VENCIMENTO: 'Vence hoje', COBRANCA_RESPOSTA_RECEBIDA: 'Resposta ao clique' }
export const ROTULO_RESULTADO: Record<string, string> = {
  lida: 'Lida', entregue: 'Entregue', enviada: 'Enviada', falhou: 'Falhou', incerta: 'Sem confirmação', aguardando: 'Aguardando envio',
  nao_enviada: 'Não enviada (cancelada: já pagou, pausada, fora do piloto, domingo ou feriado)',
}
const MOTIVOS: Record<string, string> = { desligada: 'Não: cobrança desligada', pausada: 'Não: pausada', fora_do_piloto: 'Não: fora do piloto', domingo: 'Não: domingo', feriado: 'Não: feriado', ja_pagou: 'Não: já pagou' }
/** "Vai sair?": Sim às 09:00 ou Não com o motivo. */
export function textoVaiSair(motivo: string, janelaInicio = '09:00'): string { return motivo === 'sai' ? `Sim, às ${janelaInicio}` : MOTIVOS[motivo] ?? 'Não' }

const obj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const num = (v: unknown): number | null => { const n = typeof v === 'string' || typeof v === 'number' ? Number(v) : NaN; return Number.isFinite(n) ? n : null }
const txt = (v: unknown): string | null => typeof v === 'string' ? v : null

export function lerPainel(d: unknown): PainelCobranca | null {
  if (!obj(d) || d.status !== 'ok' || typeof d.geral !== 'boolean' || typeof d.piloto !== 'boolean' || !Array.isArray(d.checklist) || !Array.isArray(d.regras) || !obj(d.previa) || !Array.isArray(d.previa.linhas)) return null
  const liberados = num(d.liberados), receberiam = num(d.previa.receberiam)
  if (liberados === null || receberiam === null) return null
  const checklist: ItemChecklist[] = [], regras: RegraCobranca[] = [], linhas: LinhaPrevia[] = []
  for (const x of d.checklist) { if (!obj(x) || typeof x.codigo !== 'string' || typeof x.rotulo !== 'string' || typeof x.pronto !== 'boolean') return null; checklist.push({ codigo: x.codigo, rotulo: x.rotulo, pronto: x.pronto, motivo: txt(x.motivo) }) }
  for (const x of d.regras) { if (!obj(x) || typeof x.codigo !== 'string' || typeof x.rotulo !== 'string' || typeof x.ligada !== 'boolean' || typeof x.pronta !== 'boolean') return null; regras.push({ codigo: x.codigo, rotulo: x.rotulo, quando: txt(x.quando) ?? '', ligada: x.ligada, pronta: x.pronta, motivo: txt(x.motivo) }) }
  for (const x of d.previa.linhas) { const v = obj(x) ? num(x.valor) : null; if (!obj(x) || typeof x.clienteId !== 'string' || v === null || typeof x.motivo !== 'string' || !(x.mensagem === 'divida' || x.mensagem === 'lembrete' || x.mensagem === 'vencimento')) return null; linhas.push({ clienteId: x.clienteId, cliente: txt(x.cliente), mensagem: x.mensagem, valor: v, motivo: x.motivo }) }
  const b = d.previa.bloqueio
  return { geral: d.geral, piloto: d.piloto, liberados, feriado: d.feriado !== false, checklist, regras, previa: { data: txt(d.previa.data) ?? '', bloqueio: b === 'DOMINGO' || b === 'FERIADO' ? b : null, janela: txt(d.previa.janela) ?? '09:00 às 11:00', linhas, receberiam } }
}
export function lerHistorico(d: unknown): ItemHistorico[] | null {
  if (!obj(d) || d.status !== 'ok' || !Array.isArray(d.itens)) return null
  const r: ItemHistorico[] = []
  for (const x of d.itens) { if (!obj(x) || typeof x.id !== 'string' || typeof x.quando !== 'string' || typeof x.evento !== 'string' || typeof x.resultado !== 'string') return null; r.push({ id: x.id, quando: x.quando, cliente: txt(x.cliente), evento: x.evento, resultado: x.resultado }) }
  return r
}
/** Pode ligar a chave geral? Só quando todo item da lista está pronto. Devolve o que falta (vazio = pode). */
export function oQueFalta(c: PainelCobranca): string[] { return c.checklist.filter(i => !i.pronto).map(i => `${i.rotulo}${i.motivo ? ` — ${i.motivo}` : ''}`) }
export function pilotoEtiqueta(ligado: boolean): string { return ligado ? 'Ligado: só clientes liberados' : 'Desligado: todos os clientes' }
