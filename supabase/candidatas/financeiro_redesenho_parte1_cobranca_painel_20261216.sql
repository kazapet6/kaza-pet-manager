-- CANDIDATA (só HML): redesenho do Financeiro — leituras novas e chave geral da cobrança.
-- NÃO aplicar em produção sem o "sim" do dono. Não muda nenhuma regra de dinheiro. Rollback: financeiro_redesenho_rollback_20261216.sql
-- A chave geral nasce DESLIGADA e as 4 regras seguem como estão (desligadas).
set local lock_timeout = '3s';

insert into public.financeiro_config(chave, valor) values ('cobranca_geral_ligada', 'false'::jsonb) on conflict (chave) do nothing;

create or replace function public.financeiro_cobranca_geral() returns boolean language sql stable security definer set search_path = '' as
$$ select coalesce((select (c.valor #>> '{}')::boolean from public.financeiro_config c where c.chave = 'cobranca_geral_ligada'), false) $$;

create function pg_temp.troca_uma_vez(t text, de text, para text) returns text language plpgsql as $f$
begin
  if (length(t) - length(replace(t, de, ''))) / length(de) <> 1 then raise exception 'trecho nao encontrado exatamente uma vez: %', left(de, 80); end if;
  return replace(t, de, para);
end $f$;

do $m$
declare v text;
begin
  -- chave geral desligada: nada é gerado
  v := pg_get_functiondef('public.financeiro_cobranca_gerar_eventos(timestamptz)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$if extract(dow from hoje) = 0 then return jsonb_build_object('status', 'domingo', 'criados', 0); end if;$a$,
    $a$if not public.financeiro_cobranca_geral() then return jsonb_build_object('status', 'desligada', 'criados', 0); end if;
  if extract(dow from hoje) = 0 then return jsonb_build_object('status', 'domingo', 'criados', 0); end if;$a$);
  execute v;
  -- chave geral desligada: nenhuma mensagem é liberada para envio (inclui a resposta ao clique)
  v := pg_get_functiondef('public.financeiro_cobranca_avaliar(uuid,timestamptz)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$if e.invalidado_em is not null then return jsonb_build_object('ok', false, 'motivo', 'INVALIDADO'); end if;$a$,
    $a$if e.invalidado_em is not null then return jsonb_build_object('ok', false, 'motivo', 'INVALIDADO'); end if;
  if not public.financeiro_cobranca_geral() then return jsonb_build_object('ok', false, 'motivo', 'COBRANCA_GERAL_DESLIGADA'); end if;$a$);
  execute v;
  -- a prévia informa a chave geral
  v := pg_get_functiondef('public.financeiro_cobranca_previa(date)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$'regraLigada', ligada,$a$, $a$'regraLigada', ligada, 'geral', public.financeiro_cobranca_geral(),$a$);
  execute v;
end $m$;

-- Quantidade de dívidas vencidas (bolinha do menu) — mesma definição de "Está devendo".
create function public.financeiro_devendo_contagem() returns jsonb language sql stable security definer set search_path = '' as
$$ select jsonb_build_object('status', 'ok', 'quantidade', (select count(*) from public.financeiro_dividas(null, (now() at time zone 'America/Sao_Paulo')::date) d where d.devendo)) $$;

-- Tela "A receber"
create function public.financeiro_a_receber() returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare hoje date := (now() at time zone 'America/Sao_Paulo')::date; geral boolean := public.financeiro_cobranca_geral(); diaria_on boolean; r jsonb;
begin
  select coalesce(bool_or(x.lote_ativo_desde is not null), false) into diaria_on from mensageria_interna.whatsapp_regras_evento x where x.evento_codigo = 'COBRANCA_DIVIDA_DIARIA';
  with dev as (
    select d.origem, d.id, d.cliente_id, d.cliente, d.pet, d.descricao, d.saldo, d.data_ref, d.contrato_id, d.ciclo_id, d.atendimento_id, d.pausada,
           cl.whatsapp, greatest(hoje - d.data_ref, 0) dias,
           case when d.pausada then 'pausada' when not public.financeiro_cliente_liberado(d.cliente_id) then 'fora_do_piloto'
                when not (geral and diaria_on) then 'desligada' else 'ativa' end cobranca
    from public.financeiro_dividas(null, hoje) d left join public.clientes cl on cl.id = d.cliente_id where d.devendo
  ), av as (
    select d.origem, d.id, d.cliente_id, d.cliente, d.pet, d.descricao, d.saldo valor, d.data_vencimento, (d.data_vencimento - hoje) dias_para_vencer,
           d.contrato_id, d.ciclo_id, cl.whatsapp, public.financeiro_dia_util_anterior(d.data_vencimento - 2) lembrete_data
    from public.financeiro_dividas(null, hoje) d left join public.clientes cl on cl.id = d.cliente_id where not d.devendo
  )
  select jsonb_build_object('status', 'ok', 'hoje', hoje,
    'devendoTotal', (select coalesce(sum(saldo), 0) from dev), 'aVencerTotal', (select coalesce(sum(valor), 0) from av),
    'devedores', (select coalesce(jsonb_agg(to_jsonb(t) order by t.data_ref, t.id), '[]'::jsonb) from (select * from dev order by data_ref, id limit 1000) t),
    'aVencer', (select coalesce(jsonb_agg(to_jsonb(t) order by t.data_vencimento, t.id), '[]'::jsonb) from (select * from av order by data_vencimento, id limit 1000) t),
    'avisos', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'tipo', a.tipo, 'clienteId', a.cliente_id, 'cliente', a.cliente_nome, 'valor', a.valor_total,
        'dividas', jsonb_array_length(a.dividas), 'texto', a.texto, 'criadoEm', a.criado_em, 'whatsapp', cl.whatsapp,
        'pausada', exists (select 1 from public.financeiro_pausas_cobranca p where p.aviso_id = a.id and p.retomada_em is null)) order by a.criado_em desc), '[]'::jsonb)
      from (select * from public.financeiro_avisos where resolvido_em is null order by criado_em desc limit 50) a left join public.clientes cl on cl.id = a.cliente_id)
  ) into r;
  return r;
