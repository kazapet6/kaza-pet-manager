begin;
set local lock_timeout='3s';

create schema cadastro_interno;
revoke all on schema cadastro_interno from public,anon,authenticated,service_role;

create function cadastro_interno.whatsapp_chave(p_texto text)
returns text language sql immutable strict set search_path='' as $$
  select case
    when d ~ '^55[1-9][0-9]{9,10}$' then substring(d from 3)
    when d ~ '^[1-9][0-9]{9,10}$' then d
  end
  from (select regexp_replace(p_texto,'[^0-9]','','g')) as numero(d)
$$;

create table cadastro_interno.whatsapp_travas (
  chave bytea primary key
);
alter table cadastro_interno.whatsapp_travas enable row level security;
revoke all on cadastro_interno.whatsapp_travas from public,anon,authenticated,service_role;

alter table public.clientes
  add column autorizar_whatsapp_compartilhado boolean not null default false,
  add column whatsapp_compartilhado_em timestamptz;
create index clientes_whatsapp_chave_idx
  on public.clientes (cadastro_interno.whatsapp_chave(whatsapp));

create function cadastro_interno.proteger_whatsapp_cliente()
returns trigger language plpgsql security definer set search_path='' as $$
declare
  v_numero text:=cadastro_interno.whatsapp_chave(new.whatsapp);
  autorizado boolean:=new.autorizar_whatsapp_compartilhado;
begin
  new.autorizar_whatsapp_compartilhado:=false;
  if tg_op='UPDATE' and v_numero is not distinct from cadastro_interno.whatsapp_chave(old.whatsapp) then
    new.whatsapp_compartilhado_em:=old.whatsapp_compartilhado_em;
    return new;
  end if;
  new.whatsapp_compartilhado_em:=null;
  if v_numero is null then return new; end if;

  -- Atualizar a mesma chave serializa gravações concorrentes, inclusive para um número novo.
  insert into cadastro_interno.whatsapp_travas(chave)
    values(sha256(convert_to(v_numero,'UTF8')))
    on conflict (chave) do update set chave=excluded.chave;
  if exists (
    select 1 from public.clientes c
    where cadastro_interno.whatsapp_chave(c.whatsapp)=v_numero and c.id is distinct from new.id
  ) then
    if autorizado is not true then
      raise exception using errcode='23505',message='CLIENTE_WHATSAPP_DUPLICADO';
    end if;
    new.whatsapp_compartilhado_em:=clock_timestamp();
  end if;
  return new;
end;
$$;
revoke all on function cadastro_interno.proteger_whatsapp_cliente() from public,anon,authenticated,service_role;

create trigger clientes_proteger_whatsapp
before insert or update of whatsapp,autorizar_whatsapp_compartilhado,whatsapp_compartilhado_em on public.clientes
for each row execute function cadastro_interno.proteger_whatsapp_cliente();

commit;
