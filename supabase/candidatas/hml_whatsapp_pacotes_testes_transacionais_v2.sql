-- HML ONLY: all writes inside a subtransaction forcibly rolled back.
-- Uses exclusively existing synthetic HML fixtures. No Meta HTTP calls.
create or replace function mensageria_interna.whatsapp_hml_testar_pacotes_20261204()
returns jsonb language plpgsql security invoker
set search_path='' set lock_timeout='2s'
as $test$
declare
  r record; e public.contrato_credito_eventos%rowtype;
  resultado jsonb:='[]'::jsonb; corte timestamptz:=statement_timestamp()-interval '1 minute';
  n bigint; n2 bigint; n3 bigint; total integer; passou boolean;
begin
  if exists(select 1 from mensageria_interna.whatsapp_outbox_config)
    or exists(select 1 from mensageria_interna.whatsapp_regras_evento)
    or exists(select 1 from mensageria_interna.whatsapp_outbox_eventos)
  then raise exception 'HML precisa de fila, regras e configuracao vazias'; end if;
  begin
    create temporary table hml_replay_pacote_20261204 (like public.contrato_credito_eventos) on commit drop;
    create trigger hml_replay_resumo after insert on pg_temp.hml_replay_pacote_20261204
      for each row execute function mensageria_interna.whatsapp_capturar_uso_credito();
    create trigger hml_replay_ultimo after insert on pg_temp.hml_replay_pacote_20261204
      for each row execute function mensageria_interna.whatsapp_capturar_ultimo_banho();

    for total in select unnest(array[2,4]) loop
      select v.ciclo_id,v.servico_id,u.empresa_id,u.unidade_id,k.cliente_id,
        v.atendimento_atual_id,v.ocorrencia_id,v.contrato_item_id into r
      from public.contrato_creditos_contexto_044 v
      join public.contrato_ciclos ci on ci.id=v.ciclo_id
      join public.contratos k on k.id=ci.contrato_id
      join public.clientes cl on cl.id=k.cliente_id
      join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
      join public.servicos s on s.id=v.servico_id
      where lower(s.nome)='banho' and v.estado_comercial='consumido' and v.status_atendimento='concluido'
        and cl.nome~*'(hml|teste|sint|homolog)'
        and (select count(*) from public.contrato_creditos_contexto_044 x where x.ciclo_id=v.ciclo_id and x.servico_id=v.servico_id)=total
        and not exists(select 1 from public.contrato_creditos_contexto_044 x where x.ciclo_id=v.ciclo_id and x.servico_id=v.servico_id and x.estado_comercial is distinct from 'consumido')
      order by v.ciclo_id,v.ocorrencia_id limit 1;
      if not found then raise exception 'Fixture final % ausente',total;end if;
      select * into e from public.contrato_credito_eventos x
      where x.ciclo_id=r.ciclo_id and x.ocorrencia_id=r.ocorrencia_id and x.contrato_item_id=r.contrato_item_id
        and x.atendimento_id=r.atendimento_atual_id and x.estado_novo='consumido'
      order by x.ocorrido_em desc limit 1;
      if not found then raise exception 'Fixture consumo % ausente',total;end if;
      insert into mensageria_interna.whatsapp_outbox_config(empresa_id,unidade_id,modo,cliente_teste,inicio_em,expira_em)
      values(r.empresa_id,r.unidade_id,'piloto',r.cliente_id,corte,clock_timestamp()+interval '5 minutes')
      on conflict(empresa_id,unidade_id) do update set cliente_teste=excluded.cliente_teste;
      insert into mensageria_interna.whatsapp_regras_evento(empresa_id,unidade_id,evento_codigo,servico_banho_id,lote_ativo_desde,validada_em,janela_inicio,janela_fim)
      select r.empresa_id,r.unidade_id,x,r.servico_id,corte,corte,'00:00','23:59:59'
      from unnest(array['RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE']) x
      on conflict(empresa_id,unidade_id,evento_codigo) do update set servico_banho_id=excluded.servico_banho_id;
      -- Retroactivity: replay prior to rule cut.
      e.ocorrido_em:=corte-interval '1 second';
      insert into pg_temp.hml_replay_pacote_20261204 select (e).*;
      select count(*) into n from mensageria_interna.whatsapp_outbox_eventos where snapshot->>'ciclo_id'=r.ciclo_id::text;
      resultado:=resultado||jsonb_build_array(jsonb_build_object('caso','retroativo_'||total,'passou',n=0));
      -- Test fallback with final rule temporarily inactive; then remove ONLY the synthetic row.
      update mensageria_interna.whatsapp_regras_evento set lote_ativo_desde=null
        where (empresa_id,unidade_id,evento_codigo)=(r.empresa_id,r.unidade_id,'ULTIMO_BANHO_PACOTE');
      e.ocorrido_em:=clock_timestamp(); e.estado_anterior:='reservado';
      insert into pg_temp.hml_replay_pacote_20261204 select (e).*;
      select count(*) into n from mensageria_interna.whatsapp_outbox_eventos
      where snapshot->>'ciclo_id'=r.ciclo_id::text and evento_codigo='RESUMO_USO_PACOTE'
        and snapshot->>'DATA_PROXIMO_BANHO'='Não há outro banho neste ciclo';
      resultado:=resultado||jsonb_build_array(jsonb_build_object('caso','resumo_fallback_'||total,'passou',n=1));
      delete from mensageria_interna.whatsapp_outbox_eventos where snapshot->>'ciclo_id'=r.ciclo_id::text and evento_codigo='RESUMO_USO_PACOTE';
      update mensageria_interna.whatsapp_regras_evento set lote_ativo_desde=corte
        where (empresa_id,unidade_id,evento_codigo)=(r.empresa_id,r.unidade_id,'ULTIMO_BANHO_PACOTE');
      e.ocorrido_em:=clock_timestamp();
      insert into pg_temp.hml_replay_pacote_20261204 select (e).*;
      select count(*) filter(where evento_codigo='RESUMO_USO_PACOTE'),
        count(*) filter(where evento_codigo='ULTIMO_BANHO_PACOTE')
      into n,n2 from mensageria_interna.whatsapp_outbox_eventos where snapshot->>'ciclo_id'=r.ciclo_id::text;
      resultado:=resultado||jsonb_build_array(jsonb_build_object('caso','sem_resumo_duplicado_'||total,'passou',n=0),jsonb_build_object('caso','ultimo_'||total,'passou',n2=1));
      select count(*) into n3 from mensageria_interna.whatsapp_outbox_eventos
      where snapshot->>'ciclo_id'=r.ciclo_id::text and evento_codigo='ULTIMO_BANHO_PACOTE'
        and (snapshot->>'BANHOS_UTILIZADOS')::integer=total
        and (snapshot->>'TOTAL_BANHOS_PACOTE')::integer=total
        and snapshot->>'BANHOS_RESTANTES'='0'
        and snapshot->>'NOME_TUTOR' !~ '[[:space:]]';
      resultado:=resultado||jsonb_build_array(jsonb_build_object('caso','snapshot_'||total,'passou',n3=1));
      insert into pg_temp.hml_replay_pacote_20261204 select (e).*;
      select count(*) into n3 from mensageria_interna.whatsapp_outbox_eventos where snapshot->>'ciclo_id'=r.ciclo_id::text;
      resultado:=resultado||jsonb_build_array(jsonb_build_object('caso','idempotencia_'||total,'passou',n3=1));
    end loop;
    -- Transition test on marked synthetic HML fixture; forced rollback below.
    select ci.id ciclo_id,u.empresa_id,u.unidade_id,k.cliente_id into r
    from public.contrato_ciclos ci join public.contratos k on k.id=ci.contrato_id
    join public.clientes cl on cl.id=k.cliente_id
    join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
    where ci.numero=1 and ci.estado='reservado' and ci.situacao_financeira='pendente'
      and ci.materializacao_estado='materializado' and k.status='ativo' and cl.nome~*'(hml|teste|sint|homolog)'
    order by ci.id limit 1;
    if not found then raise exception 'Fixture ativacao ausente'; end if;
    insert into mensageria_interna.whatsapp_outbox_config(empresa_id,unidade_id,modo,cliente_teste,inicio_em,expira_em)
    values(r.empresa_id,r.unidade_id,'piloto',r.cliente_id,corte,clock_timestamp()+interval '5 minutes')
    on conflict(empresa_id,unidade_id) do update set cliente_teste=excluded.cliente_teste;
    insert into mensageria_interna.whatsapp_regras_evento(empresa_id,unidade_id,evento_codigo,lote_ativo_desde,validada_em,janela_inicio,janela_fim)
    values(r.empresa_id,r.unidade_id,'PACOTE_ATIVADO',corte,corte,'00:00','23:59:59');
    set constraints all immediate;
    update public.contrato_ciclos set estado='em_andamento' where id=r.ciclo_id;
    select count(*) into n from mensageria_interna.whatsapp_outbox_eventos where evento_codigo='PACOTE_ATIVADO';
    resultado:=resultado||jsonb_build_array(jsonb_build_object('caso','ativacao_sem_pagamento','passou',n=0));
    update public.contrato_ciclos set situacao_financeira='pago' where id=r.ciclo_id;
    select count(*) into n from mensageria_interna.whatsapp_outbox_eventos where evento_codigo='PACOTE_ATIVADO' and ocorrencia=r.ciclo_id::text;
    resultado:=resultado||jsonb_build_array(jsonb_build_object('caso','ativacao_quitada','passou',n=1));
    update public.contrato_ciclos set situacao_financeira='pago' where id=r.ciclo_id;
    select count(*) into n from mensageria_interna.whatsapp_outbox_eventos where evento_codigo='PACOTE_ATIVADO' and ocorrencia=r.ciclo_id::text;
    resultado:=resultado||jsonb_build_array(jsonb_build_object('caso','ativacao_idempotente','passou',n=1));
    select ci.id ciclo_id,u.empresa_id,u.unidade_id,k.cliente_id into r
    from public.contrato_ciclos ci join public.contratos k on k.id=ci.contrato_id
    join public.clientes cl on cl.id=k.cliente_id
    join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
    where ci.numero>1 and ci.estado='em_andamento' and ci.situacao_financeira='pendente'
      and ci.materializacao_estado='materializado' and k.status='ativo' and cl.nome~*'(hml|teste|sint|homolog)'
    order by ci.id limit 1;
    if not found then raise exception 'Fixture renovacao ausente'; end if;
    insert into mensageria_interna.whatsapp_outbox_config(empresa_id,unidade_id,modo,cliente_teste,inicio_em,expira_em)
    values(r.empresa_id,r.unidade_id,'piloto',r.cliente_id,corte,clock_timestamp()+interval '5 minutes')
    on conflict(empresa_id,unidade_id) do update set cliente_teste=excluded.cliente_teste;
    insert into mensageria_interna.whatsapp_regras_evento(empresa_id,unidade_id,evento_codigo,lote_ativo_desde,validada_em,janela_inicio,janela_fim)
    values(r.empresa_id,r.unidade_id,'PACOTE_RENOVADO',corte,corte,'00:00','23:59:59');
    update public.contrato_ciclos set situacao_financeira='pendente' where id=r.ciclo_id;
    select count(*) into n from mensageria_interna.whatsapp_outbox_eventos where evento_codigo='PACOTE_RENOVADO';
    resultado:=resultado||jsonb_build_array(jsonb_build_object('caso','renovacao_sem_pagamento','passou',n=0));
    update public.contrato_ciclos set situacao_financeira='pago' where id=r.ciclo_id;
    select count(*) into n from mensageria_interna.whatsapp_outbox_eventos where evento_codigo='PACOTE_RENOVADO' and ocorrencia=r.ciclo_id::text;
    resultado:=resultado||jsonb_build_array(jsonb_build_object('caso','renovacao_quitada','passou',n=1));
    update public.contrato_ciclos set situacao_financeira='pago' where id=r.ciclo_id;
    select count(*) into n from mensageria_interna.whatsapp_outbox_eventos where evento_codigo='PACOTE_RENOVADO' and ocorrencia=r.ciclo_id::text;
    resultado:=resultado||jsonb_build_array(jsonb_build_object('caso','renovacao_idempotente','passou',n=1));
    raise exception using errcode='P0420',message='rollback deliberado HML';
  exception when sqlstate 'P0420' then null;
  end;
  return jsonb_build_object('casos',resultado,'total',jsonb_array_length(resultado),
    'passaram',(select count(*) from jsonb_array_elements(resultado) x where x->>'passou'='true'),
    'fila_apos_rollback',(select count(*) from mensageria_interna.whatsapp_outbox_eventos),
    'regras_apos_rollback',(select count(*) from mensageria_interna.whatsapp_regras_evento),
    'config_apos_rollback',(select count(*) from mensageria_interna.whatsapp_outbox_config));
end;
$test$;
revoke all on function mensageria_interna.whatsapp_hml_testar_pacotes_20261204() from public,anon,authenticated,service_role;
