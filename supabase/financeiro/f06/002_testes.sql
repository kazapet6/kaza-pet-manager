-- F06 testes HML com rollback.
do $t$
declare u uuid; s uuid; c text; banco uuid; caixa uuid; taxa uuid; pat uuid; o uuid; r jsonb; rid uuid;
 dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date; k uuid:=gen_random_uuid(); v_taxa uuid:=gen_random_uuid();
 instante timestamptz:=clock_timestamp();
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null order by id limit 1;
 select id into strict c from public.clientes order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F06 TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por) select s,u,x,u from unnest(array['contas.gerir','receber.registrar','receber.consultar']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,instante-interval '1 day',u);
 banco:=financeiro_interno.criar_conta(s,'BANCO','Banco','ativo','disponivel');
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 taxa:=financeiro_interno.criar_conta(s,'TAXAS_CARTAO','Taxas cartão','despesa','resultado');
 pat:=financeiro_interno.criar_conta(s,'PATRIMONIO_PROPRIETARIO','Patrimônio proprietário','patrimonio','patrimonio');
 perform financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 perform financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Serviços','receita','resultado');
 perform financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 o:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante,dia+1,17600);
 -- T01 cartão sem taxa não é aceito.
 begin
 perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,jsonb_build_array(jsonb_build_object('contaId',banco,'forma','credito','centavos',17600)),0,array[o]);
 raise exception 'F06 T01';
 exception when invalid_parameter_value then
 if sqlerrm<>'FINANCEIRO_TAXA_NAO_CONFIGURADA' then raise; end if; end;
 -- T02 taxa configurável e idempotente.
 if financeiro_interno.configurar_taxa_f06(s,v_taxa,'credito',dia,350,0,1)<>v_taxa
 or financeiro_interno.configurar_taxa_f06(s,v_taxa,'credito',dia,350,0,1)<>v_taxa then raise exception 'F06 T02'; end if;
 -- T03 bruto quita cliente, líquido disponível imediatamente, taxa no resultado.
 r:=financeiro_interno.receber_cliente(s,k,c,dia,jsonb_build_array(jsonb_build_object('contaId',banco,'forma','credito','centavos',17600)),0,array[o]);
 rid:=(r->>'id')::uuid;
 if not exists(select 1 from financeiro_interno.recebimento_formas where recebimento_id=rid and centavos=17600 and taxa_centavos=616 and liquido_centavos=16984 and liquidacao_prevista=dia+1 and taxa_id=v_taxa)
 or (select saldo_centavos from financeiro_interno.saldos_receber where id=o)<>0
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=banco)<>16984
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=taxa)<>616 then raise exception 'F06 T03'; end if;
 -- T04 mudança de configuração não modifica recibo anterior nem repetição idempotente.
 perform financeiro_interno.configurar_taxa_f06(s,gen_random_uuid(),'credito',dia,400,0,2);
 r:=financeiro_interno.receber_cliente(s,k,c,dia,jsonb_build_array(jsonb_build_object('contaId',banco,'forma','credito','centavos',17600)),0,array[o]);
 if not (r->>'reutilizado')::boolean or (select taxa_centavos from financeiro_interno.recebimento_formas where recebimento_id=rid)<>616 then raise exception 'F06 T04'; end if;
 -- T05 divergência de liquidação recusada.
 begin
 perform financeiro_interno.conciliar_cartao_f06(s,rid,1::smallint,dia,16983,'Extrato teste');
 raise exception 'F06 T05';
 exception when invalid_parameter_value then null; end;
 -- T06 conciliar não movimenta novamente dinheiro.
 if not financeiro_interno.conciliar_cartao_f06(s,rid,1::smallint,dia,16984,'Extrato teste')
 or financeiro_interno.conciliar_cartao_f06(s,rid,1::smallint,dia,16984,'Extrato teste')
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=banco)<>16984 then raise exception 'F06 T06'; end if;
 -- T07/T08 ajuste manual com justificativa e pagamento combinado.
 perform financeiro_interno.configurar_taxa_f06(s,gen_random_uuid(),'debito',dia,200,0,0);
 o:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante,dia+1,5500);
 begin
 perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,jsonb_build_array(jsonb_build_object('contaId',banco,'forma','debito','centavos',5500,'taxaCentavos',50)),0,array[o]);
 raise exception 'F06 T07';
 exception when invalid_parameter_value then null; end;
 r:=financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,jsonb_build_array(jsonb_build_object('contaId',banco,'forma','debito','centavos',5000,'taxaCentavos',50,'motivoTaxa','Extrato da operadora'),jsonb_build_object('contaId',caixa,'forma','dinheiro','centavos',500)),0,array[o]);
 if (select saldo_centavos from financeiro_interno.saldos where conta_id=banco)<>21934
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>500
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=taxa)<>666 then raise exception 'F06 T08'; end if;
 -- T09 aporte e retirada não afetam receitas nem despesas.
 perform financeiro_interno.movimento_proprietario_f06(s,gen_random_uuid(),'aporte',caixa,dia,10000,'Aporte teste');
 perform financeiro_interno.movimento_proprietario_f06(s,gen_random_uuid(),'retirada',caixa,dia,2500,'Retirada teste');
 if (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>8000
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=pat)<>7500
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=taxa)<>666 then raise exception 'F06 T09'; end if;
 -- T10 ACL, consistência do livro.
 set constraints all immediate;
 if exists(select 1 from unnest(array['anon','authenticated','service_role']) as a(papel) where has_table_privilege(papel,'financeiro_interno.cartoes_pendentes','SELECT'))
 or (select count(*) from financeiro_interno.cartoes_pendentes where escopo_id=s and situacao='a_conciliar')<>1 then raise exception 'F06 T10'; end if;
 raise notice 'PASS F06 T01-T10';
end
$t$;
