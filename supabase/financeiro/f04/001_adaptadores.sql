-- F04: adaptadores comerciais privados. Candidata sem alterações nas RPCs atuais.
-- Lock comercial antes do lock financeiro. A fachada futura deve fazer o mesmo.
create table financeiro_interno.vinculos_recebimento_comercial (
 escopo_id uuid not null, origem_tipo text not null check(origem_tipo in ('atendimento','pacote')),
 origem_id uuid not null, cliente_id text not null, recebimento_id uuid not null,
 vinculado_em timestamptz not null default clock_timestamp(),
 primary key(origem_tipo,origem_id),
 unique(escopo_id,recebimento_id),
 foreign key(origem_tipo,origem_id) references financeiro_interno.recebimentos_capturados(origem_tipo,origem_id),
 foreign key(escopo_id,cliente_id,recebimento_id) references financeiro_interno.recebimentos_clientes(escopo_id,cliente_id,id)
);
alter table financeiro_interno.vinculos_recebimento_comercial enable row level security;
create trigger f04_vinculo_imutavel before update or delete on financeiro_interno.vinculos_recebimento_comercial
 for each row execute function financeiro_interno.negar_mutacao();

-- Não reconhecer novamente o serviço principal de um pacote. O adicional é
-- uma obrigação distinta, usando exatamente a base da RPC comercial.
create function financeiro_interno.obrigacao_atendimento_f04(p_escopo uuid,p_atendimento uuid)
returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare a public.atendimentos%rowtype; c text; corte timestamptz; valor numeric; dia date; o uuid;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select * into a from public.atendimentos where id=p_atendimento for update;
 if not found then raise exception using errcode='22023',message='FINANCEIRO_ATENDIMENTO_INEXISTENTE'; end if;
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 if corte is null then raise exception using errcode='55000',message='FINANCEIRO_INATIVO'; end if;
 if a.status<>'concluido' or a.concluido_em is null or a.concluido_em<corte then return null; end if;
 select cliente_id into strict c from public.grupos_agendamento where id=a.grupo_agendamento_id;
 if exists(select 1 from public.atendimento_financeiro where atendimento_id=a.id and isento) then return null; end if;
 if public.financeiro_pacote_045(a.id) is null then valor:=a.valor_final;
 else
  select coalesce(sum(valor_final),0) into valor from public.atendimento_servicos where atendimento_id=a.id and ativo and adicional_pacote;
 end if;
 if valor=0 then return null; end if;
 if valor is null or valor not between 0.01 and 10000000000 or trunc(valor*100)<>valor*100 then
  raise exception using errcode='22023',message='FINANCEIRO_VALOR_COMERCIAL_INVALIDO'; end if;
 -- Pagamento legado não vira dinheiro nem dívida duplicada: caso misto exige revisão.
 if exists(select 1 from public.atendimento_recebimentos r where r.atendimento_id=a.id
  and not exists(select 1 from financeiro_interno.recebimentos_capturados f where f.origem_tipo='atendimento' and f.origem_id=r.id and f.escopo_id=p_escopo))
 then raise exception using errcode='55000',message='FINANCEIRO_ATENDIMENTO_COM_PAGAMENTO_LEGADO_REVISAR'; end if;
 dia:=(a.concluido_em at time zone 'America/Sao_Paulo')::date;
 return financeiro_interno.registrar_obrigacao_receber(p_escopo,a.id,c,'atendimento',a.id,a.concluido_em,dia+1,(valor*100)::bigint);
end
$$;

create function financeiro_interno.obrigacao_ciclo_f04(p_escopo uuid,p_ciclo uuid)
returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare ci public.contrato_ciclos%rowtype; ct public.contratos%rowtype; corte timestamptz; dia date;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 -- Ordem de locks compatível com contrato antes do ciclo.
 select * into ct from public.contratos where id=(select contrato_id from public.contrato_ciclos where id=p_ciclo) for update;
 if not found then raise exception using errcode='22023',message='FINANCEIRO_CICLO_INEXISTENTE'; end if;
 select * into strict ci from public.contrato_ciclos where id=p_ciclo and contrato_id=ct.id for update;
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 if corte is null then raise exception using errcode='55000',message='FINANCEIRO_INATIVO'; end if;
 if ci.created_at<corte or ci.estado='cancelado' or ct.status='cancelado' then return null; end if;
 if ct.valor_contratado not between 0.01 and 10000000000 or trunc(ct.valor_contratado*100)<>ct.valor_contratado*100 then
  raise exception using errcode='22023',message='FINANCEIRO_VALOR_COMERCIAL_INVALIDO'; end if;
 -- Pacote já pago antes do corte jamais é reaberto. Pagamentos inconsistentes ficam em revisão.
 if exists(select 1 from public.contrato_eventos e where e.contrato_id=ct.id and e.tipo='pagamento_integral_ciclo' and e.detalhes->>'cicloId'=ci.id::text
  and not exists(select 1 from financeiro_interno.recebimentos_capturados f where f.origem_tipo='pacote' and f.origem_id=e.id and f.escopo_id=p_escopo))
 then raise exception using errcode='55000',message='FINANCEIRO_CICLO_COM_PAGAMENTO_LEGADO_REVISAR'; end if;
 dia:=(ci.created_at at time zone 'America/Sao_Paulo')::date;
 return financeiro_interno.registrar_obrigacao_receber(p_escopo,ci.id,ct.cliente_id,'ciclo',ci.id,ci.created_at,greatest(dia,ci.data_ancora_pretendida),(ct.valor_contratado*100)::bigint);
