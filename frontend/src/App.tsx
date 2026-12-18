import { useState, type FormEvent } from 'react'
import { useEffect } from 'react'
import type { User } from '@supabase/supabase-js'
import './App.css'
import Dashboard from './pages/Dashboard'
import Agenda from './pages/Agenda'
import IconeAgenda from './agenda/IconeAgenda'
import Clientes from './pages/Clientes'
import Pets from './pages/Pets'
import Servicos from './pages/Servicos'
import Funcionarios from './pages/Funcionarios'
import Equipamentos from './pages/Equipamentos'
import ConfiguracoesAgenda from './pages/ConfiguracoesAgenda'
import TesteMotorDisponibilidade from './pages/TesteMotorDisponibilidade'
import Pacotes from './pages/Pacotes'
import Contratos from './contratos/Contratos'
import Importacao from './importacao/Importacao'
import Financeiro from './financeiro/Financeiro'
import Menu from './menu/Menu'
import { PAGINA_INICIAL, paginasDoMenu, paginaInicial } from './menu/menuModelo'
import { contarDevendo } from './financeiro/clienteFinanceiro'
import { supabase } from './lib/supabase'
import { classificarUsuarioInterno, type EstadoAutenticacao } from './auth/interna'
import { SistemaProvider } from './context/SistemaProvider'
import { AgendaProvider } from './context/AgendaProvider'
import WhatsAppHmlPiloto from './whatsappHml/WhatsAppHmlPiloto'
import MensageriaCentral from './mensageria/MensageriaCentral'
import MensageriaProducao from './mensageria/MensageriaProducao'
import { WHATSAPP_HML_HABILITADO, WHATSAPP_HML_INTEGRADO } from './whatsappHml/configuracao'

