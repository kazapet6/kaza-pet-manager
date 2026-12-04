-- CANDIDATA NÃO APLICAR: eventos de ativação e renovação.
-- Apenas transições futuras; nenhum backfill. Requer regras Meta validadas.
-- Não interfere na captura RESUMO_USO_PACOTE existente.
create or replace function mensageria_interna.whatsapp_capturar_ciclo_pacote()
returns trigger language plpgsql security definer
set search_path = '' set lock_timeout = '1s'
as $function$
declare v record; v_snapshot jsonb; v_evento text;
begin
  -- Evita disparar durante criação/materialização com pagamento pendente.
  if new.estado <> 'em_andamento' or new.situacao_financeira <> 'pago'
     or (tg_op='UPDATE' and old.estado='em_andamento'
         and old.situacao_financeira='pago') then return null; end if;
  select u.empresa_id,u.unidade_id,
         split_part(btrim(c.nome),' ',1) primeiro_nome,
         k.pacote_nome_snapshot,k.pet_nome_snapshot
    into v
  from public.contratos k
  join public.clientes c on c.id=k.cliente_id
  join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
  where k.id=new.contrato_id;
  if not found or nullif(v.primeiro_nome,'') is null then return null; end if;
  v_snapshot=jsonb_build_object(
    'NOME_TUTOR_PRIMEIRO',v.primeiro_nome,
    'NOME_PACOTE',v.pacote_nome_snapshot,
    'NOME_PET',v.pet_nome_snapshot,
    'STATUS_PAGAMENTO','pago',
    'contrato_id',new.contrato_id,'ciclo_id',new.id
  );
  -- Ciclo 1: ativação. Ciclo >1: renovação efetivamente ativa e quitada.
  v_evento=case when new.numero>1 then 'PACOTE_RENOVADO' else 'PACOTE_ATIVADO' end;
  perform mensageria_interna.whatsapp_registrar_evento(
    v.empresa_id,v.unidade_id,v_evento,new.id::text,
    statement_timestamp(),v_snapshot
  );
  return null;
exception when others then
  raise log 'Captura WhatsApp ciclo falhou: SQLSTATE %',sqlstate;
  return null;
end;
$function$;
revoke all on function mensageria_interna.whatsapp_capturar_ciclo_pacote() from public,anon,authenticated;
drop trigger if exists whatsapp_capturar_ciclo_pacote_insert on public.contrato_ciclos;
create constraint trigger whatsapp_capturar_ciclo_pacote_insert
after insert on public.contrato_ciclos
deferrable initially deferred for each row
execute function mensageria_interna.whatsapp_capturar_ciclo_pacote();
drop trigger if exists whatsapp_capturar_ciclo_pacote_update on public.contrato_ciclos;
create constraint trigger whatsapp_capturar_ciclo_pacote_update
after update of estado,situacao_financeira on public.contrato_ciclos
deferrable initially deferred for each row
execute function mensageria_interna.whatsapp_capturar_ciclo_pacote();