end
$$;

-- A obrigação específica e o recebimento capturado devem ser reconciliados
-- atomicamente. Não usar FIFO neste adaptador nem gerar excedente indevido.
create function financeiro_interno.conciliar_captura_f04(p_escopo uuid,p_tipo text,p_origem uuid,p_conta uuid)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare f record; ob uuid; x record; resultado jsonb; saldo numeric; vinc uuid;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select * into f from financeiro_interno.recebimentos_prospectivos where escopo_id=p_escopo and origem_tipo=p_tipo and origem_id=p_origem;
 if not found or f.situacao<>'elegivel' or f.forma_pagamento not in ('pix','dinheiro','outro','debito','credito') then
  raise exception using errcode='22023',message='FINANCEIRO_CAPTURA_EM_REVISAO'; end if;
 -- Uma captura antiga/repetida não reexecuta a baixa.
 select recebimento_id into vinc from financeiro_interno.vinculos_recebimento_comercial
  where escopo_id=p_escopo and origem_tipo=p_tipo and origem_id=p_origem;
 if found then
  if not exists(select 1 from financeiro_interno.recebimento_formas where recebimento_id=vinc and conta_id=p_conta)
  then raise exception using errcode='23505',message='FINANCEIRO_CAPTURA_CONFLITANTE'; end if;
  return jsonb_build_object('id',vinc,'reutilizado',true);
 end if;
 ob:=case when p_tipo='atendimento' then financeiro_interno.obrigacao_atendimento_f04(p_escopo,f.atendimento_id)
          else financeiro_interno.obrigacao_ciclo_f04(p_escopo,f.ciclo_id) end;
 if ob is null then raise exception using errcode='55000',message='FINANCEIRO_CAPTURA_SEM_OBRIGACAO_REVISAR'; end if;
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select recebimento_id into vinc from financeiro_interno.vinculos_recebimento_comercial where escopo_id=p_escopo and origem_tipo=p_tipo and origem_id=p_origem;
 if found then
  if not exists(select 1 from financeiro_interno.recebimento_formas where recebimento_id=vinc and conta_id=p_conta)
  then raise exception using errcode='23505',message='FINANCEIRO_CAPTURA_CONFLITANTE'; end if;
  return jsonb_build_object('id',vinc,'reutilizado',true);
 end if;
 select * into x from financeiro_interno.recebimentos_prospectivos where escopo_id=p_escopo and origem_tipo=p_tipo and origem_id=p_origem;
 if not found or to_jsonb(x)<>to_jsonb(f) then raise exception using errcode='55000',message='FINANCEIRO_CAPTURA_ALTERADA'; end if;
 select saldo_centavos into saldo from financeiro_interno.saldos_receber where escopo_id=p_escopo and cliente_id=f.cliente_id and id=ob;
 if saldo is null or f.centavos>saldo or (p_tipo='pacote' and f.centavos<>saldo) then
  raise exception using errcode='55000',message='FINANCEIRO_CAPTURA_SALDO_INCOMPATIVEL'; end if;
 resultado:=financeiro_interno.receber_cliente(p_escopo,p_origem,f.cliente_id,f.data_efetiva,
  jsonb_build_array(jsonb_build_object('contaId',p_conta,'forma',f.forma_pagamento,'centavos',f.centavos)),0,array[ob]);
 if (resultado->>'reutilizado')::boolean or (resultado->>'creditoGerado')::bigint<>0 then
  raise exception using errcode='55000',message='FINANCEIRO_CAPTURA_COLISAO'; end if;
 insert into financeiro_interno.vinculos_recebimento_comercial(escopo_id,origem_tipo,origem_id,cliente_id,recebimento_id)
 values(p_escopo,p_tipo,p_origem,f.cliente_id,(resultado->>'id')::uuid);
 return resultado;
end
$$;

-- Avaliação para futura venda/renovação. O gate deve ser chamado NA MESMA
-- transação comercial, sob lock, nunca apenas no frontend.
create function financeiro_interno.avaliar_cliente_f04(p_escopo uuid,p_cliente text)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare total numeric; atraso numeric;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.consultar');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.consultar');
 select coalesce(sum(saldo_centavos),0),coalesce(sum(saldo_centavos) filter(where situacao='atrasada'),0)
 into total,atraso from financeiro_interno.saldos_receber where escopo_id=p_escopo and cliente_id=p_cliente;
 return jsonb_build_object('saldoDevedor',total,'saldoAtrasado',atraso,'avulsoPermitido',true,'aviso',total>0,
 'pacotePermitido',total=0,'renovacaoPermitida',total=0);
end
$$;
revoke all on all tables in schema financeiro_interno from public,anon,authenticated,service_role;
revoke all on all functions in schema financeiro_interno from public,anon,authenticated,service_role;
