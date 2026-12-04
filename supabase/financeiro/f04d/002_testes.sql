-- F04D: gates reais em tabelas comerciais HML, rollback obrigatório.
do $t$
declare u uuid; s uuid; c text; ct public.contratos%rowtype; ci public.contrato_ciclos%rowtype;
 caixa uuid; o uuid; dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;
 instante timestamptz:=clock_timestamp(); r jsonb; n int; novo uuid:=gen_random_uuid(); cols text; restricao text;
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F04D TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por)
 select s,u,x,u from unnest(array['contas.gerir','receber.registrar','receber.consultar']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,instante-interval '2 days',u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 perform financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 perform financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Receita','receita','resultado');
 perform financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 select x.* into strict ct from public.contratos x where x.status='ativo' and exists(select 1 from public.contrato_ciclos i where i.contrato_id=x.id) order by x.id limit 1;
 select * into strict ci from public.contrato_ciclos where contrato_id=ct.id order by numero desc limit 1;
 c:=ct.cliente_id;n:=ci.numero+1;
 -- T01 elegível sem dívida; dados anteriores não importados.
 r:=public.financeiro_situacao_cliente_f04d(c);
 if not (r->>'pacotePermitido')::boolean or r->>'saldoDevedor'<>'0' then raise exception 'F04D T01'; end if;
 -- T02 dívida do tutor, mesmo sem pet associado na obrigação.
 o:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante-interval '1 day',dia-1,5500);
 r:=public.financeiro_situacao_cliente_f04d(c);
 if (r->>'pacotePermitido')::boolean or (r->>'renovacaoPermitida')::boolean or not (r->>'avulsoPermitido')::boolean
 or r->>'saldoDevedor'<>'5500' or r->>'saldoAtrasado'<>'5500' then raise exception 'F04D T02'; end if;
 -- T03 bloqueio em INSERT real de contrato, independentemente de frontend.
 begin
 select string_agg(quote_ident(column_name),',' order by ordinal_position) into cols from information_schema.columns
 where table_schema='public' and table_name='contratos' and is_generated='NEVER' and is_identity='NO';
 execute format('insert into public.contratos(%s) select %s from jsonb_populate_record(null::public.contratos,$1)',cols,cols)
 using to_jsonb(ct)||jsonb_build_object('id',novo,'created_at',clock_timestamp(),'updated_at',clock_timestamp());
 raise exception 'F04D T03 gate não atuou';
 exception when raise_exception then
 if sqlerrm<>'FINANCEIRO_TUTOR_DEVE' then raise; end if; end;
 -- T04 bloqueio em INSERT real do ciclo, mesmo contrato legado.
 begin
 insert into public.contrato_ciclos(contrato_id,numero,estado,situacao_financeira,data_ancora_pretendida,dia_semana_pretendido,horario_pretendido,
 modalidade_transporte_pretendida,taxidog_ciclo_id_pretendido,funcionario_responsavel_padrao_id,configuracao_agenda_versao,ocupacao_agenda_versao,motivo_revisao,criado_por)
 values(ct.id,n,'requer_revisao','pendente',ci.data_ancora_pretendida+28,ci.dia_semana_pretendido,ci.horario_pretendido,
 ci.modalidade_transporte_pretendida,ci.taxidog_ciclo_id_pretendido,ci.funcionario_responsavel_padrao_id,ci.configuracao_agenda_versao,null,'Teste F04D',u);
 raise exception 'F04D T04 gate não atuou';
 exception when raise_exception then
 if sqlerrm<>'FINANCEIRO_TUTOR_DEVE' then raise; end if; end;
 -- T05 pagamento parcial não libera.
 perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,jsonb_build_array(jsonb_build_object('contaId',caixa,'forma','pix','centavos',1000)),0,array[o]);
 if (public.financeiro_situacao_cliente_f04d(c)->>'pacotePermitido')::boolean then raise exception 'F04D T05'; end if;
 -- T06 quitação libera avaliação e trigger.
 perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,jsonb_build_array(jsonb_build_object('contaId',caixa,'forma','pix','centavos',4500)),0,array[o]);
 if not (public.financeiro_situacao_cliente_f04d(c)->>'renovacaoPermitida')::boolean then raise exception 'F04D T06'; end if;
 -- T07 após quitação, o gate libera a tentativa, mas a restrição comercial
 -- existente de ciclo aberto continua protegendo o contrato. HML não possui
 -- contrato sem ciclo aberto; não simular conclusão comercial para forçar PASS.
 begin
 insert into public.contrato_ciclos(contrato_id,numero,estado,situacao_financeira,data_ancora_pretendida,dia_semana_pretendido,horario_pretendido,
 modalidade_transporte_pretendida,taxidog_ciclo_id_pretendido,funcionario_responsavel_padrao_id,configuracao_agenda_versao,ocupacao_agenda_versao,motivo_revisao,criado_por)
 values(ct.id,n,'requer_revisao','pendente',ci.data_ancora_pretendida+28,ci.dia_semana_pretendido,ci.horario_pretendido,
 ci.modalidade_transporte_pretendida,ci.taxidog_ciclo_id_pretendido,ci.funcionario_responsavel_padrao_id,ci.configuracao_agenda_versao,null,'Teste F04D',u);
 raise exception 'F04D T07 deveria preservar índice de ciclo aberto';
 exception when unique_violation then
 get stacked diagnostics restricao=constraint_name;
 if restricao<>'contrato_ciclo_um_aberto_idx' then raise; end if; end;
 -- T08: nenhum contrato/ciclo extra persiste dentro da transação de teste.
 if exists(select 1 from public.contratos where id=novo)
 or exists(select 1 from public.contrato_ciclos where contrato_id=ct.id and numero=n) then raise exception 'F04D T08'; end if;
 -- T09: API sem claims não aceita consulta.
 perform set_config('request.jwt.claims','{}',true);
 begin
 perform public.financeiro_situacao_cliente_f04d(c);
 raise exception 'F04D T09';
 exception when insufficient_privilege then null; end;
 -- T10: triggers e ACL, sem executor de retomada automática.
 if has_function_privilege('authenticated','financeiro_interno.bloquear_pacote_devedor_f04d()','EXECUTE')
 or has_table_privilege('authenticated','financeiro_interno.renovacoes_pendentes_f04d','SELECT')
 or has_function_privilege('anon','public.financeiro_situacao_cliente_f04d(text)','EXECUTE') then raise exception 'F04D T10'; end if;
 set constraints all immediate;
 raise notice 'PASS F04D T01-T10';
end
$t$;
