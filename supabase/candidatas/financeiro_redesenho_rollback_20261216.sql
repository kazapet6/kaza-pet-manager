-- ROLLBACK do redesenho do Financeiro (só HML): volta as 3 funções ao que eram e remove as novas leituras e a chave geral.
-- Não mexe em dinheiro, despesas, perdões nem no piloto.
set local lock_timeout = '3s';

create function pg_temp.troca_uma_vez(t text, de text, para text) returns text language plpgsql as $f$
begin
  if (length(t) - length(replace(t, de, ''))) / length(de) <> 1 then raise exception 'trecho nao encontrado exatamente uma vez: %', left(de, 80); end if;
  return replace(t, de, para);
end $f$;

do $m$
declare v text;
begin
  v := pg_get_functiondef('public.financeiro_cobranca_gerar_eventos(timestamptz)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$if not public.financeiro_cobranca_geral() then return jsonb_build_object('status', 'desligada', 'criados', 0); end if;
  $a$, '');
  execute v;
  v := pg_get_functiondef('public.financeiro_cobranca_avaliar(uuid,timestamptz)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$
  if not public.financeiro_cobranca_geral() then return jsonb_build_object('ok', false, 'motivo', 'COBRANCA_GERAL_DESLIGADA'); end if;$a$, '');
  execute v;
  v := pg_get_functiondef('public.financeiro_cobranca_previa(date)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$'regraLigada', ligada, 'geral', public.financeiro_cobranca_geral(),$a$, $a$'regraLigada', ligada,$a$);
  execute v;
end $m$;

drop function if exists public.financeiro_feriado_definir(uuid, boolean);
drop function if exists public.financeiro_cobranca_regra_definir(uuid, text, boolean);
drop function if exists public.financeiro_cobranca_geral_definir(uuid, boolean);
drop function if exists public.financeiro_cobranca_historico(integer, text);
drop function if exists public.financeiro_cobranca_painel();
drop function if exists public.financeiro_dre_serie(date);
drop function if exists public.financeiro_perdoadas();
drop function if exists public.financeiro_a_receber();
drop function if exists public.financeiro_devendo_contagem();
drop function if exists public.financeiro_cobranca_geral();
delete from public.financeiro_config where chave = 'cobranca_geral_ligada';
