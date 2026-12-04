-- F05 testes HML transacionais.
do $t$
declare u uuid; s uuid; s2 uuid; f uuid:=gen_random_uuid(); categoria uuid:=gen_random_uuid();
 caixa uuid; ap uuid; gasto uuid; d uuid; serie uuid; recorrente uuid; anual uuid; p uuid; k uuid:=gen_random_uuid(); k_d uuid:=gen_random_uuid();
 dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date; ancora date; n integer;
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F05 TESTE') returning id into s;
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'OUTRO') returning id into s2;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por)
 select s,u,a.permissao,u from unnest(array['contas.gerir','pagar.registrar','pagar.consultar','permissoes.gerir']) as a(permissao);
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,clock_timestamp()-interval '2 days',u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 ap:=financeiro_interno.criar_conta(s,'CONTAS_PAGAR','Pagar','passivo','a_pagar');
 gasto:=financeiro_interno.criar_conta(s,'DESPESA_INSUMOS','Insumos','despesa','resultado');
 -- T01 fornecedor idempotente.
 perform financeiro_interno.criar_fornecedor_f05(s,f,'Fornecedor sintético');
 if financeiro_interno.criar_fornecedor_f05(s,f,'Fornecedor sintético')<>f then raise exception 'T01'; end if;
 -- T02 classificação não pode usar conta bancária.
 begin
 perform financeiro_interno.criar_categoria_despesa_f05(s,categoria,'Insumos',caixa);
 raise exception 'T02';
 exception when invalid_parameter_value then null; end;
 perform financeiro_interno.criar_categoria_despesa_f05(s,categoria,'Insumos',gasto);
 -- T03 obrigação não mexe no caixa e pode ser repetida.
 d:=financeiro_interno.criar_despesa_f05(s,k_d,f,categoria,'Despesa sintética',dia,dia,50000);
 if d<>financeiro_interno.criar_despesa_f05(s,k_d,f,categoria,'Despesa sintética',dia,dia,50000)
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>0
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=ap)<>50000 then raise exception 'T03'; end if;
 -- T04 parcial e T05 repetição.
 p:=financeiro_interno.pagar_despesa_f05(s,k,d,caixa,'pix',dia,20000);
 if p<>financeiro_interno.pagar_despesa_f05(s,k,d,caixa,'pix',dia,20000)
 or (select saldo_centavos from financeiro_interno.saldos_pagar where id=d)<>30000 then raise exception 'T04/T05'; end if;
 -- T06 pagamento superior ao saldo é recusado.
 begin
 perform financeiro_interno.pagar_despesa_f05(s,gen_random_uuid(),d,caixa,'pix',dia,30001);
 raise exception 'T06';
 exception when invalid_parameter_value then null; end;
 -- T07 saldo baixado sem duplicidade de despesa.
 perform financeiro_interno.pagar_despesa_f05(s,gen_random_uuid(),d,caixa,'dinheiro',dia,30000);
 if (select situacao from financeiro_interno.saldos_pagar where id=d)<>'paga'
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>-50000
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=gasto)<>50000
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=ap)<>0 then raise exception 'T07'; end if;
 -- T08 parcelas: soma exata, dia ancorado sem drift.
 ancora:=(date_trunc('year',dia::timestamp)+interval '1 year 30 days')::date;
 serie:=financeiro_interno.criar_serie_f05(s,gen_random_uuid(),f,categoria,'parcelada','Compra parcelada',ancora,1,3,10001);
 n:=financeiro_interno.gerar_serie_f05(s,serie,ancora+100);
 if n<>3 or (select sum(centavos) from financeiro_interno.despesas where serie_id=serie)<>10001
 or (select vencimento from financeiro_interno.despesas where serie_id=serie and parcela=3)<>(ancora+interval '2 months')::date then raise exception 'T08'; end if;
 -- T09 não duplica.
 if financeiro_interno.gerar_serie_f05(s,serie,ancora+100)<>0 then raise exception 'T09'; end if;
 -- T10 recorrência mensal fixa, sem pagamento automático.
 recorrente:=financeiro_interno.criar_serie_f05(s,gen_random_uuid(),f,categoria,'recorrente','Fixa mensal',ancora,1,null,8000);
 if financeiro_interno.gerar_serie_f05(s,recorrente,(ancora+interval '1 month')::date)<>2 then raise exception 'T10'; end if;
 if financeiro_interno.gerar_serie_f05(s,recorrente,(ancora+interval '2 months')::date)<>1 then raise exception 'T10 expansão'; end if;
 -- T11 recorrência anual.
 anual:=financeiro_interno.criar_serie_f05(s,gen_random_uuid(),f,categoria,'recorrente','Fixa anual',ancora,12,null,12000);
 if financeiro_interno.gerar_serie_f05(s,anual,(ancora+interval '1 year')::date)<>2 then raise exception 'T11'; end if;
 -- T12 previstas não geram saída até pagamento.
 if (select sum(saldo_centavos) from financeiro_interno.saldos_pagar where escopo_id=s)<>58001
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>-50000 then raise exception 'T12'; end if;
 -- T13 pagamento futuro vedado.
 begin
 perform financeiro_interno.pagar_despesa_f05(s,gen_random_uuid(),(select id from financeiro_interno.despesas where serie_id=serie and parcela=1),caixa,'pix',ancora,100);
 raise exception 'T13';
 exception when invalid_parameter_value then null; end;
 -- T14 escopo.
 begin
 perform financeiro_interno.criar_fornecedor_f05(s2,gen_random_uuid(),'Não autorizado');
 raise exception 'T14';
 exception when insufficient_privilege then null; end;
 -- T15 imutabilidade.
 begin
 delete from financeiro_interno.pagamentos_despesa where escopo_id=s;
 raise exception 'T15';
 exception when object_not_in_prerequisite_state then null; end;
 -- T16 não permite entrada antes da abertura.
 begin
 perform financeiro_interno.criar_despesa_f05(s,gen_random_uuid(),f,categoria,'Legado',dia-10,dia,1000);
 raise exception 'T16';
 exception when invalid_parameter_value then null; end;
 set constraints all immediate;
 -- T17 auditoria, livro, ACL.
 if (select count(*) from financeiro_interno.pagamentos_despesa where escopo_id=s)<>2
 or exists(select 1 from unnest(array['anon','authenticated','service_role']) as a(papel) where has_table_privilege(papel,'financeiro_interno.despesas','SELECT'))
 or exists(select 1 from pg_class c join pg_namespace ns on ns.oid=c.relnamespace where ns.nspname='financeiro_interno' and c.relkind='r' and not c.relrowsecurity) then raise exception 'T17'; end if;
 raise notice 'PASS F05 T01-T17';
end
$t$;
