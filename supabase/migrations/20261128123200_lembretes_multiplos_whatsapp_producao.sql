begin;
alter table public.mensageria_whatsapp_horarios_producao add column modos text[] not null default '{}'
  check (modos <@ array['confirmacao','vespera','mesmo_dia','antecedencia']::text[] and cardinality(modos)<=4);

create function public.mensageria_configurar_ocorrencias_producao(p_empresa uuid,p_unidade uuid,p_modos text[])
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not mensageria_interna.whatsapp_administrar(p_empresa,p_unidade) then
    raise exception using errcode='42501',message='UNIDADE_NAO_AUTORIZADA';
  end if;
  update public.mensageria_whatsapp_horarios_producao set modos=p_modos
    where empresa_id=p_empresa and unidade_id=p_unidade;
  if not found then raise exception using errcode='22023',message='SALVE_OS_HORARIOS_PRIMEIRO'; end if;
end;
$$;
revoke all on function public.mensageria_configurar_ocorrencias_producao(uuid,uuid,text[]) from public,anon,authenticated;
grant execute on function public.mensageria_configurar_ocorrencias_producao(uuid,uuid,text[]) to authenticated;

-- A materialização comercial usa a confirmação transacional diretamente.
-- Reutilize o produtor autoritativo fora da venda e sem alterar seus triggers.
create function mensageria_interna.enfileirar_pacotes_whatsapp_producao(
  p_empresa uuid,p_unidade uuid,p_destino text
) returns void language plpgsql security definer set search_path='' set statement_timeout='8s' as $$
declare item record;
begin
  if p_destino is null or p_destino !~ '^55[1-9][0-9]{9,10}$' then return; end if;
  if not exists(select 1 from public.mensageria_empresa where id and gerar_confirmacao_agendamento)
    or not exists(select 1 from mensageria_interna.unidades
      where empresa_id=p_empresa and unidade_id=p_unidade and confirmacao_ativa) then return; end if;
  for item in
    select a.id
    from public.mensageria_destinatarios d
    join mensageria_interna.clientes_unidades u on u.cliente_id=d.cliente_id
    join public.grupos_agendamento g on g.cliente_id=d.cliente_id
    join public.atendimentos a on a.grupo_agendamento_id=g.id
    where u.empresa_id=p_empresa and u.unidade_id=p_unidade and d.ativo and d.consentimento
      and d.telefone='+'||p_destino and a.status='agendado' and a.tipo_planejamento='regular'
      and a.inicio_planejado>clock_timestamp() and g.origem='interno' and g.chave_idempotencia is not null
      and not exists(select 1 from public.mensageria_preferencias pr
        where pr.destinatario_id=d.id and pr.evento_codigo='NOVO_AGENDAMENTO' and not pr.permitido)
      and exists(select 1 from public.contrato_ciclo_ocorrencias o where o.atendimento_id=a.id and o.estado='materializada')
      and not exists(select 1 from public.mensageria_eventos e
        where e.evento_codigo='NOVO_AGENDAMENTO' and e.chave_ocorrencia='atendimento:'||a.id)
    order by a.inicio_planejado,a.id limit 20
  loop
    perform mensageria_interna.enfileirar_confirmacao_agendamento(item.id,p_empresa,p_unidade);
  end loop;
end;
$$;
revoke all on function mensageria_interna.enfileirar_pacotes_whatsapp_producao(uuid,uuid,text) from public,anon,authenticated,service_role;
grant execute on function mensageria_interna.enfileirar_pacotes_whatsapp_producao(uuid,uuid,text) to service_role;

