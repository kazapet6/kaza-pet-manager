-- F05: fornecedores, despesas, parcelas, recorrências e baixas.
alter table financeiro_interno.lancamentos drop constraint lancamentos_origem_tipo_check;
alter table financeiro_interno.lancamentos add constraint lancamentos_origem_tipo_check
 check(origem_tipo in ('saldo_inicial','transferencia','obrigacao_receber','recebimento_cliente','obrigacao_pagar','pagamento_despesa'));
alter table financeiro_interno.auditoria drop constraint auditoria_acao_check;
alter table financeiro_interno.auditoria add constraint auditoria_acao_check
 check(acao in ('conta.criada','permissao.concedida','permissao.revogada','lancamento.registrado','fornecedor.criado','categoria.criada','serie.criada'));

create table financeiro_interno.fornecedores (
 id uuid primary key default gen_random_uuid(), escopo_id uuid not null references financeiro_interno.escopos(id),
 nome text not null check(length(btrim(nome)) between 1 and 160),
 documento text check(documento is null or documento ~ '^([0-9]{11}|[0-9]{14})$'),
 registrado_por uuid not null references auth.users(id), registrado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,id)
);
create unique index f05_fornecedor_documento_idx on financeiro_interno.fornecedores(escopo_id,documento) where documento is not null;
create table financeiro_interno.categorias_despesa (
 id uuid primary key default gen_random_uuid(), escopo_id uuid not null references financeiro_interno.escopos(id),
 nome text not null check(length(btrim(nome)) between 1 and 120), conta_id uuid not null,
 registrado_por uuid not null references auth.users(id), registrado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,id), unique(escopo_id,nome),
 foreign key(escopo_id,conta_id) references financeiro_interno.contas(escopo_id,id)
);
create table financeiro_interno.series_despesa (
 id uuid primary key default gen_random_uuid(), escopo_id uuid not null references financeiro_interno.corte_comercial(escopo_id),
 chave uuid not null, fornecedor_id uuid not null, categoria_id uuid not null,
 tipo text not null check(tipo in ('parcelada','recorrente')),
 descricao text not null check(length(btrim(descricao)) between 1 and 250),
 ancora date not null, intervalo_meses integer not null check(intervalo_meses between 1 and 12),
 quantidade integer check(quantidade between 1 and 120),
 valor_centavos bigint not null check(valor_centavos between 1 and 1000000000000),
 registrado_por uuid not null references auth.users(id), registrado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,id), unique(escopo_id,chave),
 foreign key(escopo_id,fornecedor_id) references financeiro_interno.fornecedores(escopo_id,id),
 foreign key(escopo_id,categoria_id) references financeiro_interno.categorias_despesa(escopo_id,id),
 check((tipo='parcelada' and quantidade is not null and valor_centavos>=quantidade)
 or (tipo='recorrente' and quantidade is null))
);
create table financeiro_interno.despesas (
 id uuid primary key, escopo_id uuid not null references financeiro_interno.corte_comercial(escopo_id),
 chave uuid not null, fornecedor_id uuid not null, categoria_id uuid not null,
 descricao text not null check(length(btrim(descricao)) between 1 and 250),
 competencia date not null, vencimento date not null check(vencimento>=competencia),
 centavos bigint not null check(centavos between 1 and 1000000000000),
 serie_id uuid, parcela integer, lancamento_id uuid not null,
 registrado_por uuid not null references auth.users(id), registrado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,id),unique(escopo_id,chave),unique(escopo_id,lancamento_id),unique(serie_id,parcela),
 foreign key(escopo_id,fornecedor_id) references financeiro_interno.fornecedores(escopo_id,id),
 foreign key(escopo_id,categoria_id) references financeiro_interno.categorias_despesa(escopo_id,id),
 foreign key(escopo_id,serie_id) references financeiro_interno.series_despesa(escopo_id,id),
 foreign key(escopo_id,lancamento_id) references financeiro_interno.lancamentos(escopo_id,id),
 check((serie_id is null and parcela is null) or (serie_id is not null and parcela>0))
);
create index f05_despesas_vencimento_idx on financeiro_interno.despesas(escopo_id,vencimento,id);
create table financeiro_interno.pagamentos_despesa (
 id uuid primary key default gen_random_uuid(), escopo_id uuid not null,
 despesa_id uuid not null, chave uuid not null, conta_id uuid not null,
 forma text not null check(forma in ('pix','dinheiro','outro')),
 data_efetiva date not null, centavos bigint not null check(centavos between 1 and 1000000000000),
 lancamento_id uuid not null, registrado_por uuid not null references auth.users(id), registrado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,chave),unique(escopo_id,lancamento_id),
 foreign key(escopo_id,despesa_id) references financeiro_interno.despesas(escopo_id,id),
 foreign key(escopo_id,conta_id) references financeiro_interno.contas(escopo_id,id),
 foreign key(escopo_id,lancamento_id) references financeiro_interno.lancamentos(escopo_id,id)
);
create index f05_pagamentos_despesa_idx on financeiro_interno.pagamentos_despesa(despesa_id);

