begin;
create table mensageria_interna.whatsapp_outbox_config(
 empresa_id uuid not null, unidade_id uuid not null,
 modo text not null default 'desativado' check(modo in ('desativado','piloto','comercial')),
 cliente_teste text references public.clientes(id),
 inicio_em timestamptz not null default clock_timestamp(), expira_em timestamptz,
 primary key(empresa_id,unidade_id),
 check(modo<>'piloto' or (cliente_teste is not null and expira_em is not null)),
 check(modo<>'comercial' or cliente_teste is null)
);
alter table mensageria_interna.whatsapp_outbox_config enable row level security;
revoke all on mensageria_interna.whatsapp_outbox_config from public,anon,authenticated,service_role;
insert into mensageria_interna.whatsapp_outbox_config(empresa_id,unidade_id) select empresa_id,unidade_id from mensageria_interna.whatsapp_comercial_config;
create function mensageria_interna.whatsapp_outbox_liberada(p_empresa uuid,p_unidade uuid,p_snapshot jsonb,p_ocorrido timestamptz)
returns boolean language sql stable security invoker set search_path='' as $$
 select exists(select 1 from mensageria_interna.whatsapp_outbox_config c
 join public.atendimentos a on a.id::text=p_snapshot->>'atendimento_id'
 join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
 where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade) and p_ocorrido>=c.inicio_em
 and (c.modo='comercial' or (c.modo='piloto' and c.expira_em>clock_timestamp() and c.cliente_teste=g.cliente_id)))
