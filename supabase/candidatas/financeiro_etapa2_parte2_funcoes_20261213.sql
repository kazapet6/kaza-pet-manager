-- CANDIDATA (rascunho): Financeiro, Etapa 2 — PARTE 2: função única de dívida, resumo, avaliação da cobrança,
-- geração diária de eventos e prévia. NÃO aplicar em produção sem o "sim" do dono. Só HML por enquanto.
-- Tudo aqui é leitura, exceto financeiro_cobranca_gerar_eventos (cria linhas de fila) e whatsapp_cobranca_preparo (anota o que foi enviado).
-- Com as regras desligadas (lote_ativo_desde nulo) nada é enfileirado.
set local lock_timeout = '2s';

-- Dia em que se pode cobrar: não é domingo e (se a chave estiver ligada) não é feriado nacional.
create or replace function public.financeiro_eh_dia_de_cobranca(p_dia date)
 returns boolean language sql stable security definer set search_path to ''
as $$
  select extract(dow from p_dia) <> 0
    and not (coalesce((select c.valor = 'true'::jsonb from public.financeiro_config c where c.chave = 'nao_cobrar_feriado_nacional'), true)
             and exists (select 1 from public.financeiro_feriados f where f.data = p_dia));
$$;

-- Se o dia cair em domingo/feriado, volta para o dia útil anterior (decisão 2).
create or replace function public.financeiro_dia_util_anterior(p_dia date)
 returns date language plpgsql stable security definer set search_path to ''
as $$
declare d date := p_dia; n int := 0;
begin
  while not public.financeiro_eh_dia_de_cobranca(d) and n < 10 loop d := d - 1; n := n + 1; end loop;
  return d;
end $$;

-- FUNÇÃO ÚNICA DE DÍVIDA: usada pela tela Financeiro, pela prévia e pela reconferência do envio.
--   devendo      = aparece em "Quem está devendo" (pacote: data âncora <= hoje; avulso: concluído com saldo > 0)
--   cobrar_hoje  = pode receber cobrança automática hoje (pacote: data âncora < hoje; avulso: concluído até ontem)
--   pausada      = cliente clicou em "Desconheço"/"Falar com a equipe" e o dono ainda não retomou
--   Perdão de pacote tira o ciclo de 'pendente'; perdão de avulso entra como baixa e zera o saldo.
create or replace function public.financeiro_dividas(p_cliente text default null, p_hoje date default null)
 returns table(origem text, id text, cliente_id text, cliente text, pet text, descricao text, saldo numeric,
               data_vencimento date, data_ref date, contrato_id uuid, ciclo_id uuid, atendimento_id uuid,
               pausada boolean, devendo boolean, cobrar_hoje boolean)
 language sql stable security definer set search_path to ''
as $$
  with h as (select coalesce(p_hoje, (now() at time zone 'America/Sao_Paulo')::date) as hoje)
  select 'pacote'::text, c.id::text, ct.cliente_id, cl.nome, ct.pet_nome_snapshot,
         ct.pacote_nome_snapshot || ' · ciclo ' || c.numero, ct.valor_contratado::numeric,
         c.data_ancora_pretendida, c.data_ancora_pretendida, ct.id, c.id, null::uuid,
         exists (select 1 from public.financeiro_pausas_cobranca p where p.ciclo_id = c.id and p.retomada_em is null),
         c.data_ancora_pretendida <= h.hoje, c.data_ancora_pretendida < h.hoje
  from public.contrato_ciclos c
  join public.contratos ct on ct.id = c.contrato_id
  left join public.clientes cl on cl.id = ct.cliente_id
  cross join h
  where c.situacao_financeira = 'pendente' and ct.status = 'ativo' and c.estado <> 'cancelado'
    and (p_cliente is null or ct.cliente_id = p_cliente)
  union all
  select 'avulso'::text, x.id::text, x.cliente_id, x.cliente, x.pet, x.descricao, x.saldo, x.data_ref, x.data_ref,
         null::uuid, null::uuid, x.id,
         exists (select 1 from public.financeiro_pausas_cobranca p where p.atendimento_id = x.id and p.retomada_em is null),
         true, x.data_ref < h.hoje
  from (
    select a.id, pt.cliente_id, cl.nome as cliente, coalesce(a.pet_nome_snapshot, pt.nome) as pet,
           (select string_agg(s.nome_snapshot, ' + ' order by s.ordem) from public.atendimento_servicos s where s.atendimento_id = a.id and s.ativo) as descricao,
           (case when public.financeiro_pacote_045(a.id) is not null
                 then (select coalesce(sum(s.valor_final), 0) from public.atendimento_servicos s where s.atendimento_id = a.id and s.ativo and s.adicional_pacote)
                 else a.valor_final end)
             - (select coalesce(sum(rc.valor), 0) from public.atendimento_recebimentos rc where rc.atendimento_id = a.id)
             - (select coalesce(sum(b.valor), 0) from public.financeiro_baixas b where b.atendimento_id = a.id) as saldo,
           (coalesce(a.concluido_em, a.inicio_planejado) at time zone 'America/Sao_Paulo')::date as data_ref
    from public.atendimentos a
    left join public.atendimento_financeiro af on af.atendimento_id = a.id
    left join public.pets pt on pt.id = a.pet_id
    left join public.clientes cl on cl.id = pt.cliente_id
    where a.status = 'concluido' and coalesce(af.isento, false) = false
      and (p_cliente is null or pt.cliente_id = p_cliente)
  ) x cross join h
  where x.saldo > 0;