create function public.mensageria_programar_lembretes_producao(
  p_empresa uuid,p_unidade uuid,p_waba text,p_phone text,p_destino text
) returns integer language plpgsql security invoker set search_path = '' set statement_timeout='8s' as $$
declare cfg public.mensageria_whatsapp_horarios_producao%rowtype; total integer;
begin
  select * into cfg from public.mensageria_whatsapp_horarios_producao where empresa_id=p_empresa and unidade_id=p_unidade;
  if cfg.ativo is distinct from false then
    perform mensageria_interna.enfileirar_pacotes_whatsapp_producao(p_empresa,p_unidade,p_destino);
  end if;
  if cfg.empresa_id is null or cardinality(cfg.modos)=0 then
    return case when public.mensageria_preparar_convite_producao(p_empresa,p_unidade,p_waba,p_phone,p_destino) then 1 else 0 end;
  end if;

  with obsoletas as (
    select m.id from public.mensageria_mensagens m
    join public.mensageria_whatsapp_convites_producao cv on cv.mensagem_id=m.id
    join public.mensageria_eventos e on e.id=m.evento_id
    join public.atendimentos a on a.id=e.atendimento_id
    join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
    where e.empresa_id=p_empresa and e.unidade_id=p_unidade and m.status='pendente'
      and (not cfg.ativo or a.status<>'agendado' or a.inicio_planejado is distinct from cv.inicio_snapshot
        or g.horario_chegada_comprometido is distinct from cv.chegada_snapshot
        or cv.chegada_snapshot<=clock_timestamp()
        or (m.chave_comunicacao like 'wa:agenda:%' and not (m.whatsapp_envio->>'ocorrencia'=any(cfg.modos))))
    order by m.id for update of m skip locked limit 100
  )
  update public.mensageria_mensagens m set status='cancelada',whatsapp_disponivel_em=null,
    cancelamento_motivo='AGENDA_OU_REGRA_ALTERADA',updated_at=clock_timestamp()
  from obsoletas o where m.id=o.id;
  if not cfg.ativo then return 0; end if;

  with origen as materialized (
    select distinct on (a.id) a.id atendimento,e.id evento,m.regra_id,m.destinatario_id,m.modelo_versao_id,
      a.inicio_planejado inicio,g.horario_chegada_comprometido chegada,c.nome tutor,p.nome pet
    from public.mensageria_mensagens m
    join public.mensageria_eventos e on e.id=m.evento_id
    join public.atendimentos a on a.id=e.atendimento_id and a.pet_id=e.pet_id
    join public.grupos_agendamento g on g.id=a.grupo_agendamento_id and g.cliente_id=e.cliente_id
    join public.clientes c on c.id=e.cliente_id
    join public.pets p on p.id=a.pet_id and p.cliente_id=c.id
    join mensageria_interna.clientes_unidades u on u.cliente_id=c.id and u.empresa_id=p_empresa and u.unidade_id=p_unidade
    join public.mensageria_destinatarios d on d.id=m.destinatario_id and d.cliente_id=c.id
    where e.empresa_id=p_empresa and e.unidade_id=p_unidade and e.evento_codigo='NOVO_AGENDAMENTO'
      and a.status='agendado' and a.inicio_planejado>clock_timestamp() and g.horario_chegada_comprometido>clock_timestamp()
      and m.chave_comunicacao not like 'wa:agenda:%' and d.ativo and d.consentimento
      and regexp_replace(d.telefone,'^\+','')=p_destino
    order by a.id,m.created_at,m.id
  ), datas as (
    select o.*,modo,case modo
      when 'confirmacao' then greatest(clock_timestamp(),
        (((clock_timestamp() at time zone 'America/Sao_Paulo')::date+cfg.inicio_permitido) at time zone 'America/Sao_Paulo'))
      when 'vespera' then ((((o.chegada at time zone 'America/Sao_Paulo')::date-1)+cfg.hora_local) at time zone 'America/Sao_Paulo')
      when 'mesmo_dia' then (((o.chegada at time zone 'America/Sao_Paulo')::date+cfg.hora_local) at time zone 'America/Sao_Paulo')
      when 'antecedencia' then o.chegada-make_interval(mins=>cfg.antecedencia_minutos)
      end horario,
      'wa:agenda:'||o.atendimento||':'||extract(epoch from o.inicio)||':'||extract(epoch from o.chegada)||':'||modo chave
    from origen o cross join (select distinct unnest(cfg.modos) modo) regra
  ), preparados as materialized (
    select d.*,'KPAG1_'||gen_random_uuid()::text confirmar,'KPAG1_'||gen_random_uuid()::text remarcar
    from datas d
    where d.horario<d.chegada and (d.modo='confirmacao' or d.horario>=clock_timestamp()-interval '30 minutes')
      and (d.horario at time zone 'America/Sao_Paulo')::time>=cfg.inicio_permitido
      and (d.horario at time zone 'America/Sao_Paulo')::time<cfg.fim_permitido
      and not exists(select 1 from public.mensageria_mensagens m where m.chave_comunicacao=d.chave)
      and not exists(select 1 from public.mensageria_mensagens m
        join public.mensageria_whatsapp_convites_producao cv on cv.mensagem_id=m.id
        where m.evento_id=d.evento and m.chave_comunicacao not like 'wa:agenda:%'
          and m.status in ('pendente','processando','enviada','resultado_incerto')
          and cv.inicio_snapshot=d.inicio and cv.chegada_snapshot=d.chegada and d.modo='confirmacao')
    order by d.horario,d.chave limit 30
  ), mensagens as (
    insert into public.mensageria_mensagens(evento_id,regra_id,destinatario_id,modelo_versao_id,chave_comunicacao,
      status,whatsapp_envio,whatsapp_disponivel_em)
    select evento,regra_id,destinatario_id,modelo_versao_id,chave,'pendente',
      jsonb_build_object('kind','confirmacao','to',p_destino,'waba',p_waba,'phone',p_phone,'ocorrencia',modo,
        'valores',jsonb_build_object('tutor',tutor,'pet',pet,
          'data',to_char(chegada at time zone 'America/Sao_Paulo','DD/MM/YYYY'),
          'hora',to_char(chegada at time zone 'America/Sao_Paulo','HH24:MI'))),horario
    from preparados on conflict do nothing returning id,chave_comunicacao
  )
  insert into public.mensageria_whatsapp_convites_producao
    (mensagem_id,confirmar_hash,confirmar_token,remarcar_token,inicio_snapshot,chegada_snapshot)
  select m.id,sha256(convert_to(p.confirmar,'UTF8')),p.confirmar,p.remarcar,p.inicio,p.chegada
  from mensagens m join preparados p on p.chave=m.chave_comunicacao;
  get diagnostics total=row_count;
  return total;
end;
$$;
revoke all on function public.mensageria_programar_lembretes_producao(uuid,uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.mensageria_programar_lembretes_producao(uuid,uuid,text,text,text) to service_role;
commit;
