-- F03: testes exclusivamente transacionais em HML. Rodar após F01/F02/F03 DDL,
-- sem rodar 002_testes F02 na mesma transação (o corte comercial é singleton).
do $t$
declare
 u uuid; s uuid; s2 uuid; c text; c2 text; dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;
 instante timestamptz:=clock_timestamp(); anterior timestamptz:=clock_timestamp()-interval '2 days';
 caixa uuid; banco uuid; ar uuid; rec uuid; diferida uuid; credito uuid;
 o1 uuid; o2 uuid; o3 uuid; o4 uuid; o5 uuid; o6 uuid; aliena uuid;
 origem1 uuid:=gen_random_uuid(); chave1 uuid:=gen_random_uuid();
 chave_pg uuid:=gen_random_uuid(); res jsonb; res2 jsonb; n integer; saldo numeric;
 formas jsonb; vazio jsonb:='[]';
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null
  and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
 select id into strict c from public.clientes order by id limit 1;
 select id into strict c2 from public.clientes where id<>c order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F03 TESTE') returning id into s;
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'OUTRO') returning id into s2;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por)
 select s,u,x,u from unnest(array['contas.gerir','permissoes.gerir','receber.registrar','receber.consultar']) x;
 -- Fixture de fronteira anterior para testar vencimentos. Não utilizar na ativação real.
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,instante-interval '2 days',u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 banco:=financeiro_interno.criar_conta(s,'BANCO','Banco','ativo','disponivel');
 ar:=financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Contas a receber','ativo','a_receber');
 rec:=financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Receita de serviços','receita','resultado');
 diferida:=financeiro_interno.criar_conta(s,'RECEITA_DIFERIDA','Receita diferida','passivo','receita_diferida');
 credito:=financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito de clientes','passivo','credito_cliente');
 -- T01: origem anterior à abertura rejeitada.
 begin
  perform financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante-interval '3 days',dia-2,5500);
  raise exception 'T01 origem antiga';
 exception when invalid_parameter_value then null; end;
 o1:=financeiro_interno.registrar_obrigacao_receber(s,chave1,c,'atendimento',origem1,anterior,dia-1,5500);
 o2:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante,dia+1,6000);
 -- T02: vencimento no dia seguinte à conclusão; atraso depois do vencimento.
 if not exists(select 1 from financeiro_interno.saldos_receber where id=o1 and situacao='atrasada')
  or not exists(select 1 from financeiro_interno.saldos_receber where id=o2 and situacao='pendente' and vencimento=dia+1) then raise exception 'T02 vencimentos'; end if;
 -- T03/T04: repetição e alteração da mesma origem.
 if financeiro_interno.registrar_obrigacao_receber(s,chave1,c,'atendimento',origem1,anterior,dia-1,5500)<>o1 then raise exception 'T03 repetição'; end if;
 begin
  perform financeiro_interno.registrar_obrigacao_receber(s,chave1,c,'atendimento',origem1,anterior,dia-1,5501);
  raise exception 'T04 valor divergente';
 exception when unique_violation then null; end;
 -- T05: FIFO parcial R$30 reduz primeiro a obrigação mais antiga.
 formas:=jsonb_build_array(jsonb_build_object('contaId',banco,'forma','pix','centavos',3000));
 res:=financeiro_interno.receber_cliente(s,chave_pg,c,dia,formas,0,null);
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=o1)<>2500
  or (select saldo_centavos from financeiro_interno.saldos_receber where id=o2)<>6000 then raise exception 'T05 FIFO parcial'; end if;
 -- T06/T07: reexecução idempotente e intenção divergente.
 res2:=financeiro_interno.receber_cliente(s,chave_pg,c,dia,formas,0,null);
 if res->>'id'<>res2->>'id' or not (res2->>'reutilizado')::boolean then raise exception 'T06 repetição'; end if;
 begin
  perform financeiro_interno.receber_cliente(s,chave_pg,c,dia,formas,0,array[o2]);
  raise exception 'T07 colisão';
 exception when unique_violation then null; end;
 -- T08: pagamento combinado e múltiplas baixas, R$10 + R$75.
 formas:=jsonb_build_array(jsonb_build_object('contaId',caixa,'forma','dinheiro','centavos',1000),jsonb_build_object('contaId',banco,'forma','pix','centavos',7500));
 res:=financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,formas,0,null);
 if (select count(*) from financeiro_interno.baixas_receber where recebimento_id=(res->>'id')::uuid)<>2
  or (select count(*) from financeiro_interno.recebimento_formas where recebimento_id=(res->>'id')::uuid)<>2
  or (select sum(saldo_centavos) from financeiro_interno.saldos_receber where cliente_id=c)<>0 then raise exception 'T08 múltiplo'; end if;
 -- T09: pagamento excedente: dívida R$55, entrada R$60, crédito R$5.
 o3:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante,dia+1,5500);
 formas:=jsonb_build_array(jsonb_build_object('contaId',banco,'forma','pix','centavos',6000));
 res:=financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,formas,0,array[o3]);
 if (res->>'creditoGerado')::bigint<>500 or (select saldo_centavos from financeiro_interno.creditos_clientes where escopo_id=s and cliente_id=c)<>500 then raise exception 'T09 excedente'; end if;
 -- T10: não usar crédito automaticamente.
 o4:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante,dia+1,5500);
 formas:=jsonb_build_array(jsonb_build_object('contaId',banco,'forma','pix','centavos',5000));
 res:=financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,formas,0,array[o4]);
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=o4)<>500
  or (select saldo_centavos from financeiro_interno.creditos_clientes where escopo_id=s and cliente_id=c)<>500 then raise exception 'T10 crédito automático'; end if;
 -- T11: uso explícito de crédito não cria dinheiro novo.
 res:=financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,vazio,500,array[o4]);
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=o4)<>0
  or (select saldo_centavos from financeiro_interno.creditos_clientes where escopo_id=s and cliente_id=c)<>0
  or (select bruto_centavos from financeiro_interno.recebimentos_clientes where id=(res->>'id')::uuid)<>0 then raise exception 'T11 uso'; end if;
 -- T12: crédito não pode ser usado duas vezes.
 begin
  perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,vazio,500,null);
  raise exception 'T12 crédito duplicado';
 exception when invalid_parameter_value then null; end;
 -- T13: seleção de dívida de outro tutor proibida.
 aliena:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c2,'atendimento',gen_random_uuid(),instante,dia+1,3000);
 begin
  perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,formas,0,array[aliena]);
  raise exception 'T13 dívida alheia';
 exception when invalid_parameter_value then null; end;
 -- T14/T15: ciclo só admite pagamento integral, sem reconhecer todos os banhos como receita já realizada.
 o5:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'ciclo',gen_random_uuid(),instante,dia,17600);
 begin
  perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,formas,0,array[o5]);
  raise exception 'T14 pacote parcial';
 exception when invalid_parameter_value then null; end;
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=o5)<>17600 then raise exception 'T14 atomicidade'; end if;
 formas:=jsonb_build_array(jsonb_build_object('contaId',banco,'forma','pix','centavos',17600));
 perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,formas,0,array[o5]);
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=o5)<>0
  or (select saldo_centavos from financeiro_interno.saldos where conta_id=diferida)<>17600 then raise exception 'T15 pacote integral'; end if;
 -- T16: seleção explícita escolhe obrigação, não necessariamente FIFO.
 o6:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c2,'atendimento',gen_random_uuid(),instante,dia+1,2500);
 formas:=jsonb_build_array(jsonb_build_object('contaId',caixa,'forma','dinheiro','centavos',2500));
 perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c2,dia,formas,0,array[o6]);
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=aliena)<>3000
  or (select saldo_centavos from financeiro_interno.saldos_receber where id=o6)<>0 then raise exception 'T16 seleção'; end if;
 -- T17: resumo por tutor, sem misturar dívidas.
 res:=financeiro_interno.resumo_cliente(s,c2);
 if (res->>'saldoDevedor')::numeric<>3000 or (financeiro_interno.resumo_cliente(s,c)->>'saldoDevedor')::numeric<>0 then raise exception 'T17 tutor'; end if;
 -- T18: permissão e escopo.
 begin
  perform financeiro_interno.resumo_cliente(s2,c);
  raise exception 'T18 escopo';
 exception when insufficient_privilege then null; end;
 -- T19: cartões indisponíveis nesta fundação.
 begin
  perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c2,dia,jsonb_build_array(jsonb_build_object('contaId',banco,'forma','credito','centavos',100)),0,null);
  raise exception 'T19 cartão sem taxa';
 exception when invalid_parameter_value then null; end;
 -- T20: rejeitar frações de centavo.
 begin
  perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c2,dia,jsonb_build_array(jsonb_build_object('contaId',banco,'forma','pix','centavos',1.5)),0,null);
  raise exception 'T20 centavo fracionário';
 exception when invalid_parameter_value then null; end;
 -- T21: saldo gerencial de caixa + banco = entradas efetivas, crédito utilizado não duplica.
 select sum(saldo_centavos) into saldo from financeiro_interno.saldos where conta_id in(caixa,banco);
 if saldo<>42600 or (select saldo_centavos from financeiro_interno.saldos where conta_id=ar)<>3000
  or (select saldo_centavos from financeiro_interno.saldos where conta_id=rec)<>28000
  or (select saldo_centavos from financeiro_interno.saldos where conta_id=credito)<>0 then raise exception 'T21 livro: %',saldo; end if;
 -- T22: totais de baixa e formas reconciliam.
 if exists(select 1 from financeiro_interno.recebimentos_clientes r where r.escopo_id=s and
  (r.bruto_centavos<>coalesce((select sum(f.centavos) from financeiro_interno.recebimento_formas f where f.recebimento_id=r.id),0)
  or r.baixado_centavos<>coalesce((select sum(b.centavos) from financeiro_interno.baixas_receber b where b.recebimento_id=r.id),0))) then raise exception 'T22 sublivro'; end if;
 -- T23: registros imutáveis.
 begin
  delete from financeiro_interno.baixas_receber where escopo_id=s;
  raise exception 'T23 exclusão';
 exception when object_not_in_prerequisite_state then null; end;
 -- T24: RLS/ACL.
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='financeiro_interno' and c.relkind='r' and not c.relrowsecurity)
 or exists(select 1 from unnest(array['anon','authenticated','service_role']) as roles(papel)
  where has_table_privilege(papel,'financeiro_interno.obrigacoes_receber','SELECT')
  or has_function_privilege(papel,'financeiro_interno.receber_cliente(uuid,uuid,text,date,jsonb,bigint,uuid[])','EXECUTE'))
 then raise exception 'T24 ACL'; end if;
 -- T25: todas as partidas conferidas no fim da transação.
 set constraints all immediate;
 if exists(select 1 from financeiro_interno.lancamentos l join financeiro_interno.partidas p on p.lancamento_id=l.id
  where l.escopo_id=s group by l.id having sum(case when p.lado='D' then p.centavos else -p.centavos end)<>0) then raise exception 'T25 partidas'; end if;

 -- T26: crédito gerado hoje não pode ser usado em lançamento de ontem.
 set constraints all deferred;
 formas:=jsonb_build_array(jsonb_build_object('contaId',caixa,'forma','dinheiro','centavos',3500));
 perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c2,dia,formas,0,array[aliena]);
 o6:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c2,'atendimento',gen_random_uuid(),anterior,dia-1,500);
 begin
  perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c2,dia-1,vazio,500,array[o6]);
  raise exception 'T26 crédito retroativo';
 exception when invalid_parameter_value then
  if sqlerrm<>'FINANCEIRO_CREDITO_RETROATIVO_EM_REVISAO' then raise; end if;
 end;
 -- T27: mesmo um cabeçalho com livro balanceado precisa ter as formas e baixas completas.
 begin
  insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
   values(s,gen_random_uuid(),'recebimento_cliente',gen_random_uuid(),dia,'Teste inconsistente','{}',2,u) returning id into o5;
  insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
   values(s,o5,1,caixa,'D',100),(s,o5,2,credito,'C',100);
  insert into financeiro_interno.recebimentos_clientes(escopo_id,cliente_id,chave_idempotencia,data_efetiva,bruto_centavos,credito_utilizado,credito_gerado,baixado_centavos,lancamento_id,registrado_por,intencao)
   values(s,c2,gen_random_uuid(),dia,100,0,100,0,o5,u,'{}');
  set constraints all immediate;
  raise exception 'T27 sublivro incompleto aceito';
 exception when check_violation then
  if sqlerrm<>'FINANCEIRO_RECEBIMENTO_INCONSISTENTE' then raise; end if;
 end;
 set constraints all immediate;

 raise notice 'PASS F03 T01-T27';
end
$t$;
