-- F04B: operações comerciais + livro na mesma transação.
-- Candidata privada, não substituir RPCs ou Edge Functions existentes antes
-- de completar antecipações, cancelamentos e homologação da ordem de locks.
-- O ator é sempre auth.uid(), nunca usuarioId informado pelo cliente.
create function financeiro_interno.finalizar_atendimento_f04b(p_escopo uuid,p_atendimento uuid,p_esperado text)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; a public.atendimentos%rowtype; r jsonb; o uuid; corte timestamptz; v_legado numeric; v_limite numeric;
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
 return r||jsonb_build_object('financeiro',case when o is null then 'sem_obrigacao' else 'obrigacao_registrada' end,'obrigacaoId',o);
end
$$;

-- A RPC antiga efetiva a operação, valida o saldo e grava a captura F02.
-- A mesma transação cria a obrigação/baixa, ou reverte o recibo comercial.
-- Nenhum INSERT adicional de recebimento é permitido por outra fachada.
create function financeiro_interno.receber_comercial_f04b(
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
  if not found or a.status<>'concluido' or a.concluido_em is null or a.concluido_em<corte then
   raise exception using errcode='55000',message='FINANCEIRO_ANTECIPACAO_OU_ATENDIMENTO_LEGADO_REVISAR';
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
 f:=financeiro_interno.conciliar_captura_f04(p_escopo,p_tipo,rid,p_conta);
 return r||jsonb_build_object('financeiro','registrado','recebimentoFinanceiroId',f->>'id');
end
$$;
revoke all on function financeiro_interno.finalizar_atendimento_f04b(uuid,uuid,text),financeiro_interno.receber_comercial_f04b(uuid,text,uuid,uuid,bigint,text,date,uuid) from public,anon,authenticated,service_role;
