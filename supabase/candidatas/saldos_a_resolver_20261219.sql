-- ITEM 5 (HML): "Saldos a resolver" no Financeiro.
-- Le a tabela atendimento_remarcacao_mudancas_060 (e o que o item 2 gravar nela). NAO devolve dinheiro,
-- NAO mexe em pagamento recebido, NAO entra em "Esta devendo" nem no DRE.
-- Rollback: saldos_a_resolver_20261219_rollback.sql
begin;
alter table public.atendimento_remarcacao_mudancas_060
  add column if not exists origem text not null default 'remarcacao',
  add column if not exists resolvido_em timestamptz,
  add column if not exists resolvido_por uuid,
  add column if not exists observacao_resolucao text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'atend_remarc_mud_060_origem_check') then
    alter table public.atendimento_remarcacao_mudancas_060 add constraint atend_remarc_mud_060_origem_check
      check (origem in ('remarcacao','troca_servico','adicional'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'atend_remarc_mud_060_resolucao_check') then
    alter table public.atendimento_remarcacao_mudancas_060 add constraint atend_remarc_mud_060_resolucao_check
      check ((situacao = 'resolvido') = (resolvido_em is not null));
  end if;
end $$;
update public.atendimento_remarcacao_mudancas_060 set origem = 'troca_servico' where mudou_servicos and origem = 'remarcacao';
grant select, update (origem, situacao, resolvido_em, resolvido_por, observacao_resolucao) on public.atendimento_remarcacao_mudancas_060 to service_role;

create or replace function public.financeiro_saldos_a_resolver()
returns jsonb language sql stable security definer set search_path to 'pg_catalog' as $f$
  select jsonb_build_object('status','ok',
    'total', coalesce(sum(x.saldo_a_devolver),0),
    'itens', coalesce(jsonb_agg(jsonb_build_object('id',x.chave_idempotencia,'atendimentoId',x.atendimento_id,'cliente',x.cliente,'pet',x.pet,
      'origem',x.origem,'saldo',x.saldo_a_devolver,'recebido',x.total_recebido,'valorDepois',x.valor_depois,'data',x.criado_em) order by x.criado_em desc),'[]'::jsonb))
  from (
    select m.*, cl.nome as cliente, coalesce(a.pet_nome_snapshot, pt.nome) as pet
    from public.atendimento_remarcacao_mudancas_060 m
    join public.atendimentos a on a.id = m.atendimento_id
    left join public.pets pt on pt.id = a.pet_id
    left join public.clientes cl on cl.id = pt.cliente_id
    where m.situacao = 'pendente' and m.saldo_a_devolver > 0
  ) x
$f$;
revoke all on function public.financeiro_saldos_a_resolver() from public, anon, authenticated;
grant execute on function public.financeiro_saldos_a_resolver() to service_role;

create or replace function public.financeiro_saldo_resolver(p_usuario uuid, p_id uuid, p_observacao text)
returns jsonb language plpgsql security definer set search_path to 'pg_catalog' as $f$
declare m public.atendimento_remarcacao_mudancas_060%rowtype; obs text := btrim(coalesce(p_observacao,''));
begin
  if p_id is null or not exists (select 1 from auth.users where id = p_usuario and raw_app_meta_data->>'role' = 'internal') then
    return jsonb_build_object('status','invalido','codigo','DADOS_INVALIDOS','mensagem','Dados inválidos.'); end if;
  if length(obs) < 3 or length(obs) > 500 then
    return jsonb_build_object('status','invalido','codigo','OBSERVACAO_OBRIGATORIA','mensagem','Escreva como o saldo foi resolvido (mínimo 3 letras).'); end if;
  select * into m from public.atendimento_remarcacao_mudancas_060 where chave_idempotencia = p_id for update;
  if not found then return jsonb_build_object('status','invalido','codigo','NAO_ENCONTRADO','mensagem','Saldo não encontrado.'); end if;
  if m.situacao = 'resolvido' then return jsonb_build_object('status','resolvido','reutilizado',true,'id',p_id); end if;
  update public.atendimento_remarcacao_mudancas_060 set situacao = 'resolvido', resolvido_em = now(), resolvido_por = p_usuario, observacao_resolucao = obs where chave_idempotencia = p_id;
  return jsonb_build_object('status','resolvido','reutilizado',false,'id',p_id);
end $f$;
revoke all on function public.financeiro_saldo_resolver(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.financeiro_saldo_resolver(uuid,uuid,text) to service_role;
commit;
