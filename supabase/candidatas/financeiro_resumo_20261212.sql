-- CANDIDATA (rascunho): Financeiro, Etapa 1 — SOMENTE LEITURA. NÃO aplicar em produção sem o "sim" do dono.
-- Aplicar primeiro só no HML. Não altera dados nem regras de pagamento.
-- Regras (nunca somar duas vezes):
--  * Pacote: evento 'pagamento_integral_ciclo' entra UMA vez por ciclo, na data efetiva. Banhos do pacote não somam de novo.
--  * Avulso e adicionais: atendimento_recebimentos (data efetiva; se faltar, a data do recebimento em America/Sao_Paulo).
--  * Deve (pacote): ciclo pendente, contrato ativo, ciclo não cancelado E data âncora <= hoje (America/Sao_Paulo).
--  * A vencer (pacote): mesmo ciclo pendente, mas com data âncora NO FUTURO. Fica fora de "deve" e da quantidade de devedores.
--  * Deve (avulso): atendimento concluído, não isento, com saldo > 0. Em atendimento de pacote só conta o que é adicional.
-- Só o serviço (service_role) executa; a Edge Function financeiro-resumo confere se quem chama é administrador.
set local lock_timeout = '2s';

create or replace function public.financeiro_resumo(p_inicio date, p_fim date)
 returns jsonb
 language plpgsql
 stable
 security definer
 set search_path to ''
