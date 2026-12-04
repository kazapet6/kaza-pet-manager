-- F04C: adiantamento vinculado a atendimento, distinto de crédito livre.
-- Usa o sublivro e taxa de F06; aplicação é baixa não monetária no dia da conclusão.
create table financeiro_interno.adiantamentos_atendimento (
 id uuid primary key default gen_random_uuid(),
 escopo_id uuid not null, cliente_id text not null,
 atendimento_id uuid not null references public.atendimentos(id),
 recebimento_id uuid not null,
 centavos bigint not null check(centavos between 1 and 1000000000000),
 registrado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,cliente_id,id), unique(recebimento_id),
 foreign key(escopo_id,cliente_id,recebimento_id) references financeiro_interno.recebimentos_clientes(escopo_id,cliente_id,id)
);
create index f04c_adiantamento_atendimento_idx on financeiro_interno.adiantamentos_atendimento(escopo_id,atendimento_id);
create table financeiro_interno.aplicacoes_adiantamento (
 escopo_id uuid not null, cliente_id text not null,
 adiantamento_id uuid primary key,
 recebimento_aplicacao_id uuid not null unique,
 obrigacao_id uuid not null,
 registrado_em timestamptz not null default clock_timestamp(),
 foreign key(escopo_id,cliente_id,adiantamento_id) references financeiro_interno.adiantamentos_atendimento(escopo_id,cliente_id,id),
 foreign key(escopo_id,cliente_id,recebimento_aplicacao_id) references financeiro_interno.recebimentos_clientes(escopo_id,cliente_id,id),
 foreign key(escopo_id,cliente_id,obrigacao_id) references financeiro_interno.obrigacoes_receber(escopo_id,cliente_id,id)
);
alter table financeiro_interno.adiantamentos_atendimento enable row level security;
alter table financeiro_interno.aplicacoes_adiantamento enable row level security;
create trigger imutavel before update or delete on financeiro_interno.adiantamentos_atendimento for each row execute function financeiro_interno.negar_mutacao();
create trigger imutavel before update or delete on financeiro_interno.aplicacoes_adiantamento for each row execute function financeiro_interno.negar_mutacao();

-- A carteira livre é o passivo monetário MENOS adiantamentos com destino
-- reservado. A mesma conta contábil de passivo é reconciliada pelo sublivro.
create or replace view financeiro_interno.creditos_clientes with(security_invoker=true) as
select r.escopo_id,r.cliente_id,sum(r.credito_gerado)-sum(r.credito_utilizado)-
 coalesce((select sum(a.centavos) from financeiro_interno.adiantamentos_atendimento a
 where a.escopo_id=r.escopo_id and a.cliente_id=r.cliente_id
 and not exists(select 1 from financeiro_interno.aplicacoes_adiantamento b where b.adiantamento_id=a.id)),0) as saldo_centavos
from financeiro_interno.recebimentos_clientes r group by r.escopo_id,r.cliente_id;

-- Alteração da F06: seleção vazia explícita é depósito sem baixa, utilizada
-- exclusivamente pelo adaptador privado de adiantamento. Null continua FIFO.
-- Crédito livre não inclui adiantamentos ainda reservados.

