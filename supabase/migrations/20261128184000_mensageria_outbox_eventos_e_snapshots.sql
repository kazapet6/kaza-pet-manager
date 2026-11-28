begin;
set local lock_timeout='2s';

insert into public.mensageria_eventos_catalogo(codigo,label,contexto,status,conectavel,descricao)
values ('COMPROVANTE_AGENDAMENTO','Agendamento realizado','agenda','reservado',false,
  'Comprovante do agendamento persistido. Independente do convite de confirmação.')
on conflict(codigo) do nothing;

insert into public.mensageria_variaveis_catalogo(codigo,label,contextos,tipo,exemplo,obrigatoria,tratamento_ausencia,descricao_fonte)
values
  ('TOTAL_BANHOS_PACOTE','Total de banhos do ciclo',array['pacotes'],'numero','4',false,'erro','Créditos do serviço de banho no ciclo.'),
  ('BANHOS_UTILIZADOS','Banhos utilizados',array['pacotes'],'numero','2',false,'erro','Créditos consumidos na visão comercial do ciclo.'),
  ('BANHOS_RESTANTES','Banhos restantes',array['pacotes'],'numero','2',false,'erro','Créditos reservados ou disponíveis do serviço de banho.'),
  ('SALDO_CREDITOS','Saldo de créditos de banho',array['pacotes'],'numero','2',false,'erro','Créditos reservados ou disponíveis do serviço de banho.'),
  ('DATA_PROXIMO_BANHO','Data do próximo banho',array['pacotes'],'data','15/12/2026',false,'omitido','Próximo crédito com atendimento futuro agendado ou confirmado.'),
  ('HORARIO_PROXIMO_BANHO','Horário do próximo banho',array['pacotes'],'hora','14:00',false,'omitido','Início operacional planejado do atendimento futuro do crédito de banho.'),
  ('DATA_INICIO_CICLO','Data de início do ciclo',array['pacotes','contrato'],'data','01/12/2026',false,'erro','Data âncora do ciclo.'),
  ('VALOR_PACOTE','Valor calculado do pacote',array['pacotes','contrato'],'moeda','R$ 100,00',false,'erro','Valor calculado gravado no contrato.'),
  ('STATUS_PAGAMENTO','Situação do pagamento',array['pacotes','contrato'],'texto','Pago',false,'erro','Situação financeira do ciclo.'),
  ('HORARIO_COLETA','Início da coleta TaxiDog',array['agenda','atendimento'],'hora','09:00',false,'omitido','Início da coleta registrado no grupo TaxiDog.'),
  ('HORARIO_FIM_COLETA','Fim da coleta TaxiDog',array['agenda','atendimento'],'hora','10:00',false,'omitido','Fim da coleta registrado no grupo TaxiDog.'),
  ('HORARIO_ATENDIMENTO','Início operacional do atendimento',array['agenda','atendimento'],'hora','14:00',false,'omitido','Horário operacional planejado para o pet.')
on conflict(codigo) do nothing;