as $function$
declare
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  r jsonb;
begin
  if p_inicio is null or p_fim is null or p_fim < p_inicio or p_fim - p_inicio > 366 then
    return jsonb_build_object('status','invalido','codigo','PERIODO_INVALIDO','mensagem','Período inválido.');
  end if;

  with pac as (
    select e.*, row_number() over (partition by e.detalhes->>'cicloId' order by e.ocorrido_em, e.id) rn
    from public.contrato_eventos e where e.tipo = 'pagamento_integral_ciclo'
  ), ent as (
    select 'pacote'::text origem, e.id::text id,
           coalesce(e.data_efetiva_recebimento, (e.ocorrido_em at time zone 'America/Sao_Paulo')::date) dia,
           coalesce((e.detalhes->>'valor')::numeric, 0) valor,
           case when e.detalhes->>'formaPagamento' in ('pix','dinheiro','debito','credito') then e.detalhes->>'formaPagamento' else 'outro' end forma,
           cl.nome cliente, ct.pet_nome_snapshot pet, ct.pacote_nome_snapshot descricao,
           ct.id contrato_id, null::uuid atendimento_id, null::date data_atendimento
    from pac e join public.contratos ct on ct.id = e.contrato_id
    left join public.clientes cl on cl.id = ct.cliente_id
    where e.rn = 1
    union all
    select 'avulso', rc.id::text,
           coalesce(rc.data_efetiva_recebimento, (rc.recebido_em at time zone 'America/Sao_Paulo')::date),
           rc.valor,
           case when rc.forma_pagamento in ('pix','dinheiro','debito','credito') then rc.forma_pagamento else 'outro' end,
           cl.nome, coalesce(a.pet_nome_snapshot, pt.nome),
           (select string_agg(s.nome_snapshot, ' + ' order by s.ordem) from public.atendimento_servicos s where s.atendimento_id = a.id and s.ativo),
           null::uuid, a.id, (a.inicio_planejado at time zone 'America/Sao_Paulo')::date
    from public.atendimento_recebimentos rc
    join public.atendimentos a on a.id = rc.atendimento_id
    left join public.pets pt on pt.id = a.pet_id
    left join public.clientes cl on cl.id = pt.cliente_id
  ), per as (
    select * from ent where dia between p_inicio and p_fim
  ), dev as (
    select 'pacote'::text origem, c.id::text id, cl.nome cliente, ct.pet_nome_snapshot pet,
           ct.pacote_nome_snapshot || ' · ciclo ' || c.numero descricao,
           ct.valor_contratado saldo, c.data_ancora_pretendida data_ref,
           (v_hoje - c.data_ancora_pretendida) dias, ct.id contrato_id, null::uuid atendimento_id
    from public.contrato_ciclos c
    join public.contratos ct on ct.id = c.contrato_id
    left join public.clientes cl on cl.id = ct.cliente_id
    where c.situacao_financeira = 'pendente' and ct.status = 'ativo' and c.estado <> 'cancelado'
      and c.data_ancora_pretendida <= v_hoje
    union all
    select 'avulso', x.id::text, x.cliente, x.pet, x.descricao, x.saldo, x.data_ref, greatest(v_hoje - x.data_ref, 0), null::uuid, x.id
    from (
      select a.id, cl.nome cliente, coalesce(a.pet_nome_snapshot, pt.nome) pet,
             (select string_agg(s.nome_snapshot, ' + ' order by s.ordem) from public.atendimento_servicos s where s.atendimento_id = a.id and s.ativo) descricao,
             (case when public.financeiro_pacote_045(a.id) is not null
                   then (select coalesce(sum(s.valor_final),0) from public.atendimento_servicos s where s.atendimento_id = a.id and s.ativo and s.adicional_pacote)
                   else a.valor_final end)
               - (select coalesce(sum(rc.valor),0) from public.atendimento_recebimentos rc where rc.atendimento_id = a.id) saldo,
             (coalesce(a.concluido_em, a.inicio_planejado) at time zone 'America/Sao_Paulo')::date data_ref
      from public.atendimentos a
      left join public.atendimento_financeiro af on af.atendimento_id = a.id
      left join public.pets pt on pt.id = a.pet_id
      left join public.clientes cl on cl.id = pt.cliente_id
      where a.status = 'concluido' and coalesce(af.isento, false) = false
    ) x where x.saldo > 0
  ), avencer as (
    select 'pacote'::text origem, c.id::text id, cl.nome cliente, ct.pet_nome_snapshot pet,
           ct.pacote_nome_snapshot || ' · ciclo ' || c.numero descricao,
           ct.valor_contratado valor, c.data_ancora_pretendida data_vencimento,
           (c.data_ancora_pretendida - v_hoje) dias_para_vencer, ct.id contrato_id
    from public.contrato_ciclos c
    join public.contratos ct on ct.id = c.contrato_id
    left join public.clientes cl on cl.id = ct.cliente_id
    where c.situacao_financeira = 'pendente' and ct.status = 'ativo' and c.estado <> 'cancelado'
      and c.data_ancora_pretendida > v_hoje
  )
  select jsonb_build_object('status','ok',
    'periodo', jsonb_build_object('inicio',p_inicio,'fim',p_fim,'hoje',v_hoje),
    'entrou', (select coalesce(sum(valor),0) from per),
    'pacotes', (select coalesce(sum(valor),0) from per where origem='pacote'),
    'avulsos', (select coalesce(sum(valor),0) from per where origem='avulso'),
    'devendo', (select coalesce(sum(saldo),0) from dev),
    'quantidadeDevedores', (select count(*) from dev),
    'aVencerTotal', (select coalesce(sum(valor),0) from avencer),
    'quantidadeAVencer', (select count(*) from avencer),
    'aVencer', (select coalesce(jsonb_agg(to_jsonb(t) order by t.data_vencimento, t.id), '[]'::jsonb) from (select * from avencer order by data_vencimento, id limit 500) t),
    'porForma', (select coalesce(jsonb_object_agg(f.forma, f.total), '{}'::jsonb) from (select forma, sum(valor) total from per group by forma) f),
    'entradas', (select coalesce(jsonb_agg(to_jsonb(t) order by t.dia desc, t.id), '[]'::jsonb) from (select * from per order by dia desc, id limit 500) t),
    'devedores', (select coalesce(jsonb_agg(to_jsonb(t) order by t.data_ref, t.id), '[]'::jsonb) from (select * from dev order by data_ref, id limit 500) t)
  ) into r;
  return r;
end;
$function$;

revoke all on function public.financeiro_resumo(date, date) from public, anon, authenticated;
grant execute on function public.financeiro_resumo(date, date) to service_role;
