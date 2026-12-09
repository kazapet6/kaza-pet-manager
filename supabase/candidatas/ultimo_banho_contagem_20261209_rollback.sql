-- ROLLBACK de ultimo_banho_contagem_20261209.sql. Não aplicar sem o "sim" do dono.
-- Volta a função a contar todos os créditos do ciclo e remove a lista de serviços de banho.
begin;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_snapshot_ultimo_do_pacote(p_ciclo uuid, p_atendimento uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with creditos as materialized (
    select c.estado_comercial,c.atendimento_atual_id
    from public.contrato_creditos_contexto_044 c
    where c.ciclo_id=p_ciclo and c.estado_comercial<>'perdido'
  ), contagens as (
    select count(*) total,
      count(*) filter (where estado_comercial='consumido') consumidos,
      count(*) filter (where estado_comercial<>'consumido') pendentes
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
  where ci.id=p_ciclo and ct.pendentes=0 and ct.total>0 and exists (
    select 1 from creditos x where x.atendimento_atual_id=a.id and x.estado_comercial='consumido'
  )
  limit 1
$function$;

drop table if exists mensageria_interna.whatsapp_servicos_banho;

commit;
