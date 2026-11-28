begin;
set local lock_timeout='2s';

insert into public.mensageria_eventos_catalogo(codigo,label,contexto,status,conectavel,descricao)
values ('COMPROVANTE_AGENDAMENTO','Agendamento realizado','agenda','reservado',false,
  'Comprovante do agendamento persistido. Independente do convite de confirmação.')
on conflict(codigo) do nothing;

-- Ocorrências desta fila só existem após ativação explícita de uma regra.
-- O worker comercial em operação não consulta estas tabelas.
create table mensageria_interna.whatsapp_regras_evento (
  empresa_id uuid not null,
  unidade_id uuid not null,
  evento_codigo text not null references public.mensageria_eventos_catalogo(codigo),
  lote_ativo_desde timestamptz,
  primary key (empresa_id,unidade_id,evento_codigo),
  foreign key (empresa_id,unidade_id) references mensageria_interna.unidades(empresa_id,unidade_id),
  check (evento_codigo <> 'NOVO_AGENDAMENTO')
);
create table mensageria_interna.whatsapp_outbox_eventos (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null,
  unidade_id uuid not null,
  evento_codigo text not null,
  ocorrencia text not null check (length(ocorrencia) between 1 and 250),
  ocorrido_em timestamptz not null,
  snapshot jsonb not null check (jsonb_typeof(snapshot)='object' and pg_column_size(snapshot)<=24000),
  registrado_em timestamptz not null default clock_timestamp(),
  unique (empresa_id,unidade_id,evento_codigo,ocorrencia),
  foreign key (empresa_id,unidade_id,evento_codigo)
    references mensageria_interna.whatsapp_regras_evento(empresa_id,unidade_id,evento_codigo)
);
alter table mensageria_interna.whatsapp_regras_evento enable row level security;
alter table mensageria_interna.whatsapp_outbox_eventos enable row level security;
revoke all on mensageria_interna.whatsapp_regras_evento,mensageria_interna.whatsapp_outbox_eventos
  from public,anon,authenticated,service_role;

create function mensageria_interna.whatsapp_registrar_evento(
  p_empresa uuid,p_unidade uuid,p_evento text,p_ocorrencia text,p_ocorrido timestamptz,p_snapshot jsonb
) returns uuid
language plpgsql security invoker set search_path='' as $$
declare v_id uuid;
begin
  insert into mensageria_interna.whatsapp_outbox_eventos(
    empresa_id,unidade_id,evento_codigo,ocorrencia,ocorrido_em,snapshot
  )
  select r.empresa_id,r.unidade_id,r.evento_codigo,p_ocorrencia,p_ocorrido,p_snapshot
  from mensageria_interna.whatsapp_regras_evento r
  where (r.empresa_id,r.unidade_id,r.evento_codigo)=(p_empresa,p_unidade,p_evento)
    and r.lote_ativo_desde is not null and p_ocorrido>=r.lote_ativo_desde and p_ocorrido<=clock_timestamp()
  on conflict (empresa_id,unidade_id,evento_codigo,ocorrencia) do nothing
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function mensageria_interna.whatsapp_registrar_evento(uuid,uuid,text,text,timestamptz,jsonb)
  from public,anon,authenticated,service_role;

-- Uma linha por unidade de crédito da visão comercial, inclusive após reaproveitamento.
-- As contagens representam créditos de serviço. O serviço é delimitado pelo item do contrato.
create function mensageria_interna.whatsapp_snapshot_uso_credito(p_ciclo uuid,p_item uuid,p_atendimento uuid)
returns jsonb language sql stable security invoker set search_path='' as $$
  with creditos as materialized (
    select c.ocorrencia_id,c.contrato_item_id,c.estado_comercial,c.atendimento_atual_id,
      c.status_atendimento,c.data_atual,c.horario_atual
    from public.contrato_creditos_contexto_044 c
    where c.ciclo_id=p_ciclo and c.contrato_item_id=p_item
  ), contagens as (
    select count(*) total,
      count(*) filter (where estado_comercial='consumido') consumidos,
      count(*) filter (where estado_comercial in ('disponivel','reservado')) disponiveis
    from creditos
  ), proximo as (
    select c.data_atual,c.horario_atual from creditos c
    where c.estado_comercial='reservado' and c.status_atendimento in ('agendado','confirmado')
      and c.data_atual is not null and c.data_atual>=(statement_timestamp() at time zone 'America/Sao_Paulo')::date
    order by c.data_atual,c.horario_atual,c.ocorrencia_id limit 1
  )
  select jsonb_build_object(
    'NOME_PACOTE',k.pacote_nome_snapshot,'NOME_PET',coalesce(nullif(a.pet_nome_snapshot,''),k.pet_nome_snapshot),
    'SALDO_CREDITOS',ct.disponiveis,'TOTAL_CREDITOS_SERVICO',ct.total,'CREDITOS_SERVICO_UTILIZADOS',ct.consumidos,
    'STATUS_PAGAMENTO',ci.situacao_financeira,'VALOR_PACOTE',k.valor_pacote_calculado_snapshot,
    'VALOR_CONTRATO',k.valor_contratado,'DATA_INICIO_CICLO',ci.data_ancora_pretendida,
    'DATA_PROXIMO_SERVICO',p.data_atual,'HORARIO_PROXIMO_SERVICO',p.horario_atual
  )
  from public.contrato_ciclos ci
  join public.contratos k on k.id=ci.contrato_id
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

  select u.empresa_id,u.unidade_id into escopo
  from public.contrato_ciclos ci join public.contratos k on k.id=ci.contrato_id
  join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
  join mensageria_interna.whatsapp_regras_evento r using (empresa_id,unidade_id)
  where ci.id=new.ciclo_id and r.evento_codigo='RESUMO_USO_PACOTE'
    and r.lote_ativo_desde is not null and new.ocorrido_em>=r.lote_ativo_desde;
  if not found then return null; end if;

  contexto:=mensageria_interna.whatsapp_snapshot_uso_credito(new.ciclo_id,new.contrato_item_id,new.atendimento_id);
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
commit;