$$;

-- Candidatos do dia (compartilhado entre a geração real e a prévia, para nunca discordarem)
create or replace function public.financeiro_cobranca_candidatos(p_hoje date)
 returns table(evento_codigo text, cliente_id text, cliente text, ocorrencia text, ciclo_id uuid, contrato_id uuid,
               valor numeric, quantidade integer, mais_antigo date)
 language sql stable security definer set search_path to ''
as $$
  select 'COBRANCA_DIVIDA_DIARIA'::text, d.cliente_id, max(d.cliente), 'cobranca:cliente:' || d.cliente_id || ':' || p_hoje,
         null::uuid, null::uuid, sum(d.saldo), count(*)::int, min(d.data_vencimento)
  from public.financeiro_dividas(null, p_hoje) d
  where d.cobrar_hoje and not d.pausada and public.financeiro_eh_dia_de_cobranca(p_hoje)
  group by d.cliente_id
  union all
  select 'COBRANCA_PACOTE_LEMBRETE'::text, d.cliente_id, d.cliente, 'cobranca:lembrete:' || d.ciclo_id || ':' || p_hoje,
         d.ciclo_id, d.contrato_id, d.saldo, 1, d.data_vencimento
  from public.financeiro_dividas(null, p_hoje) d
  where d.origem = 'pacote' and not d.pausada and d.data_vencimento between p_hoje and p_hoje + 6
    and public.financeiro_eh_dia_de_cobranca(p_hoje)
    and public.financeiro_dia_util_anterior(d.data_vencimento - 2) = p_hoje
  union all
  select 'COBRANCA_PACOTE_VENCIMENTO'::text, d.cliente_id, d.cliente, 'cobranca:vencimento:' || d.ciclo_id || ':' || p_hoje,
         d.ciclo_id, d.contrato_id, d.saldo, 1, d.data_vencimento
  from public.financeiro_dividas(null, p_hoje) d
  where d.origem = 'pacote' and not d.pausada and d.data_vencimento between p_hoje and p_hoje + 6
    and public.financeiro_eh_dia_de_cobranca(p_hoje)
    and public.financeiro_dia_util_anterior(d.data_vencimento) = p_hoje;
$$;

-- Rotina diária: só CRIA eventos do dia. Idempotente (ocorrência por cliente+dia / ciclo+dia). Recusa domingo e feriado.
-- Só cria onde a regra está LIGADA (lote_ativo_desde preenchido). Com as regras desligadas, não cria nada.
create or replace function public.financeiro_cobranca_gerar_eventos(p_agora timestamptz default now())
 returns jsonb language plpgsql security definer set search_path to ''
