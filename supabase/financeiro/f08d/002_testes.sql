-- F08D: extratos, transferências, ACL, posição histórica e idempotência.
do $t$
declare u uuid;s uuid;caixa uuid;banco uuid;pat uuid;k uuid:=gen_random_uuid();dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;r jsonb;r2 jsonb;d jsonb;
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F08D TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por) select s,u,x,u from unnest(array['contas.gerir','caixa.saldo_inicial','caixa.transferir','relatorios.consultar']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,clock_timestamp()-interval '3 days',u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 banco:=financeiro_interno.criar_conta(s,'BANCO','Banco','ativo','disponivel');
 pat:=financeiro_interno.criar_conta(s,'PATRIMONIO','Patrimônio','patrimonio','patrimonio');
 perform financeiro_interno.registrar_lancamento(s,gen_random_uuid(),'saldo_inicial',caixa,dia-3,'Saldo inicial de teste',caixa,pat,10000);
 -- T01 só contas disponíveis e saldo.
 r:=public.financeiro_caixa_f08d('contas','{}');
 if jsonb_array_length(r->'itens')<>2 or not exists(select 1 from jsonb_array_elements(r->'itens') x where x->>'id'=caixa::text and x->>'saldo'='10000') then raise exception 'F08D T01';end if;
 -- T02 transferência não cria receita/despesa.
 d:=jsonb_build_object('chave',k,'origemId',caixa,'destinoId',banco,'data',dia-1,'centavos',2500);
 r:=public.financeiro_caixa_f08d('transferir',d);
 if r->>'status'<>'registrado' or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>7500
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=banco)<>2500 then raise exception 'F08D T02';end if;
 -- T03 mesma chave não duplica.
 r2:=public.financeiro_caixa_f08d('transferir',d);
 if r2->>'id'<>r->>'id' or not (r2->>'reutilizado')::boolean then raise exception 'F08D T03';end if;
 -- T04 conflito de intenção.
 begin
 perform public.financeiro_caixa_f08d('transferir',d||jsonb_build_object('centavos',2600));raise exception 'F08D T04';
 exception when unique_violation then null;end;
 -- T05 extrato com saldo inicial e final independente de página.
 r:=public.financeiro_caixa_f08d('extrato',jsonb_build_object('contaId',caixa,'inicio',dia-2,'fim',dia));
 if r->>'saldoInicial'<>'10000' or r->>'saldoFinal'<>'7500' or jsonb_array_length(r->'itens')<>1 or r->'itens'->0->>'valor'<>'-2500' then raise exception 'F08D T05 %',r;end if;
 -- T06 data anterior à transferência não mostra movimento posterior.
 r:=public.financeiro_caixa_f08d('extrato',jsonb_build_object('contaId',caixa,'inicio',dia-3,'fim',dia-2));
 if r->>'saldoInicial'<>'0' or r->>'saldoFinal'<>'10000' or jsonb_array_length(r->'itens')<>1 then raise exception 'F08D T06';end if;
 -- T07 origem/destino iguais não permitem transferência.
 begin
 perform public.financeiro_caixa_f08d('transferir',d||jsonb_build_object('chave',gen_random_uuid(),'destinoId',caixa));raise exception 'F08D T07';
 exception when invalid_parameter_value then null;end;
 -- T08 data anterior ao corte não entra.
 begin
 perform public.financeiro_caixa_f08d('transferir',d||jsonb_build_object('chave',gen_random_uuid(),'data',dia-10));raise exception 'F08D T08';
 exception when invalid_parameter_value then null;end;
 -- T09 conta patrimonial não exposta no extrato.
 begin
 perform public.financeiro_caixa_f08d('extrato',jsonb_build_object('contaId',pat,'inicio',dia-3,'fim',dia));raise exception 'F08D T09';
 exception when invalid_parameter_value then null;end;
 perform set_config('kaza.f08d.caixa',caixa::text,true);
 set constraints all immediate;
end
$t$;
set local role authenticated;
do $t$
begin
 -- T10 papel real de API pode consultar mas não acessar livro diretamente.
 perform public.financeiro_caixa_f08d('contas','{}');
 begin perform count(*) from financeiro_interno.partidas;raise exception 'F08D T10';exception when insufficient_privilege then null;end;
 -- T11 sem claims não pode consultar.
 perform set_config('request.jwt.claims','{}',true);
 begin perform public.financeiro_caixa_f08d('contas','{}');raise exception 'F08D T11';exception when insufficient_privilege then null;end;
end
$t$;
reset role;
do $t$
begin
 if has_function_privilege('anon','public.financeiro_caixa_f08d(text,jsonb)','EXECUTE') or has_function_privilege('service_role','public.financeiro_caixa_f08d(text,jsonb)','EXECUTE') then raise exception 'F08D ACL';end if;
 raise notice 'PASS F08D T01-T11';
end
$t$;
