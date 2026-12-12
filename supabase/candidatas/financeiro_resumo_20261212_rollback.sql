-- ROLLBACK de financeiro_resumo_20261212.sql. Só remove a função de leitura; nenhum dado é tocado.
drop function if exists public.financeiro_resumo(date, date);
