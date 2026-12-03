-- Executar após 001_fundacao.sql na MESMA transação isolada.
-- Pré-condição: um usuário interno vigente no Auth, utilizado somente para simular claims.
-- Nenhuma movimentação ou conta de teste deve sobreviver ao ROLLBACK externo.
do $teste$
declare
  u uuid; s uuid; s2 uuid; caixa uuid; banco uuid; patrimonio uuid; outro uuid;
  k uuid:=gen_random_uuid(); inicial uuid:=gen_random_uuid(); dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;
  r jsonb; r2 jsonb; id_lanc uuid; n integer;
begin
  select id into strict u from auth.users where raw_app_meta_data->>'role'='internal'
    and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
  insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F01 TESTE') returning id into s;
  insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F01 OUTRO ESCOPO') returning id into s2;
  insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por)
    select s,u,c,u from unnest(array['permissoes.gerir','contas.gerir','caixa.saldo_inicial','caixa.transferir']) c;
  -- T01: acesso direto negado a papéis de API.
  if exists(select 1 from unnest(array['anon','authenticated','service_role']) as roles(papel)
    where has_schema_privilege(papel,'financeiro_interno','USAGE')
      or has_table_privilege(papel,'financeiro_interno.lancamentos','INSERT')
      or has_table_privilege(papel,'financeiro_interno.saldos','SELECT')
      or has_function_privilege(papel,'financeiro_interno.registrar_lancamento(uuid,uuid,text,uuid,date,text,uuid,uuid,bigint)','EXECUTE'))
  then raise exception 'T01 ACL'; end if;
  if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='financeiro_interno' and c.relkind='r' and not c.relrowsecurity)
  then raise exception 'T02 RLS'; end if;
  perform set_config('request.jwt.claims','{}',true);
  perform set_config('request.jwt.claim.sub','',true);
  begin
    perform financeiro_interno.exigir_permissao(s,'contas.gerir');
    raise exception 'T03 sem JWT aceito';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
  -- T04 escopo não concedido; papel interno não basta.
  begin
    perform financeiro_interno.exigir_permissao(s2,'contas.gerir');
    raise exception 'T04 outro escopo aceito';
  exception when insufficient_privilege then null; end;
  -- T05 permissão granular e auditoria.
  if not financeiro_interno.definir_permissao(s,u,'receber.consultar',true) then raise exception 'T05 concessao'; end if;
  if financeiro_interno.definir_permissao(s,u,'receber.consultar',true) then raise exception 'T05 duplicidade'; end if;
  perform financeiro_interno.exigir_permissao(s,'receber.consultar');
  if not financeiro_interno.definir_permissao(s,u,'receber.consultar',false) then raise exception 'T05 revogacao'; end if;
  begin
    perform financeiro_interno.exigir_permissao(s,'receber.consultar');
    raise exception 'T05 permissao revogada aceita';
  exception when insufficient_privilege then null; end;
  begin
    perform financeiro_interno.definir_permissao(s,u,'permissoes.gerir',false);
    raise exception 'T06 ultimo admin revogado';
  exception when object_not_in_prerequisite_state then null; end;
  caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
  banco:=financeiro_interno.criar_conta(s,'BANCO','Banco','ativo','disponivel');
  patrimonio:=financeiro_interno.criar_conta(s,'PATRIMONIO','Patrimônio inicial','patrimonio','patrimonio');
  if financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel')<>caixa then raise exception 'T07 conta duplicada'; end if;
  begin
    perform financeiro_interno.criar_conta(s,'CAIXA','Alterado','ativo','disponivel');
    raise exception 'T07 conflito conta aceito';
  exception when unique_violation then null; end;
  insert into financeiro_interno.contas(escopo_id,codigo,nome,natureza,classificacao,criado_por)
    values(s2,'OUTRA','Outra conta','ativo','disponivel',u) returning id into outro;
  r:=financeiro_interno.registrar_lancamento(s,inicial,'saldo_inicial',caixa,dia,'Saldo inicial',caixa,patrimonio,100000);
  if (r->>'reutilizado')::boolean then raise exception 'T08 saldo inicial'; end if;
  r2:=financeiro_interno.registrar_lancamento(s,inicial,'saldo_inicial',caixa,dia,'Saldo inicial',caixa,patrimonio,100000);
  if r->>'id'<>r2->>'id' or not (r2->>'reutilizado')::boolean then raise exception 'T08 repeticao'; end if;
  begin
    perform financeiro_interno.registrar_lancamento(s,gen_random_uuid(),'saldo_inicial',caixa,dia,'Outro saldo',caixa,patrimonio,100000);
    raise exception 'T09 saldo inicial duplicado';
  exception when object_not_in_prerequisite_state then null; end;
  r:=financeiro_interno.registrar_lancamento(s,k,'transferencia',k,dia,'Transferência',banco,caixa,25000);
  id_lanc:=(r->>'id')::uuid;
  r2:=financeiro_interno.registrar_lancamento(s,k,'transferencia',k,dia,'Transferência',banco,caixa,25000);
  if r->>'id'<>r2->>'id' or not (r2->>'reutilizado')::boolean then raise exception 'T10 repeticao transferencia'; end if;
  begin
    perform financeiro_interno.registrar_lancamento(s,k,'transferencia',k,dia,'Transferência',banco,caixa,25001);
    raise exception 'T11 colisao chave aceita';
  exception when unique_violation then null; end;
  if (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>75000
    or (select saldo_centavos from financeiro_interno.saldos where conta_id=banco)<>25000
    or (select saldo_centavos from financeiro_interno.saldos where conta_id=patrimonio)<>100000
    then raise exception 'T12 saldos'; end if;
  begin
    perform financeiro_interno.registrar_lancamento(s,k,'transferencia',k,dia,'Invalida',banco,caixa,0);
    raise exception 'T13 zero aceito';
  exception when invalid_parameter_value then null; end;
  begin
    perform financeiro_interno.registrar_lancamento(s,gen_random_uuid(),'transferencia',gen_random_uuid(),dia+1,'Futuro',banco,caixa,100);
    raise exception 'T14 data futura aceita';
  exception when invalid_parameter_value then null; end;
  begin
    perform financeiro_interno.registrar_lancamento(s,gen_random_uuid(),'transferencia',gen_random_uuid(),dia,'Outro escopo',outro,caixa,100);
    raise exception 'T15 conta alheia aceita';
  exception when invalid_parameter_value then null; end;
  begin
    perform financeiro_interno.registrar_lancamento(s,gen_random_uuid(),'recebimento',gen_random_uuid(),dia,'Não implementado',banco,caixa,100);
    raise exception 'T16 origem nao implementada aceita';
  exception when invalid_parameter_value then null; end;
  begin
    update financeiro_interno.lancamentos set descricao='Editado' where id=id_lanc;
    raise exception 'T17 alteracao aceita';
  exception when object_not_in_prerequisite_state then null; end;
  begin
    delete from financeiro_interno.partidas where lancamento_id=id_lanc;
    raise exception 'T18 exclusao aceita';
  exception when object_not_in_prerequisite_state then null; end;
  begin
    delete from financeiro_interno.auditoria where escopo_id=s;
    raise exception 'T19 exclusao auditoria aceita';
  exception when object_not_in_prerequisite_state then null; end;
  -- T20: forçar validação diferida e verificar proteção mesmo por escrita direta.
  begin
    insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
      values(s,gen_random_uuid(),'transferencia',gen_random_uuid(),dia,'Incompleto','{}',2,u) returning id into id_lanc;
    insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
      values(s,id_lanc,1,caixa,'D',500),(s,id_lanc,2,banco,'C',499);
    set constraints all immediate;
    raise exception 'T20 desbalanceado aceito';
  exception when check_violation then null; end;
  set constraints all immediate;
  select count(*) into n from financeiro_interno.lancamentos where escopo_id=s;
  if n<>2 then raise exception 'T21 atomicidade'; end if;
  select count(*) into n from financeiro_interno.auditoria where escopo_id=s;
  if n<>7 then raise exception 'T22 auditoria: %',n; end if;
  raise notice 'F01 PASS T01-T22; rollback externo obrigatório';
end
$teste$;
select 'PASS' as resultado,22 as cenarios,'F01 SQL transacional' as suite;