end $f$;

create function public.financeiro_perdoadas() returns jsonb language sql stable security definer set search_path = '' as
$$ select jsonb_build_object('status', 'ok', 'itens', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'cliente', cl.nome, 'valor', b.valor, 'data', (b.criado_em at time zone 'America/Sao_Paulo')::date,
     'motivo', b.motivo, 'quem', u.email) order by b.criado_em desc)
   from (select * from public.financeiro_baixas order by criado_em desc limit 500) b
   left join public.clientes cl on cl.id = b.cliente_id left join auth.users u on u.id = b.criado_por), '[]'::jsonb)) $$;

-- DRE: últimos 6 meses (resultado de cada mês, do mais antigo ao mais recente)
create function public.financeiro_dre_serie(p_mes date) returns jsonb language sql stable security definer set search_path = '' as
$$ select jsonb_build_object('status', 'ok', 'meses', (select jsonb_agg(jsonb_build_object('inicio', m.ini, 'resultado', (public.financeiro_dre_periodo(m.ini, (m.ini + interval '1 month - 1 day')::date)->>'resultado')::numeric) order by m.ini)
  from (select (date_trunc('month', p_mes) - (n || ' month')::interval)::date ini from generate_series(0, 5) n) m)) $$;

-- Cobrança automática: checklist, regras, feriado, prévia
create function public.financeiro_cobranca_painel() returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare hoje date := (now() at time zone 'America/Sao_Paulo')::date; geral boolean := public.financeiro_cobranca_geral();
  pil boolean := public.financeiro_piloto_ligado(); lib int; bloqueio text; r jsonb;
