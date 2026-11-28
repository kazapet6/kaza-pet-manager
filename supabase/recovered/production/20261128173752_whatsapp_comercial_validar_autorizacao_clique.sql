CREATE OR REPLACE FUNCTION public.mensageria_processar_cliques_producao(p_empresa uuid, p_unidade uuid, p_waba text, p_phone text, p_operador uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO ''
 SET lock_timeout TO '2s'
 SET statement_timeout TO '8s'
AS $function$
declare
  r record; convite record; a record; dados jsonb; mensagem_entrada jsonb;
  resultado text; total integer := 0; instante timestamptz;
begin
  if not exists(select 1 from mensageria_interna.acessos_unidades
    where empresa_id=p_empresa and unidade_id=p_unidade and usuario_id=p_operador) then
    raise exception using errcode='42501',message='OPERADOR_FORA_DO_ESCOPO';
  end if;
  for r in
    select i.id,i.mensagem_externa_id,i.ocorrido_at,entrada.msg,entrada.entrega_comprovada
    from public.mensageria_webhook_itens_meta i
    join public.mensageria_webhooks_meta w on w.id=i.webhook_id
    cross join lateral (
      select msg, exists (
        select 1 from public.mensageria_webhooks_meta entrega
        cross join lateral jsonb_array_elements(case when jsonb_typeof(entrega.payload->'entry')='array' then entrega.payload->'entry' else '[]'::jsonb end) ee
        cross join lateral jsonb_array_elements(case when jsonb_typeof(ee->'changes')='array' then ee->'changes' else '[]'::jsonb end) em
        cross join lateral jsonb_array_elements(case when jsonb_typeof(em#>'{value,statuses}')='array' then em#>'{value,statuses}' else '[]'::jsonb end) es
        where entrega.assinatura_validada_at is not null
          and ee->>'id'=p_waba and em->>'field'='messages'
          and em#>>'{value,metadata,phone_number_id}'=p_phone
          and es->>'id'=msg#>>'{context,id}'
          and es->>'recipient_id'=msg->>'from'
          and es->>'status' in ('delivered','read')
      ) as entrega_comprovada
      from jsonb_array_elements(case when jsonb_typeof(w.payload->'entry')='array' then w.payload->'entry' else '[]'::jsonb end) ent
      cross join lateral jsonb_array_elements(case when jsonb_typeof(ent->'changes')='array' then ent->'changes' else '[]'::jsonb end) mud
      cross join lateral jsonb_array_elements(case when jsonb_typeof(mud#>'{value,messages}')='array'
        then mud#>'{value,messages}' else '[]'::jsonb end) msg
      where ent->>'id'=p_waba and mud->>'field'='messages'
        and mud#>>'{value,metadata,phone_number_id}'=p_phone and msg->>'id'=i.mensagem_externa_id
      limit 1
    ) entrada
    where i.processamento_status='pendente'
      and (i.proxima_tentativa_at is null or i.proxima_tentativa_at<=clock_timestamp())
      and i.tipo='mensagem_inbound' and i.tipo_mensagem in ('button','interactive')
      and w.assinatura_validada_at is not null
      and exists(select 1 from public.mensageria_destinatarios d
        join mensageria_interna.clientes_unidades u on u.cliente_id=d.cliente_id
        where u.empresa_id=p_empresa and u.unidade_id=p_unidade and d.ativo and d.consentimento
          and (regexp_replace(d.telefone,'^[+]','')=entrada.msg->>'from'
            or (entrada.entrega_comprovada
              and regexp_replace(d.telefone,'^[+]?(55[1-9][0-9])9([0-9]{8})$','\1\2')=entrada.msg->>'from')))
    order by i.created_at,i.id for update of i skip locked limit 10
  loop
    resultado := 'CLIQUE_INVALIDO';
    mensagem_entrada := r.msg;
    select cv.*,e.atendimento_id,e.cliente_id,m.whatsapp_envio->>'to' destino,t.finalizado_at
    into convite from public.mensageria_whatsapp_convites_producao cv
    join public.mensageria_mensagens m on m.id=cv.mensagem_id
    join public.mensageria_eventos e on e.id=m.evento_id
    join public.mensageria_tentativas t on t.mensagem_id=m.id and t.status='enviada'
      and t.meta_waba_id=p_waba and t.meta_phone_number_id=p_phone
      and t.codigo_externo=mensagem_entrada#>>'{context,id}'
    where e.empresa_id=p_empresa and e.unidade_id=p_unidade
      and exists(select 1 from public.mensageria_destinatarios dest
        where dest.id=m.destinatario_id and dest.cliente_id=e.cliente_id
          and dest.ativo and dest.consentimento and substring(dest.telefone from 2)=m.whatsapp_envio->>'to'
          and (not exists(select 1 from mensageria_interna.whatsapp_comercial_config cfg where (cfg.empresa_id,cfg.unidade_id)=(p_empresa,p_unidade) and cfg.ativo)
               or mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa,p_unidade,dest.id,m.created_at)))
      and cv.confirmar_hash=sha256(convert_to(coalesce(mensagem_entrada#>>'{button,payload}',
        mensagem_entrada#>>'{interactive,button_reply,id}'),'UTF8'))
    for update of cv;
    instante := clock_timestamp();
    if found and convite.clique_id is null and (convite.destino=mensagem_entrada->>'from'
      or (r.entrega_comprovada and regexp_replace(convite.destino,'^(55[1-9][0-9])9([0-9]{8})$','\1\2')=mensagem_entrada->>'from'))
      and r.ocorrido_at between convite.finalizado_at - interval '1 minute' and instante + interval '1 minute'
      and instante < convite.inicio_snapshot and r.ocorrido_at < convite.inicio_snapshot then
      perform pg_advisory_xact_lock(hashtextextended('atendimento:status:'||convite.atendimento_id::text,0));
      select at.id into a from public.atendimentos at
      join public.grupos_agendamento g on g.id=at.grupo_agendamento_id and g.cliente_id=convite.cliente_id
      join mensageria_interna.clientes_unidades u on u.cliente_id=g.cliente_id and u.empresa_id=p_empresa and u.unidade_id=p_unidade
      where at.id=convite.atendimento_id and at.status='agendado'
        and at.inicio_planejado=convite.inicio_snapshot and g.horario_chegada_comprometido=convite.chegada_snapshot
      for update of at for share of g;
      if found then
        dados := public.alterar_status_atendimento_com_creditos(jsonb_build_object(
          'atendimentoId',a.id,'usuarioId',p_operador,'statusEsperado','agendado','novoStatus','confirmado'));
        if dados->>'status'='atualizado' and dados->>'statusAtual'='confirmado' then
          update public.mensageria_whatsapp_convites_producao set clique_id=r.id,confirmado_em=instante
          where mensagem_id=convite.mensagem_id;
          resultado := 'CONFIRMADO_WHATSAPP';
          perform public.mensageria_enfileirar_agradecimento_producao(
            convite.mensagem_id,r.mensagem_externa_id,least(r.ocorrido_at,instante));
        end if;
      end if;
    end if;
    -- Um clique sem convite pode chegar antes do registro do WAMID. Aguarda uma janela curta.
    if convite.mensagem_id is null and r.ocorrido_at > instante - interval '5 minutes' then
      update public.mensageria_webhook_itens_meta set updated_at=instante,
        proxima_tentativa_at=instante + interval '15 seconds' where id=r.id;
    else
      update public.mensageria_webhook_itens_meta set
        processamento_status=case when resultado='CONFIRMADO_WHATSAPP' then 'processado' else 'ignorado' end,
        processado_at=instante,updated_at=instante,proxima_tentativa_at=null,
        erro_codigo=case when resultado='CLIQUE_INVALIDO' then resultado end,
        historico_processamento=historico_processamento || jsonb_build_array(jsonb_build_object('em',instante,'resultado',resultado))
      where id=r.id;
      total := total + 1;
    end if;
  end loop;
  return total;
end;
$function$;
