-- F02: integração prospectiva. Candidata, fora de migrations.
-- A instalação não ativa o corte, não importa histórico, nem escreve valores no livro.
-- Escopo único explícito para o legado da KAZA PET. Multiloja exige roteamento próprio.
create table financeiro_interno.corte_comercial (
  singleton boolean primary key default true check(singleton),
  escopo_id uuid not null unique references financeiro_interno.escopos(id),
  ativado_em timestamptz not null default clock_timestamp(),
  ativado_por uuid not null references auth.users(id)
);
create table financeiro_interno.recebimentos_capturados (
  escopo_id uuid not null references financeiro_interno.corte_comercial(escopo_id),
  origem_tipo text not null check(origem_tipo in ('atendimento','pacote')),
  origem_id uuid not null,
  capturado_em timestamptz not null default clock_timestamp(),
  primary key(origem_tipo,origem_id)
);
alter table financeiro_interno.corte_comercial enable row level security;
alter table financeiro_interno.recebimentos_capturados enable row level security;
create trigger corte_imutavel before update or delete on financeiro_interno.corte_comercial
 for each row execute function financeiro_interno.negar_mutacao();
create trigger captura_imutavel before update or delete on financeiro_interno.recebimentos_capturados
 for each row execute function financeiro_interno.negar_mutacao();

-- A ativação serializa com INSERT nas duas fontes. Não admite ajuste retroativo do corte.
-- Nenhum SELECT de histórico ou backfill é realizado. O corte é a fronteira transacional,
-- não a data efetiva informada pelo operador.
create function financeiro_interno.ativar_corte_comercial(p_escopo uuid)
returns timestamptz language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare v_usuario uuid; v_corte financeiro_interno.corte_comercial%rowtype;
begin
  v_usuario:=financeiro_interno.exigir_permissao(p_escopo,'permissoes.gerir');
  perform pg_advisory_xact_lock(hashtextextended('financeiro:corte_comercial',0));
  select * into v_corte from financeiro_interno.corte_comercial where singleton;
  if found then
    if v_corte.escopo_id<>p_escopo then raise exception using errcode='55000',message='FINANCEIRO_CORTE_JA_ATIVO'; end if;
    return v_corte.ativado_em;
  end if;
  -- NOWAIT/timeout impedem esperar indefinidamente por operações comerciais em andamento.
  lock table public.atendimento_recebimentos,public.contrato_eventos in share row exclusive mode;
  perform id from financeiro_interno.escopos where id=p_escopo for update;
  v_usuario:=financeiro_interno.exigir_permissao(p_escopo,'permissoes.gerir');
  insert into financeiro_interno.corte_comercial(escopo_id,ativado_por)
    values(p_escopo,v_usuario) returning * into v_corte;
  return v_corte.ativado_em;
end
$$;

-- Captura somente INSERT real depois do corte, na mesma transação da fonte.
-- UPDATE posterior para completar data efetiva não cria nova captura.
-- Antes da ativação, não há registro. Sem envio, sem processamento assíncrono.
create function financeiro_interno.capturar_recebimento_comercial()
returns trigger language plpgsql security definer set search_path='' as $$
declare v_tipo text; v_escopo uuid;
begin
  if tg_relid='public.atendimento_recebimentos'::regclass then
    v_tipo:='atendimento';
  elsif tg_relid='public.contrato_eventos'::regclass then
    if new.tipo<>'pagamento_integral_ciclo' then return new; end if;
    v_tipo:='pacote';
  else
    raise exception using errcode='55000',message='FINANCEIRO_FONTE_INVALIDA';
  end if;
  select escopo_id into v_escopo from financeiro_interno.corte_comercial where singleton;
  if v_escopo is null then return new; end if;
  insert into financeiro_interno.recebimentos_capturados(escopo_id,origem_tipo,origem_id)
    values(v_escopo,v_tipo,new.id);
  return new;