do $acl$
declare t text;
begin
 foreach t in array array['fornecedores','categorias_despesa','series_despesa','despesas','pagamentos_despesa'] loop
 execute format('alter table financeiro_interno.%I enable row level security',t);
 execute format('create trigger imutavel before update or delete on financeiro_interno.%I for each row execute function financeiro_interno.negar_mutacao()',t);
 end loop;
end
$acl$;

create view financeiro_interno.saldos_pagar with(security_invoker=true) as
select d.*, d.centavos-coalesce(p.total,0) saldo_centavos,
 case when d.centavos=coalesce(p.total,0) then 'paga'
 when d.vencimento<(clock_timestamp() at time zone 'America/Sao_Paulo')::date then 'atrasada'
 else 'pendente' end situacao
from financeiro_interno.despesas d left join lateral
 (select sum(centavos) total from financeiro_interno.pagamentos_despesa p where p.despesa_id=d.id) p on true;

create function financeiro_interno.criar_fornecedor_f05(p_escopo uuid,p_id uuid,p_nome text,p_documento text default null)
returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; f financeiro_interno.fornecedores%rowtype;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'pagar.registrar');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'pagar.registrar');
 select * into f from financeiro_interno.fornecedores where id=p_id and escopo_id=p_escopo;
 if found then
 if (f.nome,f.documento) is distinct from (btrim(p_nome),p_documento) then raise exception using errcode='23505',message='FINANCEIRO_FORNECEDOR_CONFLITANTE'; end if;
 return f.id; end if;
 insert into financeiro_interno.fornecedores(id,escopo_id,nome,documento,registrado_por) values(p_id,p_escopo,btrim(p_nome),p_documento,u);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes) values(p_escopo,u,'fornecedor.criado',p_id,jsonb_build_object('nome',p_nome));
 return p_id;
end
$$;

create function financeiro_interno.criar_categoria_despesa_f05(p_escopo uuid,p_id uuid,p_nome text,p_conta uuid)
returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; c financeiro_interno.categorias_despesa%rowtype;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
 if not exists(select 1 from financeiro_interno.contas where escopo_id=p_escopo and id=p_conta and natureza='despesa' and classificacao='resultado') then
 raise exception using errcode='22023',message='FINANCEIRO_CATEGORIA_INVALIDA'; end if;
 select * into c from financeiro_interno.categorias_despesa where id=p_id and escopo_id=p_escopo;
 if found then
 if (c.nome,c.conta_id) is distinct from (btrim(p_nome),p_conta) then raise exception using errcode='23505',message='FINANCEIRO_CATEGORIA_CONFLITANTE'; end if;
 return c.id; end if;
 insert into financeiro_interno.categorias_despesa(id,escopo_id,nome,conta_id,registrado_por) values(p_id,p_escopo,btrim(p_nome),p_conta,u);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes) values(p_escopo,u,'categoria.criada',p_id,jsonb_build_object('nome',p_nome,'conta',p_conta));
 return p_id;
end
$$;