create or replace function financeiro_interno.receber_cliente(
 p_escopo uuid,p_chave uuid,p_cliente text,p_data date,p_formas jsonb,p_credito bigint,p_selecao uuid[] default null
) returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare
 u uuid; corte timestamptz; r financeiro_interno.recebimentos_clientes%rowtype;
 i jsonb; v_conta uuid; v_forma text; v_val bigint; v_bruto bigint:=0; v_credito numeric;
 v_restante bigint; v_baixado bigint:=0; v_gerado bigint; v_ar uuid; v_passivo uuid; v_lid uuid;
 v_intencao jsonb; v_baixas jsonb:='[]'; v_partidas jsonb:='[]'; b record; v_ord integer; v_selecao uuid[];
 v_formas jsonb:='[]'; v_taxa bigint; v_cfg financeiro_interno.taxas_cartao%rowtype; v_prevista date; v_motivo text; v_taxa_conta uuid;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 if corte is null or p_chave is null or p_cliente is null or p_data is null
  or p_data<(corte at time zone 'America/Sao_Paulo')::date or p_data>(clock_timestamp() at time zone 'America/Sao_Paulo')::date
  or p_credito is null or p_credito not between 0 and 1000000000000
  or jsonb_typeof(p_formas) is distinct from 'array' or jsonb_array_length(p_formas)>20
  or (p_selecao is not null and (cardinality(p_selecao)>100 or (cardinality(p_selecao)=0 and p_credito<>0) or array_position(p_selecao,null) is not null))
 then raise exception using errcode='22023',message='FINANCEIRO_RECEBIMENTO_INVALIDO'; end if;
 if not exists(select 1 from public.clientes where id=p_cliente) then raise exception using errcode='22023',message='FINANCEIRO_CLIENTE_INVALIDO'; end if;
 if p_selecao is not null then
  select coalesce(array_agg(distinct x order by x),array[]::uuid[]) into v_selecao from unnest(p_selecao) x;
  if cardinality(v_selecao)<>cardinality(p_selecao) then raise exception using errcode='22023',message='FINANCEIRO_SELECAO_DUPLICADA'; end if;
 end if;
 v_intencao:=jsonb_build_object('cliente',p_cliente,'data',p_data,'formas',p_formas,'credito',p_credito,'selecao',v_selecao);
 select * into r from financeiro_interno.recebimentos_clientes where escopo_id=p_escopo and chave_idempotencia=p_chave;
 if found then
  if r.intencao<>v_intencao then raise exception using errcode='23505',message='FINANCEIRO_IDEMPOTENCIA_CONFLITANTE'; end if;
  return jsonb_build_object('id',r.id,'reutilizado',true,'baixado',r.baixado_centavos,'creditoGerado',r.credito_gerado);
 end if;
 for i in select value from jsonb_array_elements(p_formas) loop
  if jsonb_typeof(i) is distinct from 'object' or jsonb_typeof(i->'centavos') is distinct from 'number'
   or (i->>'centavos') !~ '^[0-9]{1,13}$' or (i->>'contaId') is null
   or (i->>'forma') is null or (i->>'forma') not in ('pix','dinheiro','outro','debito','credito')
  then raise exception using errcode='22023',message='FINANCEIRO_FORMA_INVALIDA'; end if;
  v_val:=(i->>'centavos')::bigint; v_conta:=(i->>'contaId')::uuid; v_forma:=i->>'forma';
  if v_val not between 1 and 1000000000000 or not exists(select 1 from financeiro_interno.contas where escopo_id=p_escopo and id=v_conta and natureza='ativo' and classificacao='disponivel')
   then raise exception using errcode='22023',message='FINANCEIRO_CONTA_OU_VALOR_INVALIDO'; end if;
  v_bruto:=v_bruto+v_val;
  v_taxa:=0; v_cfg.id:=null; v_prevista:=null; v_motivo:=null;
  if v_forma in ('debito','credito') then
   select * into v_cfg from financeiro_interno.taxas_cartao where escopo_id=p_escopo and forma=v_forma and vigente_desde<=p_data
   order by vigente_desde desc,registrado_em desc,id desc limit 1;
   if not found then raise exception using errcode='22023',message='FINANCEIRO_TAXA_NAO_CONFIGURADA'; end if;
   v_taxa:=round(v_val::numeric*v_cfg.basis_points/10000)::bigint+v_cfg.fixa_centavos;
   v_prevista:=p_data+v_cfg.dias_liquidacao;
   if i ? 'taxaCentavos' then
    if jsonb_typeof(i->'taxaCentavos') is distinct from 'number' or (i->>'taxaCentavos') !~ '^[0-9]{1,13}$'
    or coalesce(length(btrim(i->>'motivoTaxa')),0) not between 5 and 250 then
     raise exception using errcode='22023',message='FINANCEIRO_AJUSTE_TAXA_INVALIDO'; end if;
    v_taxa:=(i->>'taxaCentavos')::bigint; v_motivo:=btrim(i->>'motivoTaxa');
   elsif i ? 'motivoTaxa' then raise exception using errcode='22023',message='FINANCEIRO_AJUSTE_TAXA_INVALIDO'; end if;
   if v_taxa not between 0 and v_val then raise exception using errcode='22023',message='FINANCEIRO_TAXA_INVALIDA'; end if;
  elsif i ? 'taxaCentavos' or i ? 'motivoTaxa' then
   raise exception using errcode='22023',message='FINANCEIRO_TAXA_FORMA_INVALIDA';
  end if;
  if v_val-v_taxa>0 then
   v_partidas:=v_partidas||jsonb_build_array(jsonb_build_object('conta',v_conta,'lado','D','centavos',v_val-v_taxa));
  end if;
  if v_taxa>0 then
   v_taxa_conta:=financeiro_interno.conta_controle(p_escopo,'TAXAS_CARTAO','despesa','resultado');
   v_partidas:=v_partidas||jsonb_build_array(jsonb_build_object('conta',v_taxa_conta,'lado','D','centavos',v_taxa));
  end if;
  v_formas:=v_formas||jsonb_build_array(jsonb_build_object('contaId',v_conta,'forma',v_forma,'centavos',v_val,
    'taxa',v_taxa,'taxaId',v_cfg.id,'prevista',v_prevista,'motivo',v_motivo));
 end loop;
 if v_bruto+p_credito not between 1 and 1000000000000 then raise exception using errcode='22023',message='FINANCEIRO_TOTAL_INVALIDO'; end if;
 select coalesce((select saldo_centavos from financeiro_interno.creditos_clientes where escopo_id=p_escopo and cliente_id=p_cliente),0) into v_credito;
 if p_credito>v_credito then raise exception using errcode='22023',message='FINANCEIRO_CREDITO_INSUFICIENTE'; end if;
 -- Não consumir no passado um crédito que só existe no futuro; movimentos
 -- retroativos de carteira que exigem reordenação devem passar por revisão.
 if p_credito>0 and exists(select 1 from financeiro_interno.recebimentos_clientes
  where escopo_id=p_escopo and cliente_id=p_cliente and data_efetiva>p_data
   and (credito_gerado>0 or credito_utilizado>0))
 then raise exception using errcode='22023',message='FINANCEIRO_CREDITO_RETROATIVO_EM_REVISAO'; end if;
 if v_selecao is not null and (select count(*) from financeiro_interno.saldos_receber where escopo_id=p_escopo and cliente_id=p_cliente and id=any(v_selecao) and saldo_centavos>0 and (ocorrido_em at time zone 'America/Sao_Paulo')::date<=p_data)<>cardinality(v_selecao)
 then raise exception using errcode='22023',message='FINANCEIRO_SELECAO_INVALIDA'; end if;
 v_restante:=v_bruto+p_credito;
 for b in select id,origem_tipo,saldo_centavos from financeiro_interno.saldos_receber
  where escopo_id=p_escopo and cliente_id=p_cliente and saldo_centavos>0
   and (ocorrido_em at time zone 'America/Sao_Paulo')::date<=p_data and (v_selecao is null or id=any(v_selecao))
  order by vencimento,ocorrido_em,id
 loop
  exit when v_restante=0;
  v_val:=least(v_restante,b.saldo_centavos)::bigint;
  if b.origem_tipo='ciclo' and v_val<>b.saldo_centavos then
   raise exception using errcode='22023',message='FINANCEIRO_PACOTE_INTEGRAL_OBRIGATORIO';
  end if;
  v_baixas:=v_baixas||jsonb_build_array(jsonb_build_object('id',b.id,'centavos',v_val));
  v_restante:=v_restante-v_val; v_baixado:=v_baixado+v_val;
 end loop;
 v_gerado:=v_restante;
 if p_credito>0 and v_gerado>0 then raise exception using errcode='22023',message='FINANCEIRO_CREDITO_EXCEDENTE'; end if;
 v_ar:=financeiro_interno.conta_controle(p_escopo,'CONTAS_RECEBER','ativo','a_receber');
 v_passivo:=financeiro_interno.conta_controle(p_escopo,'CREDITO_CLIENTES','passivo','credito_cliente');
 if p_credito>0 then v_partidas:=v_partidas||jsonb_build_array(jsonb_build_object('conta',v_passivo,'lado','D','centavos',p_credito)); end if;
 if v_baixado>0 then v_partidas:=v_partidas||jsonb_build_array(jsonb_build_object('conta',v_ar,'lado','C','centavos',v_baixado)); end if;
 if v_gerado>0 then v_partidas:=v_partidas||jsonb_build_array(jsonb_build_object('conta',v_passivo,'lado','C','centavos',v_gerado)); end if;
 r.id:=gen_random_uuid();
 insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
 values(p_escopo,p_chave,'recebimento_cliente',r.id,p_data,'Recebimento do cliente',v_intencao,jsonb_array_length(v_partidas),u) returning id into v_lid;
 insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
 select p_escopo,v_lid,ord::smallint,(x->>'conta')::uuid,x->>'lado',(x->>'centavos')::bigint from jsonb_array_elements(v_partidas) with ordinality as t(x,ord);
 insert into financeiro_interno.recebimentos_clientes(id,escopo_id,cliente_id,chave_idempotencia,data_efetiva,bruto_centavos,credito_utilizado,credito_gerado,baixado_centavos,lancamento_id,registrado_por,intencao)
 values(r.id,p_escopo,p_cliente,p_chave,p_data,v_bruto,p_credito,v_gerado,v_baixado,v_lid,u,v_intencao);
 insert into financeiro_interno.recebimento_formas(escopo_id,cliente_id,recebimento_id,ordem,conta_id,forma,centavos,taxa_centavos,taxa_id,liquidacao_prevista,motivo_taxa)
 select p_escopo,p_cliente,r.id,ord::smallint,(x->>'contaId')::uuid,x->>'forma',(x->>'centavos')::bigint,
 (x->>'taxa')::bigint,(x->>'taxaId')::uuid,(x->>'prevista')::date,x->>'motivo' from jsonb_array_elements(v_formas) with ordinality as t(x,ord);
 insert into financeiro_interno.baixas_receber(escopo_id,cliente_id,recebimento_id,obrigacao_id,centavos)
 select p_escopo,p_cliente,r.id,(x->>'id')::uuid,(x->>'centavos')::bigint from jsonb_array_elements(v_baixas) x;
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
 values(p_escopo,u,'lancamento.registrado',v_lid,jsonb_build_object('cliente',p_cliente,'bruto',v_bruto,'baixado',v_baixado,'creditoUtilizado',p_credito,'creditoGerado',v_gerado,'baixas',v_baixas,'formas',v_formas));
 return jsonb_build_object('id',r.id,'reutilizado',false,'baixado',v_baixado,'creditoGerado',v_gerado);
