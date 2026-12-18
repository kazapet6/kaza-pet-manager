-- ROLLBACK do item 5. Remove as funcoes e as colunas novas. Os saldos continuam na tabela (situacao volta a existir como estava).
begin;
drop function if exists public.financeiro_saldo_resolver(uuid,uuid,text);
drop function if exists public.financeiro_saldos_a_resolver();
alter table public.atendimento_remarcacao_mudancas_060 drop constraint if exists atend_remarc_mud_060_resolucao_check;
alter table public.atendimento_remarcacao_mudancas_060 drop constraint if exists atend_remarc_mud_060_origem_check;
-- Saldos ja marcados como resolvidos voltam a 'resolvido' sem data (a coluna situacao ja existia antes).
alter table public.atendimento_remarcacao_mudancas_060 drop column if exists observacao_resolucao, drop column if exists resolvido_por, drop column if exists resolvido_em, drop column if exists origem;
commit;
