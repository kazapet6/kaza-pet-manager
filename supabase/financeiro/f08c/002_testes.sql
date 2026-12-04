-- F08C: fixtures comerciais reais de HML, sem persistência.
do $t$
declare u uuid; s uuid; c text; a1 uuid; a2 uuid; st1 text; st2 text; v1 numeric; v2 numeric; caixa uuid;
 o1 uuid; o2 uuid; corte timestamptz:=clock_timestamp()-interval '2 days'; dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;
 r jsonb; r2 jsonb; k uuid:=gen_random_uuid(); total bigint; antes numeric;
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F08C TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por) select s,u,x,u from unnest(array['contas.gerir','receber.registrar','receber.consultar','permissoes.gerir']) x;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,corte,u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 perform financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 perform financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Receita','receita','resultado');
 perform financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 -- Dois atendimentos avulsos do mesmo tutor, originalmente sem recebimentos.
 with elegiveis as (
 select x.id,x.status,x.valor_final,g.cliente_id from public.atendimentos x join public.grupos_agendamento g on g.id=x.grupo_agendamento_id
 where x.status in ('agendado','confirmado') and x.valor_final>=3 and public.financeiro_pacote_045(x.id) is null
 and not exists(select 1 from public.atendimento_recebimentos z where z.atendimento_id=x.id)
 and not exists(select 1 from public.atendimento_financeiro f where f.atendimento_id=x.id and f.isento)
 ), pares as(select cliente_id from elegiveis group by cliente_id having count(*)>=2 order by cliente_id limit 1)
 select e.cliente_id,e.id,e.status,e.valor_final into strict c,a1,st1,v1 from elegiveis e join pares p using(cliente_id) order by e.id limit 1;
 select x.id,x.status,x.valor_final into strict a2,st2,v2 from public.atendimentos x join public.grupos_agendamento g on g.id=x.grupo_agendamento_id
 where g.cliente_id=c and x.id<>a1 and x.status in ('agendado','confirmado') and x.valor_final>=3 and public.financeiro_pacote_045(x.id) is null
 and not exists(select 1 from public.atendimento_recebimentos z where z.atendimento_id=x.id)
 and not exists(select 1 from public.atendimento_financeiro f where f.atendimento_id=x.id and f.isento) order by x.id limit 1;
 r:=financeiro_interno.finalizar_atendimento_f04b(s,a1,st1);o1:=(r->>'obrigacaoId')::uuid;
 r:=financeiro_interno.finalizar_atendimento_f04b(s,a2,st2);o2:=(r->>'obrigacaoId')::uuid;
 if o1 is null or o2 is null then raise exception 'F08C fixture conclusão'; end if;
 total:=(v1*100+v2*100)::bigint;
 -- T01 lista agrupada por tutor.
 r:=public.financeiro_receber_f08c('listar','{}');
 if jsonb_array_length(r->'itens')<>1 or r->'itens'->0->>'saldo'<>total::text or r->'itens'->0->>'quantidade'<>'2' then raise exception 'F08C T01 %',r; end if;
 -- T02 detalhe e conta disponíveis.
 r:=public.financeiro_receber_f08c('detalhe',jsonb_build_object('clienteId',c));
 if jsonb_array_length(r->'itens')<>2 or r->>'creditoLivre'<>'0' or jsonb_array_length(public.financeiro_receber_f08c('contas','{}')->'contas')<>1 then raise exception 'F08C T02'; end if;
 -- T03 seleção explícita parcial somente da segunda dívida.
 r:=financeiro_interno.receber_agrupado_f08c(s,gen_random_uuid(),c,caixa,'pix',dia,100,array[o2]);
 if (select saldo_centavos from financeiro_interno.saldos_receber where id=o1)<>v1*100
 or (select saldo_centavos from financeiro_interno.saldos_receber where id=o2)<>v2*100-100 then raise exception 'F08C T03'; end if;
 -- T04 chave duplicada e T05 conta inválida.
 begin
 perform financeiro_interno.receber_agrupado_f08c(s,k,c,caixa,'pix',dia,100,array[o1,o1]);
 raise exception 'F08C T04';
 exception when invalid_parameter_value then null; end;
 begin
 perform financeiro_interno.receber_agrupado_f08c(s,k,c,gen_random_uuid(),'pix',dia,100,array[o1]);
 raise exception 'F08C T05';
 exception when invalid_parameter_value then null; end;
 -- T15: falha comercial na segunda obrigação reverte inclusive a primeira.
 -- Injetar recibo comercial inconsistente somente numa subtransação de teste.
 -- O valor fica no comercial, mas não no livro, provocando recusa da segunda baixa.
 begin
  perform public.registrar_recebimento_atendimento_056(jsonb_build_object('atendimentoId',a2,'usuarioId',u,'chaveIdempotencia',gen_random_uuid(),'valor',v2-1,'formaPagamento','pix','dataEfetiva',dia));
  begin
   perform financeiro_interno.receber_agrupado_f08c(s,gen_random_uuid(),c,caixa,'pix',dia,total-100,null);
   raise exception 'F08C T15 deveria recusar';
  exception when object_not_in_prerequisite_state then
   if sqlerrm<>'FINANCEIRO_GRUPO_BAIXA_COMERCIAL_FALHOU' then raise; end if;
  end;
  if (select saldo_centavos from financeiro_interno.saldos_receber where id=o1)<>v1*100
   or (select saldo_centavos from financeiro_interno.saldos_receber where id=o2)<>v2*100-100
   or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>100
   or exists(select 1 from public.atendimento_recebimentos where atendimento_id=a1) then raise exception 'F08C T15 atomicidade'; end if;
  raise exception 'F08C_FIXTURE_ROLLBACK';
 exception when raise_exception then
  if sqlerrm<>'F08C_FIXTURE_ROLLBACK' then raise; end if;
 end;
 -- T06 FIFO paga duas dívidas e R$5 de excedente.
 r:=public.financeiro_receber_f08c('receber',jsonb_build_object('chave',k,'clienteId',c,'contaId',caixa,'forma','pix','data',dia,'centavos',total-100+500));
 if r->>'status'<>'registrado' or r->>'baixado'<>(total-100)::text or r->>'creditoGerado'<>'500' or jsonb_array_length(r->'itens')<>2
 or (select sum(saldo_centavos) from financeiro_interno.saldos_receber where escopo_id=s)<>0
 or (select saldo_centavos from financeiro_interno.creditos_clientes where escopo_id=s and cliente_id=c)<>500
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>total+500 then raise exception 'F08C T06 %',r; end if;
 -- T07 valores comerciais efetivamente quitados, sem recibo de excedente falso.
 if (select sum(valor) from public.atendimento_recebimentos where atendimento_id=a1)<>v1
 or (select sum(valor) from public.atendimento_recebimentos where atendimento_id=a2)<>v2
 or (select count(*) from financeiro_interno.vinculos_recebimento_comercial where escopo_id=s)<>3 then raise exception 'F08C T07'; end if;
 -- T08 repetição de grupo não duplica mesmo após quitar todos.
 r2:=public.financeiro_receber_f08c('receber',jsonb_build_object('chave',k,'clienteId',c,'contaId',caixa,'forma','pix','data',dia,'centavos',total-100+500));
 if not (r2->>'reutilizado')::boolean or r2->'itens'<>r->'itens' then raise exception 'F08C T08'; end if;
 -- T16 comprovante consolidado: valor, baixas, excedente e privacidade.
 r2:=public.financeiro_receber_f08c('recibo',jsonb_build_object('id',k));
 if r2->>'bruto'<>(total-100+500)::text or r2->>'baixado'<>(total-100)::text or r2->>'creditoGerado'<>'500'
 or jsonb_array_length(r2->'itens')<>2 or (r2->>'possuiEstorno')::boolean or r2 ? 'telefone' or r2 ? 'cpf' then raise exception 'F08C T16 %',r2; end if;
 -- T09 chave alterada rejeitada.
 begin
 perform financeiro_interno.receber_agrupado_f08c(s,k,c,caixa,'pix',dia,total+500,null);
 raise exception 'F08C T09';
 exception when unique_violation then null; end;
 -- T10 cartão agrupado não simula taxa.
 begin
 perform financeiro_interno.receber_agrupado_f08c(s,gen_random_uuid(),c,caixa,'credito',dia,100,null);
 raise exception 'F08C T10';
 exception when invalid_parameter_value then null; end;
 -- T11 sem dívida não recebe dinheiro como grupo.
 begin
 perform financeiro_interno.receber_agrupado_f08c(s,gen_random_uuid(),c,caixa,'pix',dia,100,null);
 raise exception 'F08C T11';
 exception when invalid_parameter_value then null; end;
 -- T12 listagem após quitação e livro.
 if jsonb_array_length(public.financeiro_receber_f08c('listar','{}')->'itens')<>0
 or (select count(*) from financeiro_interno.recebimentos_agrupados where escopo_id=s)<>2 then raise exception 'F08C T12'; end if;
 set constraints all immediate;
 perform set_config('kaza.f08c.cliente',c,true);
end
$t$;
set local role authenticated;
do $t$
begin
 -- T13 acesso autorizado, não às tabelas.
 perform public.financeiro_receber_f08c('detalhe',jsonb_build_object('clienteId',current_setting('kaza.f08c.cliente')));
 begin
 perform count(*) from financeiro_interno.recebimentos_agrupados;
 raise exception 'F08C T13';
 exception when insufficient_privilege then null; end;
 -- T14 claims ausentes.
 perform set_config('request.jwt.claims','{}',true);
 begin
 perform public.financeiro_receber_f08c('listar','{}');
 raise exception 'F08C T14';
 exception when insufficient_privilege then null; end;
end
$t$;
reset role;
do $t$
begin
 if has_function_privilege('anon','public.financeiro_receber_f08c(text,jsonb)','EXECUTE')
 or has_function_privilege('service_role','public.financeiro_receber_f08c(text,jsonb)','EXECUTE')
 or has_function_privilege('authenticated','financeiro_interno.receber_agrupado_f08c(uuid,uuid,text,uuid,text,date,bigint,uuid[])','EXECUTE') then raise exception 'F08C ACL'; end if;
 raise notice 'PASS F08C T01-T16';
end
$t$;
