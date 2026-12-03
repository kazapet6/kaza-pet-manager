begin;
set local lock_timeout = '3s';
do $$
begin
  if (select count(*) from mensageria_interna.unidades) <> 1 then
    raise exception 'VINCULO_AUTOMATICO_EXIGE_UNIDADE_UNICA';
  end if;
end $$;

create function mensageria_interna.vincular_cliente_unidade_unica()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  -- Vínculo operacional não equivale a consentimento de WhatsApp.
  insert into mensageria_interna.clientes_unidades(cliente_id,empresa_id,unidade_id)
  select new.id,u.empresa_id,u.unidade_id
  from mensageria_interna.unidades u
  where (select count(*) from mensageria_interna.unidades)=1
  on conflict(cliente_id) do nothing;
  return new;
end;
$$;
revoke all on function mensageria_interna.vincular_cliente_unidade_unica() from public,anon,authenticated,service_role;

create trigger clientes_vincular_unidade_mensageria
after insert on public.clientes
for each row execute function mensageria_interna.vincular_cliente_unidade_unica();

insert into mensageria_interna.clientes_unidades(cliente_id,empresa_id,unidade_id)
select c.id,u.empresa_id,u.unidade_id from public.clientes c cross join mensageria_interna.unidades u
where not exists(select 1 from mensageria_interna.clientes_unidades x where x.cliente_id=c.id)
and (select count(*) from mensageria_interna.unidades)=1
on conflict(cliente_id) do nothing;

do $$
begin
 if exists(select 1 from public.clientes c where not exists(select 1 from mensageria_interna.clientes_unidades x where x.cliente_id=c.id)) then
   raise exception 'CLIENTES_SEM_VINCULO';
 end if;
end $$;
commit;
