-- ENSAIO do item 3 (somente HML, sempre desfeito): antes da migration o banco recusa concluir pacote nao pago (P0045);
-- depois dela conclui. Termina em RAISE EXCEPTION: nada e gravado.
do $ensaio$
declare a uuid; antes text:='?'; depois text:='?'; st text; op uuid; r jsonb;
begin
 select at.id into a from public.atendimentos at join public.contrato_ciclo_ocorrencias o on o.atendimento_id=at.id
   where at.status in ('agendado','confirmado') and (public.financeiro_pacote_045(at.id)->>'valor')::numeric>0 and public.financeiro_pacote_045(at.id)->>'situacao'<>'pago' limit 1;
 if a is null then raise exception 'sem atendimento de pacote nao pago para ensaiar'; end if;
 select status into st from public.atendimentos where id=a;
 select id into op from auth.users where raw_app_meta_data->>'role'='internal' limit 1;
 -- antes (regra antiga restaurada, caso a migration ja esteja aplicada)
 execute $r$create or replace function public.exigir_pagamento_pacote_045() returns trigger language plpgsql security definer set search_path to 'pg_catalog' as $f$
   declare financeiro jsonb; begin financeiro := public.financeiro_pacote_045(new.id);
   if (financeiro->>'valor')::numeric > 0 and financeiro->>'situacao' <> 'pago' then raise exception using errcode='P0045', message='PAGAMENTO_INTEGRAL_PACOTE_PENDENTE'; end if; return new; end; $f$$r$;
 begin r:=public.alterar_status_atendimento_com_creditos(jsonb_build_object('atendimentoId',a,'statusEsperado',st,'novoStatus','concluido','usuarioId',op)); antes:='concluiu '||coalesce(r->>'status','?'); exception when sqlstate 'P0045' then antes:='recusou P0045'; end;
 -- depois (migration)
 execute $r$create or replace function public.exigir_pagamento_pacote_045() returns trigger language plpgsql security definer set search_path to 'pg_catalog' as $f$
   begin return new; end; $f$$r$;
 begin r:=public.alterar_status_atendimento_com_creditos(jsonb_build_object('atendimentoId',a,'statusEsperado',st,'novoStatus','concluido','usuarioId',op)); depois:='concluiu '||coalesce(r->>'status','?'); exception when sqlstate 'P0045' then depois:='recusou P0045'; end;
 if antes<>'recusou P0045' then raise exception 'esperava recusa antes da migration: %',antes; end if;
 if depois not like 'concluiu atualizado%' then raise exception 'esperava concluir depois da migration: %',depois; end if;
 raise exception 'ENSAIO_OK: antes=% depois=%', antes, depois;
end $ensaio$;
