-- F04C: adiantamento real pela RPC comercial, reserva e baixa na conclusão.
do $t$
declare u uuid; s uuid; a uuid; c text; status_a text; v numeric; caixa uuid; banco uuid; o uuid; ad uuid;
 dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date; instante timestamptz:=clock_timestamp();
 r jsonb; r2 jsonb; k uuid:=gen_random_uuid(); ka uuid:=gen_random_uuid(); saldo numeric;
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F04C TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por) select s,u,x,u from unnest(array['contas.gerir','receber.registrar','receber.consultar','relatorios.consultar']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,instante-interval '2 days',u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 banco:=financeiro_interno.criar_conta(s,'BANCO','Banco','ativo','disponivel');
 perform financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 perform financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Receita','receita','resultado');
 perform financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 perform financeiro_interno.criar_conta(s,'TAXAS_CARTAO','Taxas','despesa','resultado');
 perform financeiro_interno.configurar_taxa_f06(s,gen_random_uuid(),'credito',dia,350,0,1);
 select x.id,x.status,x.valor_final,g.cliente_id into strict a,status_a,v,c
 from public.atendimentos x join public.grupos_agendamento g on g.id=x.grupo_agendamento_id
 where x.status in ('agendado','confirmado') and x.valor_final>=3 and public.financeiro_pacote_045(x.id) is null
 and not exists(select 1 from public.atendimento_recebimentos z where z.atendimento_id=x.id)
 and not exists(select 1 from public.atendimento_financeiro f where f.atendimento_id=x.id and f.isento)
 order by x.id limit 1;
 -- T01 outra dívida do tutor não recebe automaticamente o adiantamento.
 o:=financeiro_interno.registrar_obrigacao_receber(s,gen_random_uuid(),c,'atendimento',gen_random_uuid(),instante-interval '1 day',dia-1,1000);
 r:=financeiro_interno.receber_comercial_f04b(s,'atendimento',a,k,100,'pix',dia,banco);
 if r->>'financeiro'<>'registrado' or (select saldo_centavos from financeiro_interno.saldos_receber where id=o)<>1000
 or exists(select 1 from financeiro_interno.obrigacoes_receber where origem_id=a)
 or (select saldo_centavos from financeiro_interno.creditos_clientes where escopo_id=s and cliente_id=c)<>0
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=banco)<>100 then raise exception 'F04C T01 %',r; end if;
 ad:=(r->>'recebimentoFinanceiroId')::uuid;
 -- T11: recibo e relatório distinguem dinheiro reservado do crédito livre.
 r2:=public.financeiro_recibo_f09(ad);
 if r2->>'adiantamentoReservado'<>'100' or r2->>'creditoGerado'<>'0' then raise exception 'F04C T11 recibo'; end if;
 r2:=public.financeiro_painel_f08(dia,dia);
 if r2->>'adiantamentosClientes'<>'100' or r2->>'creditoClientes'<>'0' or r2->>'bruto'<>'100' then raise exception 'F04C T11 painel'; end if;
 -- T02 idempotência do adiantamento.
 r2:=financeiro_interno.receber_comercial_f04b(s,'atendimento',a,k,100,'pix',dia,banco);
 if r2->>'recebimentoFinanceiroId'<>ad::text or (select count(*) from financeiro_interno.adiantamentos_atendimento where atendimento_id=a)<>1 then raise exception 'F04C T02'; end if;
 -- T03 crédito reservado não pode pagar outra dívida.
 begin
 perform financeiro_interno.receber_cliente(s,gen_random_uuid(),c,dia,'[]',100,array[o]);
 raise exception 'F04C T03';
 exception when invalid_parameter_value then
 if sqlerrm<>'FINANCEIRO_CREDITO_INSUFICIENTE' then raise; end if; end;
 -- T04 segundo adiantamento por cartão, com líquido/taxa.
 r:=financeiro_interno.receber_comercial_f04b(s,'atendimento',a,ka,200,'credito',dia,banco);
 if not exists(select 1 from financeiro_interno.recebimento_formas where recebimento_id=(r->>'recebimentoFinanceiroId')::uuid and centavos=200 and taxa_centavos=7 and liquido_centavos=193)
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=banco)<>293 then raise exception 'F04C T04'; end if;
 -- T05 conclusão reconhece serviço e consome adiantamento, sem dinheiro novo.
 r:=financeiro_interno.finalizar_atendimento_f04b(s,a,status_a);
 if r->>'status'<>'atualizado' or r->>'adiantamentoAplicado'<>'300' then raise exception 'F04C T05 %',r; end if;
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=(r->>'obrigacaoId')::uuid)<>v*100-300
 or (select count(*) from financeiro_interno.aplicacoes_adiantamento where escopo_id=s)<>2
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=banco)<>293
 or (select sum(bruto_centavos) from financeiro_interno.recebimentos_clientes where escopo_id=s)<>300
 or (select saldo_centavos from financeiro_interno.creditos_clientes where escopo_id=s and cliente_id=c)<>0 then raise exception 'F04C T05 saldos'; end if;
 -- T12: após aplicação, nada permanece reservado e o dinheiro entrou uma vez.
 r2:=public.financeiro_painel_f08(dia,dia);
 if r2->>'adiantamentosClientes'<>'0' or r2->>'creditoClientes'<>'0' or r2->>'bruto'<>'300' then raise exception 'F04C T12'; end if;
 -- T06 conclusão repetida e T07 recibo antecipado repetido após conclusão.
 r2:=financeiro_interno.finalizar_atendimento_f04b(s,a,status_a);
 if r2->>'obrigacaoId'<>r->>'obrigacaoId' or r2->>'adiantamentoAplicado'<>'0' then raise exception 'F04C T06'; end if;
 r2:=financeiro_interno.receber_comercial_f04b(s,'atendimento',a,k,100,'pix',dia,banco);
 if r2->>'recebimentoFinanceiroId'<>ad::text or (select count(*) from financeiro_interno.aplicacoes_adiantamento where escopo_id=s)<>2 then raise exception 'F04C T07'; end if;
 -- T08 aplicar crédito livre explícito e não misturar outra dívida.
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=o)<>1000 then raise exception 'F04C T08'; end if;
 -- T09 livro equilibrado e nenhuma duplicidade.
 set constraints all immediate;
 select sum(p.centavos) filter(where p.lado='C')-sum(p.centavos) filter(where p.lado='D') into saldo from financeiro_interno.partidas p where p.escopo_id=s;
 if saldo<>0 or (select count(*) from financeiro_interno.vinculos_recebimento_comercial where escopo_id=s)<>2 then raise exception 'F04C T09'; end if;
 -- T10 ACL.
 if has_table_privilege('authenticated','financeiro_interno.adiantamentos_atendimento','INSERT')
 or has_function_privilege('authenticated','financeiro_interno.aplicar_adiantamentos_f04c(uuid,uuid,uuid)','EXECUTE')
 then raise exception 'F04C T10'; end if;
 raise notice 'PASS F04C T01-T12';
end
$t$;
