// Planilha do DRE (CSV): UTF-8 com BOM, separador ponto e vírgula, números com vírgula (abre certo no Excel brasileiro).
import type { Dre } from './despesas.ts'
import { rotuloMes } from './despesas.ts'

const num = (v: number) => (Math.round(v * 100) / 100).toFixed(2).replace('.', ',')
/** Texto que começaria com = + - @ vira texto literal (evita fórmula indesejada ao abrir no Excel). */
function campo(v: string): string {
  const t = !/^-?\d+,\d{2}$/.test(v) && /^[=+\-@\t\r]/.test(v) ? `'${v}` : v
  return /[;"\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t
}
export function montarCsvDre(dre: Dre): string {
  const a = dre.atual, p = dre.anterior
  const l = (...c: string[]) => c.map(campo).join(';')
  const linhas = [
    l('Demonstrativo (regime de caixa)', rotuloMes(a.inicio), rotuloMes(p.inicio)),
    l('Receita de pacotes', num(a.pacotes), num(p.pacotes)),
    l('Receita de avulsos e adicionais', num(a.avulsos), num(p.avulsos)),
    l('Receita total', num(a.receita), num(p.receita)),
    l('(-) Perdas por perdão', num(a.perdas), num(p.perdas)),
    l('(-) Despesas pagas', num(a.despesas), num(p.despesas)),
    l('Resultado', num(a.resultado), num(p.resultado)),
    '',
    l('Despesas pagas por categoria', rotuloMes(a.inicio)),
    ...a.porCategoria.map(c => l(c.nome, num(c.total))),
  ]
  return '﻿' + linhas.join('\r\n') + '\r\n'
}
export function nomeArquivoDre(inicio: string): string { return `dre-${inicio.slice(0, 7)}.csv` }
