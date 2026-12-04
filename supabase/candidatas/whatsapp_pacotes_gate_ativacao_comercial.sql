-- Permite o fluxo autenticado de ativação quando a operação comercial já está ativa.
-- O nome histórico da função é mantido para compatibilidade da Edge.
create or replace function mensageria_interna.whatsapp_outbox_piloto_disponivel(p_empresa uuid,p_unidade uuid)
returns boolean language sql stable security definer set search_path=''
as $function$
 select exists(select 1 from mensageria_interna.whatsapp_outbox_config c
 join public.mensageria_destinatarios d on d.cliente_id=c.cliente_teste
 where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade)
 and c.modo='piloto' and c.expira_em>clock_timestamp()
 and mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa,p_unidade,d.id,clock_timestamp()))
 or exists(select 1 from mensageria_interna.whatsapp_outbox_config c
 join mensageria_interna.whatsapp_comercial_config cfg using(empresa_id,unidade_id)
 where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade)
 and c.modo='comercial' and c.inicio_em<=clock_timestamp()
 and cfg.ativo and cfg.inicio_operacao<=clock_timestamp() and cfg.cliente_teste is null)
$function$;