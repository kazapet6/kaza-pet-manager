-- F04G: testes de cancelamento integrado e preservação de caixa/histórico.
do $t$
declare u uuid;s uuid;a1 uuid;a2 uuid;st1 text;st2 text;c1 text;c2 text;caixa uuid;pc uuid;r jsonb;rid uuid;k uuid:=gen_random_uuid(); k2 uuid:=gen_random_uuid(); dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F04G TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por) select s,u,x,u from unnest(array['contas.gerir','receber.registrar','receber.consultar','ajustes.aprovar','relatorios.consultar']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,clock_timestamp()-interval '2 days',u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 pc:=financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 perform financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 perform financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Receita','receita','resultado');
 select x.id,x.status,g.cliente_id into strict a1,st1,c1 from public.atendimentos x join public.grupos_agendamento g on g.id=x.grupo_agendamento_id
 where x.status in ('agendado','confirmado') and x.valor_final>=3 and public.financeiro_pacote_045(x.id) is null
 and not exists(select 1 from public.atendimento_recebimentos z where z.atendimento_id=x.id)
 and not exists(select 1 from public.atendimento_financeiro f where f.atendimento_id=x.id and f.isento) order by x.id limit 1;
 select x.id,x.status,g.cliente_id into strict a2,st2,c2 from public.atendimentos x join public.grupos_agendamento g on g.id=x.grupo_agendamento_id
 where x.id<>a1 and x.status in ('agendado','confirmado') and x.valor_final>=3 and public.financeiro_pacote_045(x.id) is null
 and not exists(select 1 from public.atendimento_recebimentos z where z.atendimento_id=x.id)
 and not exists(select 1 from public.atendimento_financeiro f where f.atendimento_id=x.id and f.isento) order by x.id limit 1;
 insert into financeiro_interno.integridade_comercial(escopo_id,ativado_por) values(s,u);
 r:=financeiro_interno.receber_comercial_f04b(s,'atendimento',a1,gen_random_uuid(),100,'pix',dia,caixa);rid:=(r->>'recebimentoFinanceiroId')::uuid;
 perform financeiro_interno.receber_comercial_f04b(s,'atendimento',a2,gen_random_uuid(),200,'dinheiro',dia,caixa);
 set constraints all immediate;set constraints all deferred;
 -- T01 antes do cancelamento, valor reservado e não disponível como crédito.
 if (select sum(saldo_centavos) from financeiro_interno.creditos_clientes where escopo_id=s)<>0
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>300 then raise exception 'F04G T01'; end if;
 -- T02 opção crédito libera carteira e mantém o caixa.
 r:=financeiro_interno.cancelar_avulso_adiantado_f04g(s,k,a1,st1,'credito',null,'Cancelamento solicitado em teste');
 if r->>'status'<>'cancelado' or r->>'centavos'<>'100' or (select status from public.atendimentos where id=a1)<>'cancelado'
 or (select saldo_centavos from financeiro_interno.creditos_clientes where escopo_id=s and cliente_id=c1)<>100
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>300 then raise exception 'F04G T02 %',r; end if;
 -- T03 recibo original preservado, destino explícito.
 if public.financeiro_recibo_f09(rid)->>'destinoAdiantamento'<>'credito' then raise exception 'F04G T03'; end if;
 -- T04 repetir não duplica.
 r:=financeiro_interno.cancelar_avulso_adiantado_f04g(s,k,a1,st1,'credito',null,'Cancelamento solicitado em teste');
 if not (r->>'reutilizado')::boolean or (select count(*) from financeiro_interno.cancelamentos_adiantamento where atendimento_id=a1)<>1 then raise exception 'F04G T04'; end if;
 -- T05 não registra saída de conta inexistente e não cancela comercialmente.
 begin
 perform financeiro_interno.cancelar_avulso_adiantado_f04g(s,k2,a2,st2,'devolucao',gen_random_uuid(),'Devolução confirmada em teste');
 raise exception 'F04G T05';
 exception when object_not_in_prerequisite_state then if sqlerrm<>'FINANCEIRO_DEVOLUCAO_FORMA_EM_REVISAO' then raise; end if; end;
 if (select status from public.atendimentos where id=a2)<>st2 then raise exception 'F04G T05 rollback';end if;
 -- T06 devolução preserva bruto e contabiliza saída.
 r:=financeiro_interno.cancelar_avulso_adiantado_f04g(s,k2,a2,st2,'devolucao',caixa,'Devolução confirmada em teste');
 if r->>'centavos'<>'200' or (select status from public.atendimentos where id=a2)<>'cancelado'
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>100
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=pc)<>100
 or (select sum(saldo_centavos) from financeiro_interno.creditos_clientes where escopo_id=s)<>100 then raise exception 'F04G T06 %',r; end if;
 -- T07 relatório separa devolução, não despesa nem receita.
 r:=public.financeiro_painel_f08(dia,dia);
 if r->>'bruto'<>'300' or r->>'devolucoes'<>'200' or r->>'liquido'<>'100' or r->>'adiantamentosClientes'<>'0'
 or r->>'creditoClientes'<>'100' or r->>'saldoGerencial'<>'100' or r->>'despesasPagas'<>'0' then raise exception 'F04G T07 %',r;end if;
 -- T08 histórico comercial original e ausência de dívida pelo serviço não realizado.
 if (select count(*) from public.atendimento_recebimentos where atendimento_id in (a1,a2))<>2
 or exists(select 1 from financeiro_interno.obrigacoes_receber where origem_id in (a1,a2)) then raise exception 'F04G T08';end if;
 -- T11 crédito liberado não pode ser consumido retroativamente.
 declare o uuid;
 begin
 o:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c1,'atendimento',gen_random_uuid(),clock_timestamp()-interval '1 day',dia-1,100);
 begin
 perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c1,dia-1,'[]',100,array[o]);
 raise exception 'F04G T11';
 exception when invalid_parameter_value then if sqlerrm<>'FINANCEIRO_CREDITO_RETROATIVO_EM_REVISAO' then raise; end if;end;
 end;
 -- T12 não reabrir atendimento cujo adiantamento foi liquidado.
 begin
 update public.atendimentos set status='agendado' where id=a1;
 raise exception 'F04G T12';
 exception when object_not_in_prerequisite_state or check_violation or raise_exception then
 if sqlerrm='F04G T12' then raise; end if;end;
 -- T09 sem permissão não pode cancelar.
 perform set_config('request.jwt.claims','{}',true);
 begin
 perform financeiro_interno.cancelar_avulso_adiantado_f04g(s,k,a1,st1,'credito',null,'Cancelamento solicitado em teste');
 raise exception 'F04G T09';
 exception when insufficient_privilege then null;end;
 -- T10 ACL e integridade.
 if has_function_privilege('authenticated','financeiro_interno.cancelar_avulso_adiantado_f04g(uuid,uuid,uuid,text,text,uuid,text)','EXECUTE')
 or has_table_privilege('authenticated','financeiro_interno.cancelamentos_adiantamento','INSERT') then raise exception 'F04G T10';end if;
 set constraints all immediate;
 raise notice 'PASS F04G T01-T12';
end
$t$;
