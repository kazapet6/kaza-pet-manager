begin;
set local lock_timeout='2s';
do $guard$
begin
 if exists(select 1 from mensageria_interna.whatsapp_regras_evento where lote_ativo_desde is not null)
 or exists(select 1 from mensageria_interna.whatsapp_outbox_eventos)
 or exists(select 1 from pg_trigger t join pg_proc f on f.oid=t.tgfoid join pg_namespace n on n.oid=f.pronamespace where not t.tgisinternal and t.tgenabled<>'D' and n.nspname='mensageria_interna' and f.proname like 'whatsapp_capturar%') then
 raise exception 'OUTBOX_JA_ATIVO'; end if;
end $guard$;
create or replace function mensageria_interna.whatsapp_snapshot_horarios_atendimento(p_atendimento uuid)
returns jsonb language sql stable security invoker set search_path='' as $function$
 select jsonb_build_object(
    'DATA_AGENDAMENTO',g.data_operacional,
    'HORARIO_CHEGADA',case when g.modalidade<>'taxidog' then
      to_char(g.horario_chegada_comprometido at time zone 'America/Sao_Paulo','HH24:MI') end,
    'HORARIO_COLETA',case when g.modalidade='taxidog' then to_char(g.taxidog_coleta_inicio_snapshot,'HH24:MI') end,
    'HORARIO_FIM_COLETA',case when g.modalidade='taxidog' then to_char(g.taxidog_coleta_fim_snapshot,'HH24:MI') end,
    'HORARIO_ATENDIMENTO',to_char(a.inicio_operacional_planejado at time zone 'America/Sao_Paulo','HH24:MI'),
    'HORARIO_AGENDAMENTO',case when g.modalidade='normal' then
      to_char(g.horario_chegada_comprometido at time zone 'America/Sao_Paulo','HH24:MI')
      when g.modalidade='taxidog' and g.taxidog_coleta_inicio_snapshot is not null and g.taxidog_coleta_fim_snapshot is not null then
      'Coleta TaxiDog: '||to_char(g.taxidog_coleta_inicio_snapshot,'HH24:MI')||' às '||to_char(g.taxidog_coleta_fim_snapshot,'HH24:MI') end,
    'SERVICOS',(select string_agg(btrim(s.nome_snapshot),', ' order by s.ordem,s.id) from public.atendimento_servicos s
      where s.atendimento_id=a.id and s.ativo and nullif(btrim(s.nome_snapshot),'') is not null)
 )
 from public.atendimentos a join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
 where a.id=p_atendimento
$function$;
revoke all on function mensageria_interna.whatsapp_snapshot_horarios_atendimento(uuid) from public,anon,authenticated,service_role;
commit;