-- F04E: HML rollback. Ativação efêmera apenas para provar o gate.
do $t$
declare u uuid; s uuid; a1 uuid; a2 uuid; st1 text; st2 text; v1 numeric; v2 numeric; caixa uuid; r jsonb; o uuid; k uuid:=gen_random_uuid();
 dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F04E TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por) select s,u,x,u from unnest(array['contas.gerir','receber.registrar','receber.consultar']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,clock_timestamp()-interval '2 days',u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 perform financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 perform financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Receita','receita','resultado');
 perform financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 select x.id,x.status,x.valor_final into strict a1,st1,v1 from public.atendimentos x
 where x.status in ('agendado','confirmado') and x.valor_final>=3 and public.financeiro_pacote_045(x.id) is null
 and not exists(select 1 from public.atendimento_recebimentos z where z.atendimento_id=x.id)
 and not exists(select 1 from public.atendimento_financeiro f where f.atendimento_id=x.id and f.isento) order by x.id limit 1;
 select x.id,x.status,x.valor_final into strict a2,st2,v2 from public.atendimentos x
 where x.id<>a1 and x.status in ('agendado','confirmado') and x.valor_final>=3 and public.financeiro_pacote_045(x.id) is null
 and not exists(select 1 from public.atendimento_recebimentos z where z.atendimento_id=x.id)
 and not exists(select 1 from public.atendimento_financeiro f where f.atendimento_id=x.id and f.isento) order by x.id limit 1;
 -- T01 instalação não ativa gate.
 if exists(select 1 from financeiro_interno.integridade_comercial) then raise exception 'F04E T01'; end if;
 insert into financeiro_interno.integridade_comercial(escopo_id,ativado_por) values(s,u);
 -- T02 conclusão antiga sem motor deve falhar no fechamento da transação.
 begin
 r:=public.alterar_status_atendimento_com_creditos(jsonb_build_object('atendimentoId',a1,'usuarioId',u,'statusEsperado',st1,'novoStatus','concluido'));
 if r->>'status'<>'atualizado' then raise exception 'F04E fixture %',r; end if;
 set constraints all immediate;
 raise exception 'F04E T02';
 exception when object_not_in_prerequisite_state then
 if sqlerrm<>'FINANCEIRO_CONCLUSAO_SEM_OBRIGACAO_INTEGRADA' then raise; end if; end;
 if (select status from public.atendimentos where id=a1)<>st1 then raise exception 'F04E T02 rollback'; end if;
 -- T03 conclusão pelo adaptador passa.
 r:=financeiro_interno.finalizar_atendimento_f04b(s,a1,st1);o:=(r->>'obrigacaoId')::uuid;
 set constraints all immediate; set constraints all deferred;
 if o is null or (select saldo_centavos from financeiro_interno.saldos_receber where id=o)<>v1*100 then raise exception 'F04E T03'; end if;
 -- T04 recebimento antigo sem conciliação deve falhar.
 begin
 r:=public.registrar_recebimento_atendimento_056(jsonb_build_object('atendimentoId',a1,'usuarioId',u,'chaveIdempotencia',k,'valor',1,'formaPagamento','pix','dataEfetiva',dia));
 if r->>'status'<>'registrado' then raise exception 'F04E fixture %',r; end if;
 set constraints all immediate;
 raise exception 'F04E T04';
 exception when object_not_in_prerequisite_state then
 if sqlerrm<>'FINANCEIRO_CAPTURA_SEM_BAIXA_INTEGRADA' then raise; end if; end;
 if exists(select 1 from public.atendimento_recebimentos where chave_idempotencia=k) then raise exception 'F04E T04 rollback'; end if;
 -- T05 pagamento integrado passa e caixa permanece correto.
 r:=financeiro_interno.receber_comercial_f04b(s,'atendimento',a1,k,100,'pix',dia,caixa);
 set constraints all immediate;set constraints all deferred;
 if r->>'financeiro'<>'registrado' or (select saldo_centavos from financeiro_interno.saldos_receber where id=o)<>v1*100-100 then raise exception 'F04E T05'; end if;
 -- T06 cancelamento de adiantamento sem compensação deve falhar.
 r:=financeiro_interno.receber_comercial_f04b(s,'atendimento',a2,gen_random_uuid(),100,'pix',dia,caixa);
 set constraints all immediate;set constraints all deferred;
 begin
 update public.atendimentos set status='cancelado' where id=a2;
 raise exception 'F04E T06';
 exception when object_not_in_prerequisite_state then
 if sqlerrm<>'FINANCEIRO_CANCELAMENTO_EXIGE_TRATAR_ADIANTAMENTO' then raise; end if; end;
 -- T07 conclusão do adiantamento passa.
 r:=financeiro_interno.finalizar_atendimento_f04b(s,a2,st2);
 set constraints all immediate;set constraints all deferred;
 if r->>'adiantamentoAplicado'<>'100' or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>200 then raise exception 'F04E T07'; end if;
 -- T08 ACL: nenhum papel de API pode ligar o gate.
 if has_table_privilege('authenticated','financeiro_interno.integridade_comercial','INSERT')
 or has_table_privilege('service_role','financeiro_interno.integridade_comercial','INSERT')
 or has_function_privilege('authenticated','financeiro_interno.exigir_vinculo_captura_f04e()','EXECUTE') then raise exception 'F04E T08'; end if;
 set constraints all immediate;
 raise notice 'PASS F04E T01-T08';
end
$t$;
