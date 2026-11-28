begin;

-- A mensagem comercial continua sendo o registro canônico. Uma outbox por mensagem.
alter table public.mensageria_mensagens
  add column whatsapp_envio jsonb,
  add column whatsapp_disponivel_em timestamptz;

alter table public.mensageria_tentativas
  add column whatsapp_reserva uuid unique;

create index mensageria_whatsapp_prontas_idx
  on public.mensageria_mensagens(whatsapp_disponivel_em, id)
  where status = 'pendente' and whatsapp_envio is not null;

create function public.mensageria_reservar_whatsapp_producao(
  p_empresa uuid, p_unidade uuid, p_waba text, p_phone text, p_destino text
) returns jsonb
language plpgsql security invoker set search_path = '' set lock_timeout = '2s'
as $$
declare
  m public.mensageria_mensagens%rowtype;
  t public.mensageria_tentativas%rowtype;
  chave uuid := gen_random_uuid();
  n integer;
begin
  if p_empresa is null or p_unidade is null or p_waba !~ '^[0-9]{5,32}$' or p_phone !~ '^[0-9]{5,32}$'
    or p_waba is null or p_phone is null then return null; end if;
  select mm.* into m
  from public.mensageria_mensagens mm
  join public.mensageria_eventos e on e.id = mm.evento_id
  join public.mensageria_destinatarios d on d.id = mm.destinatario_id and d.cliente_id = e.cliente_id
  where e.empresa_id = p_empresa and e.unidade_id = p_unidade
    and mm.status = 'pendente' and mm.whatsapp_disponivel_em <= clock_timestamp()
    and mm.whatsapp_envio->>'waba' = p_waba and mm.whatsapp_envio->>'phone' = p_phone
    and mm.whatsapp_envio->>'to' = p_destino
    and mm.whatsapp_envio->>'to' = regexp_replace(d.telefone, '^\+', '')
    and d.ativo and d.consentimento is true
    and (mm.whatsapp_envio->>'kind'<>'confirmacao' or not exists (
      select 1 from public.mensageria_whatsapp_horarios_producao pol
      where pol.empresa_id=p_empresa and pol.unidade_id=p_unidade and (not pol.ativo
        or (clock_timestamp() at time zone 'America/Sao_Paulo')::time < pol.inicio_permitido
        or (clock_timestamp() at time zone 'America/Sao_Paulo')::time >= pol.fim_permitido)
    ))
    and not exists (
      select 1 from public.mensageria_preferencias p
      where p.destinatario_id = d.id and p.evento_codigo = e.evento_codigo and not p.permitido
    )
  order by mm.whatsapp_disponivel_em, mm.id
  for update of mm skip locked limit 1;
  if not found then return null; end if;
  select coalesce(max(numero), 0) + 1 into n
    from public.mensageria_tentativas where mensagem_id = m.id;
  insert into public.mensageria_tentativas(mensagem_id, numero, status, whatsapp_reserva)
    values (m.id, n, 'iniciada', chave) returning * into t;
  update public.mensageria_mensagens set status='processando', updated_at=clock_timestamp() where id=m.id;
  return jsonb_build_object('reserva', chave, 'envio', m.whatsapp_envio, 'tentativa', t.numero);
end;
$$;

create function public.mensageria_finalizar_whatsapp_producao(
  p_empresa uuid, p_unidade uuid, p_reserva uuid, p_resultado text, p_wamid text
) returns boolean
language plpgsql security invoker set search_path = '' set lock_timeout = '2s'
as $$
declare
  m public.mensageria_mensagens%rowtype;
  t public.mensageria_tentativas%rowtype;
  retentar boolean;
