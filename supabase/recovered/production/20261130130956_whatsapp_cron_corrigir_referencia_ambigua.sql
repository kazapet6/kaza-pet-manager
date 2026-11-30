CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_comercial_tick()
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
 SET lock_timeout TO '2s'
 SET statement_timeout TO '12s'
AS $function$
declare cfg mensageria_interna.whatsapp_comercial_config%rowtype; ticket uuid; jwt text; req bigint;
 agora timestamptz:=clock_timestamp();
 waba constant text:='377176189908880'; phone constant text:='309132033809134';
begin
 select * into cfg from mensageria_interna.whatsapp_comercial_config where ativo for update skip locked;
 if not found then return; end if;
 if cfg.cliente_teste is not null and (cfg.teste_expira_em is null or cfg.teste_expira_em<=agora) then
   update mensageria_interna.whatsapp_comercial_config set ativo=false where (empresa_id,unidade_id)=(cfg.empresa_id,cfg.unidade_id);
   update public.mensageria_destinatarios set ativo=false,consentimento=false,updated_at=agora where cliente_id=cfg.cliente_teste;
   update public.mensageria_empresa set gerar_confirmacao_agendamento=false where id;
   update mensageria_interna.unidades set confirmacao_ativa=false where (empresa_id,unidade_id)=(cfg.empresa_id,cfg.unidade_id);
   update public.mensageria_regras set ativo=false where evento_codigo='NOVO_AGENDAMENTO' and nome='padrao_sistema';
   update public.mensageria_modelos set ativo=false where codigo='NOVO_AGENDAMENTO';
   return;
 end if;
 if (select count(*) from mensageria_interna.whatsapp_comercial_config where ativo)<>1 then raise exception 'ESCOPO_DIVERGENTE'; end if;
 update mensageria_interna.whatsapp_comercial_config set ultimo_tick=agora,ticks=ticks+1 where (empresa_id,unidade_id)=(cfg.empresa_id,cfg.unidade_id);
 if cfg.ultimo_request is not null and cfg.request_em>agora-interval '120 seconds' and not exists(select 1 from net._http_response where id=cfg.ultimo_request) then return; end if;
 perform mensageria_interna.whatsapp_comercial_preparar(cfg.empresa_id,cfg.unidade_id,waba,phone);
 if not exists(select 1 from public.mensageria_mensagens m join public.mensageria_eventos e on e.id=m.evento_id
   where (e.empresa_id,e.unidade_id)=(cfg.empresa_id,cfg.unidade_id) and m.whatsapp_envio->>'kind' in ('confirmacao','agradecimento')
    and ((m.status='pendente' and m.whatsapp_disponivel_em<=agora and mensageria_interna.whatsapp_destinatario_comercial_ok(cfg.empresa_id,cfg.unidade_id,m.destinatario_id,m.created_at)) or (m.status='processando' and m.updated_at<agora-interval '2 minutes')))
 and not exists(select 1 from public.mensageria_webhook_itens_meta i join public.mensageria_webhooks_meta w on w.id=i.webhook_id
   where i.processamento_status in ('pendente','erro') and not i.falha_definitiva and (i.proxima_tentativa_at is null or i.proxima_tentativa_at<=agora)
   and w.assinatura_validada_at is not null and i.ocorrido_at>=cfg.inicio_operacao
   and w.payload @> jsonb_build_object('entry',jsonb_build_array(jsonb_build_object('id',waba,'changes',jsonb_build_array(jsonb_build_object('value',jsonb_build_object('metadata',jsonb_build_object('phone_number_id',phone)))))))
   and (i.tipo='status' or i.tipo_mensagem='text' or (i.tipo_mensagem in ('button','interactive') and exists(
     select 1 from public.mensageria_tentativas t join public.mensageria_mensagens m on m.id=t.mensagem_id join public.mensageria_eventos e on e.id=m.evento_id
     where (e.empresa_id,e.unidade_id)=(cfg.empresa_id,cfg.unidade_id) and m.created_at>=cfg.inicio_operacao and t.codigo_externo is not null and w.payload::text like '%'||t.codigo_externo||'%'))))
 and not exists (
   select 1 from mensageria_interna.whatsapp_outbox_eventos q
   join mensageria_interna.whatsapp_regras_evento re using(empresa_id,unidade_id,evento_codigo)
   where (q.empresa_id,q.unidade_id)=(cfg.empresa_id,cfg.unidade_id)
   and q.estado='pendente' and q.invalidado_em is null and q.disponivel_em<=agora and q.tentativas<3
   and q.ocorrido_em>=re.lote_ativo_desde and re.validada_em<=re.lote_ativo_desde
   and re.meta_template_id is not null and re.modelo_rascunho_id is not null
   and (agora at time zone 'America/Sao_Paulo')::time>=re.janela_inicio
   and (agora at time zone 'America/Sao_Paulo')::time<re.janela_fim
   and q.registrado_em>=agora-interval '24 hours'
   and mensageria_interna.whatsapp_outbox_liberada(cfg.empresa_id,cfg.unidade_id,q.snapshot,q.ocorrido_em)
 )
 and not exists (
   select 1 from mensageria_interna.whatsapp_outbox_eventos q
   where (q.empresa_id,q.unidade_id)=(cfg.empresa_id,cfg.unidade_id)
   and q.estado in ('reservada','despachando') and q.reserva_ate<=agora
 )
 and not exists (
   select 1 from mensageria_interna.whatsapp_outbox_eventos q
   join mensageria_interna.whatsapp_outbox_tentativas a on a.reserva=q.reserva
   where (q.empresa_id,q.unidade_id)=(cfg.empresa_id,cfg.unidade_id)
   and (a.waba,a.phone)=(whatsapp_comercial_tick.waba,whatsapp_comercial_tick.phone)
   and q.estado in ('incerta','aceita','entregue') and a.despachada_em>=agora-interval '7 days'
   and a.atualizada_em<=agora-interval '1 minute'
 )
 then return; end if;
 select decrypted_secret into strict jwt from vault.decrypted_secrets where name='kaza_wa_cron_anon';
 insert into mensageria_interna.whatsapp_comercial_tickets(empresa_id,unidade_id,expira_em) values(cfg.empresa_id,cfg.unidade_id,agora+interval '90 seconds') returning id into ticket;
 req:=net.http_post(url=>'https://fdnjhnzigveoypdkdwkq.supabase.co/functions/v1/whatsapp-comercial-worker',body=>jsonb_build_object('ticket',ticket),
 headers=>jsonb_build_object('Authorization','Bearer '||jwt,'apikey',jwt,'Content-Type','application/json'),timeout_milliseconds=>90000);
 update mensageria_interna.whatsapp_comercial_config set ultimo_request=req,request_em=agora where (empresa_id,unidade_id)=(cfg.empresa_id,cfg.unidade_id);
end
$function$