end
$$;
create trigger financeiro_f02_capturar_recebimento after insert on public.atendimento_recebimentos
 for each row execute function financeiro_interno.capturar_recebimento_comercial();
create trigger financeiro_f02_capturar_pagamento_ciclo after insert on public.contrato_eventos
 for each row execute function financeiro_interno.capturar_recebimento_comercial();

-- A fonte permanece o registro comercial original. Nenhum valor é copiado de pagamentos antigos.
-- A visão lê a versão final da transação, inclusive data/operador escritos pela RPC 056.
-- Dados ausentes, inconsistentes ou anteriores ao dia de abertura ficam em revisão, não em receita.
create view financeiro_interno.recebimentos_prospectivos with(security_invoker=true) as
with base as (
  select f.escopo_id,f.origem_tipo,f.origem_id,f.capturado_em,c.ativado_em,
    r.atendimento_id,null::uuid as contrato_id,null::uuid as ciclo_id,g.cliente_id,
    r.valor,r.forma_pagamento,r.data_efetiva_recebimento as data_efetiva,r.registrado_por,
    r.id is not null and a.id is not null and g.id is not null as vinculo_valido
  from financeiro_interno.recebimentos_capturados f
  join financeiro_interno.corte_comercial c using(escopo_id)
  left join public.atendimento_recebimentos r on r.id=f.origem_id
  left join public.atendimentos a on a.id=r.atendimento_id
  left join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
  where f.origem_tipo='atendimento'
  union all
  select f.escopo_id,f.origem_tipo,f.origem_id,f.capturado_em,c.ativado_em,
    a.id,e.contrato_id,ci.id,ct.cliente_id,
    case when jsonb_typeof(e.detalhes->'valor')='number' then (e.detalhes->>'valor')::numeric end,
    e.detalhes->>'formaPagamento',e.data_efetiva_recebimento,e.registrado_por,
    e.id is not null and e.tipo='pagamento_integral_ciclo' and ci.id is not null
      and ci.situacao_financeira='pago' and ct.id is not null and a.id is not null and g.cliente_id=ct.cliente_id
      and a.pet_id=ct.pet_id
  from financeiro_interno.recebimentos_capturados f
  join financeiro_interno.corte_comercial c using(escopo_id)
  left join public.contrato_eventos e on e.id=f.origem_id
  left join public.contratos ct on ct.id=e.contrato_id
  left join public.contrato_ciclos ci on ci.contrato_id=e.contrato_id and ci.id::text=e.detalhes->>'cicloId'
  left join public.atendimentos a on a.id::text=e.detalhes->>'atendimentoId'
  left join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
  where f.origem_tipo='pacote'
)
select escopo_id,origem_tipo,origem_id,capturado_em,atendimento_id,contrato_id,ciclo_id,cliente_id,
  case when valor between 0.01 and 10000000000 and valor*100=trunc(valor*100) then (valor*100)::bigint end as centavos,
  forma_pagamento,data_efetiva,registrado_por,
  case
    when vinculo_valido is not true or cliente_id is null then 'revisao_vinculo'
    when valor is null or not (valor between 0.01 and 10000000000) or valor*100<>trunc(valor*100) then 'revisao_valor'
    when forma_pagamento is null or forma_pagamento not in ('pix','dinheiro','debito','credito','outro') then 'revisao_forma'
    when registrado_por is null or data_efetiva is null then 'revisao_metadados'
    when data_efetiva>(capturado_em at time zone 'America/Sao_Paulo')::date then 'revisao_data_futura'
    when data_efetiva<(ativado_em at time zone 'America/Sao_Paulo')::date then 'revisao_anterior_abertura'
    else 'elegivel'
  end as situacao
from base;

revoke all on financeiro_interno.corte_comercial,financeiro_interno.recebimentos_capturados,financeiro_interno.recebimentos_prospectivos from public,anon,authenticated,service_role;
revoke all on function financeiro_interno.ativar_corte_comercial(uuid),financeiro_interno.capturar_recebimento_comercial() from public,anon,authenticated,service_role;