end
$$;





create function financeiro_interno.conciliar_adiantamento_f04c(p_escopo uuid,p_captura uuid,p_conta uuid)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare f record; a public.atendimentos%rowtype; r jsonb; vinc uuid;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select * into f from financeiro_interno.recebimentos_prospectivos where escopo_id=p_escopo and origem_tipo='atendimento' and origem_id=p_captura;
 if not found or f.situacao<>'elegivel' then raise exception using errcode='22023',message='FINANCEIRO_CAPTURA_EM_REVISAO'; end if;
 select * into strict a from public.atendimentos where id=f.atendimento_id for update;
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select recebimento_id into vinc from financeiro_interno.vinculos_recebimento_comercial
 where escopo_id=p_escopo and origem_tipo='atendimento' and origem_id=p_captura;
 if found then
  if not exists(select 1 from financeiro_interno.recebimento_formas where recebimento_id=vinc and conta_id=p_conta)
  then raise exception using errcode='23505',message='FINANCEIRO_CAPTURA_CONFLITANTE'; end if;
  return jsonb_build_object('id',vinc,'reutilizado',true);
 end if;
 if a.status not in ('agendado','confirmado','recebido','em_atendimento','aguardando_retirada','aguardando_entrega')
 or exists(select 1 from public.atendimento_recebimentos x where x.atendimento_id=a.id and not exists(
  select 1 from financeiro_interno.recebimentos_capturados z where z.escopo_id=p_escopo and z.origem_tipo='atendimento' and z.origem_id=x.id))
 then raise exception using errcode='55000',message='FINANCEIRO_ADIANTAMENTO_LEGADO_OU_TERMINAL_REVISAR'; end if;
 r:=financeiro_interno.receber_cliente(p_escopo,p_captura,f.cliente_id,f.data_efetiva,
  jsonb_build_array(jsonb_build_object('contaId',p_conta,'forma',f.forma_pagamento,'centavos',f.centavos)),0,array[]::uuid[]);
 if (r->>'reutilizado')::boolean or (r->>'creditoGerado')::bigint<>f.centavos or (r->>'baixado')::bigint<>0
 then raise exception using errcode='55000',message='FINANCEIRO_ADIANTAMENTO_INCONSISTENTE'; end if;
 insert into financeiro_interno.adiantamentos_atendimento(escopo_id,cliente_id,atendimento_id,recebimento_id,centavos)
 values(p_escopo,f.cliente_id,a.id,(r->>'id')::uuid,f.centavos);
 insert into financeiro_interno.vinculos_recebimento_comercial(escopo_id,origem_tipo,origem_id,cliente_id,recebimento_id)
 values(p_escopo,'atendimento',p_captura,f.cliente_id,(r->>'id')::uuid);
 return r;