as $$
declare hoje date := (p_agora at time zone 'America/Sao_Paulo')::date; n int := 0;
begin
  if extract(dow from hoje) = 0 then return jsonb_build_object('status', 'domingo', 'criados', 0); end if;
  if not public.financeiro_eh_dia_de_cobranca(hoje) then return jsonb_build_object('status', 'feriado', 'criados', 0); end if;
  insert into mensageria_interna.whatsapp_outbox_eventos(empresa_id, unidade_id, evento_codigo, ocorrencia, ocorrido_em, disponivel_em, snapshot)
  select distinct on (c.cliente_id, c.ocorrencia) r.empresa_id, r.unidade_id, c.evento_codigo, c.ocorrencia, p_agora, p_agora,
         jsonb_build_object('cliente_id', c.cliente_id, 'data', hoje)
           || case when c.ciclo_id is not null then jsonb_build_object('ciclo_id', c.ciclo_id, 'contrato_id', c.contrato_id) else '{}'::jsonb end
  from public.financeiro_cobranca_candidatos(hoje) c
  join mensageria_interna.clientes_unidades cu on cu.cliente_id = c.cliente_id
  join mensageria_interna.whatsapp_regras_evento r
    on r.empresa_id = cu.empresa_id and r.unidade_id = cu.unidade_id and r.evento_codigo = c.evento_codigo
  where r.lote_ativo_desde is not null and p_agora >= r.lote_ativo_desde
  order by c.cliente_id, c.ocorrencia, r.unidade_id   -- uma mensagem por cliente por dia, mesmo em mais de uma unidade
  on conflict (empresa_id, unidade_id, evento_codigo, ocorrencia) do nothing;
  get diagnostics n = row_count;
  return jsonb_build_object('status', 'ok', 'criados', n);
end $$;

-- Modo simular: mostra o que SERIA enviado (não envia, não grava).
create or replace function public.financeiro_cobranca_previa(p_data date default null)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $$
declare hoje date := coalesce(p_data, (now() at time zone 'America/Sao_Paulo')::date); bloqueio text; ligada boolean;
begin
  bloqueio := case when extract(dow from hoje) = 0 then 'DOMINGO'
                   when not public.financeiro_eh_dia_de_cobranca(hoje) then 'FERIADO' end;
  select coalesce(bool_or(r.lote_ativo_desde is not null), false) into ligada
  from mensageria_interna.whatsapp_regras_evento r where r.evento_codigo like 'COBRANCA\_%';
  return jsonb_build_object('data', hoje, 'bloqueio', bloqueio, 'regraLigada', ligada, 'janela', '09:00 às 11:00',
    'clientes', coalesce((select jsonb_agg(jsonb_build_object('clienteId', c.cliente_id, 'cliente', c.cliente, 'valor', c.valor,
        'quantidade', c.quantidade, 'maisAntigo', c.mais_antigo) order by c.mais_antigo, c.cliente_id)
      from public.financeiro_cobranca_candidatos(hoje) c where c.evento_codigo = 'COBRANCA_DIVIDA_DIARIA'), '[]'::jsonb),
    'lembretes', coalesce((select jsonb_agg(jsonb_build_object('tipo', case c.evento_codigo when 'COBRANCA_PACOTE_LEMBRETE' then 'lembrete' else 'vencimento' end,
        'clienteId', c.cliente_id, 'cliente', c.cliente, 'valor', c.valor, 'vencimento', c.mais_antigo) order by c.mais_antigo, c.cliente_id)
      from public.financeiro_cobranca_candidatos(hoje) c where c.evento_codigo <> 'COBRANCA_DIVIDA_DIARIA'), '[]'::jsonb));
end $$;

-- RECONFERÊNCIA no envio (mesma transação do envio, com trava por cliente): saldo>0, sem perdão, sem pausa,
-- não domingo/feriado, dentro da janela, ocorrência de hoje, regra ligada. Devolve {ok, motivo, ...}.
create or replace function public.financeiro_cobranca_avaliar(p_evento uuid, p_agora timestamptz default now())
 returns jsonb language plpgsql security definer set search_path to ''
as $$
declare e mensageria_interna.whatsapp_outbox_eventos; r mensageria_interna.whatsapp_regras_evento;
  hoje date := (p_agora at time zone 'America/Sao_Paulo')::date; hora time := (p_agora at time zone 'America/Sao_Paulo')::time;
  cli text; teto int; enviados int; total numeric; qtd int; antigo date; dv jsonb;
