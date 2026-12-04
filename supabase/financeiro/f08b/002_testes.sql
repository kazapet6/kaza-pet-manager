-- F08B: teste da API com papel authenticated e claims simulados, HML rollback.
do $t$
declare u uuid; s uuid; f uuid:=gen_random_uuid(); cat uuid:=gen_random_uuid(); caixa uuid;
 dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F08B TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por)
 select s,u,x,u from unnest(array['contas.gerir','pagar.registrar','pagar.consultar','permissoes.gerir']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,clock_timestamp()-interval '1 day',u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 perform financeiro_interno.criar_conta(s,'CONTAS_PAGAR','Contas a pagar','passivo','a_pagar');
 perform financeiro_interno.criar_categoria_despesa_f05(s,cat,'Insumos',financeiro_interno.criar_conta(s,'INSUMOS','Insumos','despesa','resultado'));
 perform set_config('kaza.f08b.escopo',s::text,true);
 perform set_config('kaza.f08b.usuario',u::text,true);
 perform set_config('kaza.f08b.fornecedor',f::text,true);
 perform set_config('kaza.f08b.categoria',cat::text,true);
 perform set_config('kaza.f08b.caixa',caixa::text,true);
end
$t$;
set local role authenticated;
do $t$
declare f uuid:=current_setting('kaza.f08b.fornecedor')::uuid; cat uuid:=current_setting('kaza.f08b.categoria')::uuid;
 caixa uuid:=current_setting('kaza.f08b.caixa')::uuid; d uuid; k uuid:=gen_random_uuid(); kp uuid:=gen_random_uuid();
 dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date; r jsonb; dados jsonb; pagamento jsonb;
begin
 -- T01 vazio não contém histórico.
 r:=public.financeiro_despesas_f08b('listar','{}');
 if jsonb_array_length(r->'itens')<>0 or (r->>'mais')::boolean then raise exception 'F08B T01'; end if;
 -- T02 fornecedor e repetição.
 dados:=jsonb_build_object('id',f,'nome','Fornecedor sintético');
 r:=public.financeiro_despesas_f08b('fornecedor',dados);
 if r->>'id'<>f::text or public.financeiro_despesas_f08b('fornecedor',dados)->>'id'<>f::text then raise exception 'F08B T02'; end if;
 -- T03 catálogos sem saldos/credenciais.
 r:=public.financeiro_despesas_f08b('opcoes','{}');
 if jsonb_array_length(r->'fornecedores')<>1 or jsonb_array_length(r->'categorias')<>1 or jsonb_array_length(r->'contas')<>1
 or r->'contas'->0 ? 'saldo' then raise exception 'F08B T03'; end if;
 -- T04 despesa e idempotência.
 dados:=jsonb_build_object('chave',k,'fornecedorId',f,'categoriaId',cat,'descricao','Shampoo teste','competencia',dia,'vencimento',dia,'centavos',50000);
 r:=public.financeiro_despesas_f08b('despesa',dados); d:=(r->>'id')::uuid;
 if d is null or public.financeiro_despesas_f08b('despesa',dados)->>'id'<>d::text then raise exception 'F08B T04'; end if;
 -- T05 filtro e saldo exato em texto decimal.
 r:=public.financeiro_despesas_f08b('listar',jsonb_build_object('busca','shampoo'));
 if jsonb_array_length(r->'itens')<>1 or r->'itens'->0->>'saldo'<>'50000' then raise exception 'F08B T05'; end if;
 -- T06 pagamento parcial e repetição.
 pagamento:=jsonb_build_object('chave',kp,'despesaId',d,'contaId',caixa,'forma','pix','data',dia,'centavos',20000);
 r:=public.financeiro_despesas_f08b('pagar',pagamento);
 if public.financeiro_despesas_f08b('pagar',pagamento)->>'id'<>r->>'id' then raise exception 'F08B T06'; end if;
 r:=public.financeiro_despesas_f08b('listar','{}');
 if r->'itens'->0->>'saldo'<>'30000' then raise exception 'F08B T06 saldo'; end if;
 -- T07 não pagar acima do saldo.
 begin
 perform public.financeiro_despesas_f08b('pagar',pagamento||jsonb_build_object('chave',gen_random_uuid(),'centavos',30001));
 raise exception 'F08B T07';
 exception when invalid_parameter_value then null; end;
 -- T08 pagamento final.
 perform public.financeiro_despesas_f08b('pagar',pagamento||jsonb_build_object('chave',gen_random_uuid(),'centavos',30000));
 if jsonb_array_length(public.financeiro_despesas_f08b('listar','{}')->'itens')<>0
 or jsonb_array_length(public.financeiro_despesas_f08b('listar','{"situacao":"pagas"}')->'itens')<>1 then raise exception 'F08B T08'; end if;
 -- T09 cursor válido exclui a linha anterior.
 if jsonb_array_length(public.financeiro_despesas_f08b('listar',jsonb_build_object('situacao','todas','cursorVencimento',dia,'cursorId',d))->'itens')<>0 then raise exception 'F08B T09'; end if;
 -- T10 não expõe tabelas ou ação genérica.
 begin
 perform count(*) from financeiro_interno.despesas;
 raise exception 'F08B T10';
 exception when insufficient_privilege then null; end;
 begin
 perform public.financeiro_despesas_f08b('sql','{}');
 raise exception 'F08B T10 ação';
 exception when invalid_parameter_value then null; end;
end
$t$;
reset role;
-- T11: retirada da permissão de escrita impede registrar, mas mantém consulta.
do $t$
declare s uuid:=current_setting('kaza.f08b.escopo')::uuid; u uuid:=current_setting('kaza.f08b.usuario')::uuid;
begin
 perform financeiro_interno.definir_permissao(s,u,'pagar.registrar',false);
end
$t$;
set local role authenticated;
do $t$
begin
 perform public.financeiro_despesas_f08b('listar','{}');
 begin
 perform public.financeiro_despesas_f08b('fornecedor',jsonb_build_object('id',gen_random_uuid(),'nome','Negado'));
 raise exception 'F08B T11';
 exception when insufficient_privilege then null; end;
 -- T12: sessão ausente.
 perform set_config('request.jwt.claims','{}',true);
 begin
 perform public.financeiro_despesas_f08b('listar','{}');
 raise exception 'F08B T12';
 exception when insufficient_privilege then null; end;
end
$t$;
reset role;
do $t$
begin
 if has_function_privilege('anon','public.financeiro_despesas_f08b(text,jsonb)','EXECUTE')
 or has_function_privilege('service_role','public.financeiro_despesas_f08b(text,jsonb)','EXECUTE') then raise exception 'F08B T12 grants'; end if;
 set constraints all immediate;
 raise notice 'PASS F08B T01-T12';
end
$t$;
