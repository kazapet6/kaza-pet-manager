-- F09: nenhum envio, nenhuma ativação, testes HML com rollback.
do $t$
declare u uuid; s uuid; c text; caixa uuid; o1 uuid; o2 uuid; rid uuid; r jsonb; cfg uuid:=gen_random_uuid();
 dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date; instante timestamptz:=clock_timestamp();
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null order by id limit 1;
 select id into strict c from public.clientes order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F09 TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por) select s,u,x,u from unnest(array['contas.gerir','receber.registrar','receber.consultar']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,instante-interval '5 days',u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 perform financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 perform financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Receita','receita','resultado');
 perform financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 -- T01 simulação sem encargos e T02 cálculo de centavos exatos.
 if (financeiro_interno.simular_encargos_f09(17600,0,200,100)->>'total')::numeric<>17600
 or (financeiro_interno.simular_encargos_f09(17600,15,0,0)->>'total')::numeric<>17600 then raise exception 'F09 T01'; end if;
 r:=financeiro_interno.simular_encargos_f09(17600,15,200,100);
 if (r->>'multa')::numeric<>352 or (r->>'juros')::numeric<>88 or (r->>'total')::numeric<>18040 or not (r->>'simulacao')::boolean then raise exception 'F09 T02'; end if;
 -- T03 rascunho idempotente, sem ativação.
 if financeiro_interno.salvar_rascunho_cobranca_f09(s,cfg,0,0,array[15,7,3,1])<>cfg
 or financeiro_interno.salvar_rascunho_cobranca_f09(s,cfg,0,0,array[1,3,7,15])<>cfg
 or exists(select 1 from financeiro_interno.cobranca_configuracoes where ativa) then raise exception 'F09 T03'; end if;
 -- T04 duplicidade de intervalo inválida.
 begin
 perform financeiro_interno.salvar_rascunho_cobranca_f09(s,gen_random_uuid(),0,0,array[1,1,3]);
 raise exception 'F09 T04';
 exception when invalid_parameter_value then null; end;
 o1:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante-interval '3 days',dia-3,5500);
 o2:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante-interval '1 day',dia-1,6000);
 -- T05 um único candidato por tutor, com saldo consolidado.
 r:=financeiro_interno.previa_cobranca_f09(s,cfg);
 if (r->>'ativa')::boolean or jsonb_array_length(r->'candidatos')<>1
 or r->'candidatos'->0->>'principal'<>'11500' or r->'candidatos'->0->>'dias'<>'3' then raise exception 'F09 T05'; end if;
 r:=financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,jsonb_build_array(jsonb_build_object('contaId',caixa,'forma','pix','centavos',12000)),0,array[o1,o2]);
 rid:=(r->>'id')::uuid;
 -- T06 quitar exclui candidato imediatamente.
 if jsonb_array_length(financeiro_interno.previa_cobranca_f09(s,cfg)->'candidatos')<>0 then raise exception 'F09 T06'; end if;
 -- T07 recibo consolidado, excedente e baixas.
 r:=public.financeiro_recibo_f09(rid);
 if r->>'bruto'<>'12000' or r->>'creditoGerado'<>'500' or r->>'baixado'<>'11500'
 or jsonb_array_length(r->'baixas')<>2 or (r->>'estornado')::boolean
 or r ? 'telefone' or r ? 'cpf' then raise exception 'F09 T07'; end if;
 perform set_config('kaza.f09.recibo_teste',rid::text,true);
 set constraints all immediate;
end
$t$;
-- T08 acesso authenticated real; T09 negação sem claims.
set local role authenticated;
do $t$
declare r jsonb; rid uuid:=current_setting('kaza.f09.recibo_teste')::uuid;
begin
 r:=public.financeiro_recibo_f09(rid);
 if r->>'reciboId'<>rid::text then raise exception 'F09 T08'; end if;
 perform set_config('request.jwt.claims','{}',true);
 begin
 perform public.financeiro_recibo_f09(rid);
 raise exception 'F09 T09';
 exception when insufficient_privilege then null; end;
end
$t$;
reset role;
-- T10 nenhuma permissão de envio ou de alteração de política.
do $t$
begin
 if has_function_privilege('anon','public.financeiro_recibo_f09(uuid)','EXECUTE')
 or has_function_privilege('service_role','public.financeiro_recibo_f09(uuid)','EXECUTE')
 or has_table_privilege('authenticated','financeiro_interno.cobranca_configuracoes','UPDATE')
 or has_function_privilege('authenticated','financeiro_interno.salvar_rascunho_cobranca_f09(uuid,uuid,integer,integer,integer[])','EXECUTE') then raise exception 'F09 T10'; end if;
 raise notice 'PASS F09 T01-T10';
end
$t$;
