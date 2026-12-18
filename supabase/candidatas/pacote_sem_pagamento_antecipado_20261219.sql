-- ============================================================================
-- ITEM 3 (HML): pacote sem pagamento antecipado.
-- Hoje o banco recusa concluir um atendimento de pacote enquanto o pacote nao esta pago por inteiro
-- (gatilho exigir_pagamento_pacote_045, erro P0045). Esta migration deixa o gatilho existir, mas sem recusar:
-- os servicos podem ser concluidos mesmo com o pagamento pendente. A cobranca continua pelo Financeiro (data ancora = primeiro banho do ciclo).
-- Nada de dinheiro e alterado. A renovacao do proximo ciclo passa a ser feita pela Edge renovar-contrato (limite de ciclos em atraso).
-- Rollback: pacote_sem_pagamento_antecipado_20261219_rollback.sql (devolve a regra antiga, igual ao HML antes).
-- ============================================================================
begin;
create or replace function public.exigir_pagamento_pacote_045()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'pg_catalog'
as $function$
begin
  -- Item 3: concluir o servico NAO exige mais o pacote pago. O saldo segue como divida (Financeiro > A receber).
  return new;
end;
$function$;
commit;
