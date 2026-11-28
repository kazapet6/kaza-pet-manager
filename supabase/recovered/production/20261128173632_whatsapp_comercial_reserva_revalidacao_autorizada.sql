create function public.mensageria_comercial_reservar(p_empresa uuid,p_unidade uuid,p_waba text,p_phone text)
returns jsonb language plpgsql security invoker set search_path='' set lock_timeout='2s' set statement_timeout='8s'
as $reserve$
declare m public.mensageria_mensagens%rowtype; t public.mensageria_tentativas%rowtype; chave uuid:=gen_random_uuid(); n integer;
begin
 if not exists(select 1 from mensageria_interna.whatsapp_comercial_config c where c.empresa_id=p_empresa and c.unidade_id=p_unidade and c.ativo)
 or p_waba is null or p_phone is null or p_waba !~ '^[0-9]{5,32}$' or p_phone !~ '^[0-9]{5,32}$' then return null; end if;
 select mm.* into m from public.mensageria_mensagens mm
 join public.mensageria_eventos e on e.id=mm.evento_id
 join public.mensageria_destinatarios d on d.id=mm.destinatario_id and d.cliente_id=e.cliente_id
 where e.empresa_id=p_empresa and e.unidade_id=p_unidade and mm.status='pendente'
 and mm.whatsapp_disponivel_em<=clock_timestamp()
 and mm.whatsapp_envio->>'waba'=p_waba and mm.whatsapp_envio->>'phone'=p_phone
 and mm.whatsapp_envio->>'to'=substring(d.telefone from 2)
 and mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa,p_unidade,d.id,mm.created_at)
 and not exists(select 1 from public.mensageria_preferencias p where p.destinatario_id=d.id and p.evento_codigo=e.evento_codigo and not p.permitido)
 and (
  (mm.whatsapp_envio->>'kind'='agradecimento' and e.evento_codigo='AGENDAMENTO_CONFIRMADO_WHATSAPP'
   and (mm.whatsapp_envio->>'expira')::timestamptz>clock_timestamp()+interval '15 seconds')
  or (mm.whatsapp_envio->>'kind'='confirmacao' and e.evento_codigo='NOVO_AGENDAMENTO'
   and exists(select 1 from public.mensageria_whatsapp_convites_producao cv
    join public.atendimentos a on a.id=e.atendimento_id
    join public.grupos_agendamento g on g.id=a.grupo_agendamento_id and g.cliente_id=e.cliente_id
    join mensageria_interna.whatsapp_comercial_config cfg on (cfg.empresa_id,cfg.unidade_id)=(p_empresa,p_unidade)
    where cv.mensagem_id=mm.id and cv.clique_id is null and a.status='agendado' and a.created_at>=cfg.inicio_operacao
      and a.inicio_planejado=cv.inicio_snapshot and g.horario_chegada_comprometido=cv.chegada_snapshot
      and cv.chegada_snapshot>clock_timestamp() and cv.inicio_snapshot>clock_timestamp())
   and not exists(select 1 from public.mensageria_whatsapp_horarios_producao pol
      where pol.empresa_id=p_empresa and pol.unidade_id=p_unidade and (not pol.ativo
        or (clock_timestamp() at time zone 'America/Sao_Paulo')::time<pol.inicio_permitido
        or (clock_timestamp() at time zone 'America/Sao_Paulo')::time>=pol.fim_permitido)))
 )
 order by case when mm.whatsapp_envio->>'kind'='agradecimento' then 0 else 1 end,mm.whatsapp_disponivel_em,mm.id
 for update of mm skip locked limit 1;
 if not found then return null; end if;
 select coalesce(max(numero),0)+1 into n from public.mensageria_tentativas where mensagem_id=m.id;
 insert into public.mensageria_tentativas(mensagem_id,numero,status,whatsapp_reserva) values(m.id,n,'iniciada',chave) returning * into t;
 update public.mensageria_mensagens set status='processando',updated_at=clock_timestamp() where id=m.id;
 return jsonb_build_object('reserva',chave,'envio',m.whatsapp_envio,'tentativa',t.numero);
end
$reserve$;
revoke all on function public.mensageria_comercial_reservar(uuid,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.mensageria_comercial_reservar(uuid,uuid,text,text) to service_role;

create function public.mensageria_comercial_revalidar(p_empresa uuid,p_unidade uuid,p_reserva uuid,p_waba text,p_phone text)
returns boolean language sql security invoker set search_path='' as $recheck$
 select exists(
 select 1 from public.mensageria_tentativas t
 join public.mensageria_mensagens m on m.id=t.mensagem_id and m.status='processando'
 join public.mensageria_eventos e on e.id=m.evento_id
 join public.mensageria_destinatarios d on d.id=m.destinatario_id and d.cliente_id=e.cliente_id
 where t.whatsapp_reserva=p_reserva and t.status='iniciada' and e.empresa_id=p_empresa and e.unidade_id=p_unidade
 and m.whatsapp_envio->>'waba'=p_waba and m.whatsapp_envio->>'phone'=p_phone and m.whatsapp_envio->>'to'=substring(d.telefone from 2)
 and mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa,p_unidade,d.id,m.created_at)
 and not exists(select 1 from public.mensageria_preferencias p where p.destinatario_id=d.id and p.evento_codigo=e.evento_codigo and not p.permitido)
 and ((m.whatsapp_envio->>'kind'='agradecimento' and e.evento_codigo='AGENDAMENTO_CONFIRMADO_WHATSAPP' and (m.whatsapp_envio->>'expira')::timestamptz>clock_timestamp()+interval '15 seconds')
 or (m.whatsapp_envio->>'kind'='confirmacao' and e.evento_codigo='NOVO_AGENDAMENTO' and public.mensageria_tokens_convite_producao(p_empresa,p_unidade,p_reserva) is not null))
 )
$recheck$;
revoke all on function public.mensageria_comercial_revalidar(uuid,uuid,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.mensageria_comercial_revalidar(uuid,uuid,uuid,text,text) to service_role;
