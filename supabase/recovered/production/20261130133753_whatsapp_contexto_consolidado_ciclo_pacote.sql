create function mensageria_interna.whatsapp_contexto_ciclo_pacote(p_empresa uuid,p_unidade uuid,p_ciclo uuid)
returns jsonb language sql stable set search_path='' as $$
select jsonb_build_object(
 'contrato_id',c.id,'ciclo_id',ci.id,'numero_ciclo',ci.numero,
 'nome_pacote',c.pacote_nome_snapshot,'nome_tutor',cl.nome,'nome_pet',c.pet_nome_snapshot,
 'valor_contratado',c.valor_contratado,'situacao_financeira',ci.situacao_financeira,
 'renovacao_automatica',c.renovacao_automatica,'modalidade',ci.modalidade_transporte_pretendida,
 'itens',(select jsonb_agg(jsonb_build_object('servico',i.servico_nome_snapshot,'quantidade',i.quantidade_por_ciclo) order by i.ordem_snapshot,i.id) from public.contrato_itens i where i.contrato_id=c.id),
 'agendamentos',(select jsonb_agg(jsonb_build_object('data',g.data_operacional,'horario',case when g.modalidade='taxidog' then to_char(g.taxidog_coleta_inicio_snapshot,'HH24:MI') else to_char(g.horario_chegada_comprometido at time zone 'America/Sao_Paulo','HH24:MI') end,'fim_transporte',case when g.modalidade='taxidog' then to_char(g.taxidog_coleta_fim_snapshot,'HH24:MI') else null end,'estado',a.status,'servicos',(select jsonb_agg(i.servico_nome_snapshot order by i.ordem_snapshot,i.id) from public.contrato_ciclo_ocorrencia_itens oi join public.contrato_itens i on i.id=oi.contrato_item_id where oi.ocorrencia_id=oc.id)) order by g.data_operacional,g.horario_chegada_comprometido,oc.ordem)
 from public.contrato_ciclo_ocorrencias oc join public.atendimentos a on a.id=oc.atendimento_id join public.grupos_agendamento g on g.id=a.grupo_agendamento_id where oc.ciclo_id=ci.id)
 )
from public.contrato_ciclos ci join public.contratos c on c.id=ci.contrato_id join public.clientes cl on cl.id=c.cliente_id
where ci.id=p_ciclo and c.status='ativo' and ci.estado in ('reservado','em_andamento','concluido') and ci.materializacao_estado='materializado'
and exists(select 1 from mensageria_interna.clientes_unidades u where u.cliente_id=c.cliente_id and (u.empresa_id,u.unidade_id)=(p_empresa,p_unidade))
and exists(select 1 from public.contrato_ciclo_ocorrencias oc where oc.ciclo_id=ci.id)
and not exists(select 1 from public.contrato_ciclo_ocorrencias oc left join public.atendimentos a on a.id=oc.atendimento_id left join public.grupos_agendamento g on g.id=a.grupo_agendamento_id where oc.ciclo_id=ci.id and (a.id is null or g.id is null or g.cliente_id is distinct from c.cliente_id or a.pet_id is distinct from c.pet_id))
$$;
revoke all on function mensageria_interna.whatsapp_contexto_ciclo_pacote(uuid,uuid,uuid) from public,anon,authenticated,service_role;