create table mensageria_interna.whatsapp_comercial_config (
 empresa_id uuid not null,
 unidade_id uuid not null,
 ativo boolean not null default false,
 inicio_operacao timestamptz,
 primary key(empresa_id,unidade_id),
 foreign key(empresa_id,unidade_id) references mensageria_interna.unidades(empresa_id,unidade_id),
 check(not ativo or inicio_operacao is not null)
);
alter table mensageria_interna.whatsapp_comercial_config enable row level security;
revoke all on mensageria_interna.whatsapp_comercial_config from public,anon,authenticated,service_role;
grant select on mensageria_interna.whatsapp_comercial_config to service_role;
insert into mensageria_interna.whatsapp_comercial_config(empresa_id,unidade_id)
select empresa_id,unidade_id from mensageria_interna.unidades;

create table mensageria_interna.whatsapp_consentimentos (
 id uuid primary key default gen_random_uuid(),
 empresa_id uuid not null,
 unidade_id uuid not null,
 cliente_id text not null references public.clientes(id) on update cascade on delete restrict,
 destinatario_id uuid not null references public.mensageria_destinatarios(id) on delete restrict,
 telefone_hash text not null check(telefone_hash ~ '^[a-f0-9]{64}$'),
 permitido boolean not null,
 origem text not null check(origem in ('whatsapp','presencial','contrato','formulario')),
 referencia text not null check(length(btrim(referencia)) between 5 and 250),
 obtido_em timestamptz not null,
 registrado_em timestamptz not null default clock_timestamp(),
 operador_id uuid not null references auth.users(id) on delete restrict,
 foreign key(empresa_id,unidade_id) references mensageria_interna.unidades(empresa_id,unidade_id)
);
create index whatsapp_consentimentos_cliente_recente_idx on mensageria_interna.whatsapp_consentimentos(cliente_id,registrado_em desc,id desc);
alter table mensageria_interna.whatsapp_consentimentos enable row level security;
revoke all on mensageria_interna.whatsapp_consentimentos from public,anon,authenticated,service_role;
grant select on mensageria_interna.whatsapp_consentimentos to service_role;

create function mensageria_interna.whatsapp_normalizar_br(p_numero text)
returns text language sql immutable security invoker set search_path='' as $norm$
with n as (select regexp_replace(coalesce(p_numero,''),'[^0-9]','','g') d),
 e as (select case when length(d) in (10,11) then '55'||d else d end d from n)
select case when d ~ '^55[1-9][0-9]([2-9][0-9]{7}|9[0-9]{8})$' then '+'||d else null end from e
$norm$;
revoke all on function mensageria_interna.whatsapp_normalizar_br(text) from public,anon,authenticated,service_role;
grant execute on function mensageria_interna.whatsapp_normalizar_br(text) to service_role;

