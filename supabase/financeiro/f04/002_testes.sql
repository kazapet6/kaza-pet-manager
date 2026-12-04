-- F04, HML, BEGIN/ROLLBACK, sem outras suítes com corte singleton.
do $t$
declare u uuid; s uuid; c text; ca uuid; ci uuid; ct uuid; valor numeric;
 corte timestamptz; dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;
 caixa uuid; ob uuid; rid uuid:=gen_random_uuid(); x jsonb; y jsonb; a uuid; v_atendimento uuid;
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F04 TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por)
 select s,u,p,u from unnest(array['contas.gerir','receber.registrar','receber.consultar','permissoes.gerir']) p;
 select coalesce(least((select min(created_at) from public.contrato_ciclos),(select min(concluido_em) from public.atendimentos)),clock_timestamp())-interval '1 day' into corte;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,corte,u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 perform financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 perform financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Serviços','receita','resultado');
 perform financeiro_interno.criar_conta(s,'RECEITA_DIFERIDA','Receita diferida','passivo','receita_diferida');
 perform financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 -- T01 falta/cancelamento não cria obrigação. T02 futuro também não.
 select id into strict a from public.atendimentos where status in ('cancelado','faltou') order by id limit 1;
 if financeiro_interno.obrigacao_atendimento_f04(s,a) is not null then raise exception 'F04 T01'; end if;
 select id into strict a from public.atendimentos where status in ('agendado','confirmado') order by id limit 1;
 if financeiro_interno.obrigacao_atendimento_f04(s,a) is not null then raise exception 'F04 T02'; end if;
 -- T03 pagamento legado não reaparece nem reabre dívida.
 select at.id into strict a from public.atendimentos at join public.atendimento_recebimentos r on r.atendimento_id=at.id
 where at.status='concluido' and at.concluido_em is not null and at.valor_final>0 and public.financeiro_pacote_045(at.id) is null order by at.id limit 1;
 begin
  perform financeiro_interno.obrigacao_atendimento_f04(s,a);
  raise exception 'F04 T03 legado aceito';
 exception when object_not_in_prerequisite_state then
  if sqlerrm<>'FINANCEIRO_ATENDIMENTO_COM_PAGAMENTO_LEGADO_REVISAR' then raise; end if;
 end;
 -- T04 pacote principal sem adicional não gera dívida por banho.
 select at.id into strict a from public.atendimentos at where at.status='concluido' and at.concluido_em is not null
 and public.financeiro_pacote_045(at.id) is not null and not exists(select 1 from public.atendimento_servicos z where z.atendimento_id=at.id and z.ativo and z.adicional_pacote and z.valor_final>0) order by at.id limit 1;
 if financeiro_interno.obrigacao_atendimento_f04(s,a) is not null then raise exception 'F04 T04'; end if;
 -- T05 ciclo com vínculo, sem recibo anterior: gerar uma obrigação única.
 select i.id,i.contrato_id,at.id,z.cliente_id,z.valor_contratado into strict ci,ct,ca,c,valor
 from public.contrato_ciclos i join public.contratos z on z.id=i.contrato_id
 join public.contrato_ciclo_ocorrencias oc on oc.ciclo_id=i.id join public.atendimentos at on at.id=oc.atendimento_id
 join public.grupos_agendamento g on g.id=at.grupo_agendamento_id
 where i.estado<>'cancelado' and z.status<>'cancelado' and z.valor_contratado>0 and g.cliente_id=z.cliente_id and at.pet_id=z.pet_id
 and not exists(select 1 from public.contrato_eventos e where e.tipo='pagamento_integral_ciclo' and e.detalhes->>'cicloId'=i.id::text)
 order by i.id,at.id limit 1;
 ob:=financeiro_interno.obrigacao_ciclo_f04(s,ci);
 if ob is null or ob is distinct from financeiro_interno.obrigacao_ciclo_f04(s,ci) then raise exception 'F04 T05'; end if;
 -- T06 bloqueio por tutor (inclusive outro pet); avulso segue permitido.
 x:=financeiro_interno.avaliar_cliente_f04(s,c);
 if (x->>'pacotePermitido')::boolean or (x->>'renovacaoPermitida')::boolean or not (x->>'avulsoPermitido')::boolean then raise exception 'F04 T06'; end if;
 -- T07/T08 captura real nova e baixa única, sem outro dinheiro.
 insert into public.contrato_eventos(id,contrato_id,tipo,detalhes,registrado_por,data_efetiva_recebimento)
 values(rid,ct,'pagamento_integral_ciclo',jsonb_build_object('cicloId',ci,'atendimentoId',ca,'valor',valor,'formaPagamento','pix','chaveIdempotencia',gen_random_uuid()),u,dia);
 update public.contrato_ciclos set situacao_financeira='pago' where id=ci;
 x:=financeiro_interno.conciliar_captura_f04(s,'pacote',rid,caixa);
 y:=financeiro_interno.conciliar_captura_f04(s,'pacote',rid,caixa);
 if x->>'id' is distinct from y->>'id' or not (y->>'reutilizado')::boolean
 or (select saldo_centavos from financeiro_interno.saldos_receber where id=ob)<>0
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=caixa)<>valor*100 then raise exception 'F04 T07/T08'; end if;
 -- T09 liberação da elegibilidade após quitação.
 if not (financeiro_interno.avaliar_cliente_f04(s,c)->>'renovacaoPermitida')::boolean then raise exception 'F04 T09'; end if;
 -- T10 captura inexistente é rejeitada.
 begin
  perform financeiro_interno.conciliar_captura_f04(s,'pacote',gen_random_uuid(),caixa);
  raise exception 'F04 T10';
 exception when invalid_parameter_value then null; end;
 set constraints all immediate;
 raise notice 'PASS F04 T01-T10';
end
$t$;
