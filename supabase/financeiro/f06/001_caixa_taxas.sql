-- F06: taxas, saldo gerencial líquido e conciliação sem duplicar caixa.
alter table financeiro_interno.auditoria drop constraint auditoria_acao_check;
alter table financeiro_interno.auditoria add constraint auditoria_acao_check
 check(acao in ('conta.criada','permissao.concedida','permissao.revogada','lancamento.registrado','fornecedor.criado','categoria.criada','serie.criada','taxa.configurada','cartao.conciliado'));
create table financeiro_interno.taxas_cartao (
 id uuid primary key, escopo_id uuid not null references financeiro_interno.escopos(id),
 forma text not null check(forma in ('debito','credito')),
 vigente_desde date not null, basis_points integer not null check(basis_points between 0 and 10000),
 fixa_centavos bigint not null check(fixa_centavos between 0 and 1000000000000),
 dias_liquidacao integer not null check(dias_liquidacao between 0 and 365),
 registrado_por uuid not null references auth.users(id), registrado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,id)
);
create index f06_taxas_vigencia_idx on financeiro_interno.taxas_cartao(escopo_id,forma,vigente_desde desc,registrado_em desc);
alter table financeiro_interno.taxas_cartao enable row level security;
create trigger imutavel before update or delete on financeiro_interno.taxas_cartao for each row execute function financeiro_interno.negar_mutacao();

alter table financeiro_interno.recebimento_formas drop constraint recebimento_formas_forma_check;
alter table financeiro_interno.recebimento_formas add constraint recebimento_formas_forma_check check(forma in ('pix','dinheiro','outro','debito','credito'));
alter table financeiro_interno.recebimento_formas add column taxa_centavos bigint not null default 0 check(taxa_centavos between 0 and centavos);
alter table financeiro_interno.recebimento_formas add column liquido_centavos bigint generated always as (centavos-taxa_centavos) stored;
alter table financeiro_interno.recebimento_formas add column taxa_id uuid;
alter table financeiro_interno.recebimento_formas add column liquidacao_prevista date;
alter table financeiro_interno.recebimento_formas add column motivo_taxa text;
alter table financeiro_interno.recebimento_formas add foreign key(escopo_id,taxa_id) references financeiro_interno.taxas_cartao(escopo_id,id);
alter table financeiro_interno.recebimento_formas add constraint f06_taxa_modalidade check(
 (forma in ('debito','credito') and taxa_id is not null and liquidacao_prevista is not null)
 or (forma in ('pix','dinheiro','outro') and taxa_centavos=0 and taxa_id is null and liquidacao_prevista is null and motivo_taxa is null)
);
create table financeiro_interno.conciliacoes_cartao (
 recebimento_id uuid not null, ordem smallint not null, escopo_id uuid not null references financeiro_interno.escopos(id),
 data_liquidacao date not null, liquido_centavos bigint not null check(liquido_centavos>=0),
 referencia text not null check(length(btrim(referencia)) between 5 and 250),
 registrado_por uuid not null references auth.users(id), registrado_em timestamptz not null default clock_timestamp(),
 primary key(recebimento_id,ordem),
 foreign key(recebimento_id,ordem) references financeiro_interno.recebimento_formas(recebimento_id,ordem)
);
alter table financeiro_interno.conciliacoes_cartao enable row level security;
create trigger imutavel before update or delete on financeiro_interno.conciliacoes_cartao for each row execute function financeiro_interno.negar_mutacao();

create function financeiro_interno.configurar_taxa_f06(p_escopo uuid,p_id uuid,p_forma text,p_desde date,p_bps integer,p_fixa bigint,p_dias integer)
returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; t financeiro_interno.taxas_cartao%rowtype; corte timestamptz;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
 select * into t from financeiro_interno.taxas_cartao where id=p_id and escopo_id=p_escopo;
 if found then
 if (t.forma,t.vigente_desde,t.basis_points,t.fixa_centavos,t.dias_liquidacao) is distinct from (p_forma,p_desde,p_bps,p_fixa,p_dias)
 then raise exception using errcode='23505',message='FINANCEIRO_TAXA_CONFLITANTE'; end if;
 return t.id; end if;
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 if corte is null or p_desde is null or p_desde<(corte at time zone 'America/Sao_Paulo')::date
 then raise exception using errcode='22023',message='FINANCEIRO_TAXA_ANTES_ABERTURA'; end if;
 insert into financeiro_interno.taxas_cartao(id,escopo_id,forma,vigente_desde,basis_points,fixa_centavos,dias_liquidacao,registrado_por)
 values(p_id,p_escopo,p_forma,p_desde,p_bps,p_fixa,p_dias,u);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
 values(p_escopo,u,'taxa.configurada',p_id,jsonb_build_object('forma',p_forma,'vigente',p_desde,'bps',p_bps,'fixa',p_fixa,'dias',p_dias));
 return p_id;
end
$$;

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
  or (p_selecao is not null and (cardinality(p_selecao) not between 1 and 100 or array_position(p_selecao,null) is not null))
 then raise exception using errcode='22023',message='FINANCEIRO_RECEBIMENTO_INVALIDO'; end if;
 if not exists(select 1 from public.clientes where id=p_cliente) then raise exception using errcode='22023',message='FINANCEIRO_CLIENTE_INVALIDO'; end if;
 if p_selecao is not null then
  select array_agg(distinct x order by x) into v_selecao from unnest(p_selecao) x;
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
 select coalesce(sum(credito_gerado)-sum(credito_utilizado),0) into v_credito from financeiro_interno.recebimentos_clientes where escopo_id=p_escopo and cliente_id=p_cliente;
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



