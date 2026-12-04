-- F04F: criação real de ciclo em HML, rollback. Não simula worker.
do $t$
declare u uuid; s uuid; c public.contratos%rowtype; ci public.contrato_ciclos%rowtype;
 novo uuid:=gen_random_uuid(); ciclo uuid:=gen_random_uuid(); o uuid; cols text; ar uuid; diferida uuid;
 dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date; corte timestamptz:=clock_timestamp()-interval '2 days';
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F04F TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por) select s,u,x,u from unnest(array['contas.gerir','receber.registrar','receber.consultar']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,corte,u);
 ar:=financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 diferida:=financeiro_interno.criar_conta(s,'RECEITA_DIFERIDA','Diferida','passivo','receita_diferida');
 perform financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Receita','receita','resultado');
 perform financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 select x.* into strict c from public.contratos x where x.status='ativo' and x.valor_contratado>0 and exists(select 1 from public.contrato_ciclos y where y.contrato_id=x.id) order by x.id limit 1;
 select * into strict ci from public.contrato_ciclos where contrato_id=c.id order by numero desc limit 1;
 select string_agg(quote_ident(column_name),',' order by ordinal_position) into cols from information_schema.columns
 where table_schema='public' and table_name='contratos' and is_generated='NEVER' and is_identity='NO';
 -- T01 o gate continua desligado por padrão, não cria dívida histórica.
 if exists(select 1 from financeiro_interno.obrigacoes_receber) then raise exception 'F04F T01'; end if;
 insert into financeiro_interno.integridade_comercial(escopo_id,ativado_por) values(s,u);
 -- Fixture de contrato novo, sem copiar pagamentos, nem alterar o contrato original.
 execute format('insert into public.contratos(%s) select %s from jsonb_populate_record(null::public.contratos,$1)',cols,cols)
 using to_jsonb(c)||jsonb_build_object('id',novo,'criado_por',u,'created_at',clock_timestamp(),'updated_at',clock_timestamp());
 -- O rateio F04H exige os itens do contrato antes de criar o ciclo, como
 -- ocorre na RPC comercial de venda. Copiar apenas a fixture, sem histórico.
 select string_agg(quote_ident(column_name),',' order by ordinal_position) into cols from information_schema.columns
 where table_schema='public' and table_name='contrato_itens' and is_generated='NEVER' and is_identity='NO';
 execute format('insert into public.contrato_itens(%s) select %s from public.contrato_itens i cross join lateral jsonb_populate_record(null::public.contrato_itens,to_jsonb(i)||jsonb_build_object(''id'',gen_random_uuid(),''contrato_id'',$1)) z where i.contrato_id=$2',cols,(select string_agg('z.'||quote_ident(column_name),',' order by ordinal_position) from information_schema.columns where table_schema='public' and table_name='contrato_itens' and is_generated='NEVER' and is_identity='NO')) using novo,c.id;
 select string_agg(quote_ident(column_name),',' order by ordinal_position) into cols from information_schema.columns
 where table_schema='public' and table_name='contratos' and is_generated='NEVER' and is_identity='NO';
 -- T02 novo ciclo pendente nasce com obrigação.
 insert into public.contrato_ciclos(id,contrato_id,numero,estado,situacao_financeira,data_ancora_pretendida,dia_semana_pretendido,horario_pretendido,
 modalidade_transporte_pretendida,taxidog_ciclo_id_pretendido,funcionario_responsavel_padrao_id,configuracao_agenda_versao,ocupacao_agenda_versao,motivo_revisao,criado_por)
 values(ciclo,novo,1,'requer_revisao','pendente',ci.data_ancora_pretendida+28,ci.dia_semana_pretendido,ci.horario_pretendido,
 ci.modalidade_transporte_pretendida,ci.taxidog_ciclo_id_pretendido,ci.funcionario_responsavel_padrao_id,ci.configuracao_agenda_versao,null,'Fixture F04F',u);
 set constraints all immediate;set constraints all deferred;
 select id into strict o from financeiro_interno.obrigacoes_receber where escopo_id=s and origem_tipo='ciclo' and origem_id=ciclo;
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=o)<>c.valor_contratado*100 then raise exception 'F04F T02'; end if;
 -- T09: rateio automático junto do ciclo novo, sem consumo.
 if (select coalesce(sum(centavos),0) from financeiro_interno.rateios_ciclo where ciclo_id=ciclo)<>c.valor_contratado*100 or exists(select 1 from financeiro_interno.receitas_consumo_pacote) then raise exception 'F04F T09';end if;
 -- T03 só contas a receber e receita diferida, não dinheiro nem faturamento realizado.
 if (select saldo_centavos from financeiro_interno.saldos where conta_id=ar)<>c.valor_contratado*100
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=diferida)<>c.valor_contratado*100
 or exists(select 1 from financeiro_interno.recebimentos_clientes where escopo_id=s) then raise exception 'F04F T03'; end if;
 -- T04 reprocessamento do adaptador idempotente.
 if financeiro_interno.obrigacao_ciclo_f04(s,ciclo)<>o or (select count(*) from financeiro_interno.obrigacoes_receber where escopo_id=s)<>1 then raise exception 'F04F T04'; end if;
 -- T05 dados históricos continuam sem obrigação.
 if exists(select 1 from financeiro_interno.obrigacoes_receber where origem_id=ci.id) then raise exception 'F04F T05'; end if;
 -- T06 a nova obrigação impede segunda venda do tutor.
 begin
 execute format('insert into public.contratos(%s) select %s from jsonb_populate_record(null::public.contratos,$1)',cols,cols)
 using to_jsonb(c)||jsonb_build_object('id',gen_random_uuid(),'criado_por',u,'created_at',clock_timestamp(),'updated_at',clock_timestamp());
 raise exception 'F04F T06';
 exception when raise_exception then if sqlerrm<>'FINANCEIRO_TUTOR_DEVE' then raise; end if; end;
 -- T07 ator sem permissão não acessa núcleo.
 perform set_config('request.jwt.claims','{}',true);
 begin
 perform financeiro_interno.obrigacao_ciclo_f04(s,ciclo);
 raise exception 'F04F T07';
 exception when insufficient_privilege then null; end;
 -- T08 trigger não exposto.
 if has_function_privilege('authenticated','financeiro_interno.gerar_obrigacao_ciclo_f04f()','EXECUTE')
 or has_function_privilege('service_role','financeiro_interno.gerar_obrigacao_ciclo_f04f()','EXECUTE') then raise exception 'F04F T08'; end if;
 set constraints all immediate;
 raise notice 'PASS F04F T01-T09';
end
$t$;
