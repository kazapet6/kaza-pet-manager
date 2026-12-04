-- F08: dados de teste em HML; verificar inclusive papel authenticated real.
do $t$
declare u uuid; s uuid; c text; caixa uuid; banco uuid; cat uuid:=gen_random_uuid(); f uuid:=gen_random_uuid();
 desp uuid; o uuid; dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date; instante timestamptz:=clock_timestamp(); v jsonb;
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null order by id limit 1;
 select id into strict c from public.clientes order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F08 TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por)
 select s,u,x,u from unnest(array['contas.gerir','receber.registrar','pagar.registrar','relatorios.consultar']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,instante-interval '3 days',u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 banco:=financeiro_interno.criar_conta(s,'BANCO','Banco','ativo','disponivel');
 perform financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 perform financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Serviços','receita','resultado');
 perform financeiro_interno.criar_conta(s,'RECEITA_DIFERIDA','Diferida','passivo','receita_diferida');
 perform financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 perform financeiro_interno.criar_conta(s,'TAXAS_CARTAO','Taxas','despesa','resultado');
 perform financeiro_interno.criar_conta(s,'CONTAS_PAGAR','Pagar','passivo','a_pagar');
 perform financeiro_interno.criar_fornecedor_f05(s,f,'Fornecedor teste');
 perform financeiro_interno.criar_categoria_despesa_f05(s,cat,'Insumos',financeiro_interno.criar_conta(s,'DESPESA_INSUMOS','Insumos','despesa','resultado'));
 perform financeiro_interno.configurar_taxa_f06(s,gen_random_uuid(),'credito',dia-1,350,0,1);
 o:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante-interval '1 day',dia-1,10000);
 perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,jsonb_build_array(jsonb_build_object('contaId',banco,'forma','credito','centavos',10000)),0,array[o]);
 perform financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante-interval '1 day',dia-1,5000);
 perform financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'ciclo',gen_random_uuid(),instante,dia,17600);
 desp:=financeiro_interno.criar_despesa_f05(s,gen_random_uuid(),f,cat,'Insumos',dia,dia,3000);
 perform financeiro_interno.pagar_despesa_f05(s,gen_random_uuid(),desp,caixa,'pix',dia,2000);
 perform financeiro_interno.criar_despesa_f05(s,gen_random_uuid(),f,cat,'Futura',dia+10,dia+10,4000);
 v:=public.financeiro_painel_f08(dia-1,dia);
 -- T01 bruto/taxas/líquido/caixa.
 if v->>'bruto'<>'10000' or v->>'taxas'<>'350' or v->>'liquido'<>'9650'
 or v->>'despesasPagas'<>'2000' or v->>'resultadoCaixa'<>'7650' or v->>'saldoGerencial'<>'7650' then raise exception 'F08 T01 %',v; end if;
 -- T02 contas e previsão.
 if v->>'receber'<>'22600' or v->>'atrasado'<>'5000' or v->>'pagar'<>'1000' or v->>'previsto30Dias'<>'4000' then raise exception 'F08 T02'; end if;
 -- T03 competência não reconhece pacote integral e não inclui despesas futuras.
 if v->>'receitaCompetencia'<>'15000' or v->>'despesaCompetencia'<>'3350' or v->>'resultadoCompetencia'<>'11650'
 or v->>'receitaDiferida'<>'17600' or not (v->>'dreParcial')::boolean then raise exception 'F08 T03'; end if;
 -- T04 posição histórica não inclui pagamento posterior.
 v:=public.financeiro_painel_f08(dia-1,dia-1);
 if v->>'saldoGerencial'<>'0' or v->>'receber'<>'15000' or v->>'bruto'<>'0' then raise exception 'F08 T04'; end if;
 -- T05 intervalo inválido.
 begin
 perform public.financeiro_painel_f08(dia,dia+1);
 raise exception 'F08 T05';
 exception when invalid_parameter_value then null; end;
 set constraints all immediate;
end
$t$;
-- T06: função pública invoker, com sessão authenticated simulada e ACL real.
set local role authenticated;
do $t$
declare dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date; v jsonb;
begin
 v:=public.financeiro_painel_f08(dia-1,dia);
 if v->>'cartaoAConciliar'<>'9650' or jsonb_array_length(v->'serie')<1 or jsonb_array_length(v->'categorias')<>1 then raise exception 'F08 T06'; end if;
 -- T07 tabelas privadas continuam negadas.
 begin
 perform count(*) from financeiro_interno.recebimentos_clientes;
 raise exception 'F08 T07';
 exception when insufficient_privilege then null; end;
 -- T08 claims vazios e acesso negado.
 perform set_config('request.jwt.claims','{}',true);
 begin
 perform public.financeiro_painel_f08(dia,dia);
 raise exception 'F08 T08';
 exception when insufficient_privilege then null; end;
end
$t$;
reset role;
-- T09: anon e service_role não podem executar fachada; nem escrita privada.
do $t$
begin
 if has_function_privilege('anon','public.financeiro_painel_f08(date,date)','EXECUTE')
 or has_function_privilege('service_role','public.financeiro_painel_f08(date,date)','EXECUTE')
 or has_function_privilege('authenticated','financeiro_interno.receber_cliente(uuid,uuid,text,date,jsonb,bigint,uuid[])','EXECUTE')
 then raise exception 'F08 T09'; end if;
 raise notice 'PASS F08 T01-T09';
end
$t$;
