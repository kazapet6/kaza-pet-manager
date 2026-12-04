-- F03: núcleo privado de contas a receber. Não é uma migration de produção.
-- F04 deve validar as fontes comerciais e integrar a baixa às RPCs existentes na mesma transação.
alter table financeiro_interno.lancamentos drop constraint lancamentos_origem_tipo_check;
alter table financeiro_interno.lancamentos add constraint lancamentos_origem_tipo_check
 check(origem_tipo in ('saldo_inicial','transferencia','obrigacao_receber','recebimento_cliente'));
alter table financeiro_interno.contas drop constraint contas_classificacao_check;
alter table financeiro_interno.contas drop constraint contas_check;
alter table financeiro_interno.contas add constraint contas_classificacao_check
 check(classificacao in ('disponivel','liquidacao','a_receber','a_pagar','credito_cliente','receita_diferida','resultado','patrimonio'));
alter table financeiro_interno.contas add constraint contas_check check(
 (natureza='ativo' and classificacao in ('disponivel','liquidacao','a_receber')) or
 (natureza='passivo' and classificacao in ('a_pagar','credito_cliente','receita_diferida')) or
 (natureza in ('receita','despesa') and classificacao='resultado') or
 (natureza='patrimonio' and classificacao='patrimonio')
);

create table financeiro_interno.obrigacoes_receber (
 id uuid primary key default gen_random_uuid(),
 escopo_id uuid not null references financeiro_interno.corte_comercial(escopo_id),
 cliente_id text not null references public.clientes(id) on update restrict on delete restrict,
 origem_tipo text not null check(origem_tipo in ('atendimento','ciclo')),
 origem_id uuid not null,
 ocorrido_em timestamptz not null,
 vencimento date not null,
 centavos bigint not null check(centavos between 1 and 1000000000000),
 lancamento_id uuid not null,
 registrado_por uuid not null references auth.users(id),
 registrado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,cliente_id,id),
 unique(escopo_id,origem_tipo,origem_id),
 unique(escopo_id,lancamento_id),
 foreign key(escopo_id,lancamento_id) references financeiro_interno.lancamentos(escopo_id,id)
);
create index f03_obrigacoes_tutor_idx on financeiro_interno.obrigacoes_receber(escopo_id,cliente_id,vencimento,ocorrido_em,id);

create table financeiro_interno.recebimentos_clientes (
 id uuid primary key default gen_random_uuid(),
 escopo_id uuid not null references financeiro_interno.corte_comercial(escopo_id),
 cliente_id text not null references public.clientes(id) on update restrict on delete restrict,
 chave_idempotencia uuid not null,
 data_efetiva date not null,
 bruto_centavos bigint not null check(bruto_centavos between 0 and 1000000000000),
 credito_utilizado bigint not null check(credito_utilizado between 0 and 1000000000000),
 credito_gerado bigint not null check(credito_gerado between 0 and bruto_centavos),
 baixado_centavos bigint not null check(baixado_centavos between 0 and 1000000000000),
 lancamento_id uuid not null,
 registrado_por uuid not null references auth.users(id),
 registrado_em timestamptz not null default clock_timestamp(),
 intencao jsonb not null check(jsonb_typeof(intencao)='object'),
 unique(escopo_id,chave_idempotencia),
 unique(escopo_id,cliente_id,id),
 unique(escopo_id,lancamento_id),
 foreign key(escopo_id,lancamento_id) references financeiro_interno.lancamentos(escopo_id,id),
 check(bruto_centavos+credito_utilizado=baixado_centavos+credito_gerado),
 check(bruto_centavos+credito_utilizado>0),
 check(credito_utilizado=0 or credito_gerado=0)
);
create index f03_recebimentos_tutor_idx on financeiro_interno.recebimentos_clientes(escopo_id,cliente_id,data_efetiva,id);
create table financeiro_interno.recebimento_formas (
 escopo_id uuid not null, cliente_id text not null, recebimento_id uuid not null,
 ordem smallint not null check(ordem between 1 and 20),
 conta_id uuid not null, forma text not null check(forma in ('pix','dinheiro','outro')),
 centavos bigint not null check(centavos between 1 and 1000000000000),
 primary key(recebimento_id,ordem),
 foreign key(escopo_id,cliente_id,recebimento_id) references financeiro_interno.recebimentos_clientes(escopo_id,cliente_id,id),
 foreign key(escopo_id,conta_id) references financeiro_interno.contas(escopo_id,id)
);
-- Cartões aguardam F06: não aceitar bruto como líquido e omitir taxa.
create table financeiro_interno.baixas_receber (
 escopo_id uuid not null, cliente_id text not null, recebimento_id uuid not null, obrigacao_id uuid not null,
 centavos bigint not null check(centavos between 1 and 1000000000000),
 primary key(recebimento_id,obrigacao_id),
 foreign key(escopo_id,cliente_id,recebimento_id) references financeiro_interno.recebimentos_clientes(escopo_id,cliente_id,id),
 foreign key(escopo_id,cliente_id,obrigacao_id) references financeiro_interno.obrigacoes_receber(escopo_id,cliente_id,id)
);
create index f03_baixas_obrigacao_idx on financeiro_interno.baixas_receber(obrigacao_id);
alter table financeiro_interno.obrigacoes_receber enable row level security;
alter table financeiro_interno.recebimentos_clientes enable row level security;
alter table financeiro_interno.recebimento_formas enable row level security;
alter table financeiro_interno.baixas_receber enable row level security;
create trigger f03_obrigacao_imutavel before update or delete on financeiro_interno.obrigacoes_receber for each row execute function financeiro_interno.negar_mutacao();
create trigger f03_recebimento_imutavel before update or delete on financeiro_interno.recebimentos_clientes for each row execute function financeiro_interno.negar_mutacao();
create trigger f03_formas_imutaveis before update or delete on financeiro_interno.recebimento_formas for each row execute function financeiro_interno.negar_mutacao();
create trigger f03_baixas_imutaveis before update or delete on financeiro_interno.baixas_receber for each row execute function financeiro_interno.negar_mutacao();