begin
  select count(*) into lib from public.financeiro_cobranca_liberados;
  bloqueio := case when extract(dow from hoje) = 0 then 'DOMINGO' when not public.financeiro_eh_dia_de_cobranca(hoje) then 'FERIADO' end;
  with ev(codigo, ord, rotulo, quando) as (values
    ('COBRANCA_PACOTE_LEMBRETE', 1, 'Lembrete do pacote', '2 dias antes do vencimento'),
    ('COBRANCA_PACOTE_VENCIMENTO', 2, 'Aviso no dia do vencimento', 'no dia, das 09:00 às 11:00'),
    ('COBRANCA_DIVIDA_DIARIA', 3, 'Cobrança diária', 'todo dia, de segunda a sábado, das 09:00 às 11:00'),
    ('COBRANCA_RESPOSTA_RECEBIDA', 4, 'Resposta ao clique do cliente', 'na hora do clique')
  ), regra as (
    select e.*, exists (select 1 from mensageria_interna.whatsapp_regras_evento x where x.evento_codigo = e.codigo) existe,
           coalesce((select bool_and(x.meta_template_id is not null and x.meta_corpo is not null) from mensageria_interna.whatsapp_regras_evento x where x.evento_codigo = e.codigo), false) pronta,
           coalesce((select bool_or(x.lote_ativo_desde is not null) from mensageria_interna.whatsapp_regras_evento x where x.evento_codigo = e.codigo), false) ligada
    from ev e
  ), regra2 as (
    select r.*, case when not r.existe then 'ainda não criada' when not r.pronta then 'modelo da Meta ainda não vinculado (crie na Mensageria e espere a aprovação da Meta)' end motivo from regra r
  ), dv as (
    select d.cliente_id, max(d.cliente) cliente, sum(d.saldo) filter (where not d.pausada) valor, bool_and(d.pausada) todas_pausadas
    from public.financeiro_dividas(null, hoje) d where d.cobrar_hoje group by d.cliente_id
  ), linhas as (
    select dv.cliente_id, dv.cliente, 'divida'::text mensagem, coalesce(dv.valor, 0) valor,
      case when dv.todas_pausadas then 'pausada' when not public.financeiro_cliente_liberado(dv.cliente_id) then 'fora_do_piloto'
           when bloqueio = 'DOMINGO' then 'domingo' when bloqueio = 'FERIADO' then 'feriado'
           when geral and (select ligada from regra2 where codigo = 'COBRANCA_DIVIDA_DIARIA') then 'sai' else 'desligada' end motivo
    from dv
    union all
    select c.cliente_id, c.cliente, case c.evento_codigo when 'COBRANCA_PACOTE_LEMBRETE' then 'lembrete' else 'vencimento' end, c.valor,
      case when geral and (select ligada from regra2 where codigo = c.evento_codigo) then 'sai' else 'desligada' end
    from public.financeiro_cobranca_candidatos(hoje) c where c.evento_codigo <> 'COBRANCA_DIVIDA_DIARIA'
  )
  select jsonb_build_object('status', 'ok', 'geral', geral, 'piloto', pil, 'liberados', lib, 'hoje', hoje,
    'feriado', coalesce((select (c.valor #>> '{}')::boolean from public.financeiro_config c where c.chave = 'nao_cobrar_feriado_nacional'), true),
    'checklist', (select jsonb_agg(jsonb_build_object('codigo', codigo, 'rotulo', rotulo, 'pronto', pronta, 'motivo', motivo) order by ord) from regra2)
        || jsonb_build_array(jsonb_build_object('codigo', 'PILOTO', 'rotulo', 'Pelo menos 1 cliente liberado no piloto', 'pronto', (not pil) or lib >= 1,
             'motivo', case when pil and lib = 0 then 'nenhum cliente liberado ainda' end)),
    'regras', (select jsonb_agg(jsonb_build_object('codigo', codigo, 'rotulo', rotulo, 'quando', quando, 'ligada', ligada, 'pronta', pronta, 'motivo', motivo) order by ord) from regra2),
    'previa', jsonb_build_object('data', hoje, 'bloqueio', bloqueio, 'janela', '09:00 às 11:00',
      'linhas', coalesce((select jsonb_agg(jsonb_build_object('clienteId', cliente_id, 'cliente', cliente, 'mensagem', mensagem, 'valor', valor, 'motivo', motivo) order by cliente, mensagem) from linhas), '[]'::jsonb),
      'receberiam', (select count(*) from linhas where motivo in ('sai', 'desligada')))
  ) into r;
  return r;
end $f$;

create function public.financeiro_cobranca_historico(p_dias integer default 30, p_resultado text default null) returns jsonb language sql stable security definer set search_path = '' as
$$ with h as (
    select q.id, q.ocorrido_em, q.evento_codigo, cl.nome cliente,
      case when q.invalidado_em is not null then 'nao_enviada' else case q.estado when 'lida' then 'lida' when 'entregue' then 'entregue' when 'aceita' then 'enviada'
        when 'falhou' then 'falhou' when 'bloqueada' then 'nao_enviada' when 'incerta' then 'incerta' else 'aguardando' end end resultado
    from mensageria_interna.whatsapp_outbox_eventos q left join public.clientes cl on cl.id = q.snapshot->>'cliente_id'
    where q.evento_codigo like 'COBRANCA\_%' and q.ocorrido_em >= now() - (greatest(1, least(coalesce(p_dias, 30), 365)) || ' days')::interval
  )
  select jsonb_build_object('status', 'ok', 'itens', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'quando', ocorrido_em, 'cliente', cliente, 'evento', evento_codigo, 'resultado', resultado) order by ocorrido_em desc)
    from (select * from h where p_resultado is null or p_resultado = '' or resultado = p_resultado order by ocorrido_em desc limit 300) x), '[]'::jsonb)) $$;

