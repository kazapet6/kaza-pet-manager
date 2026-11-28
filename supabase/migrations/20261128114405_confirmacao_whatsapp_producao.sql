begin;

create table public.mensageria_whatsapp_convites_producao (
  mensagem_id uuid primary key references public.mensageria_mensagens(id),
  confirmar_hash bytea not null unique,
  confirmar_token text not null,
  remarcar_token text not null,
  inicio_snapshot timestamptz not null,
  chegada_snapshot timestamptz not null,
  clique_id uuid unique references public.mensageria_webhook_itens_meta(id),
  confirmado_em timestamptz
);
alter table public.mensageria_whatsapp_convites_producao enable row level security;
revoke all on public.mensageria_whatsapp_convites_producao from public,anon,authenticated,service_role;
grant select,insert,update on public.mensageria_whatsapp_convites_producao to service_role;

create table public.mensageria_whatsapp_horarios_producao (
  empresa_id uuid not null,
  unidade_id uuid not null,
  ativo boolean not null default false,
  modo text not null check (modo in ('antecedencia','vespera','mesmo_dia')),
  antecedencia_minutos integer not null default 120 check (antecedencia_minutos between 15 and 10080),
  hora_local time not null default '09:00',
  inicio_permitido time not null default '08:00',
  fim_permitido time not null default '20:00',
  primary key (empresa_id,unidade_id),
  check (inicio_permitido<fim_permitido and hora_local between inicio_permitido and fim_permitido)
);
alter table public.mensageria_whatsapp_horarios_producao enable row level security;
revoke all on public.mensageria_whatsapp_horarios_producao from public,anon,authenticated,service_role;
grant select,insert,update on public.mensageria_whatsapp_horarios_producao to service_role;

create function public.mensageria_preparar_convite_producao(
  p_empresa uuid,p_unidade uuid,p_waba text,p_phone text,p_destino text
) returns boolean
language plpgsql security invoker set search_path = '' set lock_timeout = '2s'
as $$
declare r record; token text := 'KPAG1_' || gen_random_uuid()::text;
begin
  with obsoletas as (
    select m.id
    from public.mensageria_mensagens m
    join public.mensageria_whatsapp_convites_producao cv on cv.mensagem_id=m.id
    join public.mensageria_eventos e on e.id=m.evento_id
    join public.atendimentos at on at.id=e.atendimento_id
    join public.grupos_agendamento g on g.id=at.grupo_agendamento_id
    where e.empresa_id=p_empresa and e.unidade_id=p_unidade and m.status='pendente'
      and (at.status<>'agendado' or at.inicio_planejado is distinct from cv.inicio_snapshot
        or g.horario_chegada_comprometido is distinct from cv.chegada_snapshot
        or cv.chegada_snapshot<=clock_timestamp())
    order by m.id for update of m skip locked limit 20
  )
  update public.mensageria_mensagens m set status='cancelada',whatsapp_disponivel_em=null,updated_at=clock_timestamp()
  from obsoletas o where o.id=m.id;
  select m.id, a.inicio_planejado, g.horario_chegada_comprometido, c.nome tutor, p.nome pet, coalesce(janela.dia,clock_timestamp()) disponivel_em
  into r
  from public.mensageria_mensagens m
  join public.mensageria_eventos e on e.id=m.evento_id
  join public.atendimentos a on a.id=e.atendimento_id and a.pet_id=e.pet_id
  join public.grupos_agendamento g on g.id=a.grupo_agendamento_id and g.cliente_id=e.cliente_id
  join public.clientes c on c.id=e.cliente_id
  join public.pets p on p.id=a.pet_id and p.cliente_id=c.id
  join mensageria_interna.clientes_unidades u on u.cliente_id=c.id and u.empresa_id=p_empresa and u.unidade_id=p_unidade
  join public.mensageria_destinatarios d on d.id=m.destinatario_id and d.cliente_id=c.id
  left join public.mensageria_whatsapp_horarios_producao pol on pol.empresa_id=p_empresa and pol.unidade_id=p_unidade
  cross join lateral (
    select case pol.modo
      when 'antecedencia' then g.horario_chegada_comprometido-make_interval(mins=>pol.antecedencia_minutos)
      when 'vespera' then ((((g.horario_chegada_comprometido at time zone 'America/Sao_Paulo')::date-1)+pol.hora_local) at time zone 'America/Sao_Paulo')
      when 'mesmo_dia' then (((g.horario_chegada_comprometido at time zone 'America/Sao_Paulo')::date+pol.hora_local) at time zone 'America/Sao_Paulo')
    end dia
  ) janela
  where (pol.empresa_id is null or (pol.ativo and janela.dia < g.horario_chegada_comprometido
    and (janela.dia at time zone 'America/Sao_Paulo')::time >= pol.inicio_permitido
    and (janela.dia at time zone 'America/Sao_Paulo')::time < pol.fim_permitido))
    and e.empresa_id=p_empresa and e.unidade_id=p_unidade and e.evento_codigo='NOVO_AGENDAMENTO'
    and m.status='pendente' and m.whatsapp_envio is null and a.status='agendado'
    and a.inicio_planejado>clock_timestamp() and g.horario_chegada_comprometido>clock_timestamp()
    and d.ativo and d.consentimento and regexp_replace(d.telefone,'^\+','')=p_destino
  order by m.created_at,m.id for update of m skip locked limit 1;
  if not found then return false; end if;
  insert into public.mensageria_whatsapp_convites_producao(mensagem_id,confirmar_hash,confirmar_token,remarcar_token,inicio_snapshot,chegada_snapshot)
    values(r.id,sha256(convert_to(token,'UTF8')),token,'KPAG1_'||gen_random_uuid()::text,r.inicio_planejado,r.horario_chegada_comprometido);
  update public.mensageria_mensagens set whatsapp_disponivel_em=r.disponivel_em,
    whatsapp_envio=jsonb_build_object('kind','confirmacao','to',p_destino,'waba',p_waba,'phone',p_phone,
      'valores',jsonb_build_object('tutor',r.tutor,'pet',r.pet,
        'data',to_char(r.horario_chegada_comprometido at time zone 'America/Sao_Paulo','DD/MM/YYYY'),
        'hora',to_char(r.horario_chegada_comprometido at time zone 'America/Sao_Paulo','HH24:MI')))
  where id=r.id;
  return true;