create view financeiro_interno.saldos_receber with(security_invoker=true) as
select o.*,o.centavos-coalesce(b.baixado,0) as saldo_centavos,
 case when o.centavos=coalesce(b.baixado,0) then 'quitada'
 when o.vencimento<(clock_timestamp() at time zone 'America/Sao_Paulo')::date then 'atrasada'
 else 'pendente' end as situacao
from financeiro_interno.obrigacoes_receber o
left join lateral (select sum(x.centavos) baixado from financeiro_interno.baixas_receber x where x.obrigacao_id=o.id) b on true;

create view financeiro_interno.creditos_clientes with(security_invoker=true) as
select escopo_id,cliente_id,sum(credito_gerado)-sum(credito_utilizado) as saldo_centavos
from financeiro_interno.recebimentos_clientes group by escopo_id,cliente_id;

-- Contas de controle fixas, não escolhidas pelo operador.
create function financeiro_interno.conta_controle(p_escopo uuid,p_codigo text,p_natureza text,p_classificacao text)
returns uuid language plpgsql stable set search_path='' as $$
declare v_id uuid;
begin
 select id into v_id from financeiro_interno.contas where escopo_id=p_escopo and codigo=p_codigo
  and natureza=p_natureza and classificacao=p_classificacao;
 if v_id is null then raise exception using errcode='55000',message='FINANCEIRO_CONTA_CONTROLE_AUSENTE'; end if;
 return v_id;
end
$$;

