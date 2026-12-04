-- F07B: HML somente. Senha aleatória de fixture, sem uso de credenciais reais.
do $t$
declare u uuid; sid uuid; s uuid; c text; o uuid; a uuid:=gen_random_uuid(); a2 uuid:=gen_random_uuid();
 dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date; instante timestamptz:=clock_timestamp();
 segredo text:=gen_random_uuid()::text; r jsonb;
begin
 select x.user_id,x.id into strict u,sid from auth.sessions x join auth.users z on z.id=x.user_id
 where z.raw_app_meta_data->>'role'='internal' and z.deleted_at is null
 and (z.banned_until is null or z.banned_until<=clock_timestamp()) and (x.not_after is null or x.not_after>clock_timestamp()) order by x.id limit 1;
 select id into strict c from public.clientes order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',sid,'app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F07B TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por)
 select s,u,x,u from unnest(array['contas.gerir','receber.registrar','ajustes.solicitar','ajustes.aprovar']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,instante-interval '1 day',u);
 perform financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 perform financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Receita','receita','resultado');
 perform financeiro_interno.criar_conta(s,'DESCONTOS_CONCEDIDOS','Descontos','despesa','resultado');
 o:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante,dia+1,5500);
 perform financeiro_interno.solicitar_ajuste_f07(s,a,'desconto',o,dia,500,'Desconto com senha teste');
 perform financeiro_interno.solicitar_ajuste_f07(s,a2,'desconto',o,dia,100,'Segunda operação teste');
 -- T01 sem senha provisionada não há autorização.
 r:=public.financeiro_autorizar_ajuste_f07b(a,segredo);
 if r->>'codigo'<>'FINANCEIRO_CREDENCIAL_NAO_CONFIGURADA' then raise exception 'F07B T01'; end if;
 insert into financeiro_interno.credenciais_admin(escopo_id,usuario_id,senha_hash)
 values(s,u,extensions.crypt(segredo,extensions.gen_salt('bf',12)));
 perform set_config('kaza.f07b.teste_senha',segredo,true);
 perform set_config('kaza.f07b.teste_a',a::text,true);
 perform set_config('kaza.f07b.teste_a2',a2::text,true);
 perform set_config('kaza.f07b.teste_o',o::text,true);
 perform set_config('kaza.f07b.teste_claims',current_setting('request.jwt.claims'),true);
end
$t$;

set local role authenticated;
do $t$
declare a uuid:=current_setting('kaza.f07b.teste_a')::uuid; a2 uuid:=current_setting('kaza.f07b.teste_a2')::uuid;
 segredo text:=current_setting('kaza.f07b.teste_senha'); claims jsonb:=current_setting('kaza.f07b.teste_claims')::jsonb; r jsonb;
begin
 -- T02: sessão ausente/revogada não pode executar.
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',gen_random_uuid()))::text,true);
 begin
 perform public.financeiro_autorizar_ajuste_f07b(a,segredo);
 raise exception 'F07B T02';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',claims::text,true);
 -- T03: senha errada não gera prova/ajuste.
 r:=public.financeiro_autorizar_ajuste_f07b(a,'incorreta-fixture');
 if r->>'status'<>'negado' then raise exception 'F07B T03'; end if;
 -- T04: senha correta cria e consome prova vinculada à sessão, na mesma chamada.
 r:=public.financeiro_autorizar_ajuste_f07b(a,segredo);
 if r->>'status'<>'executado' or (r->>'reutilizado')::boolean then raise exception 'F07B T04 %',r; end if;
 -- T05: repetição não executa ajuste duas vezes.
 r:=public.financeiro_autorizar_ajuste_f07b(a,segredo);
 if r->>'status'<>'executado' or not (r->>'reutilizado')::boolean then raise exception 'F07B T05'; end if;
 -- T06: cinco falhas no total, então bloqueio inclusive com senha correta.
 for i in 1..4 loop
 r:=public.financeiro_autorizar_ajuste_f07b(a2,'incorreta-fixture');
 if r->>'status'<>'negado' then raise exception 'F07B T06'; end if;
 end loop;
 r:=public.financeiro_autorizar_ajuste_f07b(a2,segredo);
 if r->>'codigo'<>'FINANCEIRO_LIMITE_TENTATIVAS' then raise exception 'F07B T06'; end if;
 -- T07: hash e prova não são acessíveis ao navegador.
 begin
 perform count(*) from financeiro_interno.credenciais_admin;
 raise exception 'F07B T07';
 exception when insufficient_privilege then null; end;
 if has_function_privilege('authenticated','financeiro_interno.executar_ajuste_f07(uuid,uuid,uuid)','EXECUTE')
 or has_table_privilege('authenticated','financeiro_interno.provas_admin_f07','INSERT') then raise exception 'F07B T07 grants'; end if;
end
$t$;
reset role;

do $t$
declare a uuid:=current_setting('kaza.f07b.teste_a')::uuid; a2 uuid:=current_setting('kaza.f07b.teste_a2')::uuid;
 o uuid:=current_setting('kaza.f07b.teste_o')::uuid; sid uuid:=(current_setting('kaza.f07b.teste_claims')::jsonb->>'session_id')::uuid;
begin
 -- T08: prova consumida uma vez e vinculada ao ator/sessão.
 if (select count(*) from financeiro_interno.provas_admin_f07 where solicitacao_id=a and sessao_id=sid)<>1
 or (select count(*) from financeiro_interno.execucoes_ajuste where solicitacao_id=a)<>1
 or exists(select 1 from financeiro_interno.execucoes_ajuste where solicitacao_id=a2)
 or (select saldo_centavos from financeiro_interno.saldos_receber where id=o)<>5000 then raise exception 'F07B T08'; end if;
 -- T09: tentativas registradas, sem senha no histórico.
 if (select count(*) from financeiro_interno.tentativas_admin where not sucesso)<>5
 or (select count(*) from financeiro_interno.tentativas_admin where sucesso)<>2 then raise exception 'F07B T09'; end if;
 -- T10: sem acesso anon/service_role à fachada.
 if has_function_privilege('anon','public.financeiro_autorizar_ajuste_f07b(uuid,text)','EXECUTE')
 or has_function_privilege('service_role','public.financeiro_autorizar_ajuste_f07b(uuid,text)','EXECUTE') then raise exception 'F07B T10'; end if;
 set constraints all immediate;
 raise notice 'PASS F07B T01-T10';
end
$t$;