end
$$;

create function financeiro_interno.aplicar_adiantamentos_f04c(p_escopo uuid,p_atendimento uuid,p_obrigacao uuid)
returns bigint language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; o record; a record; rid uuid; lid uuid; ar uuid; pc uuid; dia date; i jsonb; total bigint:=0; reservado numeric;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 perform id from public.atendimentos where id=p_atendimento and status='concluido' for update;
 if not found then raise exception using errcode='55000',message='FINANCEIRO_ATENDIMENTO_NAO_CONCLUIDO'; end if;
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select * into o from financeiro_interno.saldos_receber where escopo_id=p_escopo and id=p_obrigacao and origem_tipo='atendimento' and origem_id=p_atendimento;
 if not found then raise exception using errcode='22023',message='FINANCEIRO_OBRIGACAO_INVALIDA'; end if;
 dia:=(o.ocorrido_em at time zone 'America/Sao_Paulo')::date;
 select coalesce(sum(x.centavos),0) into reservado from financeiro_interno.adiantamentos_atendimento x where x.escopo_id=p_escopo and x.atendimento_id=p_atendimento
 and not exists(select 1 from financeiro_interno.aplicacoes_adiantamento z where z.adiantamento_id=x.id);
 if reservado>o.saldo_centavos then raise exception using errcode='55000',message='FINANCEIRO_ADIANTAMENTO_SUPERA_VALOR_FINAL_REVISAR'; end if;
 if reservado=0 then return 0; end if;
 ar:=financeiro_interno.conta_controle(p_escopo,'CONTAS_RECEBER','ativo','a_receber');
 pc:=financeiro_interno.conta_controle(p_escopo,'CREDITO_CLIENTES','passivo','credito_cliente');
 for a in select x.*,r.data_efetiva from financeiro_interno.adiantamentos_atendimento x join financeiro_interno.recebimentos_clientes r on r.id=x.recebimento_id
  where x.escopo_id=p_escopo and x.atendimento_id=p_atendimento and not exists(select 1 from financeiro_interno.aplicacoes_adiantamento z where z.adiantamento_id=x.id)
  order by x.registrado_em,x.id
 loop
  if a.cliente_id<>o.cliente_id or a.data_efetiva>dia then raise exception using errcode='55000',message='FINANCEIRO_ADIANTAMENTO_VINCULO_INVALIDO'; end if;
  rid:=gen_random_uuid();
  i:=jsonb_build_object('adiantamento',a.id,'atendimento',p_atendimento,'obrigacao',p_obrigacao,'centavos',a.centavos);
  insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
  values(p_escopo,a.id,'recebimento_cliente',rid,dia,'Aplicação de adiantamento',i,2,u) returning id into lid;
  insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
  values(p_escopo,lid,1,pc,'D',a.centavos),(p_escopo,lid,2,ar,'C',a.centavos);
  insert into financeiro_interno.recebimentos_clientes(id,escopo_id,cliente_id,chave_idempotencia,data_efetiva,bruto_centavos,credito_utilizado,credito_gerado,baixado_centavos,lancamento_id,registrado_por,intencao)
  values(rid,p_escopo,a.cliente_id,a.id,dia,0,a.centavos,0,a.centavos,lid,u,i);
  insert into financeiro_interno.baixas_receber(escopo_id,cliente_id,recebimento_id,obrigacao_id,centavos)
  values(p_escopo,a.cliente_id,rid,p_obrigacao,a.centavos);
  insert into financeiro_interno.aplicacoes_adiantamento(escopo_id,cliente_id,adiantamento_id,recebimento_aplicacao_id,obrigacao_id)
  values(p_escopo,a.cliente_id,a.id,rid,p_obrigacao);
  insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
  values(p_escopo,u,'lancamento.registrado',lid,i);
  total:=total+a.centavos;
 end loop;
 return total;
