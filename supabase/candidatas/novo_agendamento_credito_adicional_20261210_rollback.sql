-- ROLLBACK da candidata novo_agendamento_credito_adicional_20261210.sql
-- Restaura executar_reaproveitamento_i1_044 (texto original do HML) e a trava 054 sem a suspensao.
begin;
create or replace function public.validar_adicional_com_credito_054()
returns trigger language plpgsql security invoker set search_path = pg_catalog as $$
declare
  requisito uuid;
  preco numeric;
begin
  if not new.ativo then return new; end if;
  select exige_credito_de_servico_id, preco_base into requisito, preco
    from public.servicos where id = new.servico_id;
  if requisito is null then return new; end if;
  if not new.adicional_pacote or not exists (
    select 1 from public.contrato_creditos_contexto_044 c
    where c.atendimento_atual_id = new.atendimento_id
      and c.servico_id = requisito and c.estado_comercial = 'reservado'
      and c.status_atendimento in ('agendado','confirmado')
  ) then
    raise exception 'Este adicional exige um crédito do serviço de pacote reservado para o atendimento.' using errcode = 'P0054';
  end if;
  if new.valor_final is distinct from preco then
    raise exception 'O valor do adicional difere do preço configurado.' using errcode = 'P0054';
  end if;
  return new;