begin
  if p_resultado is null or p_resultado not in ('aceita','recusada','incerta','limitada') then return false; end if;
  if p_resultado = 'aceita' then
    if p_wamid is null or length(p_wamid) not between 10 and 506 or p_wamid !~ '^wamid\.[!-~]+$' then return false; end if;
  elsif p_wamid is not null then return false; end if;
  select mm.* into m
  from public.mensageria_mensagens mm
  join public.mensageria_eventos e on e.id=mm.evento_id
  join public.mensageria_tentativas tt on tt.mensagem_id=mm.id and tt.whatsapp_reserva=p_reserva
  where e.empresa_id=p_empresa and e.unidade_id=p_unidade
  for update of mm;
  if not found then return false; end if;
  select * into t from public.mensageria_tentativas where whatsapp_reserva=p_reserva for update;
  if t.status <> 'iniciada' or m.status <> 'processando' then
    return p_resultado = 'aceita' and t.status = 'enviada' and t.codigo_externo=p_wamid;
  end if;
  retentar := p_resultado = 'limitada' and t.numero < 3;
  update public.mensageria_tentativas
    set status=case p_resultado when 'aceita' then 'enviada' when 'incerta' then 'resultado_incerto' else 'falhou' end,
      codigo_externo=p_wamid, detalhe=p_resultado, finalizado_at=clock_timestamp(),
      meta_waba_id=case when p_resultado='aceita' then m.whatsapp_envio->>'waba' end,
      meta_phone_number_id=case when p_resultado='aceita' then m.whatsapp_envio->>'phone' end
    where id=t.id;
  update public.mensageria_mensagens set
    status=case when retentar then 'pendente' when p_resultado='aceita' then 'enviada'
      when p_resultado='incerta' then 'resultado_incerto' else 'falhou' end,
    whatsapp_disponivel_em=case when retentar then clock_timestamp() + make_interval(secs => 60 * power(2, t.numero-1)) end,
    updated_at=clock_timestamp()
  where id=m.id;
  return true;
end;
$$;

create function public.mensageria_recuperar_whatsapp_producao(p_empresa uuid,p_unidade uuid)
returns integer
language plpgsql security invoker set search_path = '' set lock_timeout = '2s'
as $$
declare r record; total integer := 0;
begin
  for r in
    select t.whatsapp_reserva
    from public.mensageria_mensagens m
    join public.mensageria_eventos e on e.id=m.evento_id
    join public.mensageria_tentativas t on t.mensagem_id=m.id
    where e.empresa_id=p_empresa and e.unidade_id=p_unidade and m.status='processando'
      and t.status='iniciada' and t.whatsapp_reserva is not null and t.iniciado_at < clock_timestamp() - interval '2 minutes'
    order by t.iniciado_at for update of m skip locked limit 20
  loop
    if public.mensageria_finalizar_whatsapp_producao(p_empresa,p_unidade,r.whatsapp_reserva,'incerta',null) then
      total := total + 1;
    end if;
  end loop;
  return total;
end;
$$;

create function public.mensageria_lote_inbox_producao(p_waba text,p_phone text,p_limite integer default 10)
returns jsonb
language plpgsql security invoker set search_path = '' set lock_timeout = '2s' set statement_timeout = '8s'
as $$
declare r record; estado text; resumo jsonb := '{}'::jsonb;
begin
  if p_limite is null or p_limite not between 1 and 20 then
    raise exception using errcode='22023', message='LIMITE_INVALIDO';
  end if;
  for r in
    select i.id
    from public.mensageria_webhook_itens_meta i
    join public.mensageria_webhooks_meta w on w.id=i.webhook_id
    where i.processamento_status in ('pendente','erro') and not i.falha_definitiva
      and (i.proxima_tentativa_at is null or i.proxima_tentativa_at<=clock_timestamp())
      and (i.tipo='status' or i.tipo_mensagem='text')
      and w.assinatura_validada_at is not null and w.payload @> jsonb_build_object(
        'entry',jsonb_build_array(jsonb_build_object('id',p_waba,'changes',jsonb_build_array(
          jsonb_build_object('value',jsonb_build_object('metadata',jsonb_build_object('phone_number_id',p_phone)))))))
    order by i.created_at, i.id
    for update of i skip locked limit p_limite
  loop
    estado := public.mensageria_consumir_webhook_producao(r.id,p_waba,p_phone,false);
    resumo := jsonb_set(resumo,array[estado],to_jsonb(coalesce((resumo->>estado)::integer,0)+1));
  end loop;
  return resumo;
