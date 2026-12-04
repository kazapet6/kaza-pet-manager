-- F04E: gate de integridade diferido, inativo por padrão.
-- Não ativar até TODAS as rotas comerciais estarem integradas. O gate não
-- substitui a autorização da operação original, nem cria lançamentos por conta própria.
create table financeiro_interno.integridade_comercial (
 escopo_id uuid primary key references financeiro_interno.corte_comercial(escopo_id),
 ativado_em timestamptz not null default clock_timestamp(),
 ativado_por uuid not null references auth.users(id)
);
alter table financeiro_interno.integridade_comercial enable row level security;
create trigger imutavel before update or delete on financeiro_interno.integridade_comercial
 for each row execute function financeiro_interno.negar_mutacao();

-- A verificação ocorre no fim da transação, depois de a RPC comercial gravar
-- metadados, captura, lançamento e vínculo. Erro reverte toda a operação.
create function financeiro_interno.exigir_vinculo_captura_f04e()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from financeiro_interno.integridade_comercial where escopo_id=new.escopo_id) then return null; end if;
 if not exists(select 1 from financeiro_interno.vinculos_recebimento_comercial v
  join financeiro_interno.recebimentos_clientes r on (r.escopo_id,r.cliente_id,r.id)=(v.escopo_id,v.cliente_id,v.recebimento_id)
  join financeiro_interno.recebimentos_prospectivos f on (f.escopo_id,f.origem_tipo,f.origem_id)=(v.escopo_id,v.origem_tipo,v.origem_id)
  where v.escopo_id=new.escopo_id and v.origem_tipo=new.origem_tipo and v.origem_id=new.origem_id
  and f.situacao='elegivel' and f.cliente_id=r.cliente_id and f.centavos=r.bruto_centavos and f.data_efetiva=r.data_efetiva
  and exists(select 1 from financeiro_interno.recebimento_formas x where x.recebimento_id=r.id and x.forma=f.forma_pagamento and x.centavos=f.centavos))
 then raise exception using errcode='55000',message='FINANCEIRO_CAPTURA_SEM_BAIXA_INTEGRADA'; end if;
 return null;
end
$$;
create constraint trigger f04e_captura_integrada after insert on financeiro_interno.recebimentos_capturados
 deferrable initially deferred for each row execute function financeiro_interno.exigir_vinculo_captura_f04e();

-- Bloquear reversão/cancelamento que deixaria obrigação ou adiantamento
-- órfão. Fluxo definitivo deverá compensar o livro e provar o ajuste.
create function financeiro_interno.proteger_estado_f04e()
returns trigger language plpgsql security definer set search_path='' as $$
declare s uuid;
begin
 select escopo_id into s from financeiro_interno.integridade_comercial;
 if s is null or old.status is not distinct from new.status then return new; end if;
 if old.status='concluido' and new.status<>'concluido'
 and exists(select 1 from financeiro_interno.obrigacoes_receber o where o.escopo_id=s and o.origem_tipo='atendimento' and o.origem_id=old.id)
 then raise exception using errcode='55000',message='FINANCEIRO_REVERSAO_EXIGE_AJUSTE_INTEGRADO'; end if;
 if new.status in ('cancelado','faltou') and exists(
 select 1 from financeiro_interno.adiantamentos_atendimento a where a.escopo_id=s and a.atendimento_id=old.id
 and not exists(select 1 from financeiro_interno.aplicacoes_adiantamento z where z.adiantamento_id=a.id))
 then raise exception using errcode='55000',message='FINANCEIRO_CANCELAMENTO_EXIGE_TRATAR_ADIANTAMENTO'; end if;
 return new;
end
$$;
create trigger zz_financeiro_f04e_proteger_estado before update of status on public.atendimentos
 for each row execute function financeiro_interno.proteger_estado_f04e();