-- Privado: F04 deverá fornecer fonte comercial validada, e jamais expor estes
-- argumentos livres ao frontend. Não há importação de atendimento antigo.
create function financeiro_interno.registrar_obrigacao_receber(
 p_escopo uuid,p_chave uuid,p_cliente text,p_tipo text,p_origem uuid,p_ocorrido timestamptz,
 p_vencimento date,p_centavos bigint
) returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; corte timestamptz; o financeiro_interno.obrigacoes_receber%rowtype;
 lid uuid; id_ar uuid; id_contra uuid; d date; intencao jsonb;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 d:=(p_ocorrido at time zone 'America/Sao_Paulo')::date;
 if corte is null or p_ocorrido is null or p_ocorrido<corte or p_ocorrido>clock_timestamp()
  or p_tipo is null or p_tipo not in ('atendimento','ciclo') or p_chave is null or p_origem is null
  or p_cliente is null or p_vencimento is null or p_centavos is null or p_centavos not between 1 and 1000000000000
  or (p_tipo='atendimento' and p_vencimento<>d+1) or (p_tipo='ciclo' and p_vencimento<d)
 then raise exception using errcode='22023',message='FINANCEIRO_OBRIGACAO_INVALIDA'; end if;
 select * into o from financeiro_interno.obrigacoes_receber where escopo_id=p_escopo and origem_tipo=p_tipo and origem_id=p_origem;
 if found then
  if (o.cliente_id,o.ocorrido_em,o.vencimento,o.centavos) is distinct from (p_cliente,p_ocorrido,p_vencimento,p_centavos)
   or not exists(select 1 from financeiro_interno.lancamentos where id=o.lancamento_id and chave_idempotencia=p_chave)
  then raise exception using errcode='23505',message='FINANCEIRO_ORIGEM_CONFLITANTE'; end if;
  return o.id;
 end if;
 id_ar:=financeiro_interno.conta_controle(p_escopo,'CONTAS_RECEBER','ativo','a_receber');
 id_contra:=case when p_tipo='atendimento'
  then financeiro_interno.conta_controle(p_escopo,'RECEITA_SERVICOS','receita','resultado')
  else financeiro_interno.conta_controle(p_escopo,'RECEITA_DIFERIDA','passivo','receita_diferida') end;
 o.id:=gen_random_uuid();
 intencao:=jsonb_build_object('cliente',p_cliente,'tipo',p_tipo,'origem',p_origem,'ocorrido',p_ocorrido,'vencimento',p_vencimento,'centavos',p_centavos);
 insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
 values(p_escopo,p_chave,'obrigacao_receber',o.id,d,'Obrigação comercial',intencao,2,u) returning id into lid;
 insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
 values(p_escopo,lid,1,id_ar,'D',p_centavos),(p_escopo,lid,2,id_contra,'C',p_centavos);
 insert into financeiro_interno.obrigacoes_receber(id,escopo_id,cliente_id,origem_tipo,origem_id,ocorrido_em,vencimento,centavos,lancamento_id,registrado_por)
 values(o.id,p_escopo,p_cliente,p_tipo,p_origem,p_ocorrido,p_vencimento,p_centavos,lid,u);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
 values(p_escopo,u,'lancamento.registrado',lid,intencao);
 return o.id;
end
$$;

-- p_formas: [{"contaId": UUID, "forma":"pix|dinheiro|outro","centavos": inteiro}]
-- p_selecao: null = FIFO; array = conjunto escolhido, aplicado por vencimento/id.
-- p_credito: valor explicitamente confirmado pelo operador, nunca automático.
create function financeiro_interno.receber_cliente(
 p_escopo uuid,p_chave uuid,p_cliente text,p_data date,p_formas jsonb,p_credito bigint,p_selecao uuid[] default null
) returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare
 u uuid; corte timestamptz; r financeiro_interno.recebimentos_clientes%rowtype;
 i jsonb; v_conta uuid; v_forma text; v_val bigint; v_bruto bigint:=0; v_credito numeric;
 v_restante bigint; v_baixado bigint:=0; v_gerado bigint; v_ar uuid; v_passivo uuid; v_lid uuid;
 v_intencao jsonb; v_baixas jsonb:='[]'; v_partidas jsonb:='[]'; b record; v_ord integer; v_selecao uuid[];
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
   or (i->>'forma') is null or (i->>'forma') not in ('pix','dinheiro','outro')
  then raise exception using errcode='22023',message='FINANCEIRO_FORMA_INVALIDA'; end if;
  v_val:=(i->>'centavos')::bigint; v_conta:=(i->>'contaId')::uuid; v_forma:=i->>'forma';
  if v_val not between 1 and 1000000000000 or not exists(select 1 from financeiro_interno.contas where escopo_id=p_escopo and id=v_conta and natureza='ativo' and classificacao='disponivel')
   then raise exception using errcode='22023',message='FINANCEIRO_CONTA_OU_VALOR_INVALIDO'; end if;
  v_bruto:=v_bruto+v_val;
  v_partidas:=v_partidas||jsonb_build_array(jsonb_build_object('conta',v_conta,'lado','D','centavos',v_val));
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
 insert into financeiro_interno.recebimento_formas(escopo_id,cliente_id,recebimento_id,ordem,conta_id,forma,centavos)
 select p_escopo,p_cliente,r.id,ord::smallint,(x->>'contaId')::uuid,x->>'forma',(x->>'centavos')::bigint from jsonb_array_elements(p_formas) with ordinality as t(x,ord);
 insert into financeiro_interno.baixas_receber(escopo_id,cliente_id,recebimento_id,obrigacao_id,centavos)
 select p_escopo,p_cliente,r.id,(x->>'id')::uuid,(x->>'centavos')::bigint from jsonb_array_elements(v_baixas) x;
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
 values(p_escopo,u,'lancamento.registrado',v_lid,jsonb_build_object('cliente',p_cliente,'bruto',v_bruto,'baixado',v_baixado,'creditoUtilizado',p_credito,'creditoGerado',v_gerado,'baixas',v_baixas));
 return jsonb_build_object('id',r.id,'reutilizado',false,'baixado',v_baixado,'creditoGerado',v_gerado);
