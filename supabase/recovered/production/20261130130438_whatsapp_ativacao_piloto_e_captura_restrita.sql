begin;
create function mensageria_interna.whatsapp_outbox_piloto_disponivel(p_empresa uuid,p_unidade uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from mensageria_interna.whatsapp_outbox_config c
 join public.mensageria_destinatarios d on d.cliente_id=c.cliente_teste
 where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade)
 and c.modo='piloto' and c.expira_em>clock_timestamp()
 and mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa,p_unidade,d.id,clock_timestamp()))
$$;
revoke all on function mensageria_interna.whatsapp_outbox_piloto_disponivel(uuid,uuid) from public,anon,authenticated;
grant execute on function mensageria_interna.whatsapp_outbox_piloto_disponivel(uuid,uuid) to service_role;
create function public.mensageria_outbox_piloto_disponivel(p_empresa uuid,p_unidade uuid)
returns boolean language sql security invoker set search_path='' as $$ select mensageria_interna.whatsapp_outbox_piloto_disponivel(p_empresa,p_unidade) $$;
revoke all on function public.mensageria_outbox_piloto_disponivel(uuid,uuid) from public,anon,authenticated;
grant execute on function public.mensageria_outbox_piloto_disponivel(uuid,uuid) to service_role;
CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_ativar_modelo_verificado(p_empresa uuid, p_unidade uuid, p_rascunho uuid, p_evento text, p_meta_id text, p_meta_nome text, p_meta_corpo text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '2s'
AS $function$
declare instante timestamptz:=clock_timestamp();
begin
  if not mensageria_interna.whatsapp_outbox_piloto_disponivel(p_empresa,p_unidade) and not exists(select 1 from mensageria_interna.whatsapp_outbox_config c where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade) and c.modo='comercial') then return false;end if;
  if p_evento not in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO') then
    return false;
  end if;
  update mensageria_interna.whatsapp_regras_evento r set
    validada_em=instante,lote_ativo_desde=instante
  where (r.empresa_id,r.unidade_id,r.evento_codigo,r.modelo_rascunho_id)=(p_empresa,p_unidade,p_evento,p_rascunho)
    and r.meta_template_id=p_meta_id and r.meta_nome=p_meta_nome and r.meta_idioma='pt_BR' and r.meta_corpo=p_meta_corpo
    and r.lote_ativo_desde is null and r.janela_inicio<r.janela_fim
    and (p_evento<>'RESUMO_USO_PACOTE' or exists (
      select 1 from public.servicos s where s.id=r.servico_banho_id and s.ativo
    ));
  return found;
end;
$function$
;
CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_registrar_evento(p_empresa uuid, p_unidade uuid, p_evento text, p_ocorrencia text, p_ocorrido timestamp with time zone, p_snapshot jsonb, p_disponivel timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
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
commit;