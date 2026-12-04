-- F04I: prévia de cancelamento proporcional de ciclo integralmente pago.
-- Apenas consulta, não cancela, não concede crédito e não devolve dinheiro.
-- Casos legados, créditos perdidos, estornos e ajustes precisam de revisão.
create function financeiro_interno.previa_cancelamento_ciclo_f04i(p_ciclo uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s uuid; o financeiro_interno.obrigacoes_receber%rowtype; ci public.contrato_ciclos%rowtype;
 ct public.contratos%rowtype; total numeric; consumido numeric; n integer; usados integer; itens jsonb;
begin
 if auth.uid() is null then raise exception using errcode='42501',message='FINANCEIRO_SEM_PERMISSAO';end if;
 select escopo_id into s from financeiro_interno.corte_comercial where singleton;
 if s is null then raise exception using errcode='55000',message='FINANCEIRO_INATIVO';end if;
 perform financeiro_interno.exigir_permissao(s,'ajustes.solicitar');
 select * into ci from public.contrato_ciclos where id=p_ciclo;
 if not found then raise exception using errcode='22023',message='FINANCEIRO_CICLO_INEXISTENTE';end if;
 select * into strict ct from public.contratos where id=ci.contrato_id;
 select * into o from financeiro_interno.obrigacoes_receber where escopo_id=s and origem_tipo='ciclo' and origem_id=ci.id;
 if o.id is null or o.cliente_id<>ct.cliente_id or o.centavos<>ct.valor_contratado*100 or ci.situacao_financeira<>'pago'
 or ci.estado not in ('reservado','em_andamento') or ct.status not in ('ativo','pausado')
 or not exists(select 1 from financeiro_interno.saldos_receber where id=o.id and saldo_centavos=0)
 or exists(select 1 from financeiro_interno.baixas_ajuste where obrigacao_id=o.id)
 or exists(select 1 from financeiro_interno.baixas_receber b join financeiro_interno.estornos_recebimento e on e.recebimento_id=b.recebimento_id where b.obrigacao_id=o.id)
 or not exists(select 1 from financeiro_interno.baixas_receber b join financeiro_interno.recebimentos_clientes r on r.id=b.recebimento_id
 join financeiro_interno.vinculos_recebimento_comercial v on v.recebimento_id=r.id and v.origem_tipo='pacote'
 where b.obrigacao_id=o.id and b.centavos=o.centavos and r.bruto_centavos=o.centavos and r.credito_utilizado=0)
 then raise exception using errcode='55000',message='FINANCEIRO_CANCELAMENTO_PACOTE_EM_REVISAO';end if;
 if exists(select 1 from public.contrato_ciclo_ocorrencia_itens x where x.ciclo_id=ci.id and x.estado_comercial in ('perdido','aguardando_decisao','revisao_legado'))
 then raise exception using errcode='55000',message='FINANCEIRO_CANCELAMENTO_CREDITOS_EM_REVISAO';end if;
 -- Cada crédito consumido deve ter evidência financeira; não estimar pela
 -- quantidade de agendamentos, que pode mudar em pulo/remarcação.
 if exists(select 1 from public.contrato_ciclo_ocorrencia_itens x
 left join financeiro_interno.rateios_ciclo rt on rt.escopo_id=s and rt.ciclo_id=x.ciclo_id and rt.item_id=x.contrato_item_id and rt.ordinal=x.ordinal_no_item
 left join financeiro_interno.receitas_consumo_pacote z on z.rateio_id=rt.id
 where x.ciclo_id=ci.id and (rt.id is null or (x.estado_comercial='consumido')<>(z.rateio_id is not null)))
 then raise exception using errcode='55000',message='FINANCEIRO_CANCELAMENTO_RATEIO_EM_REVISAO';end if;
 select count(*),count(z.rateio_id),coalesce(sum(rt.centavos),0),coalesce(sum(rt.centavos) filter(where z.rateio_id is not null),0)
 into n,usados,total,consumido from financeiro_interno.rateios_ciclo rt left join financeiro_interno.receitas_consumo_pacote z on z.rateio_id=rt.id
 where rt.escopo_id=s and rt.ciclo_id=ci.id and rt.obrigacao_id=o.id;
 if n=0 or total<>o.centavos or consumido>=total then raise exception using errcode='55000',message='FINANCEIRO_CANCELAMENTO_SEM_SALDO';end if;
 select coalesce(jsonb_agg(jsonb_build_object('servico',nome,'quantidade',q,'consumidos',usados_item,'valor',valor::text,'saldo',(valor-consumido_item)::text) order by nome,item_id),'[]'::jsonb)
 into itens from (
 select rt.item_id,i.servico_nome_snapshot nome,count(*) q,count(z.rateio_id) usados_item,sum(rt.centavos) valor,coalesce(sum(rt.centavos) filter(where z.rateio_id is not null),0) consumido_item
 from financeiro_interno.rateios_ciclo rt join public.contrato_itens i on i.id=rt.item_id
 left join financeiro_interno.receitas_consumo_pacote z on z.rateio_id=rt.id
 where rt.escopo_id=s and rt.ciclo_id=ci.id group by rt.item_id,i.servico_nome_snapshot
 ) x;
 return jsonb_build_object('cicloId',ci.id,'contratoId',ct.id,'valorContratado',total::text,'valorConsumido',consumido::text,
 'saldoProporcional',(total-consumido)::text,'creditosTotais',n,'creditosConsumidos',usados,'itens',itens,
 'opcoes',jsonb_build_array('credito','devolucao'),'exigeAprovacao',true,'somentePrevia',true);
end
$$;
create function public.financeiro_previa_cancelamento_ciclo_f04i(p_ciclo uuid)
returns jsonb language sql stable security invoker set search_path='' as $$
 select financeiro_interno.previa_cancelamento_ciclo_f04i(p_ciclo)
$$;
revoke all on function financeiro_interno.previa_cancelamento_ciclo_f04i(uuid),public.financeiro_previa_cancelamento_ciclo_f04i(uuid) from public,anon,authenticated,service_role;
grant execute on function financeiro_interno.previa_cancelamento_ciclo_f04i(uuid),public.financeiro_previa_cancelamento_ciclo_f04i(uuid) to authenticated;
