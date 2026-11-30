begin;
create function mensageria_interna.whatsapp_capturar_remarcacao_confirmada(p_chave uuid)
returns uuid language plpgsql set search_path='' as $$
declare r record;
begin
 select ar.*,a.status,a.grupo_agendamento_id grupo_atual,u.empresa_id,u.unidade_id into r
 from public.atendimento_remarcacoes ar join public.atendimentos a on a.id=ar.atendimento_id
 join public.grupos_agendamento g on g.id=a.grupo_agendamento_id join mensageria_interna.clientes_unidades u on u.cliente_id=g.cliente_id
 join mensageria_interna.whatsapp_regras_evento re using(empresa_id,unidade_id)
 where ar.chave_idempotencia=p_chave and ar.grupo_agendamento_id=a.grupo_agendamento_id and ar.data_operacional=g.data_operacional
 and ar.resposta->>'status'='remarcado' and a.status in ('agendado','confirmado') and re.evento_codigo='AGENDAMENTO_REMARCADO'
 and ar.created_at>=re.lote_ativo_desde
 and not exists(select 1 from public.atendimento_remarcacoes x where x.atendimento_id=ar.atendimento_id and (x.created_at,x.chave_idempotencia)>(ar.created_at,ar.chave_idempotencia));
 if not found then return null;end if;
 return mensageria_interna.whatsapp_registrar_evento(r.empresa_id,r.unidade_id,'AGENDAMENTO_REMARCADO',
 r.atendimento_id::text||':remarcacao:'||p_chave::text,r.created_at,
 mensageria_interna.whatsapp_snapshot_horarios_atendimento(r.atendimento_id)||jsonb_build_object('atendimento_id',r.atendimento_id,'grupo_id',r.grupo_atual));
end
$$;
revoke all on function mensageria_interna.whatsapp_capturar_remarcacao_confirmada(uuid) from public,anon,authenticated,service_role;
create function mensageria_interna.whatsapp_capturar_remarcacao_auditada()
returns trigger language plpgsql security definer set search_path='' set lock_timeout='1s' as $$
begin
 perform mensageria_interna.whatsapp_capturar_remarcacao_confirmada(new.chave_idempotencia);
 return null;
exception when others then raise log 'Mensageria falhou na captura de remarcacao. SQLSTATE %',sqlstate;return null;
end
$$;
revoke all on function mensageria_interna.whatsapp_capturar_remarcacao_auditada() from public,anon,authenticated,service_role;
create constraint trigger whatsapp_captura_remarcacao_auditada after insert on public.atendimento_remarcacoes deferrable initially deferred for each row execute function mensageria_interna.whatsapp_capturar_remarcacao_auditada();
-- Cutover: nenhuma remarcacao anterior ao piloto de 30/11 deve gerar nova confirmacao.
create function mensageria_interna.whatsapp_revisao_confirmacao(p_atendimento uuid)
returns text language sql stable set search_path='' as $$
 select 'atendimento:'||p_atendimento::text||coalesce((select ':remarcacao:'||ar.chave_idempotencia::text from public.atendimento_remarcacoes ar where ar.atendimento_id=p_atendimento and ar.created_at>='2026-11-30 13:07:02+00'::timestamptz order by ar.created_at desc,ar.chave_idempotencia desc limit 1),'')
$$;
create function mensageria_interna.whatsapp_origem_confirmacao(p_atendimento uuid,p_criacao timestamptz)
returns timestamptz language sql stable set search_path='' as $$
 select greatest(p_criacao, (select max(ar.created_at) from public.atendimento_remarcacoes ar where ar.atendimento_id=p_atendimento and ar.created_at>='2026-11-30 13:07:02+00'::timestamptz))
