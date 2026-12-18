-- ROLLBACK do item 3 (banco): volta a exigir pagamento integral do pacote para concluir (regra 045 original).
begin;
create or replace function public.exigir_pagamento_pacote_045()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'pg_catalog'
as $function$
declare financeiro jsonb;
begin
  financeiro := public.financeiro_pacote_045(new.id);
  if (financeiro->>'valor')::numeric > 0 and financeiro->>'situacao' <> 'pago' then
    raise exception using errcode='P0045', message='PAGAMENTO_INTEGRAL_PACOTE_PENDENTE';
  end if;
  return new;
end;
$function$;
commit;
