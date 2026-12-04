-- F04H: reconhecimento de competência por crédito realmente consumido.
-- Rateio pelo preço calculado de cada item contratado, com maior resto e
-- desempate por item/ordinal. Congelado por ciclo, sem dinheiro novo.
-- Ativação condicionada ao gate F04E; não reprocessar histórico.
alter table financeiro_interno.lancamentos drop constraint lancamentos_origem_tipo_check;
alter table financeiro_interno.lancamentos add constraint lancamentos_origem_tipo_check
 check(origem_tipo in ('saldo_inicial','transferencia','obrigacao_receber','recebimento_cliente','obrigacao_pagar','pagamento_despesa','aporte','retirada','desconto','perdao','estorno_recebimento','devolucao_adiantamento','consumo_pacote'));
create table financeiro_interno.rateios_ciclo (
 id uuid primary key default gen_random_uuid(),escopo_id uuid not null,cliente_id text not null,obrigacao_id uuid not null,
 ciclo_id uuid not null references public.contrato_ciclos(id),item_id uuid not null references public.contrato_itens(id),
 ordinal integer not null check(ordinal>0),centavos bigint not null check(centavos between 0 and 1000000000000),
 registrado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,id),unique(escopo_id,ciclo_id,item_id,ordinal),
 foreign key(escopo_id,cliente_id,obrigacao_id) references financeiro_interno.obrigacoes_receber(escopo_id,cliente_id,id)
);
create table financeiro_interno.receitas_consumo_pacote (
 escopo_id uuid not null,rateio_id uuid primary key,evento_id uuid not null unique references public.contrato_credito_eventos(id),
 data_efetiva date not null,lancamento_id uuid,registrado_por uuid not null references auth.users(id),
 registrado_em timestamptz not null default clock_timestamp(),
 foreign key(escopo_id,rateio_id) references financeiro_interno.rateios_ciclo(escopo_id,id),
 foreign key(escopo_id,lancamento_id) references financeiro_interno.lancamentos(escopo_id,id)
);
alter table financeiro_interno.rateios_ciclo enable row level security;
alter table financeiro_interno.receitas_consumo_pacote enable row level security;
create trigger imutavel before update or delete on financeiro_interno.rateios_ciclo for each row execute function financeiro_interno.negar_mutacao();
create trigger imutavel before update or delete on financeiro_interno.receitas_consumo_pacote for each row execute function financeiro_interno.negar_mutacao();

-- Cada elemento: itemId, quantidade, peso (preço unitário do snapshot).
-- Não usar ponto flutuante. A soma distribuída deve ser exatamente o preço.
create function financeiro_interno.ratear_ciclo_f04h(p_total bigint,p_itens jsonb)
returns table(item_id uuid,ordinal integer,centavos bigint)
language plpgsql immutable set search_path='' as $$
declare n integer; peso numeric;
begin
 if p_total is null or p_total not between 1 and 1000000000000 or jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens) not between 1 and 100 then
 raise exception using errcode='22023',message='FINANCEIRO_RATEIO_INVALIDO'; end if;
 if exists(select 1 from jsonb_array_elements(p_itens) x where jsonb_typeof(x) is distinct from 'object' or x->>'itemId' is null
 or jsonb_typeof(x->'quantidade') is distinct from 'number' or jsonb_typeof(x->'peso') is distinct from 'number'
 or (x->>'quantidade')::numeric not between 1 and 1000 or trunc((x->>'quantidade')::numeric)<>(x->>'quantidade')::numeric
 or (x->>'peso')::numeric not between 0 and 10000000000)
 or (select count(distinct (x->>'itemId')::uuid) from jsonb_array_elements(p_itens) x)<>jsonb_array_length(p_itens)
 then raise exception using errcode='22023',message='FINANCEIRO_RATEIO_ITENS_INVALIDOS'; end if;
 select sum((x->>'quantidade')::integer),sum((x->>'quantidade')::numeric*(x->>'peso')::numeric) into n,peso from jsonb_array_elements(p_itens) x;
 if n not between 1 and 1000 or peso<=0 then raise exception using errcode='22023',message='FINANCEIRO_RATEIO_PESO_INVALIDO'; end if;
 return query
 with unidades as (
 select (x->>'itemId')::uuid iid,g ord,p_total::numeric*(x->>'peso')::numeric numerador
 from jsonb_array_elements(p_itens) x cross join lateral generate_series(1,(x->>'quantidade')::integer) g
 ), bases as(select u.*,div(numerador,peso)::bigint base,mod(numerador,peso) resto from unidades u),
 restos as(select b.*,row_number() over(order by resto desc,iid,ord) rn,sum(base) over() soma from bases b)
 select iid,ord,(base+case when rn<=p_total-soma then 1 else 0 end)::bigint from restos order by iid,ord;