end;
$$;

create function public.mensageria_tokens_convite_producao(p_empresa uuid,p_unidade uuid,p_reserva uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('confirmar',cv.confirmar_token,'remarcar',cv.remarcar_token)
  from public.mensageria_whatsapp_convites_producao cv
  join public.mensageria_mensagens m on m.id=cv.mensagem_id and m.status='processando'
  join public.mensageria_eventos e on e.id=m.evento_id
  join public.mensageria_tentativas t on t.mensagem_id=m.id and t.whatsapp_reserva=p_reserva and t.status='iniciada'
  join public.atendimentos a on a.id=e.atendimento_id
  join public.grupos_agendamento g on g.id=a.grupo_agendamento_id and g.cliente_id=e.cliente_id
  where e.empresa_id=p_empresa and e.unidade_id=p_unidade and a.status='agendado'
    and a.inicio_planejado=cv.inicio_snapshot and a.inicio_planejado>clock_timestamp()
    and g.horario_chegada_comprometido=cv.chegada_snapshot and cv.chegada_snapshot>clock_timestamp()
    and not exists(select 1 from public.mensageria_whatsapp_horarios_producao pol
      where pol.empresa_id=p_empresa and pol.unidade_id=p_unidade and (not pol.ativo
        or (clock_timestamp() at time zone 'America/Sao_Paulo')::time < pol.inicio_permitido
        or (clock_timestamp() at time zone 'America/Sao_Paulo')::time >= pol.fim_permitido))
$$;

create function public.mensageria_enfileirar_agradecimento_producao(p_origem uuid,p_clique text,p_em timestamptz)
returns void language sql security invoker set search_path = '' as $$
  with contexto as (
    select m.destinatario_id,m.whatsapp_envio,e.*,r.id regra_agradecimento,v.id versao_agradecimento,render.texto,i.ocorrido_at
    from public.mensageria_mensagens m
    join public.mensageria_eventos e on e.id=m.evento_id
    join public.mensageria_whatsapp_convites_producao cv on cv.mensagem_id=m.id and cv.confirmado_em is not null
    join public.mensageria_webhook_itens_meta i on i.id=cv.clique_id and i.mensagem_externa_id=p_clique
    join public.mensageria_webhooks_meta w on w.id=i.webhook_id and w.assinatura_validada_at is not null
    join public.mensageria_regras r on r.evento_codigo='AGENDAMENTO_CONFIRMADO_WHATSAPP' and r.ativo
    join public.mensageria_modelo_versoes v on v.id=r.modelo_versao_id and v.estado='publicada'
    join public.mensageria_modelos mo on mo.id=v.modelo_id and mo.ativo
    join public.clientes cli on cli.id=e.cliente_id
    join public.pets pet on pet.id=e.pet_id and pet.cliente_id=cli.id
    join mensageria_interna.empresas empresa on empresa.id=e.empresa_id
    cross join lateral (
      select replace(replace(replace(replace(replace(
        regexp_replace(v.texto, '\{\{([A-Z][A-Z_0-9]*)\}\}', '{\1}', 'g'),
        '{NOME_TUTOR}',cli.nome),'{NOME_PET}',pet.nome),'{NOME_EMPRESA}',empresa.nome),
        '{DATA_AGENDAMENTO}',to_char(cv.chegada_snapshot at time zone 'America/Sao_Paulo','DD/MM/YYYY')),
        '{HORARIO_AGENDAMENTO}',to_char(cv.chegada_snapshot at time zone 'America/Sao_Paulo','HH24:MI')) texto
    ) render
    where m.id=p_origem and length(btrim(render.texto)) between 1 and 4096
      and render.texto !~ '\{[A-Z][A-Z_0-9]*\}'
    order by r.id limit 1
  ), evento as (
    insert into public.mensageria_eventos
      (evento_codigo,chave_ocorrencia,cliente_id,pet_id,atendimento_id,contrato_id,empresa_id,unidade_id)
    select 'AGENDAMENTO_CONFIRMADO_WHATSAPP','whatsapp:'||p_origem,cliente_id,pet_id,atendimento_id,contrato_id,empresa_id,unidade_id
    from contexto on conflict do nothing returning id
  )
  insert into public.mensageria_mensagens
    (evento_id,regra_id,destinatario_id,modelo_versao_id,chave_comunicacao,status,texto_resolvido,whatsapp_envio,whatsapp_disponivel_em)
  select ev.id,c.regra_agradecimento,c.destinatario_id,c.versao_agradecimento,'whatsapp:agradecimento:'||p_origem,
    'pendente',c.texto,jsonb_build_object('kind','agradecimento','to',c.whatsapp_envio->>'to',
      'waba',c.whatsapp_envio->>'waba','phone',c.whatsapp_envio->>'phone',
      'texto',c.texto,'contexto',p_clique,'expira',least(p_em,c.ocorrido_at)+interval '24 hours'),clock_timestamp()
  from contexto c cross join evento ev on conflict do nothing
$$;

revoke all on function public.mensageria_tokens_convite_producao(uuid,uuid,uuid),
  public.mensageria_enfileirar_agradecimento_producao(uuid,text,timestamptz) from public,anon,authenticated;
grant execute on function public.mensageria_tokens_convite_producao(uuid,uuid,uuid),
  public.mensageria_enfileirar_agradecimento_producao(uuid,text,timestamptz) to service_role;

create function public.mensageria_processar_cliques_producao(
  p_empresa uuid,p_unidade uuid,p_waba text,p_phone text,p_operador uuid
) returns integer
language plpgsql security invoker set search_path = '' set lock_timeout = '2s' set statement_timeout = '8s'
as $$
declare
  r record; convite record; a record; dados jsonb; mensagem_entrada jsonb;
  resultado text; total integer := 0; instante timestamptz;
begin
  if not exists(select 1 from mensageria_interna.acessos_unidades
    where empresa_id=p_empresa and unidade_id=p_unidade and usuario_id=p_operador) then
    raise exception using errcode='42501',message='OPERADOR_FORA_DO_ESCOPO';
  end if;
  for r in
    select i.id,i.mensagem_externa_id,i.ocorrido_at,entrada.msg
    from public.mensageria_webhook_itens_meta i
    join public.mensageria_webhooks_meta w on w.id=i.webhook_id
    cross join lateral (
      select msg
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
        where u.empresa_id=p_empresa and u.unidade_id=p_unidade
          and regexp_replace(d.telefone,'^\+','')=entrada.msg->>'from')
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
      and cv.confirmar_hash=sha256(convert_to(coalesce(mensagem_entrada#>>'{button,payload}',
        mensagem_entrada#>>'{interactive,button_reply,id}'),'UTF8'))
    for update of cv;
    instante := clock_timestamp();
    if found and convite.clique_id is null and convite.destino=mensagem_entrada->>'from'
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
$$;

revoke all on function public.mensageria_preparar_convite_producao(uuid,uuid,text,text,text),
  public.mensageria_processar_cliques_producao(uuid,uuid,text,text,uuid) from public,anon,authenticated;
grant execute on function public.mensageria_preparar_convite_producao(uuid,uuid,text,text,text),
  public.mensageria_processar_cliques_producao(uuid,uuid,text,text,uuid) to service_role;

commit;