-- Ocorrências desta fila só existem após ativação explícita de uma regra.
-- O worker comercial em operação não consulta estas tabelas.
create table mensageria_interna.whatsapp_regras_evento (
  empresa_id uuid not null,
  unidade_id uuid not null,
  evento_codigo text not null references public.mensageria_eventos_catalogo(codigo),
  lote_ativo_desde timestamptz,
  servico_banho_id uuid references public.servicos(id),
  modo_confirmacao text check (modo_confirmacao in ('imediata','vespera','mesmo_dia','antecedencia')),
  antecedencia_minutos integer check (antecedencia_minutos between 1 and 10080),
  hora_local time,
  janela_inicio time,
  janela_fim time,
  primary key (empresa_id,unidade_id,evento_codigo),
  foreign key (empresa_id,unidade_id) references mensageria_interna.unidades(empresa_id,unidade_id),
  check (evento_codigo <> 'NOVO_AGENDAMENTO'),
  check (evento_codigo<>'RESUMO_USO_PACOTE' or lote_ativo_desde is null or servico_banho_id is not null),
  check (evento_codigo<>'CONFIRMACAO_AGENDAMENTO' or lote_ativo_desde is null or (
    modo_confirmacao is not null and janela_inicio is not null and janela_fim is not null and janela_inicio<janela_fim
    and (modo_confirmacao not in ('vespera','mesmo_dia') or hora_local is not null)
    and (modo_confirmacao<>'antecedencia' or antecedencia_minutos is not null)
  ))
);
create table mensageria_interna.whatsapp_outbox_eventos (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null,
  unidade_id uuid not null,
  evento_codigo text not null,
  ocorrencia text not null check (length(ocorrencia) between 1 and 250),
  ocorrido_em timestamptz not null,
  disponivel_em timestamptz not null,
  invalidado_em timestamptz,
  snapshot jsonb not null check (jsonb_typeof(snapshot)='object' and pg_column_size(snapshot)<=24000),
  registrado_em timestamptz not null default clock_timestamp(),
  unique (empresa_id,unidade_id,evento_codigo,ocorrencia),
  foreign key (empresa_id,unidade_id,evento_codigo)
    references mensageria_interna.whatsapp_regras_evento(empresa_id,unidade_id,evento_codigo)
);
create index whatsapp_confirmacoes_ativas_por_ocorrencia
  on mensageria_interna.whatsapp_outbox_eventos(ocorrencia)
  where evento_codigo='CONFIRMACAO_AGENDAMENTO' and invalidado_em is null;
alter table mensageria_interna.whatsapp_regras_evento enable row level security;
alter table mensageria_interna.whatsapp_outbox_eventos enable row level security;
revoke all on mensageria_interna.whatsapp_regras_evento,mensageria_interna.whatsapp_outbox_eventos
  from public,anon,authenticated,service_role;

create function mensageria_interna.whatsapp_registrar_evento(
  p_empresa uuid,p_unidade uuid,p_evento text,p_ocorrencia text,p_ocorrido timestamptz,p_snapshot jsonb,
  p_disponivel timestamptz default null
) returns uuid
language plpgsql security invoker set search_path='' as $$
declare v_id uuid;
begin
  insert into mensageria_interna.whatsapp_outbox_eventos(
    empresa_id,unidade_id,evento_codigo,ocorrencia,ocorrido_em,disponivel_em,snapshot
  )
  select r.empresa_id,r.unidade_id,r.evento_codigo,p_ocorrencia,p_ocorrido,greatest(p_ocorrido,p_disponivel),p_snapshot
  from mensageria_interna.whatsapp_regras_evento r
  where (r.empresa_id,r.unidade_id,r.evento_codigo)=(p_empresa,p_unidade,p_evento)
    and r.lote_ativo_desde is not null and p_ocorrido>=r.lote_ativo_desde and p_ocorrido<=clock_timestamp()
  on conflict (empresa_id,unidade_id,evento_codigo,ocorrencia) do nothing
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function mensageria_interna.whatsapp_registrar_evento(uuid,uuid,text,text,timestamptz,jsonb,timestamptz)
  from public,anon,authenticated,service_role;