end
$$;

create function financeiro_interno.congelar_rateio_f04h(p_escopo uuid,p_ciclo uuid)
returns integer language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; o financeiro_interno.obrigacoes_receber%rowtype; ct uuid; v_itens jsonb; n integer; soma numeric;
begin
 u:=financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select contrato_id into strict ct from public.contrato_ciclos where id=p_ciclo;
 perform id from public.contratos where id=ct for update;
 perform id from public.contrato_ciclos where id=p_ciclo for update;
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select * into strict o from financeiro_interno.obrigacoes_receber where escopo_id=p_escopo and origem_tipo='ciclo' and origem_id=p_ciclo;
 select count(*),coalesce(sum(centavos),0) into n,soma from financeiro_interno.rateios_ciclo where escopo_id=p_escopo and ciclo_id=p_ciclo;
 if n>0 then
 if soma<>o.centavos then raise exception 'FINANCEIRO_RATEIO_INCONSISTENTE'; end if;
 return n;end if;
 if exists(select 1 from public.contrato_ciclo_ocorrencia_itens x where x.ciclo_id=p_ciclo and x.estado_comercial in ('consumido','perdido'))
 then raise exception using errcode='55000',message='FINANCEIRO_RATEIO_CICLO_JA_UTILIZADO';end if;
 select jsonb_agg(jsonb_build_object('itemId',id,'quantidade',quantidade_por_ciclo,'peso',preco_pacote_unitario_calculado_snapshot) order by id)
 into v_itens from public.contrato_itens where contrato_id=ct;
 insert into financeiro_interno.rateios_ciclo(escopo_id,cliente_id,obrigacao_id,ciclo_id,item_id,ordinal,centavos)
 select p_escopo,o.cliente_id,o.id,p_ciclo,x.item_id,x.ordinal,x.centavos from financeiro_interno.ratear_ciclo_f04h(o.centavos,v_itens) x;
 get diagnostics n=row_count;
 if (select sum(centavos) from financeiro_interno.rateios_ciclo where escopo_id=p_escopo and ciclo_id=p_ciclo)<>o.centavos then raise exception 'FINANCEIRO_RATEIO_INCONSISTENTE';end if;
 return n;
end
$$;
create function financeiro_interno.congelar_rateio_novo_ciclo_f04h()
returns trigger language plpgsql security definer set search_path='' as $$
declare s uuid;
begin
 select escopo_id into s from financeiro_interno.integridade_comercial;
 if s is not null then perform financeiro_interno.congelar_rateio_f04h(s,new.id);end if;
 return new;
end
$$;
-- Nome posterior a financeiro_f04f_obrigacao_ciclo: obrigação já existe.
create trigger financeiro_f04h_rateio_ciclo after insert on public.contrato_ciclos
 for each row execute function financeiro_interno.congelar_rateio_novo_ciclo_f04h();

create function financeiro_interno.reconhecer_consumo_f04h()
returns trigger language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare s uuid;corte timestamptz;ci public.contrato_ciclos%rowtype;u uuid; ord integer; rt financeiro_interno.rateios_ciclo%rowtype;
 d date; lid uuid; diferida uuid; receita uuid; i jsonb;
