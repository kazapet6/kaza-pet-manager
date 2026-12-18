-- ENSAIO do item 3 (somente HML, sempre desfeito): inadimplencia pela data ancora (primeiro banho do ciclo).
-- 1) ciclo pendente com ancora no futuro: NAO e devedor;  2) pago antes da ancora: nunca devedor;
-- 3) ancora ja passou sem pagar: vira devedor e entra na lista de cobranca (cobrar_hoje conforme as regras existentes);
-- 4) perdoado: sai da divida. Nao altera nenhuma regra de cobranca.
do $ensaio$
declare c public.contrato_ciclos%rowtype; hoje date; r record; res text[]:='{}'; achou boolean; devendo boolean; cobrar boolean;
begin
 select * into c from public.contrato_ciclos where situacao_financeira='pendente' order by data_ancora_pretendida limit 1;
 if c.id is null then raise exception 'sem ciclo pendente'; end if;
 -- 1) ancora no futuro (usa 'hoje' = 5 dias antes da ancora real do ciclo)
 hoje:=c.data_ancora_pretendida-5;
 select exists(select 1 from public.financeiro_dividas(null,hoje) d where d.ciclo_id=c.id and d.devendo) into achou;
 if achou then raise exception 'ancora futura nao deveria ser devedor'; end if; res:=res||'1 ok: ancora futura nao e devedor'::text;
 -- 2) paga antes da ancora (situacao pago): nao aparece
 update public.contrato_ciclos set situacao_financeira='pago' where id=c.id;
 select exists(select 1 from public.financeiro_dividas(null,c.data_ancora_pretendida+30) d where d.ciclo_id=c.id) into achou;
 if achou then raise exception 'ciclo pago nao deveria aparecer'; end if; res:=res||'2 ok: pago nunca devedor'::text;
 -- 3) nao pago e ancora passou
 update public.contrato_ciclos set situacao_financeira='pendente' where id=c.id;
 hoje:=c.data_ancora_pretendida+3;
 select coalesce(bool_or(d.devendo),false), coalesce(bool_or(d.cobrar_hoje),false) into devendo, cobrar from public.financeiro_dividas(null,hoje) d where d.ciclo_id=c.id;
 if not devendo then raise exception 'ancora vencida deveria ser devedor'; end if; res:=res||('3 ok: ancora vencida vira devedor (cobrar_hoje='||cobrar||')')::text;
 -- 4) perdoado sai
 update public.contrato_ciclos set situacao_financeira='perdoado' where id=c.id;
 select exists(select 1 from public.financeiro_dividas(null,hoje) d where d.ciclo_id=c.id and d.devendo) into achou;
 if achou then raise exception 'perdoado nao deveria ser devedor'; end if; res:=res||'4 ok: perdoado sai da divida'::text;
 raise exception 'ENSAIO_OK: %', array_to_string(res,' | ');
end $ensaio$;
