import { ehAdministrador } from '../_shared/contrato-acoes-admin.ts'
type Usuario = { id: string; email?: string; app_metadata?: Record<string, unknown> }
type Deps = {
  validarToken(token: string): Promise<Usuario | null>
  /** Reautentica com a senha digitada de novo (mesmo padrão do "Pular banho"). Nunca registrar a senha. */
  autorizarSenha(usuario: Usuario, senha: string): Promise<boolean>
  executar(rpc: string, args: Record<string, unknown>): Promise<unknown>
}
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const uuid = (v: unknown): v is string => typeof v === 'string' && UUID.test(v)

// Ações do Financeiro que ALTERAM dados: perdoar dívida (senha + creditos_admin), retomar cobrança e resolver aviso (administrador).
export function criarHandlerAcoes(d: Deps, origens: ReadonlySet<string>) {
  return async (req: Request) => {
    const origem = req.headers.get('origin'), cors: Record<string, string> = origem && origens.has(origem) ? { 'access-control-allow-origin': origem, vary: 'Origin' } : {}
    if (origem && !origens.has(origem)) return json(403, { mensagem: 'Origem não permitida.' })
    if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: { ...cors, 'access-control-allow-methods': 'POST, OPTIONS', 'access-control-allow-headers': 'authorization, content-type, apikey, x-client-info' } })
    if (req.method !== 'POST') return json(405, { mensagem: 'Método não permitido.' }, cors)
    const token = /^Bearer\s+(.+)$/i.exec(req.headers.get('authorization') ?? '')?.[1]
    if (!token) return json(401, { mensagem: 'Autenticação obrigatória.' }, cors)
    try {
      const user = await d.validarToken(token)
      if (!user) return json(401, { mensagem: 'Sessão inválida ou expirada.' }, cors)
      if (!ehAdministrador(user.app_metadata)) return json(403, { mensagem: 'Somente administrador pode usar o financeiro.' }, cors)
      let body: unknown
      try { body = await req.json() } catch { return json(400, { status: 'invalido', mensagem: 'JSON inválido.' }, cors) }
      const b = (body ?? {}) as Record<string, unknown>
      const invalido = () => json(400, { status: 'invalido', codigo: 'DADOS_INVALIDOS', mensagem: 'Dados inválidos.' }, cors)
      if (b.acao === 'perdoar') {
        if (user.app_metadata?.creditos_admin !== true) return json(403, { mensagem: 'Somente quem tem permissão de créditos pode perdoar dívida.' }, cors)
        const motivo = typeof b.motivo === 'string' ? b.motivo.trim() : ''
        if ((b.tipo !== 'pacote' && b.tipo !== 'avulso') || !uuid(b.id) || !uuid(b.chaveIdempotencia)) return invalido()
        if (motivo.length < 5 || motivo.length > 500) return json(400, { status: 'invalido', codigo: 'MOTIVO_OBRIGATORIO', mensagem: 'Informe o motivo do perdão (mínimo 5 letras).' }, cors)
        if (typeof b.senha !== 'string' || !b.senha || !(await d.autorizarSenha(user, b.senha))) {
          return json(200, { status: 'invalido', codigo: 'AUTORIZACAO_INVALIDA', mensagem: 'Senha incorreta ou sem permissão de administrador de créditos.' }, cors)
        }
        return json(200, await d.executar('financeiro_perdoar', { p_usuario: user.id, p_tipo: b.tipo, p_id: b.id, p_motivo: motivo, p_chave: b.chaveIdempotencia }), cors)
      }
      if (b.acao === 'retomar') {
        const aviso = b.avisoId ?? null, ciclo = b.cicloId ?? null, atend = b.atendimentoId ?? null
        if ([aviso, ciclo, atend].some(v => v !== null && !uuid(v)) || (aviso === null && ciclo === null && atend === null)) return invalido()
        return json(200, await d.executar('financeiro_retomar_cobranca', { p_usuario: user.id, p_aviso: aviso, p_ciclo: ciclo, p_atendimento: atend }), cors)
      }
      if (b.acao === 'resolver') {
        if (!uuid(b.avisoId) || (b.retomar !== undefined && typeof b.retomar !== 'boolean')) return invalido()
        // "Resolver e retomar cobrança" (retomar=true) ou "Resolver e manter pausada" (retomar=false).
        if (b.retomar === true) return json(200, await d.executar('financeiro_retomar_cobranca', { p_usuario: user.id, p_aviso: b.avisoId, p_ciclo: null, p_atendimento: null }), cors)
        return json(200, await d.executar('financeiro_aviso_resolver', { p_usuario: user.id, p_aviso: b.avisoId }), cors)
      }
      // ---- Etapa 3: despesas e DRE (somente administrador; leitura e escrita pelo servidor) ----
      const dia = (v: unknown): v is string => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(v))
      if (b.acao === "dre") {
        if (!dia(b.inicio) || !dia(b.fim)) return invalido()
        return json(200, await d.executar("financeiro_dre", { p_inicio: b.inicio, p_fim: b.fim }), cors)
      }
      if (b.acao === "despesas_listar") {
        const cat = b.categoriaId ?? null, st = b.situacao ?? null
        if (!dia(b.inicio) || !dia(b.fim) || (cat !== null && !uuid(cat)) || (st !== null && st !== "pendente" && st !== "pago")) return invalido()
        return json(200, await d.executar("financeiro_despesas_listar", { p_inicio: b.inicio, p_fim: b.fim, p_categoria: cat, p_status: st, p_incluir_anuladas: b.incluirAnuladas === true }), cors)
      }
      if (b.acao === "despesa_lancar") {
        if (typeof b.dados !== "object" || b.dados === null || Array.isArray(b.dados)) return invalido()
        return json(200, await d.executar("financeiro_despesa_lancar", { p_usuario: user.id, p_dados: b.dados }), cors)
      }
      if (b.acao === "despesa_editar") {
        if (!uuid(b.id) || typeof b.dados !== "object" || b.dados === null || Array.isArray(b.dados)) return invalido()
        return json(200, await d.executar("financeiro_despesa_editar", { p_usuario: user.id, p_id: b.id, p_dados: b.dados }), cors)
      }
      if (b.acao === "despesa_pagar") {
        if (!uuid(b.id) || (b.dataPagamento != null && !dia(b.dataPagamento))) return invalido()
        return json(200, await d.executar("financeiro_despesa_pagar", { p_usuario: user.id, p_id: b.id, p_data: b.dataPagamento ?? null }), cors)
      }
      if (b.acao === "despesa_anular") {
        const m = typeof b.motivo === "string" ? b.motivo.trim() : ""
        if (!uuid(b.id)) return invalido()
        if (m.length < 3 || m.length > 300) return json(400, { status: "invalido", codigo: "MOTIVO_OBRIGATORIO", mensagem: "Informe o motivo da anulação." }, cors)
        return json(200, await d.executar("financeiro_despesa_anular", { p_usuario: user.id, p_id: b.id, p_motivo: m }), cors)
      }
      if (b.acao === "categoria_salvar") {
        if ((b.id != null && !uuid(b.id)) || typeof b.nome !== "string" || (b.ativa != null && typeof b.ativa !== "boolean")) return invalido()
        return json(200, await d.executar("financeiro_categoria_salvar", { p_usuario: user.id, p_id: b.id ?? null, p_nome: b.nome, p_ativa: b.ativa ?? null }), cors)
      }
      // ---- Redesenho: leituras e chave geral da cobrança ----
      const LEITURAS: Record<string, string> = { devendo_contagem: "financeiro_devendo_contagem", a_receber: "financeiro_a_receber", perdoadas: "financeiro_perdoadas", cobranca_painel: "financeiro_cobranca_painel", saldos_a_resolver: "financeiro_saldos_a_resolver" }
      if (typeof b.acao === "string" && LEITURAS[b.acao]) return json(200, await d.executar(LEITURAS[b.acao], {}), cors)
      if (b.acao === "saldo_resolver") {
        // Marca um saldo (cliente pagou a mais depois de remarcar/trocar servico) como resolvido. Nao move dinheiro.
        const obs = typeof b.observacao === "string" ? b.observacao.trim() : ""
        if (!uuid(b.id)) return invalido()
        if (obs.length < 3 || obs.length > 500) return json(400, { status: "invalido", codigo: "OBSERVACAO_OBRIGATORIA", mensagem: "Escreva como o saldo foi resolvido (mínimo 3 letras)." }, cors)
        return json(200, await d.executar("financeiro_saldo_resolver", { p_usuario: user.id, p_id: b.id, p_observacao: obs }), cors)
      }
      if (b.acao === "dre_serie") {
        if (!dia(b.mes)) return invalido()
        return json(200, await d.executar("financeiro_dre_serie", { p_mes: b.mes }), cors)
      }
      if (b.acao === "cobranca_historico") {
        const dias = b.dias === undefined ? 30 : b.dias
        const res = b.resultado === undefined || b.resultado === "" ? null : b.resultado
        if (typeof dias !== "number" || !Number.isInteger(dias) || dias < 1 || dias > 365) return invalido()
        if (res !== null && !["lida", "entregue", "enviada", "falhou", "nao_enviada", "incerta", "aguardando"].includes(res as string)) return invalido()
        return json(200, await d.executar("financeiro_cobranca_historico", { p_dias: dias, p_resultado: res }), cors)
      }
      if (b.acao === "cobranca_geral") {
        if (typeof b.ligado !== "boolean") return invalido()
        return json(200, await d.executar("financeiro_cobranca_geral_definir", { p_usuario: user.id, p_ligado: b.ligado }), cors)
      }
      if (b.acao === "cobranca_regra") {
        if (typeof b.ligada !== "boolean" || !["COBRANCA_PACOTE_LEMBRETE", "COBRANCA_PACOTE_VENCIMENTO", "COBRANCA_DIVIDA_DIARIA", "COBRANCA_RESPOSTA_RECEBIDA"].includes(b.evento as string)) return invalido()
        return json(200, await d.executar("financeiro_cobranca_regra_definir", { p_usuario: user.id, p_evento: b.evento, p_ligada: b.ligada }), cors)
      }
      if (b.acao === "feriado_definir") {
        if (typeof b.ligado !== "boolean") return invalido()
        return json(200, await d.executar("financeiro_feriado_definir", { p_usuario: user.id, p_ligado: b.ligado }), cors)
      }
      // ---- Modo piloto: lista de clientes liberados para receber cobrança automática ----
      if (b.acao === "liberados_listar") return json(200, await d.executar("financeiro_liberados_listar", {}), cors)
      if (b.acao === "clientes_buscar") {
        if (typeof b.texto !== "string" || b.texto.trim().length < 2 || b.texto.length > 60) return invalido()
        return json(200, await d.executar("financeiro_clientes_buscar", { p_texto: b.texto }), cors)
      }
      if (b.acao === "liberado_adicionar" || b.acao === "liberado_remover") {
        if (typeof b.clienteId !== "string" || !b.clienteId || b.clienteId.length > 64) return invalido()
        return json(200, await d.executar(b.acao === "liberado_adicionar" ? "financeiro_liberado_adicionar" : "financeiro_liberado_remover", { p_usuario: user.id, p_cliente: b.clienteId }), cors)
      }
      if (b.acao === "piloto_definir") {
        if (typeof b.ligado !== "boolean") return invalido()
        return json(200, await d.executar("financeiro_piloto_definir", { p_usuario: user.id, p_ligado: b.ligado }), cors)
      }
      return invalido()
    } catch {
      return json(500, { status: 'erro', mensagem: 'Não foi possível concluir a operação.' }, cors)
    }
  }
}
function json(status: number, body: unknown, headers: Record<string, string> = {}) { return new Response(JSON.stringify(body), { status, headers: { ...headers, 'content-type': 'application/json; charset=utf-8' } }) }