function App() {
  const [estadoAutenticacao, setEstadoAutenticacao] = useState<EstadoAutenticacao>('carregando')
  const [usuarioAtual, setUsuarioAtual] = useState<User | null>(null)
  const [paginaAtual, setPaginaAtual] = useState(() => paginaInicial(typeof window === 'undefined' ? '' : window.location.hash, paginasDoMenu({ admin: true, mensageria: true })))
  const [menuAberto, setMenuAberto] = useState(false)
  const [devendo, setDevendo] = useState<number | null>(null)
  const [agendamentoAlvo, setAgendamentoAlvo] = useState<{ id: string; data: string } | null>(null)
  const [contratoEmFocoId, setContratoEmFocoId] = useState<string | null>(null)
  const [email, setEmail] = useState('')
  const [senha, setSenha] = useState('')
  const [mensagemLogin, setMensagemLogin] = useState('')
  const [entrando, setEntrando] = useState(false)

  useEffect(() => {
    let ativo = true

    async function restaurarSessao() {
      const { data: sessao, error: erroSessao } = await supabase.auth.getSession()
      if (!ativo) return
      if (erroSessao || !sessao.session) {
        setUsuarioAtual(null)
        setEstadoAutenticacao('nao_autenticado')
        return
      }
      const { data, error } = await supabase.auth.getUser()
      if (!ativo) return
      const usuario = error ? null : data.user
      setUsuarioAtual(usuario)
      setEstadoAutenticacao(classificarUsuarioInterno(usuario))
    }

    void restaurarSessao()
    const { data: { subscription } } = supabase.auth.onAuthStateChange((evento, sessao) => {
      if (!ativo || evento === 'INITIAL_SESSION') return
      const usuario = sessao?.user ?? null
      setUsuarioAtual(usuario)
      setEstadoAutenticacao(classificarUsuarioInterno(usuario))
    })
    return () => {
      ativo = false
      subscription.unsubscribe()
    }
  }, [])

  const dataFormatada = new Date().toLocaleDateString('pt-BR', {
    weekday: 'long',
    day: 'numeric',
    month: 'long',
  })

  async function entrarNoSistema(evento: FormEvent<HTMLFormElement>) {
    evento.preventDefault()
    setMensagemLogin('')
    if (!email.trim() || !senha) {
      setMensagemLogin('Preencha o email e a senha.')
      return
    }
    setEntrando(true)
    const { data, error } = await supabase.auth.signInWithPassword({ email: email.trim(), password: senha })
    setEntrando(false)
    setSenha('')
    if (error || !data.user) {
      const conexao = error?.message.toLowerCase().includes('fetch')
      setMensagemLogin(conexao ? 'Não foi possível conectar ao serviço de autenticação.' : 'Email ou senha inválidos.')
      setEstadoAutenticacao('nao_autenticado')
      return
    }
    setUsuarioAtual(data.user)
    setEstadoAutenticacao(classificarUsuarioInterno(data.user))
  }

  async function sairDoSistema() {
    setEstadoAutenticacao('carregando')
    await supabase.auth.signOut({ scope: 'local' })
    setUsuarioAtual(null)
    setEstadoAutenticacao('nao_autenticado')
    setSenha('')
    setPaginaAtual(PAGINA_INICIAL)
  }

  const identidadeUsuario = usuarioAtual?.email ?? 'Usuário interno'
  const avatarLetra = identidadeUsuario
    ? identidadeUsuario.charAt(0).toUpperCase()
    : 'A'

  // Telas do Financeiro começam direto no título delas (sem "Painel • … / Olá, e-mail / data").
  const ehTelaFinanceiro = paginaAtual.startsWith('financeiro')
  const nomePagina =
    paginaAtual === 'mensageria' ? 'Mensageria' : paginaAtual === 'importacao' ? 'Configurações • Importação de dados' : paginaAtual === 'agenda'
      ? 'Agenda'
      : paginaAtual === 'clientes'
        ? 'Clientes'
        : paginaAtual === 'pets'
          ? 'Pets'
          : paginaAtual === 'servicos'
            ? 'Serviços'
            : paginaAtual === 'funcionarios'
              ? 'Funcionários'
              : paginaAtual === 'equipamentos'
              ? 'Equipamentos'
              : paginaAtual === 'configuracoes'
                ? 'Configurações • Agenda'
              : paginaAtual === 'teste-motor'
                ? 'Teste do Motor de Disponibilidade'
          : paginaAtual === 'pacotes'
            ? 'Pacotes'
          : paginaAtual === 'contratos'
            ? 'Contratos'
            : paginaAtual.startsWith('financeiro')
              ? 'Financeiro'
              : 'Visão geral'

  const adminWhatsAppHml = usuarioAtual?.app_metadata?.whatsapp_admin === true
  const ehAdmin = adminWhatsAppHml && usuarioAtual?.app_metadata?.role === 'internal'
  const irPara = (pagina: string) => { setPaginaAtual(pagina); setMenuAberto(false) }
  // Celular: o menu vira gaveta. Esc fecha e a tela de trás não rola enquanto ela está aberta.
  useEffect(() => {
    document.body.classList.toggle('menu-gaveta-aberta', menuAberto)
    if (!menuAberto) return
    const fecharComEsc = (e: KeyboardEvent) => { if (e.key === 'Escape') setMenuAberto(false) }
    window.addEventListener('keydown', fecharComEsc)
    return () => window.removeEventListener('keydown', fecharComEsc)
  }, [menuAberto])
  // Bolinha de "A receber": dívidas vencidas (mesma definição de "Está devendo"). Atualiza ao trocar de tela.
  useEffect(() => {
    if (!ehAdmin) { setDevendo(null); return }
    let ativo = true
    void contarDevendo().then(n => { if (ativo) setDevendo(n) })
    return () => { ativo = false }
  }, [ehAdmin, paginaAtual])
  const mostrarMensageriaProducao = import.meta.env.VITE_MENSAGERIA_PRODUCAO_LEITURA === 'true' &&
    import.meta.env.VITE_SUPABASE_URL === 'https://fdnjhnzigveoypdkdwkq.supabase.co' &&
    adminWhatsAppHml && usuarioAtual?.app_metadata?.role === 'internal'
  const mostrarMensageria = mostrarMensageriaProducao || import.meta.env.VITE_MENSAGERIA_STUDIO_ENABLED === 'true' &&
    (!WHATSAPP_HML_HABILITADO || adminWhatsAppHml)

  function renderizarPagina() {
    switch (paginaAtual) {
      case 'importacao':
        return <Importacao />
      case 'agenda':
        return <Agenda onVerContrato={(contratoId) => { setContratoEmFocoId(contratoId); setPaginaAtual('contratos') }} alvo={agendamentoAlvo} onAlvoConsumido={() => setAgendamentoAlvo(null)} />

      case 'mensageria':
        if (!mostrarMensageria) return <p role="alert">Mensageria indisponível para esta conta.</p>
        if (mostrarMensageriaProducao) return <MensageriaProducao />
        if (WHATSAPP_HML_INTEGRADO) return <WhatsAppHmlPiloto integrado email={usuarioAtual?.email ?? ''} autorizado={adminWhatsAppHml} onSair={sairDoSistema} />
        return <MensageriaCentral />

      case 'clientes':
        return <Clientes whatsappHmlAdmin={usuarioAtual?.app_metadata?.whatsapp_admin === true} />

      case 'pets':
        return <Pets />

      case 'servicos':
        return <Servicos />

      case 'funcionarios':
        return <Funcionarios />

      case 'equipamentos':
        return <Equipamentos />

      case 'configuracoes':
        return <ConfiguracoesAgenda />

      case 'teste-motor':
        return <TesteMotorDisponibilidade />

      case 'pacotes':
        return <Pacotes />

      case 'contratos':
        return <Contratos contratoInicialId={contratoEmFocoId} onContratoInicialAberto={() => setContratoEmFocoId(null)} onAbrirAgendamento={(id, data) => { setAgendamentoAlvo({ id, data }); setPaginaAtual('agenda') }} />

      case 'financeiro':
      case 'financeiro-resumo':
      case 'financeiro-a-receber':
      case 'financeiro-despesas':
      case 'financeiro-dre':
      case 'financeiro-cobranca':
      case 'financeiro-entradas':
        return <Financeiro pagina={paginaAtual} onIr={irPara} onAbrir={(destino) => {
          if (destino.tipo === 'contrato') { setContratoEmFocoId(destino.contratoId); setPaginaAtual('contratos') }
          else { setAgendamentoAlvo({ id: destino.atendimentoId, data: destino.data }); setPaginaAtual('agenda') }
        }} />

      case 'dashboard':
      default:
        return <Dashboard />
    }
  }

  if (estadoAutenticacao === 'carregando') {
    return <main className="pagina-login"><section className="cartao-login estado-login"><div className="icone-logo">🐾</div><h1>KAZA PET</h1><p>Carregando sessão segura…</p></section></main>
  }

  if (estadoAutenticacao === 'sem_permissao') {
    return <main className="pagina-login"><section className="cartao-login estado-login"><div className="icone-logo">🔒</div><h1>Acesso não autorizado</h1><p>A conta {identidadeUsuario} está autenticada, mas não possui permissão interna.</p><button type="button" onClick={() => void sairDoSistema()}>Sair</button></section></main>
  }

  if (estadoAutenticacao === 'nao_autenticado') {
    return (
      <main className="pagina-login">
        <section className="cartao-login">
          <div className="login-hero">
            <div className="icone-logo">🐾</div>

            <div>
              <h1>KAZA PET</h1>

              <p className="subtitulo">
                Gerencie clientes, pets e agendas com estilo
              </p>
            </div>
          </div>

          <form
            className="formulario-login"
            onSubmit={entrarNoSistema}
          >
            <label htmlFor="email">Email</label>

            <input
              id="email"
              type="email"
              autoComplete="username"
              placeholder="Digite seu email"
              value={email}
              onChange={(evento) =>
                setEmail(evento.target.value)
              }
            />

            <label htmlFor="senha">Senha</label>

            <input
              id="senha"
              type="password"
              autoComplete="current-password"
              placeholder="Digite sua senha"
              value={senha}
              onChange={(evento) =>
                setSenha(evento.target.value)
              }
            />

            {mensagemLogin && <p className="mensagem-login" role="alert">{mensagemLogin}</p>}

            <button type="submit" disabled={entrando}>{entrando ? 'Entrando…' : 'Entrar'}</button>
          </form>

          <p className="versao">
            KAZA PET Manager • versão 0.2
          </p>
        </section>
      </main>
    )
  }

  // Preserva o piloto isolado; o modo integrado exige identidade HML e opt-in explícito.
  if (WHATSAPP_HML_HABILITADO && !WHATSAPP_HML_INTEGRADO) {
    return (
      <WhatsAppHmlPiloto
        email={usuarioAtual?.email ?? ''}
        autorizado={usuarioAtual?.app_metadata?.whatsapp_admin === true}
        onSair={sairDoSistema}
      />
    )
  }

  return (
    <div className="app-shell">
      <aside
        className="sidebar"
        aria-label="Menu lateral"
      >
        <div className="brand">
          <div className="brand-mark">KP</div>

          <div>
            <strong>KAZA PET</strong>
            <small>Manager</small>
          </div>
          <span className="barra-pagina">{nomePagina}</span>
        </div>

        <button type="button" className="menu-alternar" aria-expanded={menuAberto} aria-controls="menu-principal" onClick={() => setMenuAberto(v => !v)}>{menuAberto ? "Fechar menu" : "☰ Menu"}</button>
        {menuAberto && <button type="button" className="menu-fundo" aria-label="Fechar menu" onClick={() => setMenuAberto(false)} />}
        {menuAberto && <button type="button" className="menu-fechar" aria-label="Fechar menu" onClick={() => setMenuAberto(false)}>✕</button>}
        <Menu pagina={paginaAtual} devendo={devendo} aberto={menuAberto} admin={ehAdmin} mensageria={mostrarMensageria} rotuloMensageria="Mensageria" onIr={irPara} />

        <div className="sidebar-footer">
          <p className="sidebar-usuario">{identidadeUsuario}</p>
          <button
            className="logout"
            onClick={() => void sairDoSistema()}
          >
            Sair
          </button>

          <p className="sidebar-note">
            Versão 0.2 • Dashboard premium
          </p>
        </div>
      </aside>

      <main className={paginaAtual === 'agenda' ? 'dashboard dashboard-agenda' : 'dashboard'}>
        <header className={ehTelaFinanceiro ? 'topbar topbar-compacta' : 'topbar'}>
          {paginaAtual === 'agenda' ? (
            <h1 className="kpm-agenda-titulo"><IconeAgenda nome="calendario" />Agenda</h1>
          ) : ehTelaFinanceiro ? null : (
            <div>
              <p className="breadcrumb">Painel • {nomePagina}</p>
              <h1>Olá, {identidadeUsuario}!</h1>
              <p className="date-label">{dataFormatada}</p>
            </div>
          )}

          <div className="profile-card">
            <div className="profile-avatar">
              {avatarLetra}
            </div>

            <div>
              <strong>{identidadeUsuario}</strong>
              <small>Usuário interno</small>
            </div>
          </div>
        </header>

        <AgendaProvider key={usuarioAtual!.id}>
          <SistemaProvider>
            {renderizarPagina()}
          </SistemaProvider>
        </AgendaProvider>
      </main>
    </div>
  )
}

export default App