-- Uma linha por unidade de crédito da visão comercial, inclusive após reaproveitamento.
-- As contagens representam créditos de serviço. O serviço é delimitado pelo item do contrato.
create function mensageria_interna.whatsapp_snapshot_uso_credito(p_ciclo uuid,p_servico uuid,p_atendimento uuid)
returns jsonb language sql stable security invoker set search_path='' as $$
  with creditos as materialized (
    select c.ocorrencia_id,c.estado_comercial,c.atendimento_atual_id
    from public.contrato_creditos_contexto_044 c
    where c.ciclo_id=p_ciclo and c.servico_id=p_servico
  ), contagens as (
    select count(*) total,
      count(*) filter (where estado_comercial='consumido') consumidos,
      count(*) filter (where estado_comercial in ('disponivel','reservado')) disponiveis
    from creditos
  ), proximo as (
    select (a.inicio_operacional_planejado at time zone 'America/Sao_Paulo')::date as data_banho,
      to_char(a.inicio_operacional_planejado at time zone 'America/Sao_Paulo','HH24:MI') as horario_banho
    from creditos c join public.atendimentos a on a.id=c.atendimento_atual_id
    where c.estado_comercial='reservado' and a.status in ('agendado','confirmado')
      and a.inicio_operacional_planejado>statement_timestamp()
    order by a.inicio_operacional_planejado,c.ocorrencia_id limit 1
  )
  select jsonb_build_object(
    'NOME_PACOTE',k.pacote_nome_snapshot,'NOME_PET',coalesce(nullif(a.pet_nome_snapshot,''),k.pet_nome_snapshot),
    'NOME_TUTOR',c.nome,'NOME_EMPRESA',empresa.nome,
    'SALDO_CREDITOS',ct.disponiveis,'TOTAL_BANHOS_PACOTE',ct.total,'BANHOS_UTILIZADOS',ct.consumidos,
    'BANHOS_RESTANTES',ct.disponiveis,
    'STATUS_PAGAMENTO',ci.situacao_financeira,'VALOR_PACOTE',k.valor_pacote_calculado_snapshot,
    'VALOR_CONTRATO',k.valor_contratado,'DATA_INICIO_CICLO',ci.data_ancora_pretendida,
    'DATA_PROXIMO_BANHO',p.data_banho,'HORARIO_PROXIMO_BANHO',p.horario_banho
  )
  from public.contrato_ciclos ci
  join public.contratos k on k.id=ci.contrato_id
  join public.clientes c on c.id=k.cliente_id
  join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
  join mensageria_interna.empresas empresa on empresa.id=u.empresa_id
  join public.atendimentos a on a.id=p_atendimento and a.pet_id=k.pet_id and a.status='concluido'
  cross join contagens ct left join proximo p on true
  where ci.id=p_ciclo and exists (
    select 1 from creditos c where c.atendimento_atual_id=a.id and c.estado_comercial='consumido'
  )
$$;
revoke all on function mensageria_interna.whatsapp_snapshot_uso_credito(uuid,uuid,uuid)
  from public,anon,authenticated,service_role;

create function mensageria_interna.whatsapp_capturar_uso_credito()
returns trigger language plpgsql security definer set search_path='' set lock_timeout='1s' as $$
declare escopo record; contexto jsonb;
begin
  if new.estado_novo<>'consumido' or new.estado_anterior is not distinct from new.estado_novo
      or new.atendimento_id is null then return null; end if;

  select u.empresa_id,u.unidade_id,r.servico_banho_id into escopo
  from public.contrato_ciclos ci join public.contratos k on k.id=ci.contrato_id
  join public.contrato_itens i on i.contrato_id=k.id and i.id=new.contrato_item_id
  join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
  join mensageria_interna.whatsapp_regras_evento r using (empresa_id,unidade_id)
  where ci.id=new.ciclo_id and r.evento_codigo='RESUMO_USO_PACOTE'
    and r.servico_banho_id=i.servico_id
    and r.lote_ativo_desde is not null and new.ocorrido_em>=r.lote_ativo_desde;
  if not found then return null; end if;

  contexto:=mensageria_interna.whatsapp_snapshot_uso_credito(new.ciclo_id,escopo.servico_banho_id,new.atendimento_id);
  if contexto is not null then
    perform mensageria_interna.whatsapp_registrar_evento(escopo.empresa_id,escopo.unidade_id,'RESUMO_USO_PACOTE',
      new.ocorrencia_id::text||':'||new.contrato_item_id::text,new.ocorrido_em,
      contexto||jsonb_build_object('atendimento_id',new.atendimento_id,'ciclo_id',new.ciclo_id));
  end if;
  return null;
exception when others then
  raise log 'Mensageria falhou na captura de crédito. SQLSTATE %',sqlstate;
  return null;
end;
$$;
revoke all on function mensageria_interna.whatsapp_capturar_uso_credito() from public,anon,authenticated,service_role;
create constraint trigger whatsapp_capturar_uso_credito
after insert on public.contrato_credito_eventos
deferrable initially deferred for each row execute function mensageria_interna.whatsapp_capturar_uso_credito();