$$;
revoke all on function mensageria_interna.whatsapp_revisao_confirmacao(uuid),mensageria_interna.whatsapp_origem_confirmacao(uuid,timestamptz) from public,anon,authenticated;
grant execute on function mensageria_interna.whatsapp_revisao_confirmacao(uuid),mensageria_interna.whatsapp_origem_confirmacao(uuid,timestamptz) to service_role;
CREATE OR REPLACE FUNCTION mensageria_interna.enfileirar_confirmacao_agendamento(p_atendimento uuid, p_empresa uuid, p_unidade uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
declare
  v_elegivel record;
  v_evento_id uuid;
  v_ocorrencia text := mensageria_interna.whatsapp_revisao_confirmacao(p_atendimento);
begin
  select g.id grupo_id, g.cliente_id, g.modalidade, g.data_operacional,
    g.horario_chegada_comprometido, a.pet_id, d.id destinatario_id,
    r.id regra_id, r.modelo_versao_id
  into v_elegivel
  from public.atendimentos a
  join public.grupos_agendamento g on g.id = a.grupo_agendamento_id
  join public.pets p on p.id = a.pet_id and p.cliente_id = g.cliente_id
  join mensageria_interna.clientes_unidades cu on cu.cliente_id = g.cliente_id
  join mensageria_interna.unidades u on (u.empresa_id, u.unidade_id) = (cu.empresa_id, cu.unidade_id)
  join public.mensageria_empresa c on c.id and c.gerar_confirmacao_agendamento
  join public.mensageria_destinatarios d on d.cliente_id = g.cliente_id and d.ativo and d.consentimento
  join public.mensageria_eventos_catalogo ec on ec.codigo = 'NOVO_AGENDAMENTO' and ec.status = 'definido' and ec.conectavel
  join public.mensageria_regras r on r.evento_codigo = ec.codigo and r.nome = 'padrao_sistema' and r.ativo
  join public.mensageria_modelo_versoes v on v.id = r.modelo_versao_id
  join public.mensageria_modelos m on m.id = v.modelo_id and m.ativo and m.contexto = 'agenda'
  left join public.mensageria_preferencias pref on pref.destinatario_id = d.id and pref.evento_codigo = r.evento_codigo
  where a.id = p_atendimento and a.status = 'agendado' and a.tipo_planejamento = 'regular'
    and g.origem = 'interno' and (g.chave_idempotencia is not null or exists(select 1 from public.atendimento_remarcacoes ar where ar.atendimento_id=a.id and ar.grupo_agendamento_id=g.id and ar.created_at>='2026-11-30 13:07:02+00'::timestamptz))
    and (u.empresa_id, u.unidade_id) = (p_empresa, p_unidade)
    and u.confirmacao_ativa and coalesce(pref.permitido, true)
    and g.modalidade='normal'
    and mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa,p_unidade,d.id,mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at))
    and d.telefone ~ '^\+[1-9][0-9]{7,14}$'
    and v.estado in ('padrao_sistema', 'publicada');

  if not found then
    return;
  end if;

  insert into public.mensageria_eventos (
    evento_codigo, chave_ocorrencia, cliente_id, pet_id, atendimento_id, empresa_id, unidade_id, contexto
  ) values (
    'NOVO_AGENDAMENTO', v_ocorrencia, v_elegivel.cliente_id, v_elegivel.pet_id, p_atendimento,
    p_empresa, p_unidade,
    jsonb_build_object(
      'grupo_agendamento_id', v_elegivel.grupo_id,
      'modalidade', v_elegivel.modalidade,
      'data_operacional', v_elegivel.data_operacional,
      'horario_chegada_comprometido', v_elegivel.horario_chegada_comprometido
    )
  ) on conflict (evento_codigo, chave_ocorrencia) do nothing
  returning id into v_evento_id;

  if v_evento_id is not null then
    insert into public.mensageria_mensagens (
      evento_id, regra_id, destinatario_id, modelo_versao_id, chave_comunicacao
    ) values (
      v_evento_id, v_elegivel.regra_id, v_elegivel.destinatario_id, v_elegivel.modelo_versao_id,
      'whatsapp:novo_agendamento:' || p_empresa || ':' || v_ocorrencia
    );
  end if;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.mensageria_comercial_reservar(p_empresa uuid, p_unidade uuid, p_waba text, p_phone text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
 SET lock_timeout TO '2s'
 SET statement_timeout TO '8s'
AS $function$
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
    where cv.mensagem_id=mm.id and cv.clique_id is null and a.status='agendado' and mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at)>=cfg.inicio_operacao
      and a.inicio_planejado=cv.inicio_snapshot and g.horario_chegada_comprometido=cv.chegada_snapshot
      and cv.chegada_snapshot>clock_timestamp() and cv.inicio_snapshot>clock_timestamp()
      and mensageria_interna.whatsapp_programar_confirmacao_comercial(mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at),g.horario_chegada_comprometido)<=clock_timestamp())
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
$function$
;
CREATE OR REPLACE FUNCTION public.mensageria_comercial_revalidar(p_empresa uuid, p_unidade uuid, p_reserva uuid, p_waba text, p_phone text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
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
 or (m.whatsapp_envio->>'kind'='confirmacao' and e.evento_codigo='NOVO_AGENDAMENTO' and public.mensageria_tokens_convite_producao(p_empresa,p_unidade,p_reserva) is not null
 and exists(select 1 from public.atendimentos a join public.grupos_agendamento g on g.id=a.grupo_agendamento_id where a.id=e.atendimento_id and mensageria_interna.whatsapp_programar_confirmacao_comercial(mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at),g.horario_chegada_comprometido)<=clock_timestamp())))
 )
