-- ESTADO ATUAL EM PRODUCAO (registro, lido do banco em 10/12/2026) - Último banho do pacote: contagem só de banhos.
-- Aplicada em produção em 09/12/2026 (regra ULTIMO_BANHO_PACOTE ligada desde 09/12/2026 17:34 UTC).
-- Só serviços listados em mensageria_interna.whatsapp_servicos_banho contam como banho; os demais (ex.: Tosa na tesoura
-- como adicional) contam como extras. NOVO SERVIÇO DE BANHO => inserir o id dele nesta tabela, senão vira "extra".

create table if not exists mensageria_interna.whatsapp_servicos_banho (
  servico_id uuid primary key references public.servicos(id) on delete restrict,
  criado_em timestamptz not null default now()
);

-- Conteúdo atual (09/12/2026 17:33 UTC):
--   0cfdc838-a451-4814-a55b-2fefaf37086b  Banho
--   deda7d02-7c7a-4fe2-a490-3170660bb2a3  Banho e tosa bebê
--   fcce11d2-1378-49be-a110-48f9ea0b0701  Banho e tosa na maquina
--   7b3f8145-6b40-4596-8e29-e3ce7acb3a83  Banho e tosa na tesoura
insert into mensageria_interna.whatsapp_servicos_banho (servico_id) values
  ('0cfdc838-a451-4814-a55b-2fefaf37086b'),
  ('deda7d02-7c7a-4fe2-a490-3170660bb2a3'),
  ('fcce11d2-1378-49be-a110-48f9ea0b0701'),
  ('7b3f8145-6b40-4596-8e29-e3ce7acb3a83')
on conflict (servico_id) do nothing;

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
      count(*) filter (where estado_comercial<>'consumido') pendentes_ciclo,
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