begin
  select * into e from mensageria_interna.whatsapp_outbox_eventos q where q.id = p_evento;
  if not found or e.evento_codigo not like 'COBRANCA\_%' then return jsonb_build_object('ok', false, 'motivo', 'EVENTO_INVALIDO'); end if;
  if e.invalidado_em is not null then return jsonb_build_object('ok', false, 'motivo', 'INVALIDADO'); end if;
  if extract(dow from hoje) = 0 then return jsonb_build_object('ok', false, 'motivo', 'DOMINGO'); end if;
  if not public.financeiro_eh_dia_de_cobranca(hoje) then return jsonb_build_object('ok', false, 'motivo', 'FERIADO'); end if;
  if right(e.ocorrencia, 10) <> hoje::text then return jsonb_build_object('ok', false, 'motivo', 'OCORRENCIA_NAO_E_DE_HOJE'); end if;
  select * into r from mensageria_interna.whatsapp_regras_evento x
   where (x.empresa_id, x.unidade_id, x.evento_codigo) = (e.empresa_id, e.unidade_id, e.evento_codigo);
  if not found or r.lote_ativo_desde is null then return jsonb_build_object('ok', false, 'motivo', 'REGRA_DESLIGADA'); end if;
  if hora < r.janela_inicio or hora >= r.janela_fim then return jsonb_build_object('ok', false, 'motivo', 'FORA_DA_JANELA'); end if;
  cli := e.snapshot->>'cliente_id';
  perform pg_advisory_xact_lock(hashtextextended('financeiro-cobranca:' || cli, 0));   -- trava por cliente
  select (c.valor #>> '{}')::int into teto from public.financeiro_config c where c.chave = 'teto_mensagens_dia' and c.valor <> 'null'::jsonb;
  if teto is not null then
    select count(*) into enviados from mensageria_interna.whatsapp_outbox_eventos q
     where q.evento_codigo like 'COBRANCA\_%' and q.estado in ('aceita','entregue','lida','despachando','incerta')
       and (q.ocorrido_em at time zone 'America/Sao_Paulo')::date = hoje;
    if enviados >= teto then return jsonb_build_object('ok', false, 'motivo', 'TETO_DIARIO'); end if;
  end if;
  if e.evento_codigo = 'COBRANCA_DIVIDA_DIARIA' then
    select sum(d.saldo), count(*), min(d.data_vencimento),
           jsonb_agg(jsonb_build_object('origem', d.origem, 'id', d.id, 'cicloId', d.ciclo_id, 'atendimentoId', d.atendimento_id, 'saldo', d.saldo))
      into total, qtd, antigo, dv
    from public.financeiro_dividas(cli, hoje) d where d.cobrar_hoje and not d.pausada;
  else
    select sum(d.saldo), count(*), min(d.data_vencimento),
           jsonb_agg(jsonb_build_object('origem', d.origem, 'id', d.id, 'cicloId', d.ciclo_id, 'atendimentoId', d.atendimento_id, 'saldo', d.saldo))
      into total, qtd, antigo, dv
    from public.financeiro_dividas(cli, hoje) d where d.ciclo_id::text = e.snapshot->>'ciclo_id' and not d.pausada;
  end if;
  if coalesce(total, 0) <= 0 then return jsonb_build_object('ok', false, 'motivo', 'SEM_SALDO_PERDOADO_OU_PAUSADO'); end if;
  return jsonb_build_object('ok', true, 'clienteId', cli, 'total', total, 'quantidade', qtd, 'maisAntigo', antigo, 'dividas', dv);
end $$;

-- Liberação do envio de cobrança (mesma ideia da liberação por atendimento, sem depender de atendimento)
create or replace function mensageria_interna.whatsapp_cobranca_liberada(p_empresa uuid, p_unidade uuid, p_snapshot jsonb, p_ocorrido timestamptz)
 returns boolean language sql stable security definer set search_path to ''
as $$
  select exists (select 1 from mensageria_interna.whatsapp_outbox_config c
    where (c.empresa_id, c.unidade_id) = (p_empresa, p_unidade) and p_ocorrido >= c.inicio_em
      and (c.modo = 'comercial' or (c.modo = 'piloto' and c.expira_em > clock_timestamp() and c.cliente_teste = p_snapshot->>'cliente_id')));
$$;

-- Prepara o envio: reconfere, acha o telefone com consentimento, monta as variáveis e os botões. NÃO envia.
-- Variáveis: nome do cliente, valor total, quantidade, vencimento mais antigo. Sem nome de pet nem serviço (privacidade).
create or replace function mensageria_interna.whatsapp_cobranca_preparo(p_empresa uuid, p_unidade uuid, p_evento uuid, p_agora timestamptz)
 returns jsonb language plpgsql security definer set search_path to ''
as $$
declare e mensageria_interna.whatsapp_outbox_eventos; a jsonb; tel text; nome text; v jsonb; bot jsonb;
begin
  select * into e from mensageria_interna.whatsapp_outbox_eventos q
   where q.id = p_evento and (q.empresa_id, q.unidade_id) = (p_empresa, p_unidade);
  if not found then return null; end if;
  a := public.financeiro_cobranca_avaliar(p_evento, p_agora);
  if coalesce((a->>'ok')::boolean, false) is not true then return null; end if;
  select d.telefone, mensageria_interna.whatsapp_primeiro_nome(c.nome) into tel, nome
  from public.mensageria_destinatarios d join public.clientes c on c.id = d.cliente_id
  where d.cliente_id = e.snapshot->>'cliente_id'
    and d.telefone ~ '^[+]55[1-9][0-9]([2-9][0-9]{7}|9[0-9]{8})$'
    and mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa, p_unidade, d.id, e.ocorrido_em)
  order by d.created_at limit 1;
  if tel is null then return null; end if;
  if e.evento_codigo = 'COBRANCA_DIVIDA_DIARIA' then
    v := jsonb_build_object('NOME_CLIENTE', nome, 'VALOR_TOTAL', (a->>'total')::numeric, 'QTD_PENDENCIAS', (a->>'quantidade')::int,
                            'DATA_VENCIMENTO_MAIS_ANTIGO', a->>'maisAntigo');
    bot := jsonb_build_array('KCOB1_' || e.id || '_D', 'KCOB1_' || e.id || '_E');
  else
    v := jsonb_build_object('NOME_CLIENTE', nome, 'VALOR_PACOTE', (a->>'total')::numeric, 'DATA_VENCIMENTO', a->>'maisAntigo');
    bot := jsonb_build_array('KCOB1_' || e.id || '_E');
  end if;
  insert into public.financeiro_cobranca_mensagens(evento_id, cliente_id, dividas, valor_total, quantidade)
  values (e.id, e.snapshot->>'cliente_id', a->'dividas', (a->>'total')::numeric, (a->>'quantidade')::int)
  on conflict (evento_id) do update set dividas = excluded.dividas, valor_total = excluded.valor_total, quantidade = excluded.quantidade;
  return v || jsonb_build_object('telefone', tel, '_botoes', bot);