create function mensageria_interna.whatsapp_snapshot_horarios_atendimento(p_atendimento uuid)
returns jsonb language sql stable security invoker set search_path='' as $$
  select jsonb_build_object(
    'DATA_AGENDAMENTO',g.data_operacional,
    'HORARIO_CHEGADA',case when g.modalidade<>'taxidog' then
      to_char(g.horario_chegada_comprometido at time zone 'America/Sao_Paulo','HH24:MI') end,
    'HORARIO_COLETA',case when g.modalidade='taxidog' then to_char(g.taxidog_coleta_inicio_snapshot,'HH24:MI') end,
    'HORARIO_FIM_COLETA',case when g.modalidade='taxidog' then to_char(g.taxidog_coleta_fim_snapshot,'HH24:MI') end,
    'HORARIO_ATENDIMENTO',to_char(a.inicio_operacional_planejado at time zone 'America/Sao_Paulo','HH24:MI')
  )
  from public.atendimentos a join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
  where a.id=p_atendimento
$$;
revoke all on function mensageria_interna.whatsapp_snapshot_horarios_atendimento(uuid)
  from public,anon,authenticated,service_role;

create function mensageria_interna.whatsapp_capturar_agenda()
returns trigger language plpgsql security definer set search_path='' set lock_timeout='1s' as $$
declare escopo record; evento text; ocorrencia text; ocorrido timestamptz; contexto jsonb;
begin
  if tg_op='INSERT' then
    if new.status not in ('agendado','confirmado') then return null; end if;
    evento:='COMPROVANTE_AGENDAMENTO';
    ocorrido:=new.created_at;
    ocorrencia:=new.id::text;
  elsif new.status='cancelado' and old.status is distinct from new.status then
    evento:='AGENDAMENTO_CANCELADO';
    ocorrido:=new.updated_at;
    ocorrencia:=new.id::text||':'||extract(epoch from ocorrido)::text;
  elsif old.grupo_agendamento_id is distinct from new.grupo_agendamento_id and new.status in ('agendado','confirmado') then
    evento:='AGENDAMENTO_REMARCADO';
    ocorrido:=new.updated_at;
    ocorrencia:=new.id::text||':'||new.grupo_agendamento_id::text;
  else
    return null;
  end if;

  select u.empresa_id,u.unidade_id into escopo
  from public.grupos_agendamento g
  join public.atendimentos a on a.grupo_agendamento_id=g.id
  join mensageria_interna.clientes_unidades u on u.cliente_id=g.cliente_id
  join mensageria_interna.whatsapp_regras_evento r using (empresa_id,unidade_id)
  where a.id=new.id and a.status=new.status and g.id=new.grupo_agendamento_id and g.chave_idempotencia is not null
    and r.evento_codigo=evento and r.lote_ativo_desde is not null and ocorrido>=r.lote_ativo_desde;
  if not found then return null; end if;

  contexto:=mensageria_interna.whatsapp_snapshot_horarios_atendimento(new.id);
  perform mensageria_interna.whatsapp_registrar_evento(escopo.empresa_id,escopo.unidade_id,evento,ocorrencia,ocorrido,
    coalesce(contexto,'{}'::jsonb)||jsonb_build_object('atendimento_id',new.id,'grupo_id',new.grupo_agendamento_id));
  return null;
exception when others then
  raise log 'Mensageria falhou na captura de agenda. SQLSTATE %',sqlstate;
  return null;
end;
$$;
revoke all on function mensageria_interna.whatsapp_capturar_agenda() from public,anon,authenticated,service_role;
create constraint trigger whatsapp_capturar_agenda
after insert or update on public.atendimentos
deferrable initially deferred for each row execute function mensageria_interna.whatsapp_capturar_agenda();

create function mensageria_interna.whatsapp_horario_confirmacao(
  regra mensageria_interna.whatsapp_regras_evento,p_criacao timestamptz,p_referencia timestamptz
) returns timestamptz language plpgsql stable security invoker set search_path='' as $$
declare horario timestamp; criacao timestamp; referencia timestamp;
begin
  if p_referencia is null or p_criacao is null then return null; end if;
  criacao:=p_criacao at time zone 'America/Sao_Paulo';
  referencia:=p_referencia at time zone 'America/Sao_Paulo';
  horario:=case regra.modo_confirmacao
    when 'imediata' then criacao
    when 'vespera' then referencia::date-1+regra.hora_local
    when 'mesmo_dia' then referencia::date+regra.hora_local
    when 'antecedencia' then referencia-make_interval(mins=>regra.antecedencia_minutos)
  end;
  if horario is null then return null; end if;
  if horario::time<regra.janela_inicio then
    horario:=horario::date+regra.janela_inicio;
  elsif horario::time>=regra.janela_fim then
    horario:=horario::date+1+regra.janela_inicio;
  end if;
  if horario<criacao or horario>=referencia then return null; end if;
  return horario at time zone 'America/Sao_Paulo';
