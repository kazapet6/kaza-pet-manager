-- ROLLBACK da Financeiro Etapa 2 (HML). Desfaz tudo que as 3 partes criaram.
-- Segurança: se já existir dinheiro perdoado, aviso ou mensagem de cobrança enviada, NÃO desfaz (para não perder histórico).
-- Depois de rodar, reaplicar financeiro_resumo_20261212.sql (versão da Etapa 1 do resumo).
set local lock_timeout = '2s';

do $m$
begin
  if exists (select 1 from public.contrato_ciclos where situacao_financeira = 'perdoado')
     or exists (select 1 from public.financeiro_baixas) or exists (select 1 from public.financeiro_avisos)
     or exists (select 1 from mensageria_interna.whatsapp_outbox_eventos where evento_codigo like 'COBRANCA\_%' and estado not in ('pendente','bloqueada')) then
    raise exception 'Existe perdao, aviso ou cobranca ja enviada. Nao desfazer sem decisao do dono.';
  end if;
end $m$;

-- 1) rotinas
do $m$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname in ('kazapet-financeiro-cobranca-gerar','kazapet-financeiro-cliques');
  end if;
end $m$;

-- 2) fila de envio volta exatamente ao texto anterior (guarda: só se estiver na versão da Etapa 2)
create or replace function pg_temp.troca_uma_vez(t text, de text, para text) returns text language plpgsql as $f$
begin
  if (length(t) - length(replace(t, de, ''))) / length(de) <> 1 then
    raise exception 'trecho nao encontrado exatamente uma vez: %', left(de, 70);
  end if;
  return replace(t, de, para);
end $f$;
do $m$
declare v_oid oid := 'mensageria_interna.whatsapp_outbox_transicao(uuid,uuid,text,text,text,uuid,text)'::regprocedure; v_def text;
begin
  if md5((select prosrc from pg_proc where oid = v_oid)) <> 'e7b94b04bdb86ceb3d77562755538c56' then
    raise exception 'whatsapp_outbox_transicao nao esta na versao da Etapa 2; revisar antes de desfazer';
  end if;
  v_def := pg_get_functiondef(v_oid);
  v_def := pg_temp.troca_uma_vez(v_def, $a$'AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO','COBRANCA_PACOTE_LEMBRETE','COBRANCA_PACOTE_VENCIMENTO','COBRANCA_DIVIDA_DIARIA')$a$, $a$'AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO')$a$);
  v_def := pg_temp.troca_uma_vez(v_def, $a$and (case when q.evento_codigo like 'COBRANCA\_%' then mensageria_interna.whatsapp_cobranca_liberada(p_empresa,p_unidade,q.snapshot,q.ocorrido_em) and coalesce((public.financeiro_cobranca_avaliar(q.id,agora)->>'ok')::boolean,false) else mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,q.snapshot,q.ocorrido_em) end)$a$, $a$and mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,q.snapshot,q.ocorrido_em)$a$);
  v_def := pg_temp.troca_uma_vez(v_def, $a$if e.evento_codigo like 'COBRANCA\_%' then
      if e.invalidado_em is null and mensageria_interna.whatsapp_cobranca_liberada(p_empresa,p_unidade,e.snapshot,e.ocorrido_em)
        and e.ocorrido_em>=r.lote_ativo_desde and r.validada_em<=r.lote_ativo_desde
        and instante_local>=r.janela_inicio and instante_local<r.janela_fim
        and e.registrado_em>=agora-interval '24 hours' and r.meta_template_id is not null and r.modelo_rascunho_id is not null then
        dados:=mensageria_interna.whatsapp_cobranca_preparo(p_empresa,p_unidade,e.id,agora);
        destino:=dados->>'telefone';
        dados:=dados-'telefone';
      end if;
    elsif mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,e.snapshot,e.ocorrido_em) and e.invalidado_em is null$a$, $a$if mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,e.snapshot,e.ocorrido_em) and e.invalidado_em is null$a$);
  v_def := pg_temp.troca_uma_vez(v_def, $a$'snapshot',dados-'_botoes',$a$, $a$'snapshot',dados,$a$);
  v_def := pg_temp.troca_uma_vez(v_def, $a$'tags',r.tags_parametros)||case when dados ? '_botoes' then jsonb_build_object('botoes',dados->'_botoes') else '{}'::jsonb end;$a$, $a$'tags',r.tags_parametros);$a$);
  execute v_def;
  if md5((select prosrc from pg_proc where oid = v_oid)) <> '8f93bf05c3d74258951129fd45e49537' then
    raise exception 'o texto restaurado nao bate com a versao homologada anterior';
  end if;
end $m$;

-- 3) funções, vista, tabelas, regras e eventos
drop function if exists public.financeiro_processar_cliques(integer);
drop function if exists public.financeiro_aviso_resolver(uuid, uuid);
drop function if exists public.financeiro_retomar_cobranca(uuid, uuid, uuid, uuid);
drop function if exists public.financeiro_perdoar(uuid, text, uuid, text, uuid);
-- o resumo depende da função de dívida: derruba o resumo novo e reaplica o da Etapa 1 em seguida
drop function if exists public.financeiro_resumo(date, date);
drop function if exists mensageria_interna.whatsapp_cobranca_preparo(uuid, uuid, uuid, timestamptz);
drop function if exists mensageria_interna.whatsapp_cobranca_liberada(uuid, uuid, jsonb, timestamptz);
drop function if exists public.financeiro_cobranca_avaliar(uuid, timestamptz);
drop function if exists public.financeiro_cobranca_previa(date);
drop function if exists public.financeiro_cobranca_gerar_eventos(timestamptz);
drop function if exists public.financeiro_cobranca_candidatos(date);
drop function if exists public.financeiro_dividas(text, date);
drop function if exists public.financeiro_dia_util_anterior(date);
drop function if exists public.financeiro_eh_dia_de_cobranca(date);
drop view if exists public.financeiro_perdas;
drop table if exists public.financeiro_cliques, public.financeiro_cobranca_mensagens, public.financeiro_pausas_cobranca,
  public.financeiro_avisos, public.financeiro_baixas, public.financeiro_auditoria, public.financeiro_feriados, public.financeiro_config;
delete from mensageria_interna.whatsapp_outbox_eventos where evento_codigo like 'COBRANCA\_%';
delete from mensageria_interna.whatsapp_regras_evento where evento_codigo like 'COBRANCA\_%';
delete from public.mensageria_eventos_catalogo where codigo like 'COBRANCA\_%';
alter table public.contrato_ciclos drop constraint contrato_ciclos_situacao_financeira_check;
alter table public.contrato_ciclos add constraint contrato_ciclos_situacao_financeira_check
  check (situacao_financeira = any (array['pendente','parcial','pago','isento']));