-- Chave geral: só liga se tudo da lista estiver pronto
create function public.financeiro_cobranca_geral_definir(p_usuario uuid, p_ligado boolean) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare falta text;
begin
  if p_ligado then
    select string_agg(x->>'rotulo' || ' (' || coalesce(x->>'motivo', 'pendente') || ')', '; ') into falta
    from jsonb_array_elements(public.financeiro_cobranca_painel()->'checklist') x where (x->>'pronto')::boolean is not true;
    if falta is not null then return jsonb_build_object('status', 'invalido', 'codigo', 'PRE_REQUISITO', 'mensagem', 'Ainda falta: ' || falta || '.'); end if;
  end if;
  update public.financeiro_config set valor = to_jsonb(p_ligado), atualizado_em = now() where chave = 'cobranca_geral_ligada';
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes) values ('cobranca_geral', p_usuario, jsonb_build_object('ligado', p_ligado));
  return jsonb_build_object('status', 'ok', 'geral', p_ligado);
end $f$;

-- Interruptor de uma regra: usa a mesma ativação conferida da Mensageria (modelo vinculado e aprovado)
create function public.financeiro_cobranca_regra_definir(p_usuario uuid, p_evento text, p_ligada boolean) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare x mensageria_interna.whatsapp_regras_evento; n int := 0;
begin
  if p_evento not in ('COBRANCA_PACOTE_LEMBRETE', 'COBRANCA_PACOTE_VENCIMENTO', 'COBRANCA_DIVIDA_DIARIA', 'COBRANCA_RESPOSTA_RECEBIDA') then
    return jsonb_build_object('status', 'invalido', 'codigo', 'REGRA_INVALIDA', 'mensagem', 'Regra desconhecida.');
  end if;
  if not exists (select 1 from mensageria_interna.whatsapp_regras_evento r where r.evento_codigo = p_evento) then
    return jsonb_build_object('status', 'invalido', 'codigo', 'PRE_REQUISITO', 'mensagem', 'Esta mensagem ainda não foi criada na Mensageria.');
  end if;
  if p_ligada then
    for x in select * from mensageria_interna.whatsapp_regras_evento r where r.evento_codigo = p_evento and r.lote_ativo_desde is null loop
      if x.meta_template_id is null or x.meta_corpo is null then
        return jsonb_build_object('status', 'invalido', 'codigo', 'PRE_REQUISITO', 'mensagem', 'O modelo da Meta ainda não foi vinculado a esta mensagem.');
      end if;
      if mensageria_interna.whatsapp_ativar_modelo_verificado(x.empresa_id, x.unidade_id, x.modelo_rascunho_id, x.evento_codigo, x.meta_template_id, x.meta_nome, x.meta_corpo, x.meta_botoes) then n := n + 1; end if;
    end loop;
    if n = 0 and not exists (select 1 from mensageria_interna.whatsapp_regras_evento r where r.evento_codigo = p_evento and r.lote_ativo_desde is not null) then
      return jsonb_build_object('status', 'invalido', 'codigo', 'NAO_LIGOU', 'mensagem', 'Não foi possível ligar: confira o modelo vinculado e a janela de horário na Mensageria.');
    end if;
  else
    update mensageria_interna.whatsapp_regras_evento r set lote_ativo_desde = null where r.evento_codigo = p_evento;
  end if;
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes) values ('cobranca_regra', p_usuario, jsonb_build_object('evento', p_evento, 'ligada', p_ligada));
  return jsonb_build_object('status', 'ok');
end $f$;

create function public.financeiro_feriado_definir(p_usuario uuid, p_ligado boolean) returns jsonb language plpgsql security definer set search_path = '' as $f$
begin
  update public.financeiro_config set valor = to_jsonb(p_ligado), atualizado_em = now() where chave = 'nao_cobrar_feriado_nacional';
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes) values ('cobranca_feriado', p_usuario, jsonb_build_object('nao_cobrar_feriado', p_ligado));
  return jsonb_build_object('status', 'ok');
end $f$;

do $g$
declare f text;
begin
  foreach f in array array[
    'public.financeiro_cobranca_geral()', 'public.financeiro_devendo_contagem()', 'public.financeiro_a_receber()', 'public.financeiro_perdoadas()',
    'public.financeiro_dre_serie(date)', 'public.financeiro_cobranca_painel()', 'public.financeiro_cobranca_historico(integer,text)',
    'public.financeiro_cobranca_geral_definir(uuid,boolean)', 'public.financeiro_cobranca_regra_definir(uuid,text,boolean)', 'public.financeiro_feriado_definir(uuid,boolean)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $g$;