end $$;

-- RESUMO (Etapa 1) agora lê a função única de dívida; acrescenta avisos abertos e a prévia de hoje.
create or replace function public.financeiro_resumo(p_inicio date, p_fim date)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  r jsonb;
begin
  if p_inicio is null or p_fim is null or p_fim < p_inicio or p_fim - p_inicio > 366 then
    return jsonb_build_object('status','invalido','codigo','PERIODO_INVALIDO','mensagem','Período inválido.');
  end if;
  with pac as (
    select e.*, row_number() over (partition by e.detalhes->>'cicloId' order by e.ocorrido_em, e.id) rn
    from public.contrato_eventos e where e.tipo = 'pagamento_integral_ciclo'
  ), ent as (
    select 'pacote'::text origem, e.id::text id,
           coalesce(e.data_efetiva_recebimento, (e.ocorrido_em at time zone 'America/Sao_Paulo')::date) dia,
           coalesce((e.detalhes->>'valor')::numeric, 0) valor,
           case when e.detalhes->>'formaPagamento' in ('pix','dinheiro','debito','credito') then e.detalhes->>'formaPagamento' else 'outro' end forma,
           cl.nome cliente, ct.pet_nome_snapshot pet, ct.pacote_nome_snapshot descricao,
           ct.id contrato_id, null::uuid atendimento_id, null::date data_atendimento
    from pac e join public.contratos ct on ct.id = e.contrato_id
    left join public.clientes cl on cl.id = ct.cliente_id
    where e.rn = 1
    union all
    select 'avulso', rc.id::text,
           coalesce(rc.data_efetiva_recebimento, (rc.recebido_em at time zone 'America/Sao_Paulo')::date),
           rc.valor,
           case when rc.forma_pagamento in ('pix','dinheiro','debito','credito') then rc.forma_pagamento else 'outro' end,
           cl.nome, coalesce(a.pet_nome_snapshot, pt.nome),
           (select string_agg(s.nome_snapshot, ' + ' order by s.ordem) from public.atendimento_servicos s where s.atendimento_id = a.id and s.ativo),
           null::uuid, a.id, (a.inicio_planejado at time zone 'America/Sao_Paulo')::date
    from public.atendimento_recebimentos rc
    join public.atendimentos a on a.id = rc.atendimento_id
    left join public.pets pt on pt.id = a.pet_id
    left join public.clientes cl on cl.id = pt.cliente_id
  ), per as (
    select * from ent where dia between p_inicio and p_fim
  ), dev as (
    select d.origem, d.id, d.cliente_id, d.cliente, d.pet, d.descricao, d.saldo, d.data_ref,
           greatest(v_hoje - d.data_ref, 0) dias, d.contrato_id, d.ciclo_id, d.atendimento_id, d.pausada, d.cobrar_hoje
    from public.financeiro_dividas(null, v_hoje) d where d.devendo
  ), avencer as (
    select d.origem, d.id, d.cliente_id, d.cliente, d.pet, d.descricao, d.saldo valor, d.data_vencimento,
           (d.data_vencimento - v_hoje) dias_para_vencer, d.contrato_id, d.ciclo_id, d.pausada
    from public.financeiro_dividas(null, v_hoje) d where not d.devendo
  )
  select jsonb_build_object('status','ok',
    'periodo', jsonb_build_object('inicio',p_inicio,'fim',p_fim,'hoje',v_hoje),
    'entrou', (select coalesce(sum(valor),0) from per),
    'pacotes', (select coalesce(sum(valor),0) from per where origem='pacote'),
    'avulsos', (select coalesce(sum(valor),0) from per where origem='avulso'),
    'devendo', (select coalesce(sum(saldo),0) from dev),
    'quantidadeDevedores', (select count(*) from dev),
    'aVencerTotal', (select coalesce(sum(valor),0) from avencer),
    'quantidadeAVencer', (select count(*) from avencer),
    'aVencer', (select coalesce(jsonb_agg(to_jsonb(t) order by t.data_vencimento, t.id), '[]'::jsonb) from (select * from avencer order by data_vencimento, id limit 500) t),
    'porForma', (select coalesce(jsonb_object_agg(f.forma, f.total), '{}'::jsonb) from (select forma, sum(valor) total from per group by forma) f),
    'entradas', (select coalesce(jsonb_agg(to_jsonb(t) order by t.dia desc, t.id), '[]'::jsonb) from (select * from per order by dia desc, id limit 500) t),
    'devedores', (select coalesce(jsonb_agg(to_jsonb(t) order by t.data_ref, t.id), '[]'::jsonb) from (select * from dev order by data_ref, id limit 500) t),
    'avisos', (select coalesce(jsonb_agg(to_jsonb(t) order by t.criado_em desc), '[]'::jsonb)
               from (select id, tipo, cliente_id, cliente_nome, valor_total, dividas, texto, criado_em, resposta_estado
                     from public.financeiro_avisos where resolvido_em is null order by criado_em desc limit 50) t),
    'cobrancaHoje', public.financeiro_cobranca_previa(v_hoje)
  ) into r;
  return r;
end;
$function$;

do $$
declare f text;
begin
  foreach f in array array[
    'public.financeiro_eh_dia_de_cobranca(date)','public.financeiro_dia_util_anterior(date)',
    'public.financeiro_dividas(text,date)','public.financeiro_cobranca_candidatos(date)',
    'public.financeiro_cobranca_gerar_eventos(timestamptz)','public.financeiro_cobranca_previa(date)',
    'public.financeiro_cobranca_avaliar(uuid,timestamptz)','public.financeiro_resumo(date,date)',
    'mensageria_interna.whatsapp_cobranca_liberada(uuid,uuid,jsonb,timestamptz)',
    'mensageria_interna.whatsapp_cobranca_preparo(uuid,uuid,uuid,timestamptz)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;
