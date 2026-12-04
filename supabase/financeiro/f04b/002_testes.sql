-- F04B: teste real das RPCs comerciais no HML, sempre dentro de rollback.
do $t$
declare u uuid; s uuid; caixa uuid; banco uuid; a uuid; ca uuid; ci uuid; c text; status_a text;
 v numeric; vp numeric; corte timestamptz; dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;
 r jsonb; r2 jsonb; o uuid; k uuid:=gen_random_uuid(); kp uuid:=gen_random_uuid(); n integer;
begin
 select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
 perform set_config('request.jwt.claim.sub','',true);
 insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F04B TESTE') returning id into s;
 insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por)
 select s,u,x,u from unnest(array['contas.gerir','receber.registrar','receber.consultar','permissoes.gerir']) x;
 select least(min(created_at),clock_timestamp())-interval '1 day' into corte from public.contrato_ciclos;
 insert into financeiro_interno.corte_comercial(escopo_id,ativado_em,ativado_por) values(s,corte,u);
 caixa:=financeiro_interno.criar_conta(s,'CAIXA','Caixa','ativo','disponivel');
 banco:=financeiro_interno.criar_conta(s,'BANCO','Banco','ativo','disponivel');
 perform financeiro_interno.criar_conta(s,'CONTAS_RECEBER','Receber','ativo','a_receber');
 perform financeiro_interno.criar_conta(s,'RECEITA_SERVICOS','Receita','receita','resultado');
 perform financeiro_interno.criar_conta(s,'RECEITA_DIFERIDA','Diferida','passivo','receita_diferida');
 perform financeiro_interno.criar_conta(s,'CREDITO_CLIENTES','Crédito','passivo','credito_cliente');
 perform financeiro_interno.criar_conta(s,'TAXAS_CARTAO','Taxas','despesa','resultado');
 perform financeiro_interno.configurar_taxa_f06(s,gen_random_uuid(),'credito',dia,350,0,1);
 -- Atendimentos reais de HML sem pagamento prévio; todas as mutações serão revertidas.
 select x.id,x.status,x.valor_final,g.cliente_id into strict a,status_a,v,c
 from public.atendimentos x join public.grupos_agendamento g on g.id=x.grupo_agendamento_id
 where x.status in ('agendado','confirmado') and x.valor_final>=1 and public.financeiro_pacote_045(x.id) is null
 and not exists(select 1 from public.atendimento_recebimentos z where z.atendimento_id=x.id)
 and not exists(select 1 from public.atendimento_financeiro f where f.atendimento_id=x.id and f.isento)
 order by x.id limit 1;
 -- T01 pagamento antecipado ainda não habilitado, sem efeito comercial.
 begin
 perform financeiro_interno.receber_comercial_f04b(s,'atendimento',a,k,100,'pix',dia,banco);
 raise exception 'F04B T01';
 exception when object_not_in_prerequisite_state then
 if sqlerrm<>'FINANCEIRO_ANTECIPACAO_OU_ATENDIMENTO_LEGADO_REVISAR' then raise; end if; end;
 -- T02 conclusão real e dívida automática.
 r:=financeiro_interno.finalizar_atendimento_f04b(s,a,status_a);
 if r->>'status'<>'atualizado' or r->>'financeiro'<>'obrigacao_registrada' then raise exception 'F04B T02 %',r; end if;
 o:=(r->>'obrigacaoId')::uuid;
 if (select status from public.atendimentos where id=a)<>'concluido'
 or (select saldo_centavos from financeiro_interno.saldos_receber where id=o)<>v*100 then raise exception 'F04B T02 saldo'; end if;
 -- T03 repetição não cria outra obrigação.
 r2:=financeiro_interno.finalizar_atendimento_f04b(s,a,status_a);
 if r2->>'obrigacaoId'<>o::text or (select count(*) from financeiro_interno.obrigacoes_receber where origem_id=a)<>1 then raise exception 'F04B T03'; end if;
 -- T04 erro no livro reverte a RPC comercial e a captura.
 begin
 perform financeiro_interno.receber_comercial_f04b(s,'atendimento',a,k,100,'pix',dia,gen_random_uuid());
 raise exception 'F04B T04';
 exception when invalid_parameter_value then null; end;
 if exists(select 1 from public.atendimento_recebimentos where chave_idempotencia=k)
 or exists(select 1 from financeiro_interno.recebimentos_capturados where escopo_id=s) then raise exception 'F04B T04 atomicidade'; end if;
 -- T05 pagamento parcial por RPC 056 e baixa, com vínculo único.
 r:=financeiro_interno.receber_comercial_f04b(s,'atendimento',a,k,100,'pix',dia,banco);
 if r->>'financeiro'<>'registrado' or not exists(select 1 from public.atendimento_recebimentos where id=(r->>'recebimentoId')::uuid and valor=1 and registrado_por=u)
 or (select saldo_centavos from financeiro_interno.saldos_receber where id=o)<>v*100-100 then raise exception 'F04B T05 %',r; end if;
 -- T06 reenvio idempotente em ambos os livros.
 r2:=financeiro_interno.receber_comercial_f04b(s,'atendimento',a,k,100,'pix',dia,banco);
 if r2->>'recebimentoFinanceiroId'<>r->>'recebimentoFinanceiroId'
 or (select count(*) from financeiro_interno.vinculos_recebimento_comercial where escopo_id=s)<>1
 or (select saldo_centavos from financeiro_interno.saldos where conta_id=banco)<>100 then raise exception 'F04B T06'; end if;
 -- T07 mesmo pagamento com outra conta não pode reclassificar a entrada.
 begin
 perform financeiro_interno.receber_comercial_f04b(s,'atendimento',a,k,100,'pix',dia,caixa);
 raise exception 'F04B T07';
 exception when unique_violation then null; end;
 -- T08 ciclo pago com RPC original, cartão e taxa.
 select x.atendimento_atual_id,i.id,ct.valor_contratado into strict ca,ci,vp
 from public.contrato_creditos_contexto_044 x join public.contrato_ciclos i on i.id=x.ciclo_id join public.contratos ct on ct.id=i.contrato_id
 where i.estado in ('reservado','em_andamento') and i.situacao_financeira='pendente' and ct.status<>'cancelado'
 and ct.valor_contratado>0 and (x.status_atendimento in ('recebido','em_atendimento','aguardando_retirada','aguardando_entrega')
 or (x.status_atendimento in ('agendado','confirmado') and x.estado_comercial='reservado'))
 and not exists(select 1 from public.contrato_eventos e where e.tipo='pagamento_integral_ciclo' and e.detalhes->>'cicloId'=i.id::text)
 order by i.id,ca limit 1;
 r:=financeiro_interno.receber_comercial_f04b(s,'pacote',ca,kp,(vp*100)::bigint,'credito',dia,banco);
 if r->>'financeiro'<>'registrado' or (select situacao_financeira from public.contrato_ciclos where id=ci)<>'pago'
 or (select saldo_centavos from financeiro_interno.saldos_receber where origem_tipo='ciclo' and origem_id=ci)<>0
 or not exists(select 1 from financeiro_interno.recebimento_formas where recebimento_id=(r->>'recebimentoFinanceiroId')::uuid and forma='credito'
 and centavos=vp*100 and taxa_centavos=round(vp*100*350/10000)) then raise exception 'F04B T08 %',r; end if;
 -- T09 repetir pagamento de pacote sem criar outro evento ou outra baixa.
 r2:=financeiro_interno.receber_comercial_f04b(s,'pacote',ca,kp,(vp*100)::bigint,'credito',dia,banco);
 if r2->>'recebimentoFinanceiroId'<>r->>'recebimentoFinanceiroId'
 or (select count(*) from financeiro_interno.vinculos_recebimento_comercial where escopo_id=s)<>2 then raise exception 'F04B T09'; end if;
 -- T10 mantém a operação privada.
 if exists(select 1 from unnest(array['anon','authenticated','service_role']) as a(papel)
 where has_function_privilege(papel,'financeiro_interno.receber_comercial_f04b(uuid,text,uuid,uuid,bigint,text,date,uuid)','EXECUTE')) then raise exception 'F04B T10'; end if;
 set constraints all immediate;
 raise notice 'PASS F04B T01-T10';
end
$t$;
