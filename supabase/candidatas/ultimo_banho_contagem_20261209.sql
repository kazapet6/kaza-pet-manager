-- RASCUNHO. NÃO APLICAR sem o "sim" do dono. Não foi aplicado em nenhum banco.
-- Último banho do pacote: os NÚMEROS da mensagem (total, utilizados, restantes) passam a contar só
-- serviços de BANHO. O GATILHO continua olhando todos os créditos do ciclo (nenhum pendente).
-- Ciclo sem nenhum crédito de banho (só extras): não envia.
-- Não muda texto de modelo da Meta nem liga/desliga regra. Rollback: ultimo_banho_contagem_20261209_rollback.sql
begin;

-- Trava: só segue se a função for a de hoje (conta tudo) e a lista ainda não existir.
do $guard$
declare d text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='mensageria_interna' and p.proname='whatsapp_snapshot_ultimo_do_pacote';
  if d is null or position('ct.pendentes=0' in d)=0 or position('whatsapp_servicos_banho' in d)>0 then
    raise exception 'GUARDA: whatsapp_snapshot_ultimo_do_pacote nao esta no estado esperado';
  end if;
  if to_regclass('mensageria_interna.whatsapp_servicos_banho') is not null then
    raise exception 'GUARDA: lista de servicos de banho ja existe';
  end if;
end $guard$;

-- Lista ÚNICA dos serviços que contam como "banho" nos números da mensagem.
-- Serviço novo: inserir uma linha aqui (e só aqui). Não existe coluna de categoria em public.servicos.
create table mensageria_interna.whatsapp_servicos_banho (
  servico_id uuid primary key references public.servicos(id) on delete restrict,
  criado_em timestamptz not null default now()
);
comment on table mensageria_interna.whatsapp_servicos_banho is
  'Serviços que contam como banho nos números do Último banho do pacote. Serviço novo: inserir uma linha.';
alter table mensageria_interna.whatsapp_servicos_banho enable row level security;
revoke all on table mensageria_interna.whatsapp_servicos_banho from public,anon,authenticated,service_role;

insert into mensageria_interna.whatsapp_servicos_banho(servico_id)
select id from public.servicos
where nome in ('Banho','Banho e tosa bebê','Banho e tosa na maquina','Banho e tosa na tesoura');

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_snapshot_ultimo_do_pacote(p_ciclo uuid, p_atendimento uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with creditos as materialized (
    select c.estado_comercial,c.atendimento_atual_id,
      exists(select 1 from mensageria_interna.whatsapp_servicos_banho b where b.servico_id=c.servico_id) as eh_banho
    from public.contrato_creditos_contexto_044 c
    where c.ciclo_id=p_ciclo and c.estado_comercial<>'perdido'
  ), contagens as (
    select
      -- gatilho: todos os créditos do ciclo (qualquer serviço)
      count(*) filter (where estado_comercial<>'consumido') pendentes_ciclo,
      -- números da mensagem: só banhos
      count(*) filter (where eh_banho) total,
      count(*) filter (where eh_banho and estado_comercial='consumido') consumidos,
      count(*) filter (where eh_banho and estado_comercial<>'consumido') pendentes
    from creditos
  )
  select jsonb_build_object(
    'NOME_PACOTE',k.pacote_nome_snapshot,'NOME_PET',coalesce(nullif(a.pet_nome_snapshot,''),k.pet_nome_snapshot),
    'NOME_TUTOR',c.nome,'NOME_EMPRESA',empresa.nome,
    'SALDO_CREDITOS',ct.pendentes,'TOTAL_BANHOS_PACOTE',ct.total,'BANHOS_UTILIZADOS',ct.consumidos,
    'BANHOS_RESTANTES',ct.pendentes,
    'STATUS_PAGAMENTO',ci.situacao_financeira,'VALOR_PACOTE',k.valor_pacote_calculado_snapshot,
    'VALOR_CONTRATO',k.valor_contratado,'DATA_INICIO_CICLO',ci.data_ancora_pretendida
  )
  from public.contrato_ciclos ci
  join public.contratos k on k.id=ci.contrato_id
  join public.clientes c on c.id=k.cliente_id
  join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
  join mensageria_interna.empresas empresa on empresa.id=u.empresa_id
  join public.atendimentos a on a.id=p_atendimento and a.pet_id=k.pet_id and a.status='concluido'
  cross join contagens ct
  where ci.id=p_ciclo and ct.pendentes_ciclo=0 and ct.total>0 and exists (
    select 1 from creditos x where x.atendimento_atual_id=a.id and x.estado_comercial='consumido'
  )
  limit 1
$function$;

commit;