end
$$;

-- Consulta restrita ao tutor solicitado dentro do escopo autorizado.
create function financeiro_interno.resumo_cliente(p_escopo uuid,p_cliente text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb; credito numeric;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.consultar');
 select jsonb_build_object('saldoDevedor',coalesce(sum(saldo_centavos),0),'saldoAtrasado',coalesce(sum(saldo_centavos) filter(where situacao='atrasada'),0),
 'obrigacoes',coalesce(jsonb_agg(jsonb_build_object('id',id,'origem',origem_tipo,'vencimento',vencimento,'saldo',saldo_centavos,'situacao',situacao) order by vencimento,ocorrido_em,id) filter(where saldo_centavos>0),'[]'::jsonb))
 into result from financeiro_interno.saldos_receber where escopo_id=p_escopo and cliente_id=p_cliente;
 select saldo_centavos into credito from financeiro_interno.creditos_clientes where escopo_id=p_escopo and cliente_id=p_cliente;
 return result||jsonb_build_object('creditoDisponivel',coalesce(credito,0));
end
$$;

-- Defesa adicional: no COMMIT, recibo, formas e baixas precisam fechar.
-- A API futura deverá preservar o lock do escopo; escrita direta permanece vedada.
create function financeiro_interno.conferir_recebimento_f03()
returns trigger language plpgsql set search_path='' as $$
declare rid uuid; r financeiro_interno.recebimentos_clientes%rowtype; f numeric; b numeric;
begin
 if tg_table_name='recebimentos_clientes' then rid:=new.id; else rid:=new.recebimento_id; end if;
 select * into strict r from financeiro_interno.recebimentos_clientes where id=rid;
 select coalesce(sum(centavos),0) into f from financeiro_interno.recebimento_formas where recebimento_id=rid;
 select coalesce(sum(centavos),0) into b from financeiro_interno.baixas_receber where recebimento_id=rid;
 if f<>r.bruto_centavos or b<>r.baixado_centavos then
  raise exception using errcode='23514',message='FINANCEIRO_RECEBIMENTO_INCONSISTENTE';
 end if;
 if exists(select 1 from financeiro_interno.saldos_receber o
   where o.escopo_id=r.escopo_id and o.cliente_id=r.cliente_id
    and (o.saldo_centavos<0 or (o.origem_tipo='ciclo' and o.saldo_centavos not in (0,o.centavos))))
  or exists(select 1 from financeiro_interno.creditos_clientes c where c.escopo_id=r.escopo_id and c.cliente_id=r.cliente_id and c.saldo_centavos<0)
 then raise exception using errcode='23514',message='FINANCEIRO_SALDO_CLIENTE_INCONSISTENTE'; end if;
 return null;
end
$$;
create constraint trigger f03_conferir_recebimento after insert on financeiro_interno.recebimentos_clientes deferrable initially deferred
 for each row execute function financeiro_interno.conferir_recebimento_f03();
create constraint trigger f03_conferir_forma after insert on financeiro_interno.recebimento_formas deferrable initially deferred
 for each row execute function financeiro_interno.conferir_recebimento_f03();
create constraint trigger f03_conferir_baixa after insert on financeiro_interno.baixas_receber deferrable initially deferred
 for each row execute function financeiro_interno.conferir_recebimento_f03();

revoke all on all tables in schema financeiro_interno from public,anon,authenticated,service_role;
revoke all on all functions in schema financeiro_interno from public,anon,authenticated,service_role;