end;
$$;
CREATE OR REPLACE FUNCTION public.executar_reaproveitamento_i1_044(p_intencao jsonb, p_plano jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare
 v_chave uuid; v_usuario uuid; v_contrato_id uuid; v_ciclo_id uuid; v_hash text; v_motivo text;
 v_contrato public.contratos%rowtype; v_ciclo public.contrato_ciclos%rowtype;
 v_recibo public.contrato_reaproveitamentos_044%rowtype; v_credito public.contrato_ciclo_ocorrencia_itens%rowtype;
 v_ref record; v_evento uuid; v_anterior uuid; v_atendimento uuid; v_resultado jsonb; v_falha jsonb; v_seq integer; v_agora timestamptz; v_versao bigint; v_config bigint;
begin
 if jsonb_typeof(p_intencao) is distinct from 'object' or jsonb_typeof(p_plano) is distinct from 'object'
 or jsonb_typeof(p_intencao->'creditos') is distinct from 'array' then return jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA'); end if;
 if jsonb_array_length(p_intencao->'creditos') not between 1 and 20 then return jsonb_build_object('status','invalido','codigo','QUANTIDADE_INVALIDA'); end if;
 v_chave:=nullif(p_intencao->>'chaveIdempotencia','')::uuid; v_usuario:=nullif(p_intencao->>'usuarioId','')::uuid;
 v_contrato_id:=nullif(p_intencao->>'contratoId','')::uuid; v_ciclo_id:=nullif(p_intencao->>'cicloId','')::uuid; v_motivo:=nullif(btrim(p_intencao->>'motivo'),'');
 if v_chave is null or v_usuario is null or v_contrato_id is null or v_ciclo_id is null or v_motivo is null then return jsonb_build_object('status','invalido','codigo','IDENTIDADE_OBRIGATORIA'); end if;
 perform public.bloquear_contratos_comerciais_043(ARRAY[v_contrato_id],false);
 perform pg_advisory_xact_lock(hashtextextended('credito:reaproveitar:044:'||v_chave::text,0));
 v_hash:=md5(jsonb_build_object('intencao',p_intencao-'chaveIdempotencia','plano',p_plano)::text);
 select * into v_recibo from public.contrato_reaproveitamentos_044 where chave_idempotencia=v_chave;
 if found then
  if v_recibo.hash_intencao<>v_hash or v_recibo.usuario_id<>v_usuario then return jsonb_build_object('status','conflito','codigo','IDEMPOTENCIA_CONFLITANTE'); end if;
  return v_recibo.resposta;
 end if;
 select * into v_contrato from public.contratos where id=v_contrato_id;
 select * into v_ciclo from public.contrato_ciclos where id=v_ciclo_id for update;
 if v_contrato.id is null or v_contrato.status<>'ativo' or v_ciclo.contrato_id is distinct from v_contrato_id
 or v_ciclo.estado not in ('reservado','em_andamento') or exists(select 1 from public.contrato_ciclos where contrato_id=v_contrato_id and numero>v_ciclo.numero) then return jsonb_build_object('status','invalido','codigo','CICLO_NAO_ELEGIVEL'); end if;
 if (p_plano->'atendimento'->>'petId') is distinct from v_contrato.pet_id::text
 or (p_plano->'grupo'->>'clienteId') is distinct from v_contrato.cliente_id::text
 or (p_plano->'grupo'->>'chaveIdempotencia')::uuid is distinct from v_chave then return jsonb_build_object('status','invalido','codigo','VINCULO_INCOMPATIVEL'); end if;
 if exists(select 1 from jsonb_to_recordset(p_intencao->'creditos') x("ocorrenciaId" uuid,"contratoItemId" uuid,"versaoEsperada" bigint,"eventoLiberacaoId" uuid)
 where x."ocorrenciaId" is null or x."contratoItemId" is null or x."versaoEsperada" is null or x."eventoLiberacaoId" is null)
 or (select count(distinct (x."ocorrenciaId",x."contratoItemId")) from jsonb_to_recordset(p_intencao->'creditos') x("ocorrenciaId" uuid,"contratoItemId" uuid))<>jsonb_array_length(p_intencao->'creditos') then return jsonb_build_object('status','invalido','codigo','UNIDADE_DUPLICADA_OU_INVALIDA'); end if;
 if (select count(distinct x."ocorrenciaId") from jsonb_to_recordset(p_intencao->'creditos') x("ocorrenciaId" uuid))<>1 then return jsonb_build_object('status','invalido','codigo','OCORRENCIAS_DIFERENTES'); end if;
 if (p_plano->'grupo'->>'modalidade') is distinct from (case when v_ciclo.modalidade_transporte_pretendida='taxidog' then 'taxidog' else 'normal' end) then return jsonb_build_object('status','invalido','codigo','MODALIDADE_INCOMPATIVEL'); end if;
 for v_ref in select * from jsonb_to_recordset(p_intencao->'creditos') x("ocorrenciaId" uuid,"contratoItemId" uuid,"versaoEsperada" bigint,"eventoLiberacaoId" uuid) order by x."ocorrenciaId",x."contratoItemId" loop
  select * into v_credito from public.contrato_ciclo_ocorrencia_itens where ocorrencia_id=v_ref."ocorrenciaId" and contrato_item_id=v_ref."contratoItemId" for update;
  if not found or v_credito.ciclo_id<>v_ciclo_id then return jsonb_build_object('status','invalido','codigo','CREDITO_DE_OUTRO_CICLO'); end if;
  if v_credito.estado_comercial<>'disponivel' or v_credito.estado_comercial_versao<>v_ref."versaoEsperada" then return jsonb_build_object('status','conflito','codigo','CREDITO_NAO_DISPONIVEL'); end if;
  v_evento:=public.evento_liberacao_credito_044(v_credito.ocorrencia_id,v_credito.contrato_item_id);
  if v_evento is null or v_evento<>v_ref."eventoLiberacaoId" then return jsonb_build_object('status','invalido','codigo','LIBERACAO_NAO_COMPROVADA'); end if;
 end loop;
 -- Exatamente uma unidade de cada servico solicitado; dependencias operacionais nao criam credito.
 if exists(select 1 from jsonb_to_recordset(p_intencao->'creditos') x("contratoItemId" uuid) join public.contrato_itens i on i.id=x."contratoItemId" group by i.servico_id having count(*)>1)
 or exists(select 1 from jsonb_to_recordset(p_intencao->'creditos') x("contratoItemId" uuid) join public.contrato_itens i on i.id=x."contratoItemId"
 where i.contrato_id<>v_contrato_id or not exists(select 1 from jsonb_to_recordset(p_plano->'servicos') s(servico_id uuid,origem text) where s.servico_id=i.servico_id and s.origem='solicitado'))
 or (select count(*) from jsonb_to_recordset(p_plano->'servicos') s(servico_id uuid,origem text) where s.origem='solicitado')<>jsonb_array_length(p_intencao->'creditos') then return jsonb_build_object('status','invalido','codigo','SERVICOS_DIVERGENTES'); end if;
 select versao into v_versao from public.agenda_versao_ocupacao where id=true;
 select versao into v_config from public.agenda_versao_configuracao where id=true;
 if v_versao is distinct from (p_intencao->>'ocupacaoAgendaVersao')::bigint or v_config is distinct from (p_plano->'grupo'->>'configuracaoVersao')::bigint then return jsonb_build_object('status','conflito','codigo','DISPONIBILIDADE_ALTERADA'); end if;
 begin
  v_resultado:=public.confirmar_agendamento_transacional(p_plano);
  if v_resultado->>'status' is distinct from 'confirmado' or coalesce((v_resultado->>'reutilizadoPorIdempotencia')::boolean,false) then
   v_falha:=jsonb_build_object('status','conflito','codigo',case when v_resultado->>'status'='confirmado' then 'CHAVE_JA_UTILIZADA_NA_AGENDA' else coalesce(v_resultado->>'codigo','RESERVA_NAO_CONFIRMADA') end); raise exception using errcode='P4401',message='reaproveitamento abortado';
  end if;
  v_atendimento:=(v_resultado->>'atendimentoId')::uuid;
  if v_atendimento is null then raise exception 'ATENDIMENTO_NAO_CONFIRMADO' using errcode='23514'; end if;
  for v_ref in select * from jsonb_to_recordset(p_intencao->'creditos') x("ocorrenciaId" uuid,"contratoItemId" uuid,"eventoLiberacaoId" uuid) order by x."ocorrenciaId",x."contratoItemId" loop
   v_anterior:=public.atendimento_credito_044(v_ref."ocorrenciaId",v_ref."contratoItemId");
   select coalesce(max(sequencia),0)+1 into v_seq from public.contrato_credito_vinculos_044 where ocorrencia_id=v_ref."ocorrenciaId" and contrato_item_id=v_ref."contratoItemId";
   insert into public.contrato_credito_vinculos_044(chave_idempotencia,ocorrencia_id,contrato_item_id,ciclo_id,sequencia,atendimento_anterior_id,atendimento_id,evento_liberacao_id,snapshot_anterior,plano_novo,criado_por)
   select v_chave,v_ref."ocorrenciaId",v_ref."contratoItemId",v_ciclo_id,v_seq,v_anterior,v_atendimento,v_ref."eventoLiberacaoId",
    jsonb_build_object('atendimento',to_jsonb(a),'grupo',to_jsonb(g),'ocorrencia',to_jsonb(o)),p_plano,v_usuario
   from public.atendimentos a join public.grupos_agendamento g on g.id=a.grupo_agendamento_id join public.contrato_ciclo_ocorrencias o on o.id=v_ref."ocorrenciaId" where a.id=v_anterior;
   if not found then raise exception 'HISTORICO_ANTERIOR_AUSENTE' using errcode='23514'; end if;
   v_agora:=clock_timestamp();
   if exists(select 1 from public.contrato_credito_eventos where ocorrencia_id=v_ref."ocorrenciaId" and contrato_item_id=v_ref."contratoItemId" and ocorrido_em>=v_agora) then raise exception 'ORDEM_TEMPORAL_EXIGE_REVISAO' using errcode='23514'; end if;
   update public.contrato_ciclo_ocorrencia_itens set estado_comercial='reservado',estado_comercial_versao=estado_comercial_versao+1,estado_comercial_atualizado_em=v_agora where ocorrencia_id=v_ref."ocorrenciaId" and contrato_item_id=v_ref."contratoItemId";
   insert into public.contrato_credito_eventos(ocorrencia_id,contrato_item_id,ciclo_id,atendimento_id,estado_anterior,estado_novo,tipo,responsavel_id,motivo,ocorrido_em)
   values(v_ref."ocorrenciaId",v_ref."contratoItemId",v_ciclo_id,v_atendimento,'disponivel','reservado','credito_reaproveitado_044',v_usuario,v_motivo,v_agora);
  end loop;
  perform public.recalcular_encerramento_ciclo_032(v_ciclo_id,v_usuario);
  v_resultado:=jsonb_build_object('status','reservado','contratoId',v_contrato_id,'cicloId',v_ciclo_id,'atendimentoId',v_atendimento,'grupoAgendamentoId',v_resultado->>'grupoAgendamentoId','creditos',p_intencao->'creditos','chaveIdempotencia',v_chave);
  insert into public.contrato_reaproveitamentos_044(chave_idempotencia,contrato_id,ciclo_id,usuario_id,hash_intencao,resposta) values(v_chave,v_contrato_id,v_ciclo_id,v_usuario,v_hash,v_resultado);
  return v_resultado;
 exception when sqlstate 'P4401' then return v_falha;
 when exclusion_violation or check_violation or unique_violation then return jsonb_build_object('status','conflito','codigo','RESERVA_NAO_CONFIRMADA','sqlstate',SQLSTATE);
 end;
exception when invalid_text_representation or numeric_value_out_of_range or sqlstate '22023' then return jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA');
end;$function$;
REVOKE ALL ON FUNCTION public.executar_reaproveitamento_i1_044(jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;
drop function if exists public.suporta_adicionais_reaproveitamento_062();
notify pgrst, 'reload schema';
commit;