-- Conclusão de serviço avulso ou adicional precisa gerar obrigação, exceto
-- isenção, valor zero ou recebimento legado integral, preservado sem importação.
create function financeiro_interno.exigir_obrigacao_conclusao_f04e()
returns trigger language plpgsql security definer set search_path='' as $$
declare s uuid; corte timestamptz; a public.atendimentos%rowtype; v numeric; legado numeric; c text;
begin
 select i.escopo_id,f.ativado_em into s,corte from financeiro_interno.integridade_comercial i join financeiro_interno.corte_comercial f using(escopo_id);
 if s is null then return null; end if;
 select * into strict a from public.atendimentos where id=new.id;
 if a.status<>'concluido' or a.concluido_em is null or a.concluido_em<corte then return null; end if;
 if exists(select 1 from public.atendimento_financeiro x where x.atendimento_id=a.id and x.isento) then return null; end if;
 if public.financeiro_pacote_045(a.id) is null then v:=a.valor_final;
 else select coalesce(sum(valor_final),0) into v from public.atendimento_servicos where atendimento_id=a.id and ativo and adicional_pacote; end if;
 if v=0 then return null; end if;
 select coalesce(sum(r.valor),0) into legado from public.atendimento_recebimentos r where r.atendimento_id=a.id
 and not exists(select 1 from financeiro_interno.recebimentos_capturados f where f.origem_tipo='atendimento' and f.origem_id=r.id);
 if legado=v and not exists(select 1 from public.atendimento_recebimentos r join financeiro_interno.recebimentos_capturados f on f.origem_tipo='atendimento' and f.origem_id=r.id where r.atendimento_id=a.id) then return null; end if;
 select cliente_id into strict c from public.grupos_agendamento where id=a.grupo_agendamento_id;
 if v is null or v<0 or legado<>0 or not exists(select 1 from financeiro_interno.obrigacoes_receber o
 where o.escopo_id=s and o.origem_tipo='atendimento' and o.origem_id=a.id and o.cliente_id=c and o.centavos=v*100 and o.ocorrido_em=a.concluido_em and o.vencimento=(a.concluido_em at time zone 'America/Sao_Paulo')::date+1)
 then raise exception using errcode='55000',message='FINANCEIRO_CONCLUSAO_SEM_OBRIGACAO_INTEGRADA'; end if;
 return null;
end
$$;
create constraint trigger f04e_conclusao_integrada after update of status on public.atendimentos
 deferrable initially deferred for each row when(new.status='concluido' and old.status is distinct from new.status)
 execute function financeiro_interno.exigir_obrigacao_conclusao_f04e();

-- Novo ciclo não pode escapar da geração de conta a receber. A abertura e o
-- valor são derivados da linha comercial, sem parâmetros financeiros livres.
create function financeiro_interno.exigir_obrigacao_ciclo_f04e()
returns trigger language plpgsql security definer set search_path='' as $$
declare s uuid; corte timestamptz; c public.contrato_ciclos%rowtype; t public.contratos%rowtype;
begin
 select i.escopo_id,f.ativado_em into s,corte from financeiro_interno.integridade_comercial i join financeiro_interno.corte_comercial f using(escopo_id);
 if s is null then return null; end if;
 select * into strict c from public.contrato_ciclos where id=new.id;
 if c.created_at<corte then return null; end if;
 select * into strict t from public.contratos where id=c.contrato_id;
 if c.estado='cancelado' or t.status='cancelado' then
  raise exception using errcode='55000',message='FINANCEIRO_CICLO_NOVO_CANCELADO_REVISAR'; end if;
 if not exists(select 1 from financeiro_interno.obrigacoes_receber o where o.escopo_id=s and o.origem_tipo='ciclo' and o.origem_id=c.id
  and o.cliente_id=t.cliente_id and o.centavos=t.valor_contratado*100 and o.ocorrido_em=c.created_at)
 then raise exception using errcode='55000',message='FINANCEIRO_CICLO_SEM_OBRIGACAO_INTEGRADA'; end if;
 return null;
end
$$;
create constraint trigger f04e_ciclo_integrado after insert on public.contrato_ciclos
 deferrable initially deferred for each row execute function financeiro_interno.exigir_obrigacao_ciclo_f04e();

-- Sem fachada de ativação. O provisionamento da linha de integridade exige
-- homologação completa, plano de rollback e aprovação explícita.
revoke all on financeiro_interno.integridade_comercial from public,anon,authenticated,service_role;
revoke all on function financeiro_interno.exigir_vinculo_captura_f04e(),financeiro_interno.proteger_estado_f04e(),financeiro_interno.exigir_obrigacao_conclusao_f04e(),financeiro_interno.exigir_obrigacao_ciclo_f04e() from public,anon,authenticated,service_role;