create function financeiro_interno.criar_despesa_f05(
 p_escopo uuid,p_chave uuid,p_fornecedor uuid,p_categoria uuid,p_desc text,p_competencia date,p_vencimento date,p_centavos bigint,
 p_serie uuid default null,p_parcela integer default null
) returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; corte timestamptz; d financeiro_interno.despesas%rowtype; v_conta uuid; ap uuid; lid uuid; id_d uuid:=gen_random_uuid(); intencao jsonb;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'pagar.registrar');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'pagar.registrar');
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 if corte is null or p_chave is null or p_competencia is null or p_competencia<(corte at time zone 'America/Sao_Paulo')::date
 or p_vencimento is null or p_vencimento<p_competencia or p_centavos is null or p_centavos not between 1 and 1000000000000
 or p_desc is null or length(btrim(p_desc)) not between 1 and 250
 or (p_serie is null)<>(p_parcela is null)
 then raise exception using errcode='22023',message='FINANCEIRO_DESPESA_INVALIDA'; end if;
 select * into d from financeiro_interno.despesas where escopo_id=p_escopo and chave=p_chave;
 if found then
 if (d.fornecedor_id,d.categoria_id,d.descricao,d.competencia,d.vencimento,d.centavos,d.serie_id,d.parcela)
 is distinct from (p_fornecedor,p_categoria,btrim(p_desc),p_competencia,p_vencimento,p_centavos,p_serie,p_parcela)
 then raise exception using errcode='23505',message='FINANCEIRO_IDEMPOTENCIA_CONFLITANTE'; end if;
 return d.id; end if;
 select conta_id into v_conta from financeiro_interno.categorias_despesa where escopo_id=p_escopo and id=p_categoria;
 if v_conta is null or not exists(select 1 from financeiro_interno.fornecedores where escopo_id=p_escopo and id=p_fornecedor)
 then raise exception using errcode='22023',message='FINANCEIRO_FORNECEDOR_OU_CATEGORIA_INVALIDA'; end if;
 ap:=financeiro_interno.conta_controle(p_escopo,'CONTAS_PAGAR','passivo','a_pagar');
 intencao:=jsonb_build_object('fornecedor',p_fornecedor,'categoria',p_categoria,'competencia',p_competencia,'vencimento',p_vencimento,'centavos',p_centavos,'serie',p_serie,'parcela',p_parcela);
 -- Despesas futuras são compromissos, sem dinheiro saindo. DRE deve filtrar competência.
 insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
 values(p_escopo,p_chave,'obrigacao_pagar',id_d,p_competencia,btrim(p_desc),intencao,2,u) returning id into lid;
 insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
 values(p_escopo,lid,1,v_conta,'D',p_centavos),(p_escopo,lid,2,ap,'C',p_centavos);
 insert into financeiro_interno.despesas(id,escopo_id,chave,fornecedor_id,categoria_id,descricao,competencia,vencimento,centavos,serie_id,parcela,lancamento_id,registrado_por)
 values(id_d,p_escopo,p_chave,p_fornecedor,p_categoria,btrim(p_desc),p_competencia,p_vencimento,p_centavos,p_serie,p_parcela,lid,u);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes) values(p_escopo,u,'lancamento.registrado',lid,intencao);
 return id_d;
end
$$;

create function financeiro_interno.criar_serie_f05(p_escopo uuid,p_chave uuid,p_fornecedor uuid,p_categoria uuid,p_tipo text,p_desc text,p_ancora date,p_intervalo integer,p_quantidade integer,p_centavos bigint)
returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; s financeiro_interno.series_despesa%rowtype; corte timestamptz;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'pagar.registrar');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'pagar.registrar');
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 if corte is null or p_ancora is null or p_ancora<(corte at time zone 'America/Sao_Paulo')::date then raise exception using errcode='22023',message='FINANCEIRO_SERIE_ANTES_ABERTURA'; end if;
 select * into s from financeiro_interno.series_despesa where escopo_id=p_escopo and chave=p_chave;
 if found then
 if (s.fornecedor_id,s.categoria_id,s.tipo,s.descricao,s.ancora,s.intervalo_meses,s.quantidade,s.valor_centavos)
 is distinct from (p_fornecedor,p_categoria,p_tipo,btrim(p_desc),p_ancora,p_intervalo,p_quantidade,p_centavos)
 then raise exception using errcode='23505',message='FINANCEIRO_IDEMPOTENCIA_CONFLITANTE'; end if;
 return s.id; end if;
 insert into financeiro_interno.series_despesa(escopo_id,chave,fornecedor_id,categoria_id,tipo,descricao,ancora,intervalo_meses,quantidade,valor_centavos,registrado_por)
 values(p_escopo,p_chave,p_fornecedor,p_categoria,p_tipo,btrim(p_desc),p_ancora,p_intervalo,p_quantidade,p_centavos,u) returning * into s;
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes) values(p_escopo,u,'serie.criada',s.id,jsonb_build_object('tipo',p_tipo,'valor',p_centavos));
 return s.id;
end
$$;