end;
$$;
revoke all on function mensageria_interna.whatsapp_horario_confirmacao(
  mensageria_interna.whatsapp_regras_evento,timestamptz,timestamptz
) from public,anon,authenticated,service_role;

create function mensageria_interna.whatsapp_capturar_confirmacao()
returns trigger language plpgsql security definer set search_path='' set lock_timeout='1s' as $$
declare regra mensageria_interna.whatsapp_regras_evento; referencia timestamptz; disponivel timestamptz; ocorrido timestamptz;
begin
  if tg_op='UPDATE' then
    if old.grupo_agendamento_id is not distinct from new.grupo_agendamento_id and old.status is not distinct from new.status
    then return null; end if;
    if old.grupo_agendamento_id is distinct from new.grupo_agendamento_id or new.status<>'agendado' then
      update mensageria_interna.whatsapp_outbox_eventos e
      set invalidado_em=clock_timestamp()
      where e.evento_codigo='CONFIRMACAO_AGENDAMENTO' and e.invalidado_em is null
        and e.ocorrencia=old.id::text||':'||old.grupo_agendamento_id::text;
    end if;
    if old.grupo_agendamento_id is not distinct from new.grupo_agendamento_id then return null; end if;
    ocorrido:=new.updated_at;
  else
    ocorrido:=new.created_at;
  end if;
  if new.status<>'agendado' then return null; end if;
  select r.* into regra
  from public.grupos_agendamento g
  join public.atendimentos a on a.grupo_agendamento_id=g.id
  join mensageria_interna.clientes_unidades u on u.cliente_id=g.cliente_id
  join mensageria_interna.whatsapp_regras_evento r using (empresa_id,unidade_id)
  where a.id=new.id and a.status='agendado' and g.id=new.grupo_agendamento_id and g.chave_idempotencia is not null
    and r.evento_codigo='CONFIRMACAO_AGENDAMENTO' and ocorrido>=r.lote_ativo_desde
    and not exists (
      select 1 from mensageria_interna.whatsapp_comercial_config c
      where (c.empresa_id,c.unidade_id)=(r.empresa_id,r.unidade_id) and c.ativo
    );
  if not found then return null; end if;

  select case when g.modalidade='taxidog' then
    (g.data_operacional+g.taxidog_coleta_inicio_snapshot) at time zone 'America/Sao_Paulo'
    else g.horario_chegada_comprometido end into referencia
  from public.grupos_agendamento g where g.id=new.grupo_agendamento_id;
  disponivel:=mensageria_interna.whatsapp_horario_confirmacao(regra,ocorrido,referencia);
  if disponivel is not null then
    perform mensageria_interna.whatsapp_registrar_evento(regra.empresa_id,regra.unidade_id,'CONFIRMACAO_AGENDAMENTO',
      new.id::text||':'||new.grupo_agendamento_id::text,ocorrido,mensageria_interna.whatsapp_snapshot_horarios_atendimento(new.id)
      ||jsonb_build_object('atendimento_id',new.id,'grupo_id',new.grupo_agendamento_id),disponivel);
  end if;
  return null;
exception when others then
  raise log 'Mensageria falhou na captura de confirmação. SQLSTATE %',sqlstate;
  return null;
end;
$$;
revoke all on function mensageria_interna.whatsapp_capturar_confirmacao() from public,anon,authenticated,service_role;
create constraint trigger whatsapp_capturar_confirmacao
after insert or update on public.atendimentos
deferrable initially deferred for each row execute function mensageria_interna.whatsapp_capturar_confirmacao();
commit;