-- Liquidação real confirma somente a previsão líquida. Divergência precisa de
-- revisão/ajuste posterior; não alterar taxa histórica nem criar nova entrada.
create function financeiro_interno.conciliar_cartao_f06(p_escopo uuid,p_recebimento uuid,p_ordem smallint,p_data date,p_liquido bigint,p_referencia text)
returns boolean language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; f record; c financeiro_interno.conciliacoes_cartao%rowtype;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
 select * into c from financeiro_interno.conciliacoes_cartao where escopo_id=p_escopo and recebimento_id=p_recebimento and ordem=p_ordem;
 if found then
 if (c.data_liquidacao,c.liquido_centavos,c.referencia) is distinct from (p_data,p_liquido,btrim(p_referencia))
 then raise exception using errcode='23505',message='FINANCEIRO_CONCILIACAO_CONFLITANTE'; end if;
 return false; end if;
 select x.forma,x.liquido_centavos,r.data_efetiva into f from financeiro_interno.recebimento_formas x
 join financeiro_interno.recebimentos_clientes r on r.id=x.recebimento_id
 where x.escopo_id=p_escopo and x.recebimento_id=p_recebimento and x.ordem=p_ordem;
 if not found or f.forma not in ('debito','credito') or p_liquido is distinct from f.liquido_centavos
 or p_data is null or p_data<f.data_efetiva or p_data>(clock_timestamp() at time zone 'America/Sao_Paulo')::date
 then raise exception using errcode='22023',message='FINANCEIRO_LIQUIDACAO_DIVERGENTE'; end if;
 insert into financeiro_interno.conciliacoes_cartao(recebimento_id,ordem,escopo_id,data_liquidacao,liquido_centavos,referencia,registrado_por)
 values(p_recebimento,p_ordem,p_escopo,p_data,p_liquido,btrim(p_referencia),u);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
 values(p_escopo,u,'cartao.conciliado',p_recebimento,jsonb_build_object('ordem',p_ordem,'data',p_data,'liquido',p_liquido,'referencia',p_referencia));
 return true;
end
$$;
create view financeiro_interno.cartoes_pendentes with(security_invoker=true) as
select f.escopo_id,f.recebimento_id,f.ordem,f.forma,f.centavos bruto_centavos,f.taxa_centavos,f.liquido_centavos,
 r.data_efetiva,f.liquidacao_prevista,c.data_liquidacao,c.referencia,
 case when c.recebimento_id is null then 'a_conciliar' else 'conciliado' end situacao
from financeiro_interno.recebimento_formas f join financeiro_interno.recebimentos_clientes r on r.id=f.recebimento_id
left join financeiro_interno.conciliacoes_cartao c on (c.recebimento_id,c.ordem)=(f.recebimento_id,f.ordem)
where f.forma in ('credito','debito');

-- Aportes e retiradas não compõem faturamento ou resultado operacional.
alter table financeiro_interno.lancamentos drop constraint lancamentos_origem_tipo_check;
alter table financeiro_interno.lancamentos add constraint lancamentos_origem_tipo_check
 check(origem_tipo in ('saldo_inicial','transferencia','obrigacao_receber','recebimento_cliente','obrigacao_pagar','pagamento_despesa','aporte','retirada'));
create function financeiro_interno.movimento_proprietario_f06(p_escopo uuid,p_chave uuid,p_tipo text,p_conta uuid,p_data date,p_centavos bigint,p_desc text)
returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; corte timestamptz; lid uuid; pat uuid; i jsonb; l financeiro_interno.lancamentos%rowtype;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 if corte is null or p_chave is null or p_tipo is null or p_tipo not in ('aporte','retirada')
 or p_data is null or p_data<(corte at time zone 'America/Sao_Paulo')::date or p_data>(clock_timestamp() at time zone 'America/Sao_Paulo')::date
 or p_centavos is null or p_centavos not between 1 and 1000000000000 or coalesce(length(btrim(p_desc)),0) not between 1 and 250
 or not exists(select 1 from financeiro_interno.contas where id=p_conta and escopo_id=p_escopo and classificacao='disponivel')
 then raise exception using errcode='22023',message='FINANCEIRO_MOVIMENTO_PROPRIETARIO_INVALIDO'; end if;
 i:=jsonb_build_object('tipo',p_tipo,'conta',p_conta,'data',p_data,'centavos',p_centavos,'descricao',btrim(p_desc));
 select * into l from financeiro_interno.lancamentos where escopo_id=p_escopo and chave_idempotencia=p_chave;
 if found then
 if l.origem_tipo<>p_tipo or l.intencao<>i then raise exception using errcode='23505',message='FINANCEIRO_IDEMPOTENCIA_CONFLITANTE'; end if;
 return l.id; end if;
 pat:=financeiro_interno.conta_controle(p_escopo,'PATRIMONIO_PROPRIETARIO','patrimonio','patrimonio');
 insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
 values(p_escopo,p_chave,p_tipo,p_chave,p_data,btrim(p_desc),i,2,u) returning id into lid;
 insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
 values(p_escopo,lid,1,p_conta,case when p_tipo='aporte' then 'D' else 'C' end,p_centavos),
 (p_escopo,lid,2,pat,case when p_tipo='aporte' then 'C' else 'D' end,p_centavos);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes) values(p_escopo,u,'lancamento.registrado',lid,i);
 return lid;
end
$$;
revoke all on all tables in schema financeiro_interno from public,anon,authenticated,service_role;
revoke all on all functions in schema financeiro_interno from public,anon,authenticated,service_role;
