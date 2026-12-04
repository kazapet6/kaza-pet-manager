-- F04C: distinguir passivo reservado de crédito livre nos relatórios e recibos.
create or replace function financeiro_interno.painel_f08(p_inicio date,p_fim date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s uuid; corte date; hoje date:=(statement_timestamp() at time zone 'America/Sao_Paulo')::date;
 v jsonb; v_receber numeric; v_atraso numeric; v_pagar numeric; v_previsto numeric; v_credito numeric; v_adiantamento numeric;
 v_bruto numeric; v_taxas numeric; v_estornos numeric; v_pago numeric; v_disponivel numeric;
 v_receita numeric; v_despesa numeric; v_diferida numeric; v_series jsonb; v_cat jsonb; v_a_conciliar numeric;
begin
 if auth.uid() is null then raise exception using errcode='42501',message='FINANCEIRO_SEM_PERMISSAO'; end if;
 select escopo_id,(ativado_em at time zone 'America/Sao_Paulo')::date into s,corte from financeiro_interno.corte_comercial where singleton;
 if s is null then raise exception using errcode='55000',message='FINANCEIRO_INATIVO'; end if;
 perform financeiro_interno.exigir_permissao(s,'relatorios.consultar');
 if p_inicio is null or p_fim is null or p_inicio>p_fim or p_fim>hoje or p_fim-p_inicio>366 then
 raise exception using errcode='22023',message='FINANCEIRO_PERIODO_INVALIDO'; end if;
 -- Um mês pode começar antes do corte; os dados continuam prospectivos.
 select coalesce(sum(bruto_centavos),0) into v_bruto from financeiro_interno.recebimentos_clientes where escopo_id=s and data_efetiva between p_inicio and p_fim;
 select coalesce(sum(f.taxa_centavos),0) into v_taxas from financeiro_interno.recebimento_formas f join financeiro_interno.recebimentos_clientes r on r.id=f.recebimento_id
 where r.escopo_id=s and r.data_efetiva between p_inicio and p_fim;
 select coalesce(sum(r.bruto_centavos),0) into v_estornos from financeiro_interno.estornos_recebimento e join financeiro_interno.recebimentos_clientes r on r.id=e.recebimento_id
 join financeiro_interno.solicitacoes_ajuste a on a.id=e.solicitacao_id where e.escopo_id=s and a.data_efetiva between p_inicio and p_fim;
 select coalesce(sum(centavos),0) into v_pago from financeiro_interno.pagamentos_despesa where escopo_id=s and data_efetiva between p_inicio and p_fim;
 select coalesce(sum(case when p.lado='D' then p.centavos else -p.centavos end),0) into v_disponivel
 from financeiro_interno.partidas p join financeiro_interno.lancamentos l on l.id=p.lancamento_id join financeiro_interno.contas c on c.id=p.conta_id
 where p.escopo_id=s and c.classificacao='disponivel' and l.data_efetiva<=p_fim;
 -- Posição na data final: não usar saldos atuais para período passado.
 with saldos as (
 select o.vencimento,o.centavos-
 coalesce((select sum(b.centavos) from financeiro_interno.baixas_receber b join financeiro_interno.recebimentos_clientes r on r.id=b.recebimento_id
  where b.obrigacao_id=o.id and r.data_efetiva<=p_fim and not exists(select 1 from financeiro_interno.estornos_recebimento e join financeiro_interno.solicitacoes_ajuste a on a.id=e.solicitacao_id
   where e.recebimento_id=r.id and a.data_efetiva<=p_fim)),0)-
 coalesce((select sum(b.centavos) from financeiro_interno.baixas_ajuste b join financeiro_interno.solicitacoes_ajuste a on a.id=b.solicitacao_id where b.obrigacao_id=o.id and a.data_efetiva<=p_fim),0) saldo
 from financeiro_interno.obrigacoes_receber o where o.escopo_id=s and (o.ocorrido_em at time zone 'America/Sao_Paulo')::date<=p_fim
 )
 select coalesce(sum(saldo),0),coalesce(sum(saldo) filter(where vencimento<p_fim),0) into v_receber,v_atraso from saldos;
 select coalesce(sum(d.centavos-coalesce((select sum(p.centavos) from financeiro_interno.pagamentos_despesa p where p.despesa_id=d.id and p.data_efetiva<=p_fim),0)),0)
 into v_pagar from financeiro_interno.despesas d where d.escopo_id=s and d.competencia<=p_fim;
 -- Projeção corrente (não reconstrói previsões conhecidas no passado).
 select coalesce(sum(saldo_centavos),0) into v_previsto from financeiro_interno.saldos_pagar
 where escopo_id=s and vencimento>hoje and vencimento<=hoje+30;
 select coalesce(sum(credito_gerado-credito_utilizado),0) into v_credito from financeiro_interno.recebimentos_clientes where escopo_id=s and data_efetiva<=p_fim;
 select coalesce(sum(a.centavos),0) into v_adiantamento from financeiro_interno.adiantamentos_atendimento a
 join financeiro_interno.recebimentos_clientes r on r.id=a.recebimento_id
 where a.escopo_id=s and r.data_efetiva<=p_fim and not exists(
  select 1 from financeiro_interno.aplicacoes_adiantamento z join financeiro_interno.recebimentos_clientes x on x.id=z.recebimento_aplicacao_id
  where z.adiantamento_id=a.id and x.data_efetiva<=p_fim);
 v_credito:=v_credito-v_adiantamento;
 select coalesce(sum(liquido_centavos),0) into v_a_conciliar from financeiro_interno.cartoes_pendentes
 where escopo_id=s and data_efetiva<=p_fim and (data_liquidacao is null or data_liquidacao>p_fim);
 select coalesce(sum(case when p.lado='C' then p.centavos else -p.centavos end) filter(where c.natureza='receita'),0),
 coalesce(sum(case when p.lado='D' then p.centavos else -p.centavos end) filter(where c.natureza='despesa'),0)
 into v_receita,v_despesa from financeiro_interno.partidas p join financeiro_interno.lancamentos l on l.id=p.lancamento_id join financeiro_interno.contas c on c.id=p.conta_id
 where p.escopo_id=s and l.data_efetiva between p_inicio and p_fim;
 select coalesce(sum(case when p.lado='C' then p.centavos else -p.centavos end),0) into v_diferida
 from financeiro_interno.partidas p join financeiro_interno.lancamentos l on l.id=p.lancamento_id join financeiro_interno.contas c on c.id=p.conta_id
 where p.escopo_id=s and c.classificacao='receita_diferida' and l.data_efetiva<=p_fim;
 select coalesce(jsonb_agg(jsonb_build_object('mes',mes,'entradas',entradas::text,'saidas',saidas::text) order by mes),'[]'::jsonb) into v_series from (
 select to_char(m,'YYYY-MM') mes,
 coalesce((select sum(r.bruto_centavos) from financeiro_interno.recebimentos_clientes r where r.escopo_id=s and r.data_efetiva between p_inicio and p_fim and date_trunc('month',r.data_efetiva::timestamp)=m),0) entradas,
 coalesce((select sum(p.centavos) from financeiro_interno.pagamentos_despesa p where p.escopo_id=s and p.data_efetiva between p_inicio and p_fim and date_trunc('month',p.data_efetiva::timestamp)=m),0) saidas
 from generate_series(date_trunc('month',p_inicio::timestamp),date_trunc('month',p_fim::timestamp),interval '1 month') m
 ) q;
 select coalesce(jsonb_agg(jsonb_build_object('categoria',nome,'centavos',total::text) order by total desc,nome),'[]'::jsonb) into v_cat from (
 select c.nome,sum(p.centavos) total from financeiro_interno.pagamentos_despesa p join financeiro_interno.despesas d on d.id=p.despesa_id
 join financeiro_interno.categorias_despesa c on c.id=d.categoria_id where p.escopo_id=s and p.data_efetiva between p_inicio and p_fim group by c.nome
 ) q;
 return jsonb_build_object('inicio',p_inicio,'fim',p_fim,'abertura',corte,'bruto',v_bruto::text,'taxas',v_taxas::text,'estornos',v_estornos::text,
 'liquido', (v_bruto-v_taxas-v_estornos)::text,'despesasPagas',v_pago::text,'resultadoCaixa',(v_bruto-v_taxas-v_estornos-v_pago)::text,
 'saldoGerencial',v_disponivel::text,'receber',v_receber::text,'atrasado',v_atraso::text,'pagar',v_pagar::text,'previsto30Dias',v_previsto::text,
 'creditoClientes',v_credito::text,'adiantamentosClientes',v_adiantamento::text,'cartaoAConciliar',v_a_conciliar::text,'receitaCompetencia',v_receita::text,'despesaCompetencia',v_despesa::text,
 'resultadoCompetencia',(v_receita-v_despesa)::text,'receitaDiferida',v_diferida::text,'serie',v_series,'categorias',v_cat,
 'dreParcial',true);
end
$$;


create or replace function financeiro_interno.recibo_f09(p_recebimento uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s uuid; r financeiro_interno.recebimentos_clientes%rowtype; nome text; formas jsonb; baixas jsonb; estornado boolean; reservado bigint; aplicado bigint; disponivel bigint;
begin
 if auth.uid() is null then raise exception using errcode='42501',message='FINANCEIRO_SEM_PERMISSAO'; end if;
 select escopo_id into s from financeiro_interno.corte_comercial where singleton;
 if s is null then raise exception using errcode='55000',message='FINANCEIRO_INATIVO'; end if;
 perform financeiro_interno.exigir_permissao(s,'receber.consultar');
 select * into r from financeiro_interno.recebimentos_clientes where escopo_id=s and id=p_recebimento;
 if not found then raise exception using errcode='22023',message='FINANCEIRO_RECIBO_INEXISTENTE'; end if;
 select c.nome into strict nome from public.clientes c where c.id=r.cliente_id;
 select coalesce(jsonb_agg(jsonb_build_object('forma',f.forma,'valor',f.centavos::text) order by f.ordem),'[]'::jsonb) into formas
 from financeiro_interno.recebimento_formas f where f.recebimento_id=r.id;
 select coalesce(jsonb_agg(jsonb_build_object('origem',o.origem_tipo,'vencimento',o.vencimento,'valor',b.centavos::text) order by o.vencimento,o.id),'[]'::jsonb) into baixas
 from financeiro_interno.baixas_receber b join financeiro_interno.obrigacoes_receber o on o.id=b.obrigacao_id where b.recebimento_id=r.id;
 estornado:=exists(select 1 from financeiro_interno.estornos_recebimento where recebimento_id=r.id);
 select coalesce(sum(centavos),0)::bigint into reservado from financeiro_interno.adiantamentos_atendimento where recebimento_id=r.id;
 select coalesce(sum(a.centavos),0)::bigint into aplicado from financeiro_interno.aplicacoes_adiantamento z
 join financeiro_interno.adiantamentos_atendimento a on a.id=z.adiantamento_id where z.recebimento_aplicacao_id=r.id;
 disponivel:=r.credito_gerado-reservado;
 return jsonb_build_object('reciboId',r.id,'dataEfetiva',r.data_efetiva,'cliente',nome,
 'bruto',r.bruto_centavos::text,'creditoUtilizado',(r.credito_utilizado-aplicado)::text,'creditoGerado',disponivel::text,'adiantamentoReservado',reservado::text,'adiantamentoAplicado',aplicado::text,'baixado',r.baixado_centavos::text,
 'formas',formas,'baixas',baixas,'estornado',estornado);
end
$$;
