begin;

alter table public.mensageria_webhook_itens_meta
  add column falha_definitiva boolean not null default false,
  add column tentativas_ciclo integer not null default 0 check (tentativas_ciclo >= 0),
  add column historico_processamento jsonb not null default '[]'::jsonb;

alter table public.mensageria_tentativas
  add column meta_waba_id text,
  add column meta_phone_number_id text,
  add constraint mensageria_tentativas_escopo_meta_check check (
    (meta_waba_id is null and meta_phone_number_id is null) or
    (meta_waba_id is not null and meta_phone_number_id is not null
      and meta_waba_id ~ '^[0-9]+$' and meta_phone_number_id ~ '^[0-9]+$'
      and nullif(btrim(codigo_externo), '') is not null)
  );

create unique index mensageria_tentativas_meta_escopo_wamid_uq
  on public.mensageria_tentativas(meta_waba_id, meta_phone_number_id, codigo_externo)
  where meta_waba_id is not null;

-- A fundação concede somente SELECT na inbox a service_role.
grant update (processamento_status, processado_at, proxima_tentativa_at, erro_codigo,
  falha_definitiva, tentativas_processamento, tentativas_ciclo, tentativa_id, mensagem_id,
  updated_at, historico_processamento)
  on public.mensageria_webhook_itens_meta to service_role;

create function public.mensageria_consumir_webhook_producao(
  p_item uuid, p_waba text, p_phone text, p_reprocessar boolean default false
) returns text
language plpgsql
security invoker
set search_path = ''
set lock_timeout = '2s'
as $$
declare
  item public.mensageria_webhook_itens_meta%rowtype;
  mensagem public.mensageria_mensagens%rowtype;
  tentativa public.mensageria_tentativas%rowtype;
  agora timestamptz := clock_timestamp();
  codigo text;
  estado text := 'processado';
  ordem integer;
  ordem_atual integer;
  definitiva boolean := false;
begin
  if p_item is null or p_waba is null or p_phone is null or p_reprocessar is null
    or p_waba !~ '^[0-9]{5,32}$' or p_phone !~ '^[0-9]{5,32}$' then
    raise exception using errcode = '22023', message = 'ESCOPO_META_INVALIDO';
  end if;

  select i.* into item
  from public.mensageria_webhook_itens_meta i
  join public.mensageria_webhooks_meta w on w.id = i.webhook_id
  where i.id = p_item and w.assinatura_validada_at is not null
    and w.payload @> jsonb_build_object(
      'object', 'whatsapp_business_account',
      'entry', jsonb_build_array(jsonb_build_object(
        'id', p_waba,
        'changes', jsonb_build_array(jsonb_build_object(
          'field', 'messages',
          'value', jsonb_build_object(
            'metadata', jsonb_build_object('phone_number_id', p_phone),
            case when i.tipo = 'status' then 'statuses' else 'messages' end,
            jsonb_build_array(jsonb_build_object('id', i.mensagem_externa_id) ||
              case when i.tipo = 'status' then jsonb_build_object('status', i.status_meta)
                else jsonb_build_object('type', i.tipo_mensagem) end)
          )
        ))
      ))
    )
  for update of i skip locked;

  if not found then return 'indisponivel'; end if;
  if p_reprocessar then
    if item.processamento_status <> 'erro' or not item.falha_definitiva
      or item.erro_codigo is distinct from 'CORRELACAO_PENDENTE' then
      return 'reprocessamento_indisponivel';
    end if;
    item.tentativas_ciclo := 0;
  elsif item.processamento_status not in ('pendente', 'erro') or item.falha_definitiva
    or item.proxima_tentativa_at > agora then
    return 'indisponivel';
  end if;

  if item.tipo = 'status' then
    if item.ocorrido_at is null then
      codigo := 'TIMESTAMP_AUSENTE';
      definitiva := true;
    else
      select t.* into tentativa
      from public.mensageria_tentativas t
      join public.mensageria_mensagens m on m.id = t.mensagem_id
      join public.mensageria_eventos e on e.id = m.evento_id
      where t.meta_waba_id = p_waba and t.meta_phone_number_id = p_phone
        and t.codigo_externo = item.mensagem_externa_id and t.status = 'enviada'
        and e.empresa_id is not null and e.unidade_id is not null
      for share of t;

      if not found then
        codigo := 'CORRELACAO_PENDENTE';
        definitiva := item.tentativas_ciclo + 1 >= 5;
      else
        select * into strict mensagem from public.mensageria_mensagens
        where id = tentativa.mensagem_id for update;
        ordem := case item.status_meta when 'sent' then 1 when 'delivered' then 2 when 'read' then 3 else 0 end;
        ordem_atual := case mensagem.status_meta when 'sent' then 1 when 'delivered' then 2 when 'read' then 3 else 0 end;
        if mensagem.status_meta is null
          or (item.status_meta = 'failed' and ordem_atual < 2 and item.ocorrido_at >= mensagem.status_meta_at)
          or (item.status_meta <> 'failed' and (
            (mensagem.status_meta = 'failed' and (ordem >= 2 or item.ocorrido_at >= mensagem.status_meta_at))
            or (mensagem.status_meta <> 'failed' and ordem > ordem_atual)
          )) then
          update public.mensageria_mensagens
          set status_meta = item.status_meta, status_meta_at = item.ocorrido_at, updated_at = agora
          where id = mensagem.id;
        end if;
      end if;
    end if;
  elsif item.tipo_mensagem is distinct from 'text' then
    -- Preserva cliques e demais eventos para a etapa que implementará o roteamento comercial.
    return 'tipo_inbound_pendente';
  end if;

  if codigo is not null then
    estado := case when definitiva then 'falha_definitiva' else 'retry' end;
  end if;
  update public.mensageria_webhook_itens_meta
  set processamento_status = case when codigo is null then 'processado' else 'erro' end,
    processado_at = case when codigo is null then agora end,
    proxima_tentativa_at = case when codigo is not null and not definitiva
      then agora + make_interval(secs => 60 * power(2, item.tentativas_ciclo)) end,
    erro_codigo = codigo,
    falha_definitiva = definitiva,
    tentativas_processamento = item.tentativas_processamento + 1,
    tentativas_ciclo = item.tentativas_ciclo + 1,
    tentativa_id = tentativa.id,
    mensagem_id = tentativa.mensagem_id,
    updated_at = agora,
    historico_processamento = item.historico_processamento || jsonb_build_array(
      jsonb_build_object('em', agora, 'resultado', estado, 'codigo', codigo, 'reprocessamento', p_reprocessar)
    )
  where id = item.id;
  return estado;
end;
$$;

create function public.mensageria_metricas_webhook_producao()
returns table(tipo text, estado text, falha_final boolean, quantidade bigint)
language sql stable security invoker set search_path = ''
as $$
  select tipo, processamento_status, falha_definitiva, count(*)
  from public.mensageria_webhook_itens_meta group by 1,2,3
$$;

revoke all on function public.mensageria_consumir_webhook_producao(uuid,text,text,boolean),
  public.mensageria_metricas_webhook_producao() from public, anon, authenticated;
grant execute on function public.mensageria_consumir_webhook_producao(uuid,text,text,boolean),
  public.mensageria_metricas_webhook_producao() to service_role;

commit;
