import { useEffect, useMemo, useState } from 'react'
import { abertosPara, alternar, alternarSecao, itemAtivo, montarMenu, textoBolinha, type OpcoesMenu } from './menuModelo.ts'

type Props = OpcoesMenu & { pagina: string; devendo: number | null; onIr: (pagina: string) => void; aberto: boolean }

/** Menu lateral com seções e submenus que abrem e fecham. Só a seção e o submenu da tela atual ficam abertos. */
export default function Menu({ pagina, devendo, onIr, aberto, ...opcoes }: Props) {
  const menu = useMemo(() => montarMenu(opcoes), [opcoes.admin, opcoes.mensageria, opcoes.rotuloMensageria]) // eslint-disable-line react-hooks/exhaustive-deps
  const [abertos, setAbertos] = useState<string[]>(() => abertosPara(menu, pagina))
  useEffect(() => { setAbertos(abertosPara(menu, pagina)) }, [pagina, menu])
  const ativo = itemAtivo(pagina)
  const bolinha = textoBolinha(devendo)
  const botaoItem = (id: string, rotulo: string, icone?: string, badge?: 'devendo') =>
    <button key={id} type="button" className={'nav-item' + (ativo === id ? ' ativo' : '')} aria-current={ativo === id ? 'page' : undefined} onClick={() => onIr(id)}>
      {icone && <span className="nav-icon" aria-hidden="true">{icone}</span>}<span>{rotulo}</span>
      {badge === 'devendo' && bolinha && <span className="nav-bolinha" role="status" aria-label={`${devendo} dívidas vencidas`}>{bolinha}</span>}
    </button>
  return <nav className={'nav-list menu-lista' + (aberto ? ' menu-aberto' : '')} aria-label="Menu principal">
    {menu.map(secao => {
      const secaoAberta = abertos.includes(secao.id)
      return <div key={secao.id} className="menu-secao">
        <button type="button" className="menu-secao-titulo" aria-expanded={secaoAberta} onClick={() => setAbertos(a => alternarSecao(a, secao.id, menu))}>
          <span>{secao.titulo}</span><span className="menu-seta" aria-hidden="true">{secaoAberta ? '▾' : '▸'}</span></button>
        {secaoAberta && secao.entradas.map(e => {
          if (e.tipo === 'item') return botaoItem(e.id, e.rotulo, e.icone)
          const subAberto = abertos.includes(e.id)
          const temAtivo = e.itens.some(i => i.id === ativo)
          return <div key={e.id} className="menu-submenu">
            <button type="button" className={'nav-item menu-submenu-botao' + (temAtivo ? ' ativo' : '')} aria-expanded={subAberto} onClick={() => setAbertos(a => alternar(a, e.id))}>
              <span className="nav-icon" aria-hidden="true">{e.icone}</span><span>{e.rotulo}</span><span className="menu-seta" aria-hidden="true">{subAberto ? '▾' : '▸'}</span>
              {!subAberto && e.itens.some(i => i.badge === 'devendo') && bolinha && <span className="nav-bolinha" aria-hidden="true">{bolinha}</span>}</button>
            {subAberto && <div className="menu-filhos">{e.itens.map(i => botaoItem(i.id, i.rotulo, undefined, i.badge))}</div>}
          </div>
        })}
      </div>
    })}
  </nav>
}