$function$
;
CREATE OR REPLACE FUNCTION public.mensageria_preparar_convite_producao(p_empresa uuid, p_unidade uuid, p_waba text, p_phone text, p_destino text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
 SET lock_timeout TO '2s'
AS $function$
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
  select m.id, a.inicio_planejado, g.horario_chegada_comprometido, c.nome tutor, p.nome pet, mensageria_interna.whatsapp_programar_confirmacao_comercial(mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at),g.horario_chegada_comprometido) disponivel_em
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
    and g.modalidade='normal' and mensageria_interna.whatsapp_programar_confirmacao_comercial(mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at),g.horario_chegada_comprometido) is not null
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
$function$
;
CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_capturar_agenda()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '1s'
AS $function$
declare escopo record; evento text; ocorrencia text; ocorrido timestamptz; contexto jsonb;
begin
  if tg_op='INSERT' then
    if new.status not in ('agendado','confirmado') then return null; end if;
    select case g.modalidade when 'normal' then 'COMPROVANTE_AGENDAMENTO' when 'taxidog' then 'COMPROVANTE_AGENDAMENTO_TAXIDOG' end into evento
    from public.grupos_agendamento g where g.id=new.grupo_agendamento_id;
    if evento is null then return null; end if;
    ocorrido:=new.created_at;
    ocorrencia:=new.id::text;
  elsif new.status='cancelado' and old.status is distinct from new.status then
    evento:='AGENDAMENTO_CANCELADO';
    ocorrido:=new.updated_at;
    ocorrencia:=new.id::text||':'||extract(epoch from ocorrido)::text;
  elsif old.grupo_agendamento_id is distinct from new.grupo_agendamento_id and new.status in ('agendado','confirmado') then
    if exists(select 1 from public.atendimento_remarcacoes ar where ar.atendimento_id=new.id and ar.grupo_agendamento_id=new.grupo_agendamento_id and ar.created_at=new.updated_at) then return null;end if;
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
$function$
;
CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_comercial_preparar(p_empresa uuid, p_unidade uuid, p_waba text, p_phone text)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO ''
 SET lock_timeout TO '2s'
 SET statement_timeout TO '8s'
AS $function$
declare cfg mensageria_interna.whatsapp_comercial_config%rowtype; r record; n integer:=0;
begin
 select * into cfg from mensageria_interna.whatsapp_comercial_config where empresa_id=p_empresa and unidade_id=p_unidade and ativo;
 if not found then return 0; end if;
 if exists(select 1 from public.mensageria_whatsapp_horarios_producao h where (h.empresa_id,h.unidade_id)=(p_empresa,p_unidade)) then
   return 0; -- O produtor inicial atende apenas confirmacao na criacao; nao antecipa uma configuracao de lembretes.
 end if;
 for r in select a.id
   from public.atendimentos a
   join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
   join public.mensageria_destinatarios d on d.cliente_id=g.cliente_id
   where mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at)>=cfg.inicio_operacao and a.status='agendado' and a.tipo_planejamento='regular'
     and a.inicio_planejado>clock_timestamp() and g.horario_chegada_comprometido>clock_timestamp()
     and g.modalidade='normal' and mensageria_interna.whatsapp_programar_confirmacao_comercial(mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at),g.horario_chegada_comprometido) is not null
     and g.origem='interno' and (g.chave_idempotencia is not null or exists(select 1 from public.atendimento_remarcacoes ar where ar.atendimento_id=a.id and ar.grupo_agendamento_id=g.id and ar.created_at>='2026-11-30 13:07:02+00'::timestamptz))
     and mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa,p_unidade,d.id,mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at))
     and not exists(select 1 from public.mensageria_preferencias p where p.destinatario_id=d.id and p.evento_codigo='NOVO_AGENDAMENTO' and not p.permitido)
     and not exists(select 1 from public.mensageria_eventos e where e.evento_codigo='NOVO_AGENDAMENTO' and e.chave_ocorrencia=mensageria_interna.whatsapp_revisao_confirmacao(a.id))
   order by a.created_at,a.id limit 15
 loop
   perform mensageria_interna.enfileirar_confirmacao_agendamento(r.id,p_empresa,p_unidade);
 end loop;
 for r in
   select d.telefone,min(m.created_at) prioridade
   from public.mensageria_mensagens m
   join public.mensageria_eventos e on e.id=m.evento_id
   join public.atendimentos a on a.id=e.atendimento_id
   join public.mensageria_destinatarios d on d.id=m.destinatario_id and d.cliente_id=e.cliente_id
   where (e.empresa_id,e.unidade_id)=(p_empresa,p_unidade) and e.evento_codigo='NOVO_AGENDAMENTO'
     and m.status='pendente' and m.whatsapp_envio is null
     and mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at)>=cfg.inicio_operacao and a.status='agendado' and a.inicio_planejado>clock_timestamp()
     and exists(select 1 from public.grupos_agendamento g where g.id=a.grupo_agendamento_id and g.modalidade='normal' and mensageria_interna.whatsapp_programar_confirmacao_comercial(mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at),g.horario_chegada_comprometido) is not null)
     and mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa,p_unidade,d.id,m.created_at)
     and not exists(select 1 from public.mensageria_preferencias p where p.destinatario_id=d.id and p.evento_codigo=e.evento_codigo and not p.permitido)
   group by d.telefone order by prioridade,d.telefone limit 5
 loop
   if public.mensageria_preparar_convite_producao(p_empresa,p_unidade,p_waba,p_phone,substring(r.telefone from 2)) then n:=n+1; end if;
 end loop;
 return n;
end
$function$
;
commit;
