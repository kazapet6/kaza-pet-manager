CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_snapshot_uso_credito(p_ciclo uuid, p_servico uuid, p_atendimento uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with creditos as materialized (
    select c.ocorrencia_id,c.estado_comercial,c.atendimento_atual_id,c.contrato_item_id,c.ordinal_no_item,c.ocorrencia_ordem
    from public.contrato_creditos_contexto_044 c
    where c.ciclo_id=p_ciclo and c.servico_id=p_servico
  ), contagens as (
    select count(*) total,
      count(*) filter (where estado_comercial='consumido') consumidos,
      count(*) filter (where estado_comercial in ('disponivel','reservado')) disponiveis
    from creditos
  ), ordenados as (
    select c.*, row_number() over (order by c.ocorrencia_ordem,c.ordinal_no_item,c.contrato_item_id,c.ocorrencia_id) as posicao
    from creditos c
  ), posicao_atual as (
    select min(posicao) as posicao
    from ordenados
    where atendimento_atual_id=p_atendimento and estado_comercial='consumido'
    having count(*)=1
  ), proximo as (
    select (a.inicio_operacional_planejado at time zone 'America/Sao_Paulo')::date as data_banho,
      to_char(a.inicio_operacional_planejado at time zone 'America/Sao_Paulo','HH24:MI') as horario_banho
    from creditos c join public.atendimentos a on a.id=c.atendimento_atual_id
    where c.estado_comercial='reservado' and a.status in ('agendado','confirmado')
      and a.inicio_operacional_planejado>statement_timestamp()
    order by a.inicio_operacional_planejado,c.ocorrencia_id limit 1
  )
  select jsonb_build_object(
    'NOME_PACOTE',k.pacote_nome_snapshot,'NOME_PET',coalesce(nullif(a.pet_nome_snapshot,''),k.pet_nome_snapshot),
    'NOME_TUTOR',c.nome,'NOME_EMPRESA',empresa.nome,
    'SALDO_CREDITOS',ct.disponiveis,'TOTAL_BANHOS_PACOTE',ct.total,'BANHOS_UTILIZADOS',ct.consumidos,
    'BANHOS_RESTANTES',ct.disponiveis,
    'POSICAO_BANHO_CICLO',pos.posicao,'BANHOS_POSTERIORES_CICLO',ct.total-pos.posicao,
    'STATUS_PAGAMENTO',ci.situacao_financeira,'VALOR_PACOTE',k.valor_pacote_calculado_snapshot,
    'VALOR_CONTRATO',k.valor_contratado,'DATA_INICIO_CICLO',ci.data_ancora_pretendida,
    'DATA_PROXIMO_BANHO',p.data_banho,'HORARIO_PROXIMO_BANHO',p.horario_banho
  )
  from public.contrato_ciclos ci
  join public.contratos k on k.id=ci.contrato_id
  join public.clientes c on c.id=k.cliente_id
  join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
  join mensageria_interna.empresas empresa on empresa.id=u.empresa_id
  join public.atendimentos a on a.id=p_atendimento and a.pet_id=k.pet_id and a.status='concluido'
  cross join contagens ct left join posicao_atual pos on true left join proximo p on true
  where ci.id=p_ciclo and exists (
    select 1 from creditos c where c.atendimento_atual_id=a.id and c.estado_comercial='consumido'
  )
$function$;

insert into public.mensageria_variaveis_catalogo (codigo,label,contextos,tipo,exemplo,obrigatoria,tratamento_ausencia,descricao_fonte) values
('POSICAO_BANHO_CICLO','Posição do banho no ciclo',array['pacotes'],'numero','2',false,'erro','Ordem do crédito de banho no ciclo, independente da sequência de conclusão.'),
('BANHOS_POSTERIORES_CICLO','Banhos posteriores no ciclo',array['pacotes'],'numero','2',false,'erro','Total de posições de banho contratadas após a posição atual; não representa saldo comercial.')
on conflict (codigo) do nothing;
