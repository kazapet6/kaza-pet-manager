-- Contenção após desligar os workers e as flags de envio.
-- Aplica-se também se somente parte das cinco migrations tiver sido instalada.
begin;
set local lock_timeout = '2s';
set local statement_timeout = '15s';

do $rollback$
declare
  assinatura text;
  rotina regprocedure;
begin
  foreach assinatura in array array[
    'public.mensageria_programar_lembretes_producao(uuid,uuid,text,text,text)',
    'public.mensageria_configurar_ocorrencias_producao(uuid,uuid,text[])',
    'mensageria_interna.enfileirar_pacotes_whatsapp_producao(uuid,uuid,text)',
    'public.mensageria_central_producao(uuid,uuid,text,jsonb)',
    'public.mensageria_cancelar_cobranca_producao(uuid,uuid,uuid)',
    'public.mensageria_revalidar_cobranca_producao(uuid,uuid,uuid)',
    'public.mensageria_enfileirar_cobranca_producao(uuid,uuid,text,text,text)',
    'public.mensageria_saldo_cobranca_producao(uuid)',
    'mensageria_interna.whatsapp_administrar(uuid,uuid)',
    'public.mensageria_processar_cliques_producao(uuid,uuid,text,text,uuid)',
    'public.mensageria_enfileirar_agradecimento_producao(uuid,text,timestamptz)',
    'public.mensageria_tokens_convite_producao(uuid,uuid,uuid)',
    'public.mensageria_preparar_convite_producao(uuid,uuid,text,text,text)',
    'public.mensageria_reconciliar_whatsapp_producao(uuid,uuid,text,text)',
    'public.mensageria_lote_inbox_producao(text,text,integer)',
    'public.mensageria_recuperar_whatsapp_producao(uuid,uuid)',
    'public.mensageria_finalizar_whatsapp_producao(uuid,uuid,uuid,text,text)',
    'public.mensageria_reservar_whatsapp_producao(uuid,uuid,text,text,text)',
    'public.mensageria_metricas_webhook_producao()',
    'public.mensageria_consumir_webhook_producao(uuid,text,text,boolean)'
  ] loop
    rotina := to_regprocedure(assinatura);
    if rotina is not null then
      execute format('revoke execute on function %s from public, anon, authenticated, service_role', rotina);
    end if;
  end loop;

  if exists (
    select 1 from pg_attribute
    where attrelid=to_regclass('public.mensageria_webhook_itens_meta')
      and attname='falha_definitiva' and not attisdropped
  ) then
    revoke update (processamento_status,processado_at,proxima_tentativa_at,erro_codigo,
      falha_definitiva,tentativas_processamento,tentativas_ciclo,tentativa_id,mensagem_id,
      updated_at,historico_processamento)
    on public.mensageria_webhook_itens_meta from service_role;
  end if;
end
$rollback$;

commit;