$$;
revoke all on function mensageria_interna.whatsapp_outbox_liberada(uuid,uuid,jsonb,timestamptz) from public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_outbox_transicao(p_empresa uuid, p_unidade uuid, p_waba text, p_phone text, p_acao text, p_reserva uuid, p_wamid text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '2s'
 SET statement_timeout TO '8s'
AS $function$
declare
  e mensageria_interna.whatsapp_outbox_eventos;
  r mensageria_interna.whatsapp_regras_evento;
  t mensageria_interna.whatsapp_outbox_tentativas;
  agora timestamptz:=clock_timestamp();
  instante_local time:=(agora at time zone 'America/Sao_Paulo')::time;
  estado_novo text; registros integer:=0; destino text; dados jsonb; s record;
begin
  if p_waba is null or p_waba !~ '^[0-9]{5,32}$' or p_phone is null or p_phone !~ '^[0-9]{5,32}$' then
    raise exception using errcode='22023',message='CONTA_META_INVALIDA';
  end if;
  if p_acao='recuperar' then
    for e in
      select q.* from mensageria_interna.whatsapp_outbox_eventos q
      where (q.empresa_id,q.unidade_id)=(p_empresa,p_unidade) and q.estado in ('reservada','despachando')
        and q.reserva_ate<=agora order by q.reserva_ate,q.id for update skip locked limit 50
    loop
      estado_novo:=case when e.estado='despachando' then 'incerta' when e.tentativas<3 then 'pendente' else 'falhou' end;
      update mensageria_interna.whatsapp_outbox_tentativas a set
        estado=case when e.estado='despachando' then 'incerta' else 'interrompida' end,atualizada_em=agora
      where a.reserva=e.reserva;
      update mensageria_interna.whatsapp_outbox_eventos q
      set estado=estado_novo,reserva_ate=null,reserva=case when estado_novo='incerta' then e.reserva end
      where q.id=e.id;
      registros:=registros+1;
    end loop;
    return to_jsonb(registros);
  elsif p_acao='reconciliar' then
    for e in
      select q.* from mensageria_interna.whatsapp_outbox_eventos q
      join mensageria_interna.whatsapp_outbox_tentativas a on a.reserva=q.reserva
      where (q.empresa_id,q.unidade_id)=(p_empresa,p_unidade) and (a.waba,a.phone)=(p_waba,p_phone)
        and q.estado in ('incerta','aceita','entregue') and a.despachada_em>=agora-interval '7 days'
      order by a.atualizada_em,a.reserva for update of q skip locked limit 25
    loop
      select * into t from mensageria_interna.whatsapp_outbox_tentativas a where a.reserva=e.reserva;
      select min(i.mensagem_externa_id) as wamid, max(case i.status_meta
          when 'read' then 4 when 'delivered' then 3 when 'failed' then 2 when 'sent' then 1 end) as nivel
        into s
      from public.mensageria_webhook_itens_meta i
      join public.mensageria_webhooks_meta w on w.id=i.webhook_id and w.assinatura_validada_at is not null
      cross join lateral jsonb_path_query(w.payload,'$.entry[*]') entrada
      cross join lateral jsonb_path_query(entrada,'$.changes[*].value') v
      cross join lateral jsonb_path_query(v,'$.statuses[*]') st
      where i.tipo='status' and i.ocorrido_at>=t.despachada_em-interval '1 minute'
        and length(i.mensagem_externa_id) between 10 and 506 and i.mensagem_externa_id ~ '^wamid[.][!-~]+$'
        and entrada->>'id'=p_waba and v->'metadata'->>'phone_number_id'=p_phone
        and st->>'id'=i.mensagem_externa_id and st->>'status'=i.status_meta
        and st->>'biz_opaque_callback_data'='kaza-evento:'||t.reserva::text
        and t.recebedor_hash=sha256(convert_to(st->>'recipient_id','UTF8'))
        and (t.wamid is null or t.wamid=i.mensagem_externa_id)
      having count(distinct i.mensagem_externa_id)=1;
      if s.nivel is not null then
        estado_novo:=case s.nivel when 4 then 'lida' when 3 then 'entregue'
          when 2 then 'falhou' else 'aceita' end;
        if e.estado<>'entregue' or estado_novo='lida' then
          if e.estado<>estado_novo then
            update mensageria_interna.whatsapp_outbox_tentativas a
              set estado=estado_novo,wamid=s.wamid,atualizada_em=agora where a.reserva=e.reserva;
            update mensageria_interna.whatsapp_outbox_eventos q set estado=estado_novo where q.id=e.id;
            registros:=registros+1;
          end if;
        end if;
      end if;
      update mensageria_interna.whatsapp_outbox_tentativas a set atualizada_em=agora where a.reserva=e.reserva;
    end loop;
    return to_jsonb(registros);
  elsif p_acao='reservar' then
    select q.* into e
    from mensageria_interna.whatsapp_outbox_eventos q
    join mensageria_interna.whatsapp_regras_evento re using (empresa_id,unidade_id,evento_codigo)
    where (q.empresa_id,q.unidade_id)=(p_empresa,p_unidade) and q.estado='pendente'
      and q.evento_codigo in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO')
      and q.invalidado_em is null and q.disponivel_em<=agora and q.tentativas<3
      and mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,q.snapshot,q.ocorrido_em)
      and q.ocorrido_em>=re.lote_ativo_desde and re.validada_em<=re.lote_ativo_desde
      and re.meta_template_id is not null and re.modelo_rascunho_id is not null
      and instante_local>=re.janela_inicio and instante_local<re.janela_fim
      and q.registrado_em>=agora-interval '24 hours'
    order by q.disponivel_em,q.id for update of q skip locked limit 1;
    if not found then return null; end if;
    update mensageria_interna.whatsapp_outbox_eventos q set estado='reservada',
      reserva=gen_random_uuid(),reserva_ate=agora+interval '2 minutes',tentativas=q.tentativas+1
    where q.id=e.id returning * into e;
    insert into mensageria_interna.whatsapp_outbox_tentativas(reserva,evento_id,numero,estado,waba,phone)
    values(e.reserva,e.id,e.tentativas,'reservada',p_waba,p_phone);
    return jsonb_build_object('reserva',e.reserva);
  end if;

  select q.* into e from mensageria_interna.whatsapp_outbox_eventos q
  join mensageria_interna.whatsapp_outbox_tentativas a on a.reserva=q.reserva
  where (q.empresa_id,q.unidade_id)=(p_empresa,p_unidade) and q.reserva=p_reserva and (a.waba,a.phone)=(p_waba,p_phone)
  for update of q;
  if not found then return null; end if;
  if p_acao in ('preparar','autorizar') and e.estado='reservada' and e.reserva_ate>agora then
    select re.* into r from mensageria_interna.whatsapp_regras_evento re
    where (re.empresa_id,re.unidade_id,re.evento_codigo)=(p_empresa,p_unidade,e.evento_codigo);
    if mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,e.snapshot,e.ocorrido_em) and e.invalidado_em is null and e.ocorrido_em>=r.lote_ativo_desde and r.validada_em<=r.lote_ativo_desde
      and instante_local>=r.janela_inicio and instante_local<r.janela_fim
      and e.registrado_em>=agora-interval '24 hours' and r.meta_template_id is not null
      and r.modelo_rascunho_id is not null then
      select d.telefone,e.snapshot||jsonb_build_object('NOME_TUTOR',c.nome,'NOME_PET',coalesce(a.pet_nome_snapshot,p.nome),
        'NOME_EMPRESA',emp.nome)
      into destino,dados
      from public.atendimentos a join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
      join public.clientes c on c.id=g.cliente_id
      join public.pets p on p.id=a.pet_id and p.cliente_id=c.id
      join mensageria_interna.empresas emp on emp.id=p_empresa
      join public.mensageria_destinatarios d on d.cliente_id=c.id
      where a.id::text=e.snapshot->>'atendimento_id'
        and (e.evento_codigo='RESUMO_USO_PACOTE' and a.status='concluido'
          and exists(select 1 from public.contrato_creditos_contexto_044 x
            where x.atendimento_atual_id=a.id and x.ciclo_id::text=e.snapshot->>'ciclo_id'
              and x.servico_id=r.servico_banho_id and x.estado_comercial='consumido')
          or g.id::text=e.snapshot->>'grupo_id' and (
            e.evento_codigo='AGENDAMENTO_CANCELADO' and a.status='cancelado'
            or e.evento_codigo='COMPROVANTE_AGENDAMENTO' and g.modalidade='normal' and a.status in ('agendado','confirmado')
            or e.evento_codigo='COMPROVANTE_AGENDAMENTO_TAXIDOG' and g.modalidade='taxidog' and a.status in ('agendado','confirmado')
            or e.evento_codigo='AGENDAMENTO_REMARCADO' and a.status in ('agendado','confirmado')))
        and d.telefone ~ '^[+]55[1-9][0-9]([2-9][0-9]{7}|9[0-9]{8})$'
        and mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa,p_unidade,d.id,e.ocorrido_em);
    end if;
    if destino is not null then
      -- A autorização verifica o mesmo payload lido antes da consulta à Meta.
      dados:=jsonb_build_object('reserva',e.reserva,'to',substring(destino from 2),'snapshot',dados,
        'id',r.meta_template_id,'nome',r.meta_nome,'idioma',r.meta_idioma,'corpo',r.meta_corpo,'tags',r.tags_parametros);
      if p_acao='autorizar' then
        if p_wamid is distinct from encode(sha256(convert_to(dados::text,'UTF8')),'hex') then return null; end if;
        update mensageria_interna.whatsapp_outbox_eventos q set estado='despachando',reserva_ate=agora+interval '2 minutes'
          where q.id=e.id;
        update mensageria_interna.whatsapp_outbox_tentativas a set estado='despachando',despachada_em=agora,
          recebedor_hash=sha256(convert_to(substring(destino from 2),'UTF8')),atualizada_em=agora where a.reserva=e.reserva;
      end if;
      return dados||jsonb_build_object('prova',encode(sha256(convert_to(dados::text,'UTF8')),'hex'));
    end if;
    estado_novo:='bloqueada';
  elsif p_acao='bloquear' and e.estado='reservada' then
    estado_novo:='bloqueada';
  elsif p_acao='liberar' and e.estado='reservada' then
    estado_novo:=case when e.tentativas<3 then 'pendente' else 'falhou' end;
  elsif e.estado='despachando' and p_acao in ('aceita','incerta','recusada','limitada') then
    estado_novo:=case when p_acao='aceita' and length(p_wamid) between 10 and 506 and p_wamid ~ '^wamid[.][!-~]+$' then 'aceita'
      when p_acao in ('incerta','aceita') then 'incerta'
      when p_acao='limitada' and e.tentativas<3 then 'pendente' else 'falhou' end;
  else
    return null;
  end if;
  update mensageria_interna.whatsapp_outbox_tentativas a set
    estado=case when p_acao='limitada' then 'limitada' when p_acao='liberar' then 'liberada' else estado_novo end,
    wamid=case when estado_novo='aceita' then p_wamid end,atualizada_em=agora where a.reserva=e.reserva;
  update mensageria_interna.whatsapp_outbox_eventos q
    set estado=estado_novo,reserva=case when estado_novo in ('aceita','incerta','falhou') then e.reserva end,
      reserva_ate=null,disponivel_em=case when estado_novo='pendente'
        then agora+make_interval(mins=>e.tentativas*2) else e.disponivel_em end
  where q.id=e.id;
  return null;
end;
$function$
;
commit;