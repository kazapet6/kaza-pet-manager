-- ROLLBACK da Financeiro Etapa 3 (HML). Segurança: se já existir despesa lançada, NÃO desfaz (nunca se perde lançamento).
set local lock_timeout = '2s';
do $m$
begin
  if exists (select 1 from public.financeiro_despesas) then
    raise exception 'Existem despesas lancadas. Nao desfazer sem decisao do dono.';
  end if;
end $m$;
drop function if exists public.financeiro_categoria_salvar(uuid, uuid, text, boolean);
drop function if exists public.financeiro_despesa_anular(uuid, uuid, text);
drop function if exists public.financeiro_despesa_pagar(uuid, uuid, date);
drop function if exists public.financeiro_despesa_editar(uuid, uuid, jsonb);
drop function if exists public.financeiro_despesa_lancar(uuid, jsonb);
drop function if exists public.financeiro_despesas_listar(date, date, uuid, text, boolean);
drop function if exists public.financeiro_dre(date, date);
drop function if exists public.financeiro_dre_periodo(date, date);
drop function if exists public.financeiro_entradas_periodo(date, date);
drop table if exists public.financeiro_despesas;
drop function if exists public.financeiro_despesas_nao_apagar();
drop table if exists public.financeiro_categorias_despesa;