begin
 select g.escopo_id,f.ativado_em into s,corte from financeiro_interno.integridade_comercial g join financeiro_interno.corte_comercial f using(escopo_id);
 if s is null then return new;end if;
 select * into strict ci from public.contrato_ciclos where id=new.ciclo_id;
 if ci.created_at<corte then return new;end if;
 if new.estado_novo<>'consumido' then
 -- Reversão de consumo exige ajuste compensatório, não reaproveitar crédito reconhecido.
 if new.estado_anterior='consumido' then raise exception using errcode='55000',message='FINANCEIRO_CONSUMO_EXIGE_REVERSAO';end if;
 return new;end if;
 if new.tipo<>'atendimento_concluido' or new.estado_anterior<>'reservado' or new.atendimento_id is null or new.ocorrido_em<corte or ci.situacao_financeira<>'pago'
 then raise exception using errcode='55000',message='FINANCEIRO_CONSUMO_EM_REVISAO';end if;
 u:=financeiro_interno.exigir_permissao(s,'receber.registrar');
 if new.responsavel_id is distinct from u then raise exception using errcode='42501',message='FINANCEIRO_ATOR_CONSUMO_INVALIDO';end if;
 perform id from financeiro_interno.escopos where id=s for update;
 u:=financeiro_interno.exigir_permissao(s,'receber.registrar');
 select x.ordinal_no_item into strict ord from public.contrato_ciclo_ocorrencia_itens x
 where x.ciclo_id=new.ciclo_id and x.ocorrencia_id=new.ocorrencia_id and x.contrato_item_id=new.contrato_item_id and x.estado_comercial='consumido';
 select * into strict rt from financeiro_interno.rateios_ciclo where escopo_id=s and ciclo_id=new.ciclo_id and item_id=new.contrato_item_id and ordinal=ord;
 if exists(select 1 from financeiro_interno.receitas_consumo_pacote where rateio_id=rt.id) then raise exception using errcode='23505',message='FINANCEIRO_CONSUMO_JA_RECONHECIDO';end if;
 if not exists(select 1 from financeiro_interno.saldos_receber where id=rt.obrigacao_id and saldo_centavos=0)
 then raise exception using errcode='55000',message='FINANCEIRO_CONSUMO_SEM_QUITACAO';end if;
 d:=(new.ocorrido_em at time zone 'America/Sao_Paulo')::date;
 i:=jsonb_build_object('ciclo',ci.id,'item',rt.item_id,'ordinal',rt.ordinal,'evento',new.id,'atendimento',new.atendimento_id,'centavos',rt.centavos);
 if rt.centavos>0 then
 diferida:=financeiro_interno.conta_controle(s,'RECEITA_DIFERIDA','passivo','receita_diferida');
 receita:=financeiro_interno.conta_controle(s,'RECEITA_SERVICOS','receita','resultado');
 insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
 values(s,new.id,'consumo_pacote',rt.id,d,'Receita de serviço de pacote consumido',i,2,u) returning id into lid;
 insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
 values(s,lid,1,diferida,'D',rt.centavos),(s,lid,2,receita,'C',rt.centavos);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes) values(s,u,'lancamento.registrado',lid,i);
 end if;
 insert into financeiro_interno.receitas_consumo_pacote(escopo_id,rateio_id,evento_id,data_efetiva,lancamento_id,registrado_por)
 values(s,rt.id,new.id,d,lid,u);
 return new;
end
$$;
create trigger financeiro_f04h_consumo after insert on public.contrato_credito_eventos
 for each row execute function financeiro_interno.reconhecer_consumo_f04h();
revoke all on financeiro_interno.rateios_ciclo,financeiro_interno.receitas_consumo_pacote from public,anon,authenticated,service_role;
revoke all on function financeiro_interno.ratear_ciclo_f04h(bigint,jsonb),financeiro_interno.congelar_rateio_f04h(uuid,uuid),financeiro_interno.congelar_rateio_novo_ciclo_f04h(),financeiro_interno.reconhecer_consumo_f04h() from public,anon,authenticated,service_role;