-- Geração de parcelas e recorrências fixas até uma data; dia do mês ancorado
-- na origem (31/01 -> 28/02 -> 31/03), sem drift nem marcação automática como paga.
create function financeiro_interno.gerar_serie_f05(p_escopo uuid,p_serie uuid,p_ate date)
returns integer language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare s financeiro_interno.series_despesa%rowtype; n integer:=0; i integer; dia date; valor bigint; inicio integer;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'pagar.registrar');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 perform financeiro_interno.exigir_permissao(p_escopo,'pagar.registrar');
 select * into strict s from financeiro_interno.series_despesa where escopo_id=p_escopo and id=p_serie;
 if p_ate is null or p_ate>(clock_timestamp() at time zone 'America/Sao_Paulo')::date+interval '10 years' then raise exception using errcode='22023',message='FINANCEIRO_HORIZONTE_INVALIDO'; end if;
 select coalesce(max(parcela),0)+1 into inicio from financeiro_interno.despesas where escopo_id=p_escopo and serie_id=s.id;
 for i in inicio..least(coalesce(s.quantidade,inicio+119),inicio+119) loop
  dia:=(s.ancora+make_interval(months=>(i-1)*s.intervalo_meses))::date;
  exit when dia>p_ate;
  valor:=case when s.tipo='recorrente' then s.valor_centavos
    else s.valor_centavos/s.quantidade + case when i<=s.valor_centavos%s.quantidade then 1 else 0 end end;
  perform financeiro_interno.criar_despesa_f05(p_escopo,gen_random_uuid(),s.fornecedor_id,s.categoria_id,s.descricao,dia,dia,valor,s.id,i);
  n:=n+1;
 end loop;
 return n;
end
$$;

create function financeiro_interno.pagar_despesa_f05(p_escopo uuid,p_chave uuid,p_despesa uuid,p_conta uuid,p_forma text,p_data date,p_centavos bigint)
returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; p financeiro_interno.pagamentos_despesa%rowtype; d record; ap uuid; lid uuid; rid uuid:=gen_random_uuid(); i jsonb;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'pagar.registrar');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'pagar.registrar');
 select * into p from financeiro_interno.pagamentos_despesa where escopo_id=p_escopo and chave=p_chave;
 if found then
 if (p.despesa_id,p.conta_id,p.forma,p.data_efetiva,p.centavos) is distinct from (p_despesa,p_conta,p_forma,p_data,p_centavos)
 then raise exception using errcode='23505',message='FINANCEIRO_IDEMPOTENCIA_CONFLITANTE'; end if;
 return p.id; end if;
 select * into d from financeiro_interno.saldos_pagar where escopo_id=p_escopo and id=p_despesa;
 if not found or p_chave is null or p_data is null or p_data<d.competencia or p_data>(clock_timestamp() at time zone 'America/Sao_Paulo')::date
 or p_centavos is null or p_centavos not between 1 and d.saldo_centavos or p_forma is null or p_forma not in ('pix','dinheiro','outro')
 or not exists(select 1 from financeiro_interno.contas where escopo_id=p_escopo and id=p_conta and classificacao='disponivel')
 then raise exception using errcode='22023',message='FINANCEIRO_PAGAMENTO_DESPESA_INVALIDO'; end if;
 ap:=financeiro_interno.conta_controle(p_escopo,'CONTAS_PAGAR','passivo','a_pagar');
 i:=jsonb_build_object('despesa',p_despesa,'conta',p_conta,'forma',p_forma,'centavos',p_centavos,'data',p_data);
 insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
 values(p_escopo,p_chave,'pagamento_despesa',rid,p_data,'Pagamento de despesa',i,2,u) returning id into lid;
 insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
 values(p_escopo,lid,1,ap,'D',p_centavos),(p_escopo,lid,2,p_conta,'C',p_centavos);
 insert into financeiro_interno.pagamentos_despesa(id,escopo_id,despesa_id,chave,conta_id,forma,data_efetiva,centavos,lancamento_id,registrado_por)
 values(rid,p_escopo,p_despesa,p_chave,p_conta,p_forma,p_data,p_centavos,lid,u);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes) values(p_escopo,u,'lancamento.registrado',lid,i);
 return rid;
end
$$;
revoke all on all tables in schema financeiro_interno from public,anon,authenticated,service_role;
revoke all on all functions in schema financeiro_interno from public,anon,authenticated,service_role;
