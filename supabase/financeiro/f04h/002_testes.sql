-- F04H: cálculos e consumo real de pacote em HML, exclusivamente rollback.
do $t$
declare u uuid;s uuid;a uuid;ci uuid;st text;v numeric;caixa uuid;dif uuid;rec uuid;ar uuid;cred uuid;o uuid;n int;
 dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;corte timestamptz;
 i1 uuid:='00000000-0000-0000-0000-000000000001';i2 uuid:='00000000-0000-0000-0000-000000000002';j jsonb;r jsonb;esperado numeric;
begin
 -- T01: arredondamento de centavos determinístico, sem sobra.
 j:=jsonb_build_array(jsonb_build_object('itemId',i1,'quantidade',3,'peso',1));
 if (select array_agg(centavos order by ordinal) from financeiro_interno.ratear_ciclo_f04h(100,j))<>array[34,33,33]::bigint[] then raise exception 'F04H T01';end if;
 -- T02: itens com peso diferente, soma igual ao contratado.
 j:=jsonb_build_array(jsonb_build_object('itemId',i1,'quantidade',2,'peso',50),jsonb_build_object('itemId',i2,'quantidade',1,'peso',100));
 if (select array_agg(centavos order by item_id,ordinal) from financeiro_interno.ratear_ciclo_f04h(17599,j))<>array[4400,4400,8799]::bigint[] then raise exception 'F04H T02';end if;
 -- T03: pesos nulos não permitem rateio fictício.
 begin
 perform * from financeiro_interno.ratear_ciclo_f04h(100,jsonb_build_array(jsonb_build_object('itemId',i1,'quantidade',3,'peso',0)));
 raise exception 'F04H T03';exception when invalid_parameter_value then null;end;
 -- T04: ordem de entrada não modifica distribuição.
 if (select array_agg(centavos order by item_id,ordinal) from financeiro_interno.ratear_ciclo_f04h(17599,j))<>
 (select array_agg(centavos order by item_id,ordinal) from financeiro_interno.ratear_ciclo_f04h(17599,jsonb_build_array(j->1,j->0))) then raise exception 'F04H T04';end if;
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F04H TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por) select s,u,x,u from unnest(array['contas.gerir','receber.registrar','receber.consultar','relatorios.consultar','ajustes.solicitar']) x;
 select x.atendimento_atual_id,i.id,ct.valor_contratado,x.status_atendimento,i.created_at-interval '1 day' into strict a,ci,v,st,corte
 from public.contrato_creditos_contexto_044 x join public.contrato_ciclos i on i.id=x.ciclo_id join public.contratos ct on ct.id=i.contrato_id
 where i.estado in ('reservado','em_andamento') and i.situacao_financeira='pendente' and ct.status='ativo'
 and ct.valor_contratado>0 and x.estado_comercial='reservado' and x.status_atendimento in ('agendado','confirmado','recebido','em_atendimento','aguardando_retirada','aguardando_entrega')
 and not exists(select 1 from public.contrato_ciclo_ocorrencia_itens z where z.ciclo_id=i.id and z.estado_comercial in ('consumido','perdido'))
 and not exists(select 1 from public.contrato_eventos e where e.tipo='pagamento_integral_ciclo' and e.detalhes->>'cicloId'=i.id::text)
 order by i.id,x.atendimento_atual_id limit 1;
 -- Corte retroativo é exclusivamente fixture. Produção nunca usa esta data.
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,corte,u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 ar:=financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 rec:=financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Receita','receita','resultado');
 dif:=financeiro_interno.criar_conta(s,'RECEITA_DIFERIDA','Diferida','passivo','receita_diferida');
 cred:=financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 o:=financeiro_interno.obrigacao_ciclo_f04(s,ci);
 -- T05 congelamento exato e idempotente.
 n:=financeiro_interno.congelar_rateio_f04h(s,ci);
 if n<1 or financeiro_interno.congelar_rateio_f04h(s,ci)<>n
 or (select sum(centavos) from financeiro_interno.rateios_ciclo where ciclo_id=ci)<>v*100 then raise exception 'F04H T05';end if;
 -- T06 pagamento integral não reconhece receita.
 insert into financeiro_interno.integridade_comercial(escopo_id,ativado_por) values(s,u);
 r:=financeiro_interno.receber_comercial_f04b(s,'pacote',a,gen_random_uuid(),(v*100)::bigint,'pix',dia,caixa);
 set constraints all immediate;set constraints all deferred;
 if r->>'financeiro'<>'registrado' or (select saldo_centavos from financeiro_interno.saldos where conta_id=dif)<>v*100
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=rec)<>0 then raise exception 'F04H T06';end if;
 select sum(rt.centavos) into esperado from financeiro_interno.rateios_ciclo rt join public.contrato_creditos_contexto_044 x
 on x.ciclo_id=rt.ciclo_id and x.contrato_item_id=rt.item_id and x.ordinal_no_item=rt.ordinal where rt.ciclo_id=ci and x.atendimento_atual_id=a and x.estado_comercial='reservado';
 -- I01 prévia antes do consumo: valor total, sem mutação.
 r:=public.financeiro_previa_cancelamento_ciclo_f04i(ci);
 if r->>'saldoProporcional'<>(v*100)::bigint::text or r->>'valorConsumido'<>'0' or not (r->>'somentePrevia')::boolean
 or not (r->>'exigeAprovacao')::boolean then raise exception 'F04I I01';end if;
 -- T07 conclusão comercial real consome crédito e reconhece receita na medida do rateio.
 r:=financeiro_interno.finalizar_atendimento_f04b(s,a,st);
 if r->>'status'<>'atualizado' then raise exception 'F04H T07 conclusão %',r;end if;
 set constraints all immediate;set constraints all deferred;
 if esperado is null or esperado<=0 or (select saldo_centavos from financeiro_interno.saldos where conta_id=rec)<>esperado
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=dif)<>v*100-esperado
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>v*100
 or not exists(select 1 from financeiro_interno.receitas_consumo_pacote z join public.contrato_credito_eventos e on e.id=z.evento_id where e.atendimento_id=a and e.tipo='atendimento_concluido') then raise exception 'F04H T07 saldos';end if;
 -- I02 prévia proporcional após o consumo real, sem mudar o caixa.
 r:=public.financeiro_previa_cancelamento_ciclo_f04i(ci);
 if (r->>'saldoProporcional')::numeric<>v*100-esperado or (r->>'valorConsumido')::numeric<>esperado
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>v*100 then raise exception 'F04I I02';end if;
 -- I03 ciclo inexistente e ACL.
 begin
 perform public.financeiro_previa_cancelamento_ciclo_f04i(gen_random_uuid());
 raise exception 'F04I I03';exception when invalid_parameter_value then null;end;
 if has_function_privilege('anon','public.financeiro_previa_cancelamento_ciclo_f04i(uuid)','EXECUTE')
 or has_function_privilege('service_role','public.financeiro_previa_cancelamento_ciclo_f04i(uuid)','EXECUTE') then raise exception 'F04I I03 ACL';end if;
 -- T08 repetição de conclusão não duplica competência.
 r:=financeiro_interno.finalizar_atendimento_f04b(s,a,st);
 if (select saldo_centavos from financeiro_interno.saldos where conta_id=rec)<>esperado then raise exception 'F04H T08';end if;
 -- T09 relatório mostra receita do dia sem duplicar caixa.
 r:=public.financeiro_painel_f08(dia,dia);
 if r->>'bruto'<>(v*100)::bigint::text or r->>'receitaCompetencia'<>esperado::text then raise exception 'F04H T09 %',r;end if;
 -- T10 acesso direto negado.
 if has_function_privilege('authenticated','financeiro_interno.congelar_rateio_f04h(uuid,uuid)','EXECUTE')
 or has_table_privilege('authenticated','financeiro_interno.receitas_consumo_pacote','INSERT') then raise exception 'F04H T10';end if;
 set constraints all immediate;
 raise notice 'PASS F04H T01-T10 / F04I I01-I03';
end
$t$;