end
$$;

create or replace function financeiro_interno.finalizar_atendimento_f04b(p_escopo uuid,p_atendimento uuid,p_esperado text)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; a public.atendimentos%rowtype; r jsonb; o uuid; corte timestamptz; v_legado numeric; v_limite numeric; aplicado bigint:=0;
begin
 u:=financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 if corte is null or p_atendimento is null or p_esperado is null then
  raise exception using errcode='22023',message='FINANCEIRO_CONCLUSAO_INVALIDA';
 end if;
 r:=public.alterar_status_atendimento_com_creditos(jsonb_build_object(
  'atendimentoId',p_atendimento,'usuarioId',u,'statusEsperado',p_esperado,'novoStatus','concluido'));
 if r->>'status' is distinct from 'atualizado' then return r; end if;
 select * into strict a from public.atendimentos where id=p_atendimento for update;
 if a.status<>'concluido' or a.concluido_em is null then raise exception 'FINANCEIRO_CONCLUSAO_INCONSISTENTE'; end if;
 -- Não reabrir atendimentos concluídos antes do corte.
 if a.concluido_em<corte then return r||jsonb_build_object('financeiro','legado'); end if;
 -- Atendimentos já integralmente pagos antes da abertura permanecem pagos.
 if exists(select 1 from public.atendimento_financeiro where atendimento_id=a.id and isento) then
  return r||jsonb_build_object('financeiro','isento');
 end if;
 if public.financeiro_pacote_045(a.id) is null then v_limite:=a.valor_final;
 else select coalesce(sum(valor_final),0) into v_limite from public.atendimento_servicos where atendimento_id=a.id and ativo and adicional_pacote; end if;
 select coalesce(sum(valor),0) into v_legado from public.atendimento_recebimentos x where x.atendimento_id=a.id
 and not exists(select 1 from financeiro_interno.recebimentos_capturados f where f.origem_tipo='atendimento' and f.origem_id=x.id and f.escopo_id=p_escopo);
 if v_legado>0 and v_legado=v_limite and not exists(select 1 from public.atendimento_recebimentos x join financeiro_interno.recebimentos_capturados f on f.origem_tipo='atendimento' and f.origem_id=x.id where x.atendimento_id=a.id) then
  return r||jsonb_build_object('financeiro','legado_quitado');
 end if;
 -- Não concluir sob esta fachada se houver antecipação não integrada: rollback
 -- integral da transição, sem produzir dívida duplicada nem apropriar crédito.
 if exists(select 1 from public.atendimento_recebimentos x join financeiro_interno.recebimentos_capturados f on f.origem_tipo='atendimento' and f.origem_id=x.id
  where x.atendimento_id=a.id and not exists(select 1 from financeiro_interno.vinculos_recebimento_comercial v where v.origem_tipo='atendimento' and v.origem_id=x.id))
 then raise exception using errcode='55000',message='FINANCEIRO_ANTECIPACAO_EM_REVISAO'; end if;
 o:=financeiro_interno.obrigacao_atendimento_f04(p_escopo,a.id);
 if o is not null then aplicado:=financeiro_interno.aplicar_adiantamentos_f04c(p_escopo,a.id,o);
 elsif exists(select 1 from financeiro_interno.adiantamentos_atendimento x where x.escopo_id=p_escopo and x.atendimento_id=a.id and not exists(select 1 from financeiro_interno.aplicacoes_adiantamento z where z.adiantamento_id=x.id))
 then raise exception using errcode='55000',message='FINANCEIRO_ADIANTAMENTO_SEM_OBRIGACAO_REVISAR'; end if;
 return r||jsonb_build_object('financeiro',case when o is null then 'sem_obrigacao' else 'obrigacao_registrada' end,'obrigacaoId',o,'adiantamentoAplicado',aplicado);