end;
$$;

revoke all on function public.mensageria_reservar_whatsapp_producao(uuid,uuid,text,text,text),
  public.mensageria_finalizar_whatsapp_producao(uuid,uuid,uuid,text,text),
  public.mensageria_recuperar_whatsapp_producao(uuid,uuid),
  public.mensageria_lote_inbox_producao(text,text,integer) from public,anon,authenticated;
grant execute on function public.mensageria_reservar_whatsapp_producao(uuid,uuid,text,text,text),
  public.mensageria_finalizar_whatsapp_producao(uuid,uuid,uuid,text,text),
  public.mensageria_recuperar_whatsapp_producao(uuid,uuid),
  public.mensageria_lote_inbox_producao(text,text,integer) to service_role;

create function public.mensageria_reconciliar_whatsapp_producao(p_empresa uuid,p_unidade uuid,p_waba text,p_phone text)
returns integer language plpgsql security invoker set search_path = '' set lock_timeout = '2s' set statement_timeout = '8s' as $$
declare r record; total integer := 0;
begin
  for r in
    select t.id tentativa_id,m.id mensagem_id,min(i.mensagem_externa_id) mensagem_externa_id
    from public.mensageria_tentativas t
    join public.mensageria_mensagens m on m.id=t.mensagem_id and m.status='resultado_incerto'
    join public.mensageria_eventos e on e.id=m.evento_id and e.empresa_id=p_empresa and e.unidade_id=p_unidade
    join public.mensageria_webhook_itens_meta i on i.tipo='status' and i.ocorrido_at>=t.iniciado_at-interval '1 minute'
    join public.mensageria_webhooks_meta w on w.id=i.webhook_id and w.assinatura_validada_at is not null
    where t.status='resultado_incerto' and t.whatsapp_reserva is not null
      and m.whatsapp_envio->>'waba'=p_waba and m.whatsapp_envio->>'phone'=p_phone
      and length(i.mensagem_externa_id) between 10 and 506 and i.mensagem_externa_id ~ '^wamid\.[!-~]+$'
      and w.payload @> jsonb_build_object('entry',jsonb_build_array(jsonb_build_object(
        'id',p_waba,'changes',jsonb_build_array(jsonb_build_object('field','messages','value',jsonb_build_object(
          'metadata',jsonb_build_object('phone_number_id',p_phone),'statuses',jsonb_build_array(jsonb_build_object(
            'id',i.mensagem_externa_id,'status',i.status_meta,'recipient_id',m.whatsapp_envio->>'to',
            'biz_opaque_callback_data',t.whatsapp_reserva::text))))))))
    group by t.id,m.id
    having count(distinct i.mensagem_externa_id)=1
    order by t.id limit 10
  loop
    perform 1 from public.mensageria_mensagens where id=r.mensagem_id and status='resultado_incerto' for update skip locked;
    if not found then continue; end if;
    update public.mensageria_tentativas
      set status='enviada',codigo_externo=r.mensagem_externa_id,meta_waba_id=p_waba,meta_phone_number_id=p_phone,
        detalhe='reconciliada_webhook',finalizado_at=clock_timestamp()
      where id=r.tentativa_id and status='resultado_incerto';
    if found then
      update public.mensageria_mensagens set status='enviada',updated_at=clock_timestamp() where id=r.mensagem_id;
      total := total + 1;
    end if;
  end loop;
  return total;
end;
$$;

revoke all on function public.mensageria_reconciliar_whatsapp_producao(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.mensageria_reconciliar_whatsapp_producao(uuid,uuid,text,text) to service_role;

commit;
