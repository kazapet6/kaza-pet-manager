-- F07: provas sintéticas inseridas apenas na transação HML.
-- Não representa verificação de senha real, que depende de fachada segura.
do $t$
declare u uuid; s uuid; c text; caixa uuid; ar uuid; perdas uuid; descontos uuid; rec uuid; o uuid; o2 uuid;
 f uuid:=gen_random_uuid(); a uuid; prova uuid; r jsonb; id_rec uuid; chave uuid:=gen_random_uuid();
 dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date; instante timestamptz:=clock_timestamp();
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null order by id limit 1;
 select id into strict c from public.clientes order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F07 TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por)
 select s,u,x,u from unnest(array['contas.gerir','receber.registrar','receber.consultar','ajustes.solicitar','ajustes.aprovar']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,instante-interval '3 days',u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 ar:=financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 rec:=financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Receita','receita','resultado');
 perdas:=financeiro_interno.criar_conta(s,'PERDAS_CREDITO','Perdas','despesa','resultado');
 descontos:=financeiro_interno.criar_conta(s,'DESCONTOS_CONCEDIDOS','Descontos','despesa','resultado');
 perform financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 o:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante,dia,5500);
 r:=financeiro_interno.receber_cliente(s,chave,c,dia,jsonb_build_array(jsonb_build_object('contaId',caixa,'forma','pix','centavos',5500)),0,array[o]);
 id_rec:=(r->>'id')::uuid;
 a:=gen_random_uuid(); prova:=gen_random_uuid();
 perform financeiro_interno.solicitar_ajuste_f07(s,a,'estorno_recebimento',id_rec,dia,5500,'Registro equivocado de teste');
 -- T01: solicitação não executa ajuste; não há prova de senha.
 begin
 perform financeiro_interno.executar_ajuste_f07(s,a,prova);
 raise exception 'F07 T01';
 exception when insufficient_privilege then null; end;
 -- T02: prova expirada não é aceita.
 insert into financeiro_interno.provas_admin_f07(id,escopo_id,solicitacao_id,aprovador_id,verificada_em,expira_em)
 values(prova,s,a,u,clock_timestamp()-interval '2 minutes',clock_timestamp()-interval '1 minute');
 begin
 perform financeiro_interno.executar_ajuste_f07(s,a,prova);
 raise exception 'F07 T02';
 exception when insufficient_privilege then null; end;
 -- T03: estorno autorizado, lançamento inverso e dívida restaurada.
 prova:=gen_random_uuid();
 insert into financeiro_interno.provas_admin_f07(id,escopo_id,solicitacao_id,aprovador_id,verificada_em,expira_em)
 values(prova,s,a,u,clock_timestamp(),clock_timestamp()+interval '4 minutes');
 perform financeiro_interno.executar_ajuste_f07(s,a,prova);
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=o)<>5500
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>0 then raise exception 'F07 T03'; end if;
 -- T04: repetição não duplica estorno.
 if not (financeiro_interno.executar_ajuste_f07(s,a,prova)->>'reutilizado')::boolean then raise exception 'F07 T04'; end if;
 -- T05: desconto autorizado, sem caixa.
 a:=gen_random_uuid(); prova:=gen_random_uuid();
 perform financeiro_interno.solicitar_ajuste_f07(s,a,'desconto',o,dia,500,'Desconto teste autorizado');
 insert into financeiro_interno.provas_admin_f07(id,escopo_id,solicitacao_id,aprovador_id,verificada_em,expira_em)
 values(prova,s,a,u,clock_timestamp(),clock_timestamp()+interval '4 minutes');
 perform financeiro_interno.executar_ajuste_f07(s,a,prova);
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=o)<>5000
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=descontos)<>500 then raise exception 'F07 T05'; end if;
 -- T06: perdão do saldo restante, sem receber dinheiro.
 a:=gen_random_uuid(); prova:=gen_random_uuid();
 perform financeiro_interno.solicitar_ajuste_f07(s,a,'perdao',o,dia,5000,'Perdão teste autorizado');
 insert into financeiro_interno.provas_admin_f07(id,escopo_id,solicitacao_id,aprovador_id,verificada_em,expira_em)
 values(prova,s,a,u,clock_timestamp(),clock_timestamp()+interval '4 minutes');
 perform financeiro_interno.executar_ajuste_f07(s,a,prova);
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=o)<>0
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=perdas)<>5000
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=ar)<>0
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>0 then raise exception 'F07 T06'; end if;
 -- T07: fechamento e bloqueio de novo lançamento retroativo.
 perform financeiro_interno.fechar_periodo_f07(s,f,dia-1,dia-1);
 begin
 perform financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante-interval '1 day',dia-1,100);
 raise exception 'F07 T07';
 exception when object_not_in_prerequisite_state then
 if sqlerrm<>'FINANCEIRO_PERIODO_FECHADO' then raise; end if; end;
 -- T08: reabrir somente com prova vinculada e justificativa.
 a:=gen_random_uuid(); prova:=gen_random_uuid();
 perform financeiro_interno.solicitar_ajuste_f07(s,a,'reabrir_periodo',f,dia,null,'Reabertura para correção teste');
 begin
 perform financeiro_interno.executar_ajuste_f07(s,a,prova);
 raise exception 'F07 T08';
 exception when insufficient_privilege then null; end;
 insert into financeiro_interno.provas_admin_f07(id,escopo_id,solicitacao_id,aprovador_id,verificada_em,expira_em)
 values(prova,s,a,u,clock_timestamp(),clock_timestamp()+interval '4 minutes');
 perform financeiro_interno.executar_ajuste_f07(s,a,prova);
 o2:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante-interval '1 day',dia-1,100);
 if o2 is null then raise exception 'F07 T08'; end if;
 -- T09: não executar devoluções sem integração aprovada.
 a:=gen_random_uuid(); prova:=gen_random_uuid();
 perform financeiro_interno.solicitar_ajuste_f07(s,a,'devolucao',id_rec,dia,5500,'Devolução ainda não integrada');
 insert into financeiro_interno.provas_admin_f07(id,escopo_id,solicitacao_id,aprovador_id,verificada_em,expira_em)
 values(prova,s,a,u,clock_timestamp(),clock_timestamp()+interval '4 minutes');
 begin
 perform financeiro_interno.executar_ajuste_f07(s,a,prova);
 raise exception 'F07 T09';
 exception when object_not_in_prerequisite_state then
 if sqlerrm<>'FINANCEIRO_AJUSTE_PENDENTE_INTEGRACAO' then raise; end if; end;
 -- T10: trilhas e ACL, sem acesso à fabricação de prova.
 set constraints all immediate;
 if (select count(*) from financeiro_interno.execucoes_ajuste where escopo_id=s)<>4
 or (select count(*) from financeiro_interno.estornos_recebimento where escopo_id=s)<>1
 or exists(select 1 from unnest(array['anon','authenticated','service_role']) as a(papel) where has_table_privilege(papel,'financeiro_interno.provas_admin_f07','INSERT'))
 then raise exception 'F07 T10'; end if;
 raise notice 'PASS F07 T01-T10';
end
$t$;
