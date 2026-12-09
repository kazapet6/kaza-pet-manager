-- ROLLBACK de contratos_acoes_admin_20261209.sql. Não aplicar sem o "sim" do dono.
-- Remove as funções. A tabela de auditoria só é apagada se estiver vazia (para não perder registros).
begin;
drop function if exists public.contrato_acao_admin(jsonb);
drop function if exists public.contrato_acao_admin_previa(uuid);
do $r$
begin
  if exists(select 1 from public.contrato_acoes_admin_auditoria) then
    raise notice 'Tabela de auditoria mantida: tem registros.';
  else
    drop table public.contrato_acoes_admin_auditoria;
  end if;
end $r$;
commit;
