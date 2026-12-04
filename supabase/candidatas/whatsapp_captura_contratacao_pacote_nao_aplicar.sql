-- Candidata isolada: capturar contratação de pacote no evento transacional.
-- NÃO EXECUTAR EM PRODUÇÃO antes de homologar regra/template Meta.
-- Sem reprocessamento histórico; usa somente INSERT futuro.
-- Outbox já aplica consentimento, escopo, cutoff e idempotência.
create or replace function mensageria_interna.whatsapp_capturar_contratacao_pacote()
returns trigger language plpgsql security definer
set search_path = '' set lock_timeout = '1s'
as $function$
declare
  v_escopo record;
  v_snapshot jsonb;
begin
  if new.tipo <> 'contrato_criado' then return null; end if;
  select u.empresa_id,u.unidade_id,
         split_part(btrim(c.nome),' ',1) as primeiro_nome,
         k.pacote_nome_snapshot,k.pet_nome_snapshot
    into v_escopo
  from public.contratos k
  join public.clientes c on c.id=k.cliente_id
  join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
  join mensageria_interna.whatsapp_regras_evento r
    on (r.empresa_id,r.unidade_id,r.evento_codigo)=
       (u.empresa_id,u.unidade_id,'PACOTE_CONTRATADO')
  where k.id=new.contrato_id
    and r.lote_ativo_desde is not null
    and new.ocorrido_em>=r.lote_ativo_desde;
  if not found or nullif(v_escopo.primeiro_nome,'') is null then return null; end if;
  v_snapshot=jsonb_build_object(
    'NOME_TUTOR_PRIMEIRO',v_escopo.primeiro_nome,
    'NOME_PACOTE',v_escopo.pacote_nome_snapshot,
    'NOME_PET',v_escopo.pet_nome_snapshot,
    'contrato_id',new.contrato_id
  );
  perform mensageria_interna.whatsapp_registrar_evento(
    v_escopo.empresa_id,v_escopo.unidade_id,
    'PACOTE_CONTRATADO',new.id::text,new.ocorrido_em,v_snapshot
  );
  return null;
exception when others then
  raise log 'Captura WhatsApp pacote contratado falhou: SQLSTATE %',sqlstate;
  return null;
end;
$function$;
revoke all on function mensageria_interna.whatsapp_capturar_contratacao_pacote() from public,anon,authenticated;
drop trigger if exists whatsapp_capturar_contratacao_pacote on public.contrato_eventos;
create constraint trigger whatsapp_capturar_contratacao_pacote
after insert on public.contrato_eventos
deferrable initially deferred for each row
execute function mensageria_interna.whatsapp_capturar_contratacao_pacote();
