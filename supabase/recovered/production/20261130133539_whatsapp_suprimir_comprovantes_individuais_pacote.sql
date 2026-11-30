begin;
CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_registrar_evento(p_empresa uuid, p_unidade uuid, p_evento text, p_ocorrencia text, p_ocorrido timestamp with time zone, p_snapshot jsonb, p_disponivel timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
  -- Banhos materializados por um ciclo pertencem ao resumo do ciclo, nunca ao comprovante avulso.
  if p_evento in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG') and exists (
    select 1 from public.contrato_ciclo_ocorrencias oc where oc.atendimento_id::text=p_snapshot->>'atendimento_id'
  ) then return null; end if;
  insert into mensageria_interna.whatsapp_outbox_eventos(
    empresa_id,unidade_id,evento_codigo,ocorrencia,ocorrido_em,disponivel_em,snapshot
  )
  select r.empresa_id,r.unidade_id,r.evento_codigo,p_ocorrencia,p_ocorrido,greatest(p_ocorrido,p_disponivel),p_snapshot
  from mensageria_interna.whatsapp_regras_evento r
  where (r.empresa_id,r.unidade_id,r.evento_codigo)=(p_empresa,p_unidade,p_evento)
    and mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,p_snapshot,p_ocorrido)
    and r.lote_ativo_desde is not null and p_ocorrido>=r.lote_ativo_desde and p_ocorrido<=clock_timestamp()
  on conflict (empresa_id,unidade_id,evento_codigo,ocorrencia) do nothing
  returning id into v_id;
  return v_id;
end;
$function$
;
update mensageria_interna.whatsapp_outbox_eventos e set invalidado_em=clock_timestamp()
where e.evento_codigo in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG') and e.invalidado_em is null and e.estado in ('pendente','reservada') and exists(select 1 from public.contrato_ciclo_ocorrencias oc where oc.atendimento_id::text=e.snapshot->>'atendimento_id');
commit;