end
$$;

-- A RPC antiga efetiva a operação, valida o saldo e grava a captura F02.
-- A mesma transação cria a obrigação/baixa, ou reverte o recibo comercial.
-- Nenhum INSERT adicional de recebimento é permitido por outra fachada.
create or replace function financeiro_interno.receber_comercial_f04b(
 p_escopo uuid,p_tipo text,p_atendimento uuid,p_chave uuid,p_centavos bigint,p_forma text,p_data date,p_conta uuid
) returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; corte timestamptz; payload jsonb; r jsonb; f jsonb; rid uuid; a public.atendimentos%rowtype;
begin
 u:=financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 if corte is null or p_atendimento is null or p_chave is null or p_centavos is null or p_centavos not between 1 and 1000000000000
 or p_tipo is null or p_tipo not in ('atendimento','pacote') or p_forma is null or p_forma not in ('pix','dinheiro','outro','debito','credito')
 or p_data is null or p_data<(corte at time zone 'America/Sao_Paulo')::date or p_data>(clock_timestamp() at time zone 'America/Sao_Paulo')::date
 or p_conta is null
 then raise exception using errcode='22023',message='FINANCEIRO_RECEBIMENTO_COMERCIAL_INVALIDO'; end if;
 if p_tipo='atendimento' then
  select * into a from public.atendimentos where id=p_atendimento for update;
  if not found or a.status in ('cancelado','faltou') or (a.status='concluido' and (a.concluido_em is null or a.concluido_em<corte)) then
   raise exception using errcode='55000',message='FINANCEIRO_ATENDIMENTO_LEGADO_OU_TERMINAL_REVISAR';
  end if;
 end if;
 payload:=jsonb_build_object('atendimentoId',p_atendimento,'usuarioId',u,'chaveIdempotencia',p_chave,
 'valor',p_centavos::numeric/100,'formaPagamento',p_forma,'dataEfetiva',p_data);
 r:=case p_tipo when 'atendimento' then public.registrar_recebimento_atendimento_056(payload)
 else public.receber_pacote_056(payload) end;
 if r->>'status' is distinct from 'registrado' then return r; end if;
 rid:=(r->>'recebimentoId')::uuid;
 if rid is null then raise exception 'FINANCEIRO_RECIBO_COMERCIAL_AUSENTE'; end if;
 -- Repetição de recibo anterior à abertura continua ignorada.
 if not exists(select 1 from financeiro_interno.recebimentos_capturados where escopo_id=p_escopo and origem_tipo=p_tipo and origem_id=rid) then
  if r->>'reutilizado'='true' then return r||jsonb_build_object('financeiro','legado'); end if;
  raise exception 'FINANCEIRO_CAPTURA_AUSENTE';
 end if;
 if p_tipo='atendimento' and a.status<>'concluido' then
  f:=financeiro_interno.conciliar_adiantamento_f04c(p_escopo,rid,p_conta);
 else f:=financeiro_interno.conciliar_captura_f04(p_escopo,p_tipo,rid,p_conta); end if;
 return r||jsonb_build_object('financeiro','registrado','recebimentoFinanceiroId',f->>'id');
end
$$;


revoke all on financeiro_interno.adiantamentos_atendimento,financeiro_interno.aplicacoes_adiantamento from public,anon,authenticated,service_role;
revoke all on function financeiro_interno.conciliar_adiantamento_f04c(uuid,uuid,uuid),financeiro_interno.aplicar_adiantamentos_f04c(uuid,uuid,uuid),financeiro_interno.receber_cliente(uuid,uuid,text,date,jsonb,bigint,uuid[]) from public,anon,authenticated,service_role;