create function mensageria_interna.whatsapp_registrar_consentimento(p_empresa uuid,p_unidade uuid,p_cliente text,p_permitido boolean,p_origem text,p_referencia text,p_obtido_em timestamptz)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $consent$
declare telefone text; dest uuid; operador uuid:=auth.uid(); v_agora timestamptz:=clock_timestamp();
begin
 if operador is null or not mensageria_interna.whatsapp_administrar(p_empresa,p_unidade) then
   raise exception using errcode='42501',message='UNIDADE_NAO_AUTORIZADA';
 end if;
 if p_permitido is null or p_origem is null or p_origem not in ('whatsapp','presencial','contrato','formulario')
    or p_referencia is null or length(btrim(p_referencia)) not between 5 and 250
    or p_obtido_em is null or p_obtido_em>v_agora then
   raise exception using errcode='22023',message='EVIDENCIA_OBRIGATORIA';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('whatsapp:consentimento:'||p_empresa::text,0));
 select mensageria_interna.whatsapp_normalizar_br(c.whatsapp) into strict telefone
   from public.clientes c where c.id=p_cliente for update;
 if exists(select 1 from mensageria_interna.clientes_unidades where cliente_id=p_cliente and (empresa_id,unidade_id)<>(p_empresa,p_unidade))
   or (not exists(select 1 from mensageria_interna.clientes_unidades where cliente_id=p_cliente and (empresa_id,unidade_id)=(p_empresa,p_unidade))
       and (select count(*) from mensageria_interna.unidades)<>1) then
   raise exception using errcode='42501',message='CLIENTE_FORA_DA_UNIDADE';
 end if;
 if p_permitido and telefone is null then raise exception using errcode='22023',message='TELEFONE_INVALIDO'; end if;
 if exists(select 1 from mensageria_interna.whatsapp_consentimentos where cliente_id=p_cliente and obtido_em>p_obtido_em) then
   raise exception using errcode='22023',message='EVIDENCIA_ANTERIOR_A_ULTIMA_DECISAO';
 end if;
 if p_permitido then
   insert into mensageria_interna.clientes_unidades(cliente_id,empresa_id,unidade_id) values(p_cliente,p_empresa,p_unidade)
     on conflict(cliente_id) do nothing;
   insert into public.mensageria_destinatarios(cliente_id,telefone,ativo,consentimento)
     values(p_cliente,telefone,true,true)
     on conflict(cliente_id) do update set telefone=excluded.telefone,ativo=true,consentimento=true,updated_at=v_agora
     returning id into dest;
 else
   update public.mensageria_destinatarios d set ativo=false,consentimento=false,updated_at=v_agora
     where d.cliente_id=p_cliente returning d.id,d.telefone into dest,telefone;
   if not found then return jsonb_build_object('ok',true,'autorizado',false,'estado','sem_destinatario'); end if;
 end if;
 insert into mensageria_interna.whatsapp_consentimentos
   (empresa_id,unidade_id,cliente_id,destinatario_id,telefone_hash,permitido,origem,referencia,obtido_em,operador_id)
 values(p_empresa,p_unidade,p_cliente,dest,encode(sha256(convert_to(telefone,'UTF8')),'hex'),p_permitido,p_origem,btrim(p_referencia),p_obtido_em,operador);
 return jsonb_build_object('ok',true,'autorizado',p_permitido,'final',right(telefone,4));
end
$consent$;
revoke all on function mensageria_interna.whatsapp_registrar_consentimento(uuid,uuid,text,boolean,text,text,timestamptz) from public,anon,authenticated,service_role;
grant execute on function mensageria_interna.whatsapp_registrar_consentimento(uuid,uuid,text,boolean,text,text,timestamptz) to authenticated;

create function public.mensageria_registrar_consentimento_whatsapp(p_empresa uuid,p_unidade uuid,p_cliente text,p_permitido boolean,p_origem text,p_referencia text,p_obtido_em timestamptz)
returns jsonb language sql security invoker set search_path='' as $rpc$
 select mensageria_interna.whatsapp_registrar_consentimento(p_empresa,p_unidade,p_cliente,p_permitido,p_origem,p_referencia,p_obtido_em)
$rpc$;
revoke all on function public.mensageria_registrar_consentimento_whatsapp(uuid,uuid,text,boolean,text,text,timestamptz) from public,anon,authenticated,service_role;
grant execute on function public.mensageria_registrar_consentimento_whatsapp(uuid,uuid,text,boolean,text,text,timestamptz) to authenticated;

create function mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa uuid,p_unidade uuid,p_destinatario uuid,p_criado_em timestamptz)
returns boolean language sql stable security invoker set search_path='' as $eligible$
 select exists(
   select 1 from public.mensageria_destinatarios d
   join public.clientes c on c.id=d.cliente_id
   join mensageria_interna.clientes_unidades u on u.cliente_id=c.id and u.empresa_id=p_empresa and u.unidade_id=p_unidade
   join mensageria_interna.whatsapp_comercial_config cfg on cfg.empresa_id=u.empresa_id and cfg.unidade_id=u.unidade_id
   join lateral (select a.* from mensageria_interna.whatsapp_consentimentos a where a.cliente_id=c.id order by a.registrado_em desc,a.id desc limit 1) a on true
   where d.id=p_destinatario and d.ativo and d.consentimento and cfg.ativo
     and p_criado_em>=cfg.inicio_operacao and p_criado_em>=a.registrado_em
     and a.permitido and a.destinatario_id=d.id and (a.empresa_id,a.unidade_id)=(p_empresa,p_unidade)
     and d.telefone=mensageria_interna.whatsapp_normalizar_br(c.whatsapp)
     and a.telefone_hash=encode(sha256(convert_to(d.telefone,'UTF8')),'hex')
 )
$eligible$;
revoke all on function mensageria_interna.whatsapp_destinatario_comercial_ok(uuid,uuid,uuid,timestamptz) from public,anon,authenticated,service_role;
grant execute on function mensageria_interna.whatsapp_destinatario_comercial_ok(uuid,uuid,uuid,timestamptz) to service_role;
