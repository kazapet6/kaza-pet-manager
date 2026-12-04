import { useState, type FormEvent } from 'react'
import { useEffect } from 'react'
import type { User } from '@supabase/supabase-js'
import './App.css'
import Dashboard from './pages/Dashboard'
import Financeiro from './pages/Financeiro'
import FinanceiroOperacionalHml from './pages/FinanceiroOperacionalHml'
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
  const [paginaAtual, setPaginaAtual] = useState('dashboard')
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
    setPaginaAtual('dashboard')
  }

  const identidadeUsuario = usuarioAtual?.email ?? 'Usuário interno'
  const avatarLetra = identidadeUsuario
    ? identidadeUsuario.charAt(0).toUpperCase()
    : 'A'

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
            : paginaAtual === 'financeiro'
              ? 'Financeiro'
              : 'Visão geral'

  const adminWhatsAppHml = usuarioAtual?.app_metadata?.whatsapp_admin === true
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
        return <Agenda onVerContrato={(contratoId) => { setContratoEmFocoId(contratoId); setPaginaAtual('contratos') }} />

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
        return <Contratos contratoInicialId={contratoEmFocoId} onContratoInicialAberto={() => setContratoEmFocoId(null)} />

      case 'financeiro':
        if (import.meta.env.VITE_FINANCEIRO_HML_OPERACOES === 'true' &&
            import.meta.env.VITE_SUPABASE_URL === 'https://jgtctzqieyorhvqxjbpk.supabase.co' &&
            usuarioAtual?.id) return <FinanceiroOperacionalHml key={usuarioAtual.id} usuarioId={usuarioAtual.id} />
        if (import.meta.env.VITE_FINANCEIRO_HML_LEITURA === 'true' &&
            import.meta.env.VITE_SUPABASE_URL === 'https://jgtctzqieyorhvqxjbpk.supabase.co') return <Financeiro />
        return (
          <section className="panel" style={{ padding: '32px' }}>
            <h2>Financeiro</h2>
            <p>Esta página financeira está em construção.</p>
          </section>
        )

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
        </div>

        <nav className="nav-list">
          <button
            className={
              paginaAtual === 'dashboard'
                ? 'nav-item ativo'
                : 'nav-item'
            }
            onClick={() => setPaginaAtual('dashboard')}
          >
            <span className="nav-icon">🏠</span>
            <span>Visão geral</span>
          </button>

          <button
            className={
              paginaAtual === 'agenda'
                ? 'nav-item ativo'
                : 'nav-item'
            }
            onClick={() => setPaginaAtual('agenda')}
          >
            <span className="nav-icon">📅</span>
            <span>Agenda</span>
          </button>

          {mostrarMensageria && (
            <button
              className={paginaAtual === 'mensageria' ? 'nav-item ativo' : 'nav-item'}
              onClick={() => setPaginaAtual('mensageria')}
            >
              <span className="nav-icon">✉️</span>
              <span>{mostrarMensageriaProducao ? 'Mensageria' : 'Mensageria (laboratório)'}</span>
            </button>
          )}
          <button
            className={
              paginaAtual === 'clientes'
                ? 'nav-item ativo'
                : 'nav-item'
            }
            onClick={() => setPaginaAtual('clientes')}
          >
            <span className="nav-icon">👥</span>
            <span>Clientes</span>
          </button>

          <button
            className={
              paginaAtual === 'pets'
                ? 'nav-item ativo'
                : 'nav-item'
            }
            onClick={() => setPaginaAtual('pets')}
          >
            <span className="nav-icon">🐶</span>
            <span>Pets</span>
          </button>

          <button
            className={paginaAtual === 'servicos' ? 'nav-item ativo' : 'nav-item'}
            onClick={() => setPaginaAtual('servicos')}
          >
            <span className="nav-icon">🧼</span>
            <span>Serviços</span>
          </button>

          <button
            className={paginaAtual === 'funcionarios' ? 'nav-item ativo' : 'nav-item'}
            onClick={() => setPaginaAtual('funcionarios')}
          >
            <span className="nav-icon">👤</span>
            <span>Funcionários</span>
          </button>

          <button
            className={paginaAtual === 'equipamentos' ? 'nav-item ativo' : 'nav-item'}
            onClick={() => setPaginaAtual('equipamentos')}
          >
            <span className="nav-icon">⚙️</span>
            <span>Equipamentos</span>
          </button>

          <button
            className={
              paginaAtual === 'pacotes'
                ? 'nav-item ativo'
                : 'nav-item'
            }
            onClick={() => setPaginaAtual('pacotes')}
          >
            <span className="nav-icon">📦</span>
            <span>Pacotes</span>
          </button>

          <button
            className={
              paginaAtual === 'financeiro'
                ? 'nav-item ativo'
                : 'nav-item'
            }
            onClick={() => setPaginaAtual('financeiro')}
          >
            <span className="nav-icon">💰</span>
            <span>Financeiro</span>
          </button>

          <button
            className={paginaAtual === 'contratos' ? 'nav-item ativo' : 'nav-item'}
            onClick={() => setPaginaAtual('contratos')}
          >
            <span className="nav-icon">🧾</span>
            <span>Contratos</span>
          </button>

          <button
            className={paginaAtual === 'teste-motor' ? 'nav-item ativo' : 'nav-item'}
            onClick={() => setPaginaAtual('teste-motor')}
          >
            <span className="nav-icon">🧪</span>
            <span>Teste do Motor</span>
          </button>

          <button
            className={paginaAtual === 'configuracoes' ? 'nav-item ativo' : 'nav-item'}
            onClick={() => setPaginaAtual('configuracoes')}
          >
            <span className="nav-icon">🔧</span>
            <span>Configurações</span>
          </button>
          <button className={paginaAtual === 'importacao' ? 'nav-item ativo' : 'nav-item'} onClick={() => setPaginaAtual('importacao')}>
            <span className="nav-icon" aria-hidden="true">↥</span>
            <span>Importação de dados</span>
          </button>
        </nav>

        <div className="sidebar-footer">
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
        <header className="topbar">
          {paginaAtual === 'agenda' ? (
            <h1 className="kpm-agenda-titulo"><IconeAgenda nome="calendario" />Agenda</h1>
          ) : (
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